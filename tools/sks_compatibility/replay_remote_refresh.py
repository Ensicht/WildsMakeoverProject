"""Compare the author-owned scene scan with a targeted known-outfit addition."""
from pathlib import Path
from tempfile import TemporaryDirectory
from replay_sculpt_scans import lua

HERE = Path(__file__).resolve().parent
FEATURE = "remote_refresh_scope"


def owner_hint(module, legacy):
    # Only the scoped path asks for a second return value. No owner is kept between callbacks.
    source = legacy.edit_helper(module.decode("ascii"), "SksActorRetirement",
        "function adapter.wmp_remote_rebuild_ready(expected, mesh_ready)",
        "function adapter.wmp_remote_rebuild_ready(expected, mesh_ready, supply_root)")
    source = legacy.edit_helper(source, "SksActorRetirement",
        'return found and "ready" or "wait"',
        'if found and supply_root then return "ready", root end\n        return found and "ready" or "wait"')
    legacy.build_sks.check_syntax(source.encode("ascii"))
    return source.encode("ascii")


def verify_remote_refresh(legacy, before, after, upstream, official, emit):
    related = {"ShapeKeySystem_Core."+name for name in ("API", "Scene", "Sculpt")}
    states = {}
    probes = [("current", official), ("prior", legacy.official_sources()), ("older", legacy.older_sources())]
    for label, unit, old, alt in (
        ("writer", "Sculpt", b"K.keys, K.by_name, K.targets =", b"K.keys, K.alias_by_name, K.targets ="),
        ("scan", "API", b"local function do_scan(", b"local function scan_alternate("),
        ("slot", "Scene", b"if #parts == 0 and psig", b"if not parts[1] and psig"),
    ):
        key = "ShapeKeySystem_Core/"+unit+".lua"
        altered = dict(official)
        altered[key] = official[key].replace(old, alt)
        assert official[key] != altered[key], label
        probes.append((label, altered))
    for kind, inputs in probes:
        old = legacy.decisions(before, inputs, "base " + kind)
        new = legacy.decisions(after, inputs, "candidate " + kind)
        if set(new) != set(old) | {FEATURE} or any(new[k]["state"] != s["state"] for k,s in old.items()):
            raise ValueError("unrelated approval changed: " + kind)
        states[kind] = new[FEATURE]["state"]
        if states[kind] != ("matched" if kind == "current" else "original"):
            raise ValueError(states)

    helper = "WMPDependencyCompatibility.SksActorRetirement"
    with TemporaryDirectory() as tmp:
        left, right = Path(tmp)/"before", Path(tmp)/"after"
        prior, final = emit(legacy, before, upstream, left), emit(legacy, after, upstream, right)
        if set(prior) != set(final) or {k for k in prior if prior[k] != final[k]} != related | {helper}:
            raise ValueError("remote refresh escaped its scene, sculpt and API modules")
        def retirement(p):
            return (p/(helper+".lua")).read_text("utf-8")
        reference = retirement(right).replace("mesh_ready, supply_root)", "mesh_ready)").replace(
            'if found and supply_root then return "ready", root end\n        ', '')
        if retirement(left) != reference:
            raise ValueError("retirement helper changed beyond returning the existing owner")
        text = (right/"ShapeKeySystem_Core.API.lua").read_text("utf-8")
        def clip(a, b):
            start = text.index(a)
            return text[start:text.index(b, start)]
        summary = clip("local function __wmp_rig_list(rows)", "local function scan_full(")
        receiver = clip("local function __wmp_copy_receiver(res)", "local function do_scan(")
        assert text.count("pcall(__wmp_commit_arrival,") == 1
        assert "if ok and applied then" in text and "pcall(scan_full" in text
        assert "__WMP_remote_meter" not in text

        def quote(t):
            if "]========]" in t:
                raise ValueError("long bracket collision")
            return "[========["+t+"]========]"

        replay = (HERE/"ReplayRemoteRefresh.lua").read_text("utf-8")
        case = Path(tmp)/"test.lua"
        case.write_text("local test=assert(load("+quote(replay)+",nil,'t'))\n"+
                        "test("+quote(receiver)+","+quote(summary)+")\n", encoding="utf-8")
        count = int(lua(str(case))[0])
        if count != 824:
            raise ValueError(count)
    return dict(states=states, cases=count)
