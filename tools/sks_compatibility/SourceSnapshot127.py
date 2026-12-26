"""Apply the two small test127 changes to the final test126 payload only."""
from pathlib import Path

HERE = Path(__file__).resolve().parent

def apply(legacy, code, *, outfit=True, switches=True):
    if outfit:
        text = code.decode("ascii")
        start = text.index('    feature("outfit_profile_module",')
        a = text.index("        d:find(expr,nil,nil,true,function(hit)", start)
        b = text.index('    end, {"primary_binding"})', a)
        original = text[a:b]
        assert original.count('assert(method=="focus" or method=="plan")') == 1
        gate = (HERE/"OutfitSources.lua").read_text("ascii").rstrip()
        text = legacy.once(text, original, "        " + gate + "\n")
        code = text.encode("ascii")
    if switches:
        before = "\nreturn M\n\nend)()\nlocal Loader = (function()"
        patch = (HERE/"ActorSources.lua").read_text("ascii").rstrip()
        code = legacy.once(code.decode("ascii"), before, "\n" + patch + "\n" + before).encode("ascii")
    legacy.build_sks.check_syntax(code)
    return code

def verify(legacy, emit, control, code, upstream, root, after):
    import subprocess
    for feature in ("outfit_profile_module", "actor_source_snapshot"):
        if after.get(feature, {}).get("state")!="matched":
            raise AssertionError("missing reference feature " + feature)
    old = root / "control126"
    emit(legacy, control, upstream, old)
    api = "ShapeKeySystem_Core.API.lua"
    helper = root / "WMPDependencyCompatibility.SksOutfitProfiles.lua"
    result = {}
    for test in ("TestActorSources.lua", "TestFrameWork127.lua"):
        proof = subprocess.run(["lua","-E", str(HERE/test), str(old/api), str(root/api), str(helper)],
                               capture_output=True)
        if proof.returncode:
            raise ValueError(test + ": " + proof.stderr.decode("utf-8", "replace"))
        result[test] = proof.stdout.decode("utf-8").strip().splitlines()
    return result
