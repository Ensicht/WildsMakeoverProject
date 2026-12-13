"""Pure offline tests. Call immediately around the late_target_weights feature."""
from hashlib import sha256
from pathlib import Path
from replay_copy_rows import run_lua
from replay_parts import sources, HERE as PARTS
HERE=Path(__file__).resolve().parent
FEATURE="late_target_weights"
def _probe(code,inputs,name):
    from sks_motion_face_readers import source_replay
    lua="""
for k,v in pairs(state.features) do print("feature",k,v.state) end
for _,n in ipairs({"Scene","API","Writer"}) do
    local key="ShapeKeySystem_Core."..n
    if pkg.preload[key] and not raw[key] then assert(pkg.preload[key])(key) end
    local s=raw[key] or assert(input[key])
    assert(load(s,"="..key,"t"))
    print("source",n,(s:gsub(".",function(c)return string.format("%02x",c:byte()) end)))
end
"""
    states,modules={},{}
    for row in run_lua(source_replay(code,inputs,dict(name=name,features={}),lua)):
        if row.startswith("feature\t"):
            _,k,v=row.split("\t");states[k]=v
        if row.startswith("source\t"):
            _,k,v=row.split("\t");modules[k]=bytes.fromhex(v)
    assert len(modules)==3 and states
    return states,modules

def _compare(base,trial,inputs,name,active):
    a,old=_probe(base,inputs,name+" prior")
    b,new=_probe(trial,inputs,name+" next")
    choice=b.pop(FEATURE)
    if a!=b or choice!=("matched" if active else "original"):raise ValueError((name,choice))
    if {k for k in old if old[k]!=new[k]}!=({"Scene","API"} if active else set()):
        raise ValueError("unexpected changed modules: "+name)
    return dict(state=choice,preserved=len(a),sources={k:[sha256(old[k]).hexdigest(),sha256(new[k]).hexdigest()] for k in old}),old,new

def _cut(text,first,last):
    assert text.count(first)==1
    i=text.index(first)
    return text[i:text.index(last,i)]

def replay_late_weights(legacy,control20,code,official):
    proof=dict(scope="Synthetic roots and engine calls. Real transformed Scene, API handoff and Writer loop. Not live frame measurements.",
               base=sha256(control20).hexdigest(),candidate=sha256(code).hexdigest(),versions={},fallbacks={})
    for name,inputs in (("1.26.0",official),("1.24.0",legacy.official_sources()),("1.23.0",legacy.older_sources())):
        live=name=="1.26.0"
        info,old,new=_compare(control20,code,inputs,name,live)
        proof["versions"][name]=info
        if not live:continue
        args=[]
        for raw,mods in [(control20,old),(code,new)]:
            parts=sources(legacy,raw,official)
            assert parts['ShapeKeySystem_Core.Scene']==mods['Scene']
            parts['scan']=_cut(mods['API'],b'local function scan_full(',b'old, C.warm = nil, nil')+b'old,C.warm=nil,nil\nreturn res end\nreturn scan_full'
            parts['writer']=_cut(mods['Writer'],b'function W.write_target(',b'local ZERO =')+b'\nreturn W.write_target'
            args.append(parts)
        scope=(PARTS/'ScopeReplay.lua').read_bytes().replace(b'\r\n',b'\n')
        prefix=scope[:scope.index(b'local cases={')]
        assert prefix.count(b'    return w\nend')==1
        prefix=prefix.replace(b'    return w\nend',b'    w.retire,w.names=retire,N\n    return w\nend')
        fixture=prefix+(HERE/'ReplayLateWeights.lua').read_bytes()
        proof['fixture']=sha256(fixture).hexdigest()
        literal=legacy.build_sks.lua
        args.append(args[1]['WMPDependencyCompatibility.SksActorRetirement'])
        log=run_lua("assert(load("+literal(fixture)+",'=ReplayLateWeights','t'))("+",".join(map(literal,args))+")\n")
        if not any(row.startswith("TOTAL\t")for row in log):raise ValueError("missing replay")
        proof['log']=log
    for label,module,before,after in [
        ("history","Scene",b"last[k] = -1",b"last[k] = -2"),
        ("ownership","API",b"if o.count == t.count and o.layout == t.layout",b"if o.layout == t.layout and o.count == t.count"),
        ("consumer","API",b"if cfg.enabled and SKS.adapter.prepare_parts then",b"review(res)\n    if cfg.enabled and SKS.adapter.prepare_parts then")]:
        path=f"ShapeKeySystem_Core/{module}.lua"
        changed=official|{path:legacy.once(official[path],before,after)}
        outcome,_,_=_compare(control20,code,changed,label,False)
        proof["fallbacks"][label]=outcome["state"]
    return proof

