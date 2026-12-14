"""Check that only the Wilds signature reader changes, then exercise that reader."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess
from replay_parts import sources

HERE = Path(__file__).resolve().parent
ADAPTER = "ShapeKeySystem_Games.Wilds.Adapter"
FILE = "ShapeKeySystem_Games/Wilds/Adapter.lua"
FEATURE = "ordered_signature"


def verify_order(legacy, previous, code, original):
    states = {}
    for key, inputs in (("current", original), ("previous", legacy.official_sources()),
                        ("earlier", legacy.older_sources())):
        old = legacy.decisions(previous, inputs, "before order " + key)
        new = legacy.decisions(code, inputs, "after order " + key)
        if set(new) != set(old) | {FEATURE} or any(
                new[k]["state"] != v["state"] for k, v in old.items()):
            raise ValueError("unrelated SKS decision changed: " + key)
        states[key] = new[FEATURE]["state"]
    if states["current"] != "matched":
        raise ValueError("missing ordered signature reader")
    for pattern, replacement in ((b"addr == owner.face", b"owner.face == addr"),
                                 (b"local function visit_parts(node, visit)",
                                  b"local function visit_parts(node, visit, extra)")):
        if original[FILE].count(pattern) != 1:
            raise ValueError("missing actor fixture")
        changed = original | {FILE: original[FILE].replace(pattern, replacement)}
        a = legacy.decisions(previous, changed, "before changed adapter")
        b = legacy.decisions(code, changed, "after changed adapter")
        if b[FEATURE]["state"] != "original" or any(b[k]["state"] != row["state"] for k,row in a.items()):
            raise ValueError("changed owner traversal should not receive an optimized reader")
    a = sources(legacy, previous, original)
    b = sources(legacy, code, original)
    if set(a) != set(b) or {k for k in a if a[k] != b[k]} != {ADAPTER}:
        raise ValueError("unexpected ordered reader scope")
    prior = a[ADAPTER].decode("utf8")
    transformed = b[ADAPTER].decode("utf8")
    start = transformed.index("local __wmp_ordered_probe, __wmp_ordered_pointer")
    end = transformed.index("function A.signature", start)
    rest = transformed[:start] + transformed[end:]
    if re.sub(r"\s+", "", rest.replace("__wmp_ordered_read","__wmp_sig_read")) != re.sub(r"\s+", "", prior):
        raise ValueError("unrelated adapter changes")
    with TemporaryDirectory() as d:
        piece = Path(d) / "test-read.lua"
        piece.write_text(transformed[start:end]+"\nreturn __wmp_ordered_read\n", encoding="utf-8")
        result = subprocess.run(["lua", "-E", HERE/"ReplayOrdered.lua", piece],
                                capture_output=True, timeout=30, check=True)
    if result.stdout.split() != [b"Invocation", b"paths", b"OK", b"38"]:
        raise ValueError("incomplete query comparison")
    return dict(cases=38, decisions=states, changed_adapter_fallbacks=2)
