"""Compare real SKS Sculpt publishers and target rebuilds before and after test16."""
from hashlib import sha256
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
API = "ShapeKeySystem_Core/API.lua"
SCULPT = "ShapeKeySystem_Core/Sculpt.lua"


def lua(*args, script=None):
    proc = subprocess.run(["lua", "-E", *args], capture_output=True,
                          input=script.encode("ascii") if script else None)
    if proc.returncode:
        raise ValueError((proc.stdout + proc.stderr).decode("utf-8", "replace"))
    return proc.stdout.decode("ascii").splitlines()


def modules(code, sources, label):
    from sks_motion_face_readers import source_replay
    tail = """
for _, key in ipairs({"ShapeKeySystem_Core.API", "ShapeKeySystem_Core.Sculpt"}) do
    if pkg.preload[key] then pkg.preload[key](key) end
    local src = raw[key] or assert(input[key])
    assert(load(src,"="..key,"t"))
    print("sculpt",key,(src:gsub(".",function(c) return string.format("%02x",c:byte()) end)))
end
"""
    script = source_replay(code, sources, {"name": label, "features": {}}, tail)
    found = {}
    for line in lua("-", script=script):
        if line.startswith("sculpt\t"):
            _, name, content = line.split("\t")
            found[name.rsplit(".", 1)[1]] = bytes.fromhex(content)
    return found["API"], found["Sculpt"]


def replay_scans(legacy, previous, code, official, features):
    view, indices = features
    proof = {
        "scope": "Offline Lua only. Synthetic actors. Timings and allocations do not measure live frames.",
        "control_payload": sha256(previous).hexdigest(),
        "candidate_payload": sha256(code).hexdigest(),
        "versions": {},
        "fallbacks": {},
    }
    for label, inputs in (("1.26.0", official), ("1.24.0", legacy.official_sources()),
                          ("1.23.0", legacy.older_sources())):
        prior = legacy.decisions(previous, inputs, "test15 " + label)
        current = legacy.decisions(code, inputs, "test16 " + label)
        if set(current) != set(prior) | set(features) or any(
                current[k]["state"] != row["state"] for k, row in prior.items()):
            raise ValueError("test16 changed an existing SKS mechanism on " + label)
        active = label == "1.26.0"
        states = {k: current[k]["state"] for k in features}
        if states != {view: "matched", indices: "matched" if active else "original"}:
            raise ValueError("unexpected Sculpt mechanisms on " + label)
        old_api, old_sculpt = modules(previous, inputs, "test15 " + label)
        api, sculpt = modules(code, inputs, "test16 " + label)
        if old_api == api or b"__wmp_view_matches" not in api:
            raise ValueError("missing view producer on " + label)
        if (old_sculpt != sculpt) != active or (b"__wmp_append_index" in sculpt) != active:
            raise ValueError("unexpected Sculpt rewrite on " + label)

        # TestRows executes the real API functions with the author's copy, group and value helpers.
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "ShapeKeySystem_Core").mkdir()
            for path in ("ShapeKeySystem_Core/Util.lua", SCULPT):
                (root / path).write_bytes(inputs[path])
            before, after = root / "prior.lua", root / "current.lua"
            before.write_bytes(old_api)
            after.write_bytes(api)
            rows = lua(HERE / "TestRows.lua", root, before, after, label)
        if not any(line.startswith("PASS\t") for line in rows):
            raise ValueError("Sculpt row replay incomplete on " + label)
        result = {
            "existing_decisions_preserved": len(prior), "features": states, "rows": rows,
            "api_sha256": sha256(api).hexdigest(), "sculpt_sha256": sha256(sculpt).hexdigest(),
        }
        proof["versions"][label] = result
        if active:
            helpers = {name: inputs[f"ShapeKeySystem_Core/{name}.lua"]
                       for name in ("Names", "Util", "NameHash", "Labels", "External")}
            literal = legacy.build_sks.lua
            fixture = literal((HERE / "Replay37.lua").read_bytes())
            args = ",".join(map(literal, (old_sculpt, sculpt, helpers)))
            log = lua("-", script=f"assert(load({fixture}, '=Replay37', 't'))({args})\n")
            if not any(line.startswith("PASS\t") for line in log):
                raise ValueError("Sculpt index replay incomplete")
            result["indices"] = log

    # An upstream change must disable only the affected new mechanism.
    for name, path, old, new, disabled in (
        ("custom row", API, b"value = Sculpt.effective(k), free_value = k.value",
         b"value = Sculpt.effective(k), custom = k.value", view),
        ("mutable index", SCULPT, b"local last = t.last[i]",
         b"item.idx[1]=9; local last = t.last[i]", indices),
        ("mutable map", SCULPT, b"t.dyn_prev, t.dynamic_dirty = now, false",
         b"t.dyn_by_norm.extra={}; t.dyn_prev, t.dynamic_dirty = now, false", indices),
    ):
        altered = official | {path: legacy.once(official[path], old, new)}
        decisions = legacy.decisions(code, altered, name)
        states = {k: decisions[k]["state"] for k in features}
        if states != {k: "original" if k == disabled else "matched" for k in features}:
            raise ValueError("unexpected fallback for " + name)
        api, sculpt = modules(code, altered, name)
        if ((disabled == view and b"__wmp_view_matches" in api) or
                (disabled == indices and b"__wmp_append_index" in sculpt)):
            raise ValueError("unexpected mutation of " + name)
        proof["fallbacks"][name] = states
    return proof
