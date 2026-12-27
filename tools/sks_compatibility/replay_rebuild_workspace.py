"""Replay actor retirement, rebind and cold expression weight writes."""
from pathlib import Path
from tempfile import TemporaryDirectory
from replay_sculpt_scans import lua

HERE = Path(__file__).resolve().parent
FEATURE = "rebuild_workspace"


def verify_rebuild_workspace(legacy, before, after, upstream, official, emit):
    actor = "ShapeKeySystem_Core.API"
    path = "ShapeKeySystem_Core/API.lua"
    modified = dict(official)
    modified[path] = official[path].replace(b'old.params_key == key', b'key == old.params_key')
    assert modified[path] != official[path]
    states = {}
    for kind, inputs in (("current", official), ("prior", legacy.official_sources()),
                         ("older", legacy.older_sources()), ("changed", modified)):
        old = legacy.decisions(before, inputs, "base " + kind)
        new = legacy.decisions(after, inputs, "candidate " + kind)
        if set(new) != set(old) | {FEATURE} or any(new[k]["state"] != s["state"] for k,s in old.items()):
            raise ValueError("another feature changed")
        states[kind] = new[FEATURE]["state"]
        if states[kind] != ("matched" if kind == "current" else "original"):
            raise ValueError(states)

    with TemporaryDirectory() as tmp:
        left, right = Path(tmp)/"before", Path(tmp)/"after"
        prior, final = emit(legacy, before, upstream, left), emit(legacy, after, upstream, right)
        if set(prior) != set(final) or {k for k in prior if prior[k] != final[k]} != {actor}:
            raise ValueError("only matched parameter reuse may change")
        original, candidate = ((p/(actor+".lua")).read_text("utf-8") for p in (left, right))
        start = candidate.index("local __wmp_recycle_work")
        end = candidate.index("\nend", candidate.index("r.W,r.V,r.__wmp_sks_pose=w,v,p", start)) + 4
        check = candidate[:start] + candidate[end:].replace("__wmp_recycle_work(rig, old)", "")
        if original.split() != check.split():
            raise ValueError("unrelated parts of the actor driver changed")
        expr = official["ShapeKeySystem_Core/Expression.lua"].decode("utf-8-sig")
        expr = "local ctx,X={},{}\n" + expr[expr.index("function X.compute("):]

        def quote(t):
            if "]========]" in t:
                raise ValueError("long bracket collision")
            return "[========["+t+"]========]"

        replay = (HERE/"ReplayRebuildWorkspace.lua").read_text("utf-8")
        case = Path(tmp)/"test.lua"
        case.write_text("local test=assert(load("+quote(replay)+",nil,'t'))\n"+
                        "test("+quote(expr)+","+
                        quote(candidate[start:end])+")\n", encoding="utf-8")
        count = int(lua(str(case))[0])
        if count != 9216:
            raise ValueError(count)
    return dict(states=states, cases=count)
