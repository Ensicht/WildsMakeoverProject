"""Replay read-only copy rows in the selected SKS source, without native calls."""
from hashlib import sha256
from pathlib import Path
import subprocess

HERE = Path(__file__).resolve().parent
FEATURE = "sculpt_copy_rows"
SCULPT = "ShapeKeySystem_Core/Sculpt.lua"
API = "ShapeKeySystem_Core/API.lua"


def run_lua(script):
    result = subprocess.run(["lua", "-E", "-"], input=script.encode("ascii"), capture_output=True,
                            creationflags=getattr(subprocess, "IDLE_PRIORITY_CLASS", 0))
    if result.returncode:
        raise ValueError((result.stdout + result.stderr).decode("utf-8", errors="replace"))
    return result.stdout.decode("ascii").splitlines()


def materialize(code, inputs, label):
    from sks_motion_face_readers import source_replay
    tail = """
for id,entry in pairs(state.features) do print("feature",id,entry.state) end
local key="ShapeKeySystem_Core.Sculpt"
if pkg.preload[key] then assert(pkg.preload[key])(key) end
local s=raw[key] or assert(input[key])
assert(load(s,"="..key,"t"))
print("sculpt",(s:gsub(".",function(c) return string.format("%02x",c:byte()) end)))
"""
    states = {}
    module = None
    for line in run_lua(source_replay(code, inputs, {"name": label, "features": {}}, tail)):
        if line.startswith("feature\t"):
            _, key, status = line.split("\t", 2)
            states[key] = status
        if line.startswith("sculpt\t"):
            module = bytes.fromhex(line.split("\t", 1)[1])
    if not states or not module:
        raise ValueError("missing transformed Sculpt or feature receipt")
    return states, module


def replay_copies(legacy, previous, code, official):
    proof = dict(scope="Idle-priority offline Lua with mock actors and writer. No native or frame conclusions.",
                 control=sha256(previous).hexdigest(), candidate=sha256(code).hexdigest(),
                 versions={}, fallbacks={})
    for label, inputs in (("1.26.0", official), ("1.24.0", legacy.official_sources()),
                          ("1.23.0", legacy.older_sources())):
        base, old = materialize(previous, inputs, "copy rows control " + label)
        states, new = materialize(code, inputs, "copy rows " + label)
        active = label == "1.26.0"
        status = states.pop(FEATURE)
        if states != base or status != ("matched" if active else "original"):
            raise ValueError("unexpected compatibility mechanism " + label)
        if (old != new) != active or (b"__wmp_copy_rows" in new) != active:
            raise ValueError("unexpected shared rows on " + label)
        detail = dict(preserved=len(base), state=status, control=sha256(old).hexdigest(),
                      candidate=sha256(new).hexdigest())
        proof["versions"][label] = detail
        if not active:
            continue
        helpers = {m: official["ShapeKeySystem_Core/" + m + ".lua"]
                   for m in ("Names", "Util", "NameHash", "Labels", "External")}
        literal = legacy.build_sks.lua
        fixture = literal((HERE / "Replay39.lua").read_bytes())
        args = ",".join(map(literal, (old, new, helpers)))
        log = run_lua(f"assert(load({fixture}, '=Replay39', 't'))({args})\n")
        if not any(row.startswith("PASS\t82\t292\t") for row in log):
            raise ValueError("copy ownership replay incomplete")
        detail["log"] = log
    for name, module, key, extra in (
            ("scratch_write", SCULPT, b"local w = value_for(item.key, t.id, preview)", b"item.temp=2"),
            ("normal_alias", SCULPT, b"local last, writes = t.last, 0", b"local other=item; other.extra=true"),
            ("dynamic_index", SCULPT, b"local last, writes = t.last, 0", b'local other=t["items"]; other[1]=false'),
            ("escape", SCULPT, b"local last, writes = t.last, 0", b"retain(t.items)"),
            ("active_write", SCULPT, b"local item = t.items[item_index]", b"item.other=1"),
            ("extra_zero", SCULPT, b"function S.zero_all()", b"for _,t in ipairs(K.targets) do t.items={} end"),
            ("api_write", API, b"if cfg.enabled and #Sculpt.K.targets > 0 then",
             b"Sculpt.K.targets[1].items[1].temp=2")):
        modified = legacy.once(official[module], key, key + b"\n" + extra)
        inputs = official | {module: modified}
        baseline, stock = materialize(previous, inputs, name + " control")
        current, changed = materialize(code, inputs, name)
        if (current.pop(FEATURE) != "original" or current != baseline or changed != stock
                or b"__wmp_copy_rows" in changed):
            raise ValueError("unrecognized item access fell through " + name)
        proof["fallbacks"][name] = dict(state="original", indices=baseline["sculpt_scan_indices"])
    return proof
