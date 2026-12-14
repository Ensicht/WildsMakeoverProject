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
