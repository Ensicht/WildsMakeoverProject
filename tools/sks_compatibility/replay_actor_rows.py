"""Exercise the transformed publisher against a separately loaded baseline."""
from pathlib import Path

from replay_copy_rows import run_lua

HERE = Path(__file__).resolve().parent
ACTORS = "ShapeKeySystem_Core/ActorInstances.lua"
UTIL = "ShapeKeySystem_Core/Util.lua"
FEATURE = "actor_debug_rows"


def publisher(code, inputs):
    from sks_motion_face_readers import source_replay

    tail = """
local key="ShapeKeySystem_Core.ActorInstances"
if pkg.preload[key] and not raw[key] then assert(pkg.preload[key])(key) end
local text=raw[key] or assert(input[key])
assert(load(text, "="..key, "t"))
print("actor",(text:gsub(".",function(c) return string.format("%02x",c:byte()) end)))
"""
    lines = run_lua(source_replay(code, inputs, {"name": "actor-rows", "features": {}}, tail))
    row, = [line for line in lines if line.startswith("actor\t")]
    script = bytes.fromhex(row.split("\t")[1])
    start = b"local __wmp_snapshot_copy" if b"local __wmp_snapshot_copy" in script else b"local function publish("
    end = script.index(b"\nend", script.index(b"local function publish(")) + 4
    return script[script.index(start):end]


def verify_rows(legacy, previous, code, official):
    def check(data, label, matched=False):
        original = legacy.decisions(previous, data, label + " original")
        trial = legacy.decisions(code, data, label + " trial")
        new = trial.pop(FEATURE)
        if new["state"] != ("matched" if matched else "original"):
            raise ValueError("unexpected actor row mechanism " + label)
        if set(original) != set(trial) or any(trial[k]["state"] != v["state"] for k, v in original.items()):
            raise ValueError("unrelated feature changed " + label)

    check(official, "supported", True)
    check(legacy.official_sources(), "earlier", True)
    check(legacy.older_sources(), "older", True)
    rejects = []
    for label, module, token, changed in (
        ("new_copy", UTIL, b"t[k] = U.copy(x)", b"t[k] = x"),
        ("publish_rate", ACTORS, b"if frame % 15 == 0 then publish() end", b"if frame % 10 == 0 then publish() end"),
        ("different_source", ACTORS, b"gains = U.copy(rig.gains)", b"gains = U.copy(other.gains)"),
        ("name_collision", ACTORS, b"local function publish()", b"local __wmp_copy_gains\nlocal function publish()"),
    ):
        altered = legacy.once(official[module], token, changed)
        check(official | {module: altered}, label)
        rejects.append(label)
    fixture = legacy.build_sks.lua((HERE / "ReplayActorRows.lua").read_bytes())
    reports = {}
    for label, data in (("supported", official), ("earlier", legacy.official_sources()),
                        ("older", legacy.older_sources())):
        utility = data[UTIL]
        copy = utility[utility.index(b"function U.copy("):utility.index(b"function U.clamp(")]
        args = ",".join(map(legacy.build_sks.lua, (publisher(previous, data), publisher(code, data), copy)))
        log = run_lua(f"assert(load({fixture}, '=ReplayActorRows', 't'))({args})\n")
        if log != ["actor-rows-ok"]:
            raise ValueError("actor row replay failed for " + label)
        reports[label] = log
    return {"log": reports["supported"], "all_publishers": reports, "rejected": rejects}
