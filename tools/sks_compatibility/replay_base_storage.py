"""Replay private base-weight storage against the exact SKS reader."""
from pathlib import Path
from tempfile import TemporaryDirectory
from replay_sculpt_scans import lua

HERE = Path(__file__).resolve().parent
FEATURE = "private_base_storage"


def verify_base_storage(legacy, before, after, upstream, official, emit):
    actor = "ShapeKeySystem_Core.API"
    path = "ShapeKeySystem_Core/API.lua"
    modified = dict(official)
    modified[path] = official[path].replace(b'if b > 0 then any = true end', b'if 0 < b then any = true end')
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
            raise ValueError("only the base reader may change")
        original, candidate = ((p/(actor+".lua")).read_text("utf-8") for p in (left, right))
        prior_start = original.index("local function refresh_base(")
        start = candidate.index("local __wmp_empty_base")

        def clip(source, begin):
            return source.index("\nend", source.index("t.base_ver = Sculpt.version", begin)) + 4

        prior_end, end = clip(original, prior_start), clip(candidate, start)
        if (original[:prior_start]+original[prior_end:]).split() != (candidate[:start]+candidate[end:]).split():
            raise ValueError("unrelated part of the driver changed")
        case = Path(tmp)/"test.lua"
        runner = (HERE / "ReplayBaseStorage.lua").read_text("utf-8")

        def quote(text):
            if "]========]" in text:
                raise ValueError("long bracket collision")
            return "[========["+text+"]========]"

        case.write_text("local run=assert(load("+quote(runner)+",nil,'t'))\n"+
                        "run("+quote(original[prior_start:prior_end])+","+quote(candidate[start:end])+")\n", encoding="utf-8")
        n = int(lua(str(case))[0])
        if n < 4096:
            raise ValueError(n)
    return dict(states=states, cases=n)
