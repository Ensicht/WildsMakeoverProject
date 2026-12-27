"""Check the optional NPC walk independently of the rest of the SKS patch."""
from pathlib import Path
import subprocess
from replay_parts import sources

HERE = Path(__file__).resolve().parent
FEATURE = "npc_part_dispatch"
ADAPTER = "ShapeKeySystem_Games.Wilds.Adapter"
PATH = "ShapeKeySystem_Games/Wilds/Adapter.lua"


def section(text, begin, end):
    i = text.index(begin)
    return text[i:text.index(end, i)]


def verify_owner(legacy, previous, code, original):
    decisions = {}
    for key, inputs in (("current", original), ("previous", legacy.official_sources()),
                        ("earlier", legacy.older_sources())):
        before = legacy.decisions(previous, inputs, "before " + key)
        after = legacy.decisions(code, inputs, "after " + key)
        if set(after) != set(before) | {FEATURE} or any(
                after[k]["state"] != v["state"] for k, v in before.items()):
            raise ValueError("unrelated SKS decision changed: " + key)
        decisions[key] = after[FEATURE]["state"]
    if decisions["current"] != "matched":
        raise ValueError("missing current NPC traversal")
    for pattern in (b'addr == owner.face', b'local function visit_parts(node, visit)'):
        if original[PATH].count(pattern) != 1:
            raise ValueError("missing actor fixture")
        replace = (b'owner.face == addr' if pattern.startswith(b"addr") else
                   b'local function visit_parts(node, visit, extra)')
        changed = original | {PATH: original[PATH].replace(pattern, replace)}
        a = legacy.decisions(previous, changed, "original changing adapter")
        b = legacy.decisions(code, changed, "changing adapter")
        if b[FEATURE]["state"] != "original" or any(b[k]["state"] != row["state"] for k,row in a.items()):
            raise ValueError("changed owner function should stay original")
    a = sources(legacy, previous, original)
    b = sources(legacy, code, original)
    if set(a) != set(b) or {k for k in a if a[k] != b[k]} != {ADAPTER}:
        raise ValueError("unexpected actor traversal scope")
    ref, cur = [x[ADAPTER].decode("utf-8").replace("\r\n", "\n") for x in (a,b)]
    owner = section(ref[ref.index("function A.signature("):],
                    "visit_parts(root, function(node)", "\n    else")
    header = section(cur, "local function __wmp_owner_mesh(", "function A.signature(")
    restored = cur.replace("\n" + header, "", 1).replace(
        "\n__wmp_owner_parts(root,owner,parts)\n", owner, 1)
    if restored != ref:
        raise ValueError("unexpected changes outside the NPC signature")
    common = "local M_MESH_TYPE\n" + section(ref, "local function mesh_of(", "local function mesh_part(")
    old = (common + section(ref, "local function visit_parts(", "function A.parts(")
           + "return function(root,owner,parts)\n" + owner + "\nend")
    new = (common + section(cur, "local function __wmp_link(", "local function __wmp_sig_tree(")
           + header + "return __wmp_owner_parts")
    quote = legacy.build_sks.lua
    fixture = (HERE/"ReplayOwnerParts.lua").read_bytes()
    script = ('local f=assert(load(' + quote(fixture) + ', "=fixture","t"))\nf('
              + quote(old.encode()) + ',' + quote(new.encode()) + ')\n')
    result = subprocess.run(["lua","-E","-"], input=script.encode("ascii"),
                            capture_output=True, timeout=30, check=True)
    if result.stdout.split() != [b"matched", b"2448"]:
        raise ValueError("incomplete NPC signature comparison")
    return dict(cases=2448, decisions=decisions, changed_adapter_fallbacks=2)
