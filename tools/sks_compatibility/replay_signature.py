"""Read both generated SKS modules. The ordinary replay must include the original fallback:
plain Lua roots are deliberately not eligible for the engine's bound class methods.
"""
import hashlib
import re
import subprocess
from pathlib import Path
from replay_parts import run as verify_parts,sources

def verify_walk(legacy,base,candidate,official):
    feature="signature_class_calls"
    digest="scene_stream_digest"
    adapter="ShapeKeySystem_Games.Wilds.Adapter"
    scene="ShapeKeySystem_Core.Scene"
    d=sources(legacy,candidate,official)
    a=sources(legacy,base,official)
    if {k for k in d if d[k]!=a[k]}!={adapter,scene}: raise ValueError("unexpected callback module delta")
    report=verify_parts(legacy,base,candidate,official)
    if 'TOTAL\t36' not in report['log']: raise ValueError("scope replay incomplete")
    changed={}
    path="ShapeKeySystem_Core/Util.lua"
    token=b"0x01000193"
    assert token in official[path]
    for label,inputs,states in [
            ("base",official,("matched","matched")),
            ("different_digest",official | {path:official[path].replace(token,b"0x01000191")},("matched","original"))]:
        before=legacy.decisions(base,inputs,"previous "+label)
        after=legacy.decisions(candidate,inputs,"current "+label)
        if set(after)!=set(before)|{feature,digest} or any(after[k]["state"]!=v["state"] for k,v in before.items()):
            raise ValueError("unrelated SKS feature changed: "+label)
        if (after[feature]["state"],after[digest]["state"])!=states: raise ValueError(label)
        changed[label]=states
    # A load with the SDK class, debug tools or a single method missing must
    # continue with the actual instance. Neither nil nor errors cause retries.
    src=d[adapter].decode('utf8')
    start=src.index("local function __wmp_class_method(")
    end=src.index("local function __wmp_sig_equal(",start)
    old=a[adapter].decode('utf8')
    orig=old[old.index("local function __wmp_sig_tree("):old.index("local function __wmp_sig_equal(")]
    fixture=Path(__file__).with_name("ReplaySignature.lua").read_bytes()
    lua=legacy.build_sks.lua
    text='local run=assert(load('+lua(fixture)+',"=signature","t"))\nrun('+lua(orig.encode())+','+lua(src[start:end].encode())+')\n'
    reply=subprocess.run(["lua","-E","-"],input=text.encode(),capture_output=True,check=False,timeout=40)
    if reply.returncode: raise ValueError(reply.stderr.decode("utf-8","replace"))
    report["bound"]=reply.stdout.decode().splitlines()
    report["gates"]=changed
    return report
