"""Verify direct child signatures in production adapters and old interfaces."""
from pathlib import Path
from tempfile import TemporaryDirectory
from replay_sculpt_scans import lua

HERE = Path(__file__).resolve().parent
FEATURE = "direct_children"


def verify_direct(legacy, before, after, upstream, official, emit):
    key = "ShapeKeySystem_Games.Wilds.Adapter"
    states = {}
    for kind, inputs in (("wilds", official), ("prior", legacy.official_sources()), ("older", legacy.older_sources())):
        old = legacy.decisions(before, inputs, "before " + kind)
        new = legacy.decisions(after, inputs, "after " + kind)
        if set(new) != set(old) | {FEATURE} or any(new[n]["state"] != s["state"] for n,s in old.items()):
            raise ValueError("unexpected feature difference")
        states[kind] = new[FEATURE]["state"]
    if states != {"wilds": "matched", "prior": "original", "older": "original"}:
        raise ValueError(states)
    with TemporaryDirectory() as tmp:
        left, right = Path(tmp)/"before", Path(tmp)/"after"
        old, new = emit(legacy,before,upstream,left), emit(legacy,after,upstream,right)
        if set(old) != set(new) or {k for k in old if old[k] != new[k]} != {key}:
            raise ValueError("unexpected module difference")
        before_api, after_api = ((p/(key+".lua")).read_text("utf-8") for p in (left,right))
        # 现有签名慢路径和更新周期必须原样保留。
        unchanged = (after_api[:after_api.index("local __wmp_direct_probe,")] +
                     after_api[after_api.index("function A.signature("):after_api.index("    if not owner and __wmp_direct_probe")] +
                     after_api[after_api.index("local __wmp_list = __wmp_sig_spare"):])
        if before_api.split() != unchanged.split():
            raise ValueError("previous signature logic changed")
        def quote(t):
            if "]========]" in t:
                raise ValueError("long bracket collision")
            return "[========["+t+"]========]"
        def cut(t):
            return quote(t[t.index("function A.is_part("):t.index("function A.eye_joints(")])
        replay = (HERE/"ReplayDirect.lua").read_text("utf-8")
        case = Path(tmp)/"test.lua"
        case.write_text("local trial=assert(load("+quote(replay)+",nil,'t'))\n"+
                        "trial("+cut(before_api)+","+cut(after_api)+")\n", encoding="utf-8")
        results = lua(str(case))
        scenarios = {row.split()[0]: list(map(int,row.split()[1:])) for row in results}
        if len(scenarios)!=4 or any(v[0]!=2500 for v in scenarios.values()):
            raise ValueError(results)
        if scenarios["ok"][2] < 1000 or scenarios["reenter"][3] < 1 or scenarios["none"][1] or scenarios["missing"][1]:
            raise ValueError(results)
    return dict(states=states, traces=scenarios, cases=10000)
