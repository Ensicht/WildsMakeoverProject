"""Compare actual transformed 1.26 rig preparation and guard old SKS paths."""
from hashlib import sha256
from pathlib import Path

from replay_copy_rows import run_lua

HERE = Path(__file__).resolve().parent
FEATURE = "rig_refresh_scratch"
API = "ShapeKeySystem_Core/API.lua"
PROFILE = "ShapeKeySystem_Core/Profile.lua"


def _materialize(payload, inputs, label):
    from sks_motion_face_readers import source_replay

    tail = """
for id, entry in pairs(state.features) do print("feature",id,entry.state) end
for _, name in ipairs({"API","Profile"}) do
    local key="ShapeKeySystem_Core."..name
    if pkg.preload[key] and not raw[key] then assert(pkg.preload[key])(key) end
    local text=raw[key] or assert(input[key])
    assert(load(text,"="..key,"t"))
    print("module",name,(text:gsub(".",function(c) return string.format("%02x",c:byte()) end)))
end
"""
    states, sources = {}, {}
    for line in run_lua(source_replay(payload, inputs, {"name": label, "features": {}}, tail)):
        if line.startswith("feature\t"):
            _, key, status = line.split("\t", 2)
            states[key] = status
        elif line.startswith("module\t"):
            _, key, value = line.split("\t", 2)
            sources[key] = bytes.fromhex(value)
    if not states or set(sources) != {"API", "Profile"}:
        raise ValueError("incomplete rig receipt: " + label)
    return states, sources


def _compare(control, code, inputs, name, active):
    base, old = _materialize(control, inputs, name + " prior")
    states, new = _materialize(code, inputs, name + " trial")
    expected = "matched" if active else "original"
    status = states.pop(FEATURE)
    # A combined build may also add the separately replayed Sculpt-only edit.
    if "sculpt_scalar_inventory" not in base:
        states.pop("sculpt_scalar_inventory", None)
    if states != base or status != expected:
        raise ValueError("unexpected mechanism decision on " + name)
    detail = dict(preserved=len(base), state=status, modules={})
    for key in ("API", "Profile"):
        if (old[key] != new[key]) != active or (b"__wmp_rig_batch" in new[key]) != active:
            raise ValueError("unexpected " + key + " transform on " + name)
        detail["modules"][key] = dict(control=sha256(old[key]).hexdigest(),
                                      candidate=sha256(new[key]).hexdigest())
    return detail, old, new


def _refresh(api):
    start, end = b"local function refresh_rig_params(", b"local function queue_zero_all()"
    if api.count(start) != 1 or api.count(end) != 1 or api.index(start) >= api.index(end):
        raise ValueError("cannot isolate refresh_rig_params")
    return api[api.index(start):api.index(end)] + b"\nreturn refresh_rig_params\n"


def replay_rigs(legacy, control18, code, official):
    """Return a JSON-ready receipt. No live installation or historical logs."""
    fixture = (HERE / "ReplayRigs.lua").read_bytes()
    proof = dict(scope="Synthetic programs, actors and binding calls in Lua only. No live timing.",
                 previous=sha256(control18).hexdigest(), candidate=sha256(code).hexdigest(),
                 fixture=sha256(fixture).hexdigest(), versions={}, fallbacks={})
    for label, inputs in (("1.26.0", official), ("1.24.0", legacy.official_sources()),
                          ("1.23.0", legacy.older_sources())):
        active = label == "1.26.0"
        detail, old, new = _compare(control18, code, inputs, "rig " + label, active)
        proof["versions"][label] = detail
        if active:
            src = dict(oldAPI=_refresh(old["API"]), newAPI=_refresh(new["API"]),
                       oldProfile=old["Profile"], newProfile=new["Profile"])
            literal = legacy.build_sks.lua
            log = run_lua(f"assert(load({literal(fixture)}, '=ReplayRigs','t'))({literal(src)})\n")
            if (sum(row.startswith("PASS\t") for row in log) != 14
                    or not any(row.startswith("BATCH\t") for row in log)):
                raise ValueError("incomplete rig refresh replay")
            detail["log"] = log
    for case, module, before, after in (
        ("visit", PROFILE, b"if visited[s] then return end", b"if visited[s]~=nil then return end"),
        ("ownership", API, b"if old and old.params_key == key", b"if old~=nil and old.params_key == key"),
        ("slots_escape", API, b"local params, eyes = Profile.needs(prog, slots)",
         b"inspect(slots)\n        local params, eyes = Profile.needs(prog, slots)"),
    ):
        altered = official | {module: legacy.once(official[module], before, after)}
        result, _, _ = _compare(control18, code, altered, case, False)
        proof["fallbacks"][case] = result["state"]
    return proof
