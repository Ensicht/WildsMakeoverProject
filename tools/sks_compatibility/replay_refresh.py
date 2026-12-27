"""Check only the closed expression view at the existing actor-retirement scan boundary."""
from pathlib import Path
from tempfile import TemporaryDirectory
from replay_sculpt_scans import modules, lua

HERE = Path(__file__).resolve().parent
FEATURE = "actor_expression_view_reuse"


def verify_refresh(legacy, before, after, upstream, official, emit):
    states = {}
    for name, src in (("current", official), ("prior", legacy.official_sources()), ("older", legacy.older_sources())):
        old = legacy.decisions(before, src, name + " before")
        new = legacy.decisions(after, src, name + " after")
        if set(new) != set(old) | {FEATURE} or any(new[k]["state"] != v["state"] for k, v in old.items()):
            raise ValueError("unexpected feature decision for actor presentation")
        states[name] = new[FEATURE]["state"]
        if name != "current":
            if modules(before, src, name + " before") != modules(after, src, name + " after"):
                raise ValueError("incompatible actor publisher changed")
    if states != {"current": "matched", "prior": "original", "older": "original"}:
        raise ValueError("actor scan trigger did not match")

    with TemporaryDirectory() as tmp:
        a, b = Path(tmp) / "prior", Path(tmp) / "trial"
        x = emit(legacy, before, upstream, a)
        y = emit(legacy, after, upstream, b)
        api = "ShapeKeySystem_Core.API"
        if set(x) != set(y) or {k for k in x if x[k] != y[k]} != {api}:
            raise ValueError("unexpected changes outside the presenter")
        events = lua(str(HERE / "ReplayRosterView.lua"), tmp, str(a / (api + ".lua")), str(b / (api + ".lua")))
    if events != ["PASS\t1326\t524\t238680\t1325\t1325"]:
        raise ValueError("mismatch in scan, publish or edit events")
    return {"cases": 1326, "fields": 238680, "events": 1325, "states": states}
