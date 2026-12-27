"""Exercise FaceHold's initial scratch lifetime without changing the public pose phases."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess

HERE = Path(__file__).resolve().parent
FEATURE = "retire_pose_snapshot"
HOLD = "ShapeKeySystem_Core.FaceHold"
HELPER = "WMPDependencyCompatibility.SksAnimatedPoseBatch"
SOURCE = "ShapeKeySystem_Core/FaceHold.lua"

def verify_trim(legacy, before, after, archive, original, emit):
    states = {}
    def compare(label, inputs):
        old = legacy.decisions(before, inputs, "before pose " + label)
        new = legacy.decisions(after, inputs, "after pose " + label)
        if set(new) != set(old) | {FEATURE} or any(new[k]["state"] != v["state"] for k,v in old.items()):
            raise ValueError("changed an unrelated actor feature on " + label)
        return new[FEATURE]["state"]
    for name, inputs in (("current", original), ("legacy", legacy.official_sources()),
                          ("earlier", legacy.older_sources())):
        states[name] = compare(name, inputs)
    if states != {"current":"matched", "legacy":"original", "earlier":"original"}:
        raise ValueError("unexpected snapshot scope")
    for field in (b"animated", b"animated_buf"):
        old = original[SOURCE]
        mark = b"local function hold(e, addr)"
        if old.count(mark)!=1:
            raise ValueError("new hold phase")
        updated = old.replace(mark, mark+b"\n    if e."+field+b" then print(e."+field+b") end")
        if compare(field.decode(), original | {SOURCE:updated}) != "original":
            raise ValueError("an unknown pose consumer must keep its value")
    with TemporaryDirectory() as tmp:
        a, b = Path(tmp)/"old", Path(tmp)/"new"
        old = emit(legacy,before,archive,a)
        new = emit(legacy,after,archive,b)
        if set(old)!=set(new) or {k for k in old if new[k]!=old[k]}!={HOLD}:
            raise ValueError("unexpected replacement module")
        first, second = a/(HOLD+".lua"), b/(HOLD+".lua")
        prior, result = first.read_text(encoding="utf8"), second.read_text(encoding="utf8")
        removed, n = re.subn(r'if __wmp_held and e.animated_buf.*?e\.animated_buf,e\.animated=nil,nil\s+end\s+end', '', result, flags=re.S)
        removed = removed.replace("(e.animated or e.__wmp_animated_pose_batch)", "e.animated")
        if n!=1 or re.sub(r"\s+","",prior)!=re.sub(r"\s+","",removed):
            raise ValueError("unexpected alteration in FaceHold")
        run = subprocess.run(["lua","-E",HERE/"ReplayTrim.lua",first,second,b/(HELPER+".lua")],
                             capture_output=True,timeout=65,check=True)
        if run.stdout.split()!=[b"Snapshot", b"comparison", b"144", b"248676", b"66"]:
            raise ValueError("incomplete retire/restore verification")
    return dict(cases=144,events=248676,trimmed=66,states=states,fallbacks=2)


def verify_first(legacy, before, after, archive, original, emit):
    """Test alternate loading paths, in-place replacements, interrupted writes and cleanup."""
    feature = "first_pose_reference"
    def check(label, inputs):
        base = legacy.decisions(before, inputs, "pose baseline " + label)
        selected = legacy.decisions(after, inputs, "new pose " + label)
        if set(selected) != set(base) | {feature} or any(selected[i]["state"] != x["state"] for i,x in base.items()):
            raise ValueError("a different SKS feature changed on " + label)
        return selected[feature]["state"]
    states = {k:check(k, v) for k,v in (("current",original), ("legacy",legacy.official_sources()),
                                         ("earlier",legacy.older_sources()))}
    if states != {"current":"matched", "legacy":"original", "earlier":"original"}:
        raise ValueError("unexpected first pose scope")
    marker = b"e.tanimated = e.tanimated_buf"
    if original[SOURCE].count(marker) != 1:
        raise ValueError("unexpected target setup")
    changed = original[SOURCE].replace(marker, marker+b"; observe_other_target()")
    if check("different target reader",original | {SOURCE:changed}) != "original":
        raise ValueError("unfamiliar target initialization must keep the normal writer")
    with TemporaryDirectory() as tmp:
        a,b = Path(tmp)/"prior",Path(tmp)/"trial"
        x,y = emit(legacy,before,archive,a),emit(legacy,after,archive,b)
        if set(x)!=set(y) or {k for k in x if x[k]!=y[k]}!={HOLD,HELPER}:
            raise ValueError("different patched module selection")
        run = subprocess.run(["lua", "-E", HERE/"ReplayTrim.lua",
                              a/(HOLD+".lua"), b/(HOLD+".lua"), b/(HELPER+".lua"), a/(HELPER+".lua")],
                             timeout=80,capture_output=True,check=True)
        if run.stdout.split() != [b"Reference",b"300",b"487554",b"114",b"6",b"12"]:
            raise ValueError("incomplete first-reference replay")
    return dict(cases=300,events=487554,staged=114,reused=6,rebound=12,states=states)
