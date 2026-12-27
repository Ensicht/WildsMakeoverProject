from pathlib import Path
import hashlib,statistics as st
from replay_copy_rows import run_lua,materialize
from replay_rigs import _materialize

def chunk(txt):
    prefix=b'local function rebuild_sculpt()'
    assert txt.count(prefix)==1
    first=txt.index(prefix)+len(prefix)
    return txt[first:txt.index(b'local actor = edited_actor()',first)]

def check_sources(legacy,old,new,bench=False):
    lit=legacy.build_sks.lua
    fixture=Path(__file__).with_name("ReplayOwnerMasks.lua").read_bytes()
    script="assert(load("+lit(fixture)+",'=ReplayOwnerMasks','t'))("+lit(chunk(old))+","+lit(chunk(new))+","+str(bench).lower()+")"
    lines=run_lua(script)
    assert lines[0]=='MASKS\t367\tpass',lines[:2]
    return lines

def verify_masks(legacy,base,code,official):
    proof={}
    for label,inputs in [("current",official),("older",legacy.official_sources()),("original",legacy.older_sources())]:
        before,a=_materialize(base,inputs,label+" before")
        after,b=_materialize(code,inputs,label+" after")
        on=label=="current"
        state=after.pop("sculpt_owner_masks")
        if after!=before or state!=("matched" if on else "original"):raise ValueError("unexpected mask decision "+label)
        proof[label]=dict(matched=on)
        if not on:continue
        proof[label]["result"]=check_sources(legacy,a['API'],b['API'])
        states,s=materialize(code,inputs,label+" consumer")
        if b"S.__wmp_mask_reader=S.rebuild" not in s:raise ValueError("no original consumer")
    for module,key,alt in [
        ("API",b"local o = owned[t.mesh] or {}",b"local o = owned[t.mesh] or ({} )"),
        ("Sculpt",b"if own[idx] then",b"own[idx]=false\nif own[idx] then")]:
        path="ShapeKeySystem_Core/"+module+".lua"
        altered=official|{path:legacy.once(official[path],key,alt)}
        a=legacy.decisions(base,altered,'mask old '+module)
        b=legacy.decisions(code,altered,'mask new '+module)
        if b.pop('sculpt_owner_masks')['state']!='original' or {k:v['state']for k,v in a.items()}!={k:v['state']for k,v in b.items()}:raise ValueError('mask fallback '+module)
        proof["fallback_"+module]=True
    return proof
