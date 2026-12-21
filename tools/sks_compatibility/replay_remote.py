"""Exercise the visibility decision and both phases on the actual transformed FaceHold."""
from pathlib import Path
from tempfile import TemporaryDirectory
from replay_sculpt_scans import modules, lua

HERE = Path(__file__).resolve().parent
FEATURE = "remote_pose_visibility"


def remote_pose(legacy, code, add_feature):
    """保留原始骨骼动画、权重事件和面部信号。仅在启用当前接口时暂缓隐藏脸的重复写入。"""
    name = "SksAnimatedPoseBatch"
    first = "    if not native.apply(saved.source.pointers, saved.source.neutral, animated) then"
    last = "    if not native.apply(saved.source.pointers, saved.source.neutral, nil, false, true) then"
    raw = legacy.edit_helper(code.decode("ascii"), name, first, """    -- Unseen motion still updates the live snapshot, watched signals, weight
    -- queues and pose ownership. Only postpone neutralizing the source.
    if entry.__wmp_outside and not target and entry.__wmp_wilds and not entry.targets and not entry.tpose then
        entry.__wmp_deferred=true
        return true
    end
""" + first)
    raw = legacy.edit_helper(raw, name, last, """    local pending=entry.__wmp_late and entry.__wmp_deferred
    entry.__wmp_late,entry.__wmp_deferred=nil,nil
    if pending and not saved.target and entry.__wmp_wilds and not entry.targets and not entry.tpose then
        return true
    end
""" + last)
    return add_feature(legacy, raw.encode("ascii"), "RemotePose.lua")


def verify_remote(legacy, before, after, upstream, official, emit):
    api = "ShapeKeySystem_Core.API"
    hold = "ShapeKeySystem_Core.FaceHold"
    helper = "WMPDependencyCompatibility.SksAnimatedPoseBatch"
    states = {}
    for kind, sources in (("wilds", official), ("prior", legacy.official_sources()), ("older", legacy.older_sources())):
        old = legacy.decisions(before, sources, kind + " control")
        new = legacy.decisions(after, sources, kind + " remote")
        if set(new) != set(old) | {FEATURE} or any(new[k]["state"] != r["state"] for k, r in old.items()):
            raise ValueError("other SKS feature changed")
        states[kind] = new[FEATURE]["state"]
        if kind != "wilds" and modules(before, sources, kind) != modules(after, sources, kind):
            raise ValueError("older SKS actor input changed")
    if states != {"wilds":"matched", "prior":"original", "older":"original"}:
        raise ValueError(states)

    # 缺少任一个必要入口，只关闭这一项。保持同一作者原件中的其他已匹配功能。
    changed = dict(official)
    key = "ShapeKeySystem_Core/API.lua"
    needle = b"ActorView.distance, ActorView.offscreen = cfg.npc_distance, cfg.npc_offscreen_pause"
    if changed[key].count(needle) != 1:
        raise ValueError("reference camera option missing")
    changed[key] = changed[key].replace(needle,needle.replace(b"ActorView.offscreen",b"ActorView.visible"))
    old = legacy.decisions(before, changed, "no view control")
    new = legacy.decisions(after, changed, "no view candidate")
    if new[FEATURE]["state"] != "original" or any(new[k]["state"] != r["state"] for k, r in old.items()):
        raise ValueError("visibility did not degrade independently")
    with TemporaryDirectory() as tmp:
        a, b = Path(tmp)/"prior", Path(tmp)/"candidate"
        x, y = emit(legacy,before,upstream,a), emit(legacy,after,upstream,b)
        if set(x) != set(y) or {k for k in x if x[k] != y[k]} != {api,hold,helper}:
            raise ValueError("unexpected SKS module difference")
        raw = (HERE/"RemotePose.lua").read_text("ascii")
        resolver = Path(tmp)/"resolver.lua"
        resolver.write_text(raw[raw.index("-- Only remote"):raw.index("\n    local watch")].rstrip()
                            + "\nreturn make_window\n",encoding="ascii")
        turns = lua(str(HERE/"TestRemotePose.lua"),str(resolver))
        if turns != ["PASS\t24\t12000\t6017"]:
            raise ValueError(turns)
        observed = lua(str(HERE/"ReplayRemotePose.lua"), str(a/(hold+".lua")), str(b/(hold+".lua")),
                       str(b/(helper+".lua")), str(a/(helper+".lua")))
        if observed != ["Turns\t18\t18\t123","Reference\t312\t638382\t120\t6\t12"]:
            raise ValueError(observed)
    return dict(cases=312, events=638382, cameras=12000, states=states, incompatible=new[FEATURE]["state"])
