"""Validate source-only neutral samples and fallback to unmodified animation consumers."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess

HERE = Path(__file__).resolve().parent
HOLD = "ShapeKeySystem_Core.FaceHold"
HELPER = "WMPDependencyCompatibility.SksAnimatedPoseBatch"
FEATURE = "compact_neutral_capture"

def replay_capture(legacy,code,sources):
    file='ShapeKeySystem_Core/FaceHold.lua'
    changed=[
        (b'e.resume = { snapshot(e) }',b'e.resume = { snapshot(e,nil) }'),
        (b'e.resume = nil\n',b'local saved=e.resume; e.resume = nil\n'),
        (b'local pose = e.animated or e.resume',b'local pose = e.animated or (e.resume or {})'),
        (b'e.wait = e.wait + 1',b'e.wait = e.wait + 1; observe(e.resume)'),
        (b'same(e.rot, rot, true)',b'same(e.rot, rot, false)'),
        (b'local pos, rot, scale = snapshot(e)',b'local pos, rot, scale = snapshot(alternate)'),
        (b'if e.targets then e.tpose = target_pose(e) end',b'if e.targets or e.other then e.tpose = target_pose(e) end'),
        (b'e.wait = e.wait + 1',b'e.wait = e.wait + 1; observe(e.pos)'),
        (b'math.abs(p.w - q.w) > EPS',b'math.abs(p.w - q.w) > EPS * .5'),
        (b'pos[i], rot[i] = M_GPOS:call(j.joint), M_GROT:call(j.joint)',b'pos[i], rot[i] = M_GPOS:call(j.joint), M_GROT:call(j.joint); normalize(rot[i])'),
        (b'if M_GSCALE and M_SSCALE then scale[i]',b'if M_GSCALE or M_SSCALE then scale[i]'),
    ]
    case=FEATURE
    tokens={}
    for old,new in changed:
        modules=sources|{file:legacy.once(sources[file],old,new)}
        record=legacy.decisions(code,modules,'neutral variation')
        if record[case]['state']!='original' or record['wilds_signature_addresses']['state']!='matched':
            raise ValueError("changed neutral capture must preserve all other reader contracts")
        tokens[new.decode('ascii')]=record[case]['state']
    # Same lexical roles, different spelling of the five key locals.
    renamed=sources[file]
    for key in ['M_GPOS','M_GROT','EPS','snapshot','same']:
        renamed=re.sub(rb'\b'+key.encode()+rb'\b',('renamed_'+key).encode(),renamed)
    r=legacy.decisions(code,sources|{file:renamed},'same function')
    if r[case]['state']!='matched':
        raise ValueError('renaming locals must keep capture working')
    return dict(renamed=r[case]['state'],retained=tokens)


def verify_capture(legacy, before, after, archive, original, emit):
    versions = (("current", original), ("legacy", legacy.official_sources()), ("earlier", legacy.older_sources()))
    states = {k: legacy.decisions(after, s, "neutral " + k)[FEATURE]["state"] for k, s in versions}
    if states != {"current":"matched", "legacy":"original", "earlier":"original"}:
        raise ValueError("unexpected neutral capture scope")
    contract = replay_capture(legacy, after, original)
    with TemporaryDirectory() as tmp:
        a, b = Path(tmp) / "prior", Path(tmp) / "trial"
        x, y = emit(legacy, before, archive, a), emit(legacy, after, archive, b)
        if set(x) != set(y) or {k for k in x if x[k] != y[k]} != {HOLD, HELPER}:
            raise ValueError("unexpected capture reader replacement")
        run = subprocess.run(["lua", "-E", HERE / "ReplayCompactReader.lua",
                              a/(HOLD+".lua"), b/(HOLD+".lua"), b/(HELPER+".lua"), a/(HELPER+".lua")],
                             timeout=100, capture_output=True, check=True)
        if run.stdout.split() != b"Resume 492 740130 174 6 12 111 66 6".split():
            raise ValueError("incomplete capture replay")
    return dict(cases=492, events=740130, staged=174, reused=6, rebound=12,
                compact=111, materialized=66, interrupted=6, states=states, contract=contract)
