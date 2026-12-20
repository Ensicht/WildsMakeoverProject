"""Link the supported single-rig retirement path after native FaceHold adaptation."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent


def detached_faces(legacy, code, *, needs_pose_guard=False):
    source = code.decode('ascii')
    chunks = ['SksExpiredSourcePatch.lua'] if needs_pose_guard else []
    chunks.extend(['SksDetachedFace.lua','SksRosterRevision.lua'])
    boundary = "\nreturn M\n\nend)()\nlocal Loader = (function()"
    for name in chunks:
        patch = (ROOT / name).read_text('utf-8')
        patch = re.sub(r'(?m)^[ \t]*--!.*\n', '', patch).rstrip()
        source = legacy.once(source, boundary, "\n" + patch + "\n" + boundary)
    # 仅已确认的来源在更新途中遇错时中止批量写入，由姿态恢复处理仍有效的关节。
    source = legacy.edit_helper(
        source, 'SksAnimatedPoseBatch',
        'local ok = native.apply(plan.pointers, plan.animated, nil, true, true)',
        'local ok = native.apply(plan.pointers, plan.animated, nil, target or not entry.__wmp_checked, true)',
    )
    result = source.encode('ascii')
    legacy.build_sks.check_syntax(result)
    return result


def verify_detached(legacy, code, upstream, emit, results):
    """Exercise the actual adapted FaceHold, membership cleanup and player loop."""
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        emit(legacy, code, upstream, root)
        api = (root / 'ShapeKeySystem_Core.API.lua').read_text(encoding='utf-8')
        def region(first, end):
            pos = api.index(first)
            return api[pos:api.index(end, pos)]
        loop = region('if not FaceHold.capturing() then', 'update_live()')
        flow = (region('local function retire_rig(', 'local function bind_raw(') +
                '\nlocal __wmp_inputs\n' + region('local function update_hold()', 'function SKS.tick()') +
                '\nreturn function()\n' + loop + '\nend')
        named = (root / 'ShapeKeySystem_Core.ActorInstances.lua').read_text(encoding='utf8')
        start = named.index('local __wmp_param_valid')
        end = named.index('local function drive(', start)
        check = named.index('local __wmp_parameters = ', end)
        actor = (named[start:end] + '\nreturn function(rig)\n' +
                 named[check:named.index('X.read(rig,', check)] + '\n return true end')
        fixture = (ROOT / 'TestDetachedFace.lua').read_text('ascii')
        lit = legacy.build_sks.lua
        inputs = {'actor': actor.encode('utf8'), 'transformed': (root / 'ShapeKeySystem_Core.FaceHold.lua').read_bytes(),
                  'helper': (root / 'WMPDependencyCompatibility.SksAnimatedPoseBatch.lua').read_bytes(),
                  'flow': flow.encode('utf-8')}
        scan = region('local __wmp_roster_seen', 'local function prof_flush(')
        case = (ROOT / 'TestRosterRevision.lua').read_text('ascii')
        test = "assert(load(" + lit(case.encode('ascii')) + ", '=roster','t'))(" + lit((scan + '\nreturn do_scan').encode()) + ')'
        ret = subprocess.run(['lua', '-E', '-'], input=test.encode('ascii'), capture_output=True)
        if ret.returncode:
            raise ValueError(ret.stderr[-450:])
        results['TestRosterRevision'] = ret.stdout.decode().strip()
        cases = {}
        for n in (80, 158, 206):
            text = 'assert(load(' + lit(fixture.encode('ascii')) + ", '=test', 't'))(" + lit(inputs) + ',' + str(n) + ')'
            ret = subprocess.run(['lua', '-E', '-'], input=text.encode('ascii'), capture_output=True)
            if ret.returncode:
                raise ValueError((n, ret.stdout[-200:], ret.stderr[-500:]))
            cases[n] = ret.stdout.decode().strip()
        results['TestDetachedFace'] = cases

def verify_contracts(legacy, code, previous, versions):
    """Exercise incomplete and extra producer APIs without changing the installed SKS."""
    report = {}
    for label, modules in versions.items():
        entry = 'ShapeKeySystem_Core/API.lua'
        live = legacy.decisions(code, modules, 'source retirement ' + label)
        prior = legacy.decisions(previous, modules, 'previous baseline ' + label)
        if any(live[k]["state"] != x["state"] for k, x in prior.items()):
            raise AssertionError("changed existing decisions " + label)
        feature = 'detached_face_lifetime'
        if live[feature]['state'] != 'matched':
            report[label] = {'original': live[feature]['reason']}
            continue
        before = b'if other.face == rig.face then return false end'
        def test(name, replacement, path=entry, original=before):
            content = modules[path]
            if content.count(original) != 1:
                raise AssertionError('update fixture for ' + name)
            changed = {**modules, path: content.replace(original, replacement)}
            result = legacy.decisions(code, changed, name)
            old = legacy.decisions(previous, changed, 'before ' + name)
            if any(result[k]['state'] != v['state'] for k,v in old.items()):
                raise AssertionError('unrelated feature changed by face patch')
            return sorted(k for k in live if k not in prior and result[k]['state'] != live[k]['state'])
        # 不依赖版本标记。保护接口不匹配时，仅失效本项，姿态、表情开关继续各自判断。
        missing = test('missing ownership guard', b'if other.face == rig.raw_face then return false end')
        annotated = test('non-semantic change', b'-- unrelated upstream text\n' + before)
        actor = test('alternate bound layout', b'if j then out[#out + 1] = n; out[#out + 1] = {joint=j}',
                     path='ShapeKeySystem_Games/Wilds/Adapter.lua',
                     original=b'if j then out[#out + 1] = n; out[#out + 1] = j')
        periodic = test('different scan key', b'local same = addr and addr == C.scan_root_addr',
                        original=b'local same = addr ~= nil and addr == C.scan_root_addr')
        if missing != [feature] or annotated or actor != ['detached_actor_source'] or periodic != ['wmp_roster_revision']:
            raise AssertionError((label, missing, annotated, actor, periodic))
        report[label] = {'incompatible': missing, 'extra_comment': annotated,
                         'alternate_layout': actor, 'different_scan': periodic}
    return report
