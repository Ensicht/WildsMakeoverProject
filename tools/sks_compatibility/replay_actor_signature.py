"""Exercise only the signature helper used by the actor scan."""
from pathlib import Path
from tempfile import TemporaryDirectory
from replay_sculpt_scans import lua

HERE = Path(__file__).resolve().parent
FEATURE = "actor_signature_buffer"


def verify_actor_signature(legacy, before, after, upstream, official, emit):
    actor = "ShapeKeySystem_Core.ActorInstances"
    path = "ShapeKeySystem_Core/Util.lua"
    modified = dict(official)
    modified[path] = official[path].replace(b'format("%.6g"', b'format("%.9g"')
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
            raise ValueError("only actor scan calls may change")
        original, candidate = ((p/(actor+".lua")).read_text("utf-8") for p in (left, right))
        start = candidate.index("local __wmp_actor_signature")
        end = candidate.index("\nend", candidate.index("__wmp_actor_signature = current_signature")) + 4
        check = candidate[:start] + candidate[end:].replace("__wmp_actor_signature(", "U.signature(")
        if original.split() != check.split():
            raise ValueError("unrelated actor code changed")

        def quote(t):
            if "]========]" in t:
                raise ValueError("long bracket collision")
            return "[========["+t+"]========]"

        replay = (HERE/"ReplayActorSignature.lua").read_text("utf-8")
        case = Path(tmp)/"test.lua"
        case.write_text("local test=assert(load("+quote(replay)+",nil,'t'))\n"+
                        "test("+quote(official[path].decode("utf-8-sig"))+","+
                        quote(candidate[start:end])+")\n", encoding="utf-8")
        count = int(lua(str(case))[0])
        if count != 9216:
            raise ValueError(count)
    return dict(states=states, cases=count)
