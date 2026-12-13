"""Test the scalar reuse mechanism against the immediately preceding build."""
from pathlib import Path
from hashlib import sha256
from replay_copy_rows import materialize, run_lua, SCULPT, HERE as PRIOR

HERE = Path(__file__).resolve().parent
FEATURE = 'sculpt_scalar_inventory'


def replay_scalars(legacy, previous, code, official):
    proof = dict(scope="Offline synthetic Lua only with fake mesh and weight writer. No native timing.",
                 previous=sha256(previous).hexdigest(), candidate=sha256(code).hexdigest(),
                 versions={}, fallbacks={})
    for label, inputs in (("1.26.0", official), ("1.24.0", legacy.official_sources()),
                          ("1.23.0", legacy.older_sources())):
        prior, before = materialize(previous, inputs, 'scalar control ' + label)
        now, after = materialize(code, inputs, 'scalar candidate ' + label)
        active = label == '1.26.0'
        state = now.pop(FEATURE)
        if now != prior or state != ('matched' if active else 'original'):
            raise ValueError("unexpected scalar mechanism " + label)
        if (before != after) != active or (b'__wmp_checked_map' in after) != active:
            raise ValueError("unexpected scalar transform " + label)
        detail = dict(preserved=len(prior), state=state, control=sha256(before).hexdigest(),
                      candidate=sha256(after).hexdigest())
        proof["versions"][label] = detail
        if not active:
            continue
        # The test18 suite still requires distinct mutable records. Numeric
        # vectors and maps now have explicit positive and rejection checks.
        fixture = (PRIOR / 'Replay39.lua').read_text('ascii')
        once = legacy.once
        fixture = once(fixture, 'not previous[t.dyn_by_norm] and ', '')
        fixture = once(fixture, 'not previous[v.idx] and ', '')
        anchor = "local function bench(name,n,mode,k)"
        fixture = once(fixture, anchor, (HERE / 'Checks.lua').read_text('ascii') + '\n' + anchor)
        literal = legacy.build_sks.lua
        helpers = {m: inputs['ShapeKeySystem_Core/' + m + '.lua']
                   for m in ('Names', 'Util', 'NameHash', 'Labels', 'External')}
        args = ','.join(map(literal, (before, after, helpers)))
        log = run_lua(f"assert(load({literal(fixture.encode('ascii'))}, '=Replay40','t'))({args})\n")
        if (not any(s.startswith('LIFETIME\t') for s in log)
                or not any(s.startswith('PASS\t82\t292\t') for s in log)):
            raise ValueError("scalar inventory replay failed")
        detail['log'] = log
    for tag, anchor, extra in (
        ('parts_mutated', b'local function base_value(key, part, preview)', b'key.parts[1]=part'),
        ('extra_dynamics', b'local function base_value(key, part, preview)', b'local extra=key.dyn_by_norm'),
        ('opaque_idx', b'local function base_value(key, part, preview)', b'local extra=key.idx'),
        ('key_custom', b'function S.key_of(channel_name)', b'channel_name=channel_name:upper()'),
        ('mutable_empty', b'for _, g in ipairs(m or {}) do', b'g.custom=true'),
    ):
        if tag == 'mutable_empty':
            changed = legacy.once(official[SCULPT], anchor, b'for _, g in ipairs(m or K.member) do')
        else:
            changed = legacy.once(official[SCULPT], anchor, anchor + b'\n' + extra)
        inputs = official | {SCULPT: changed}
        base, original = materialize(previous, inputs, tag + " prior")
        checks, test = materialize(code, inputs, tag)
        if checks.pop(FEATURE) != "original" or checks != base or test != original:
            raise ValueError("unknown input not rejected: " + tag)
        proof['fallbacks'][tag] = "original"
    return proof
