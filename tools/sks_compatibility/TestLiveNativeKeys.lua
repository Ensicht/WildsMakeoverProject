-- Actual author code, before and after, against fake transforms and meshes.
-- No REFramework process, filesystem changes or external assets.
local input=...
local function region(src,from,to)
    local a=assert(src:find(from,1,true))
    local b=assert(src:find(to,a+#from,true))
    return src:sub(a,b-1)
end
local function new(program)
    local meta=setmetatable({}, {__mode="k"})
    local roots=setmetatable({}, {__mode="k"})
    local attempts={native=0,full=0}
    local A={}
    local env=setmetatable({
        A=A,npc_roots=roots,
        mesh_of=function(v) attempts.full=attempts.full+1;return v end,
        mesh_path=function(v)return "asset"..meta[v].path end,
        go_name=function(v)return meta[v].name end,
        npc_face_name=function()return false end,
        type=function(v)if meta[v]then return "userdata"end;return type(v)end
    },{__index=_G})
    env._G=env
    A.is_part=function()return true end
    local visit=region(program,"local function visit_parts(","function A.parts(")
    local core=region(program,"local sig_cache","function A.eye_joints(")
    local body=visit.."\n"..core.."\nreturn function()return sig_cache end,SIG_FULL_EVERY"
    local cache,period=assert(load(body,"=actual signature","t",env))()
    local function at(root,key)return meta[root][key] end
    local methods={}
    function methods:get_address()return at(self,"id") end
    function methods:call(key)
        if key=="get_Child"then return at(self,"child") end
        if key=="get_Next"then return at(self,"right") end
        if key=="get_BlendShapeChannelNum"then return at(self,"channels") end
        error(key)
    end
    local function node(id)
        local n=setmetatable({},{__index=methods})
        meta[n]={id=id,name="part"..id,channels=5,path=1}
        return n
    end
    local byid=setmetatable({}, {__mode="v"})
    env.sks_native={child_key=function(addr,npc)
        attempts.native=attempts.native+1
        local r=assert(byid[addr])
        if meta[r].bad then error("not ready") end
        if meta[r].degrade then return nil end
        local c=at(r,"child")
        return (npc and (addr..",") or "")..(c and tostring(at(c,"id")) or "")
    end}
    local function entry(id,player)
        local r,c=node(id*10),node(id*10+1)
        byid[id*10]=r
        meta[r].child=c
        if not player then roots[r]={face=id*10+1} end
        return {parent=r,primary=false}
    end
    local function watch(rigs)
        if A.__wmp_current_signatures then A.__wmp_current_signatures(rigs) end
    end
    local function measure(rigs,remember)
        watch(rigs)
        for i,rig in ipairs(rigs) do
            local sig=A.signature(rig.parent)
            assert(type(sig)=="string" and #sig>0)
            if remember then
                assert(not rig.previous or rig.previous==sig)
                rig.previous=sig
            end
        end
        local n=0
        for k in pairs(cache()) do n=n+1 end
        assert(n<=16)
    end
    return {cache=cache,probe=A.signature,entry=entry,node=node,period=period,measure=measure,count=attempts,env=env,meta=meta,roots=roots,watch=watch}
end
local function dense(text,n,rounds,partial)
    local b=new(text)
    local rigs={}
    for i=1,n do rigs[i]=b.entry(i,i%4==0) end
    local start=os.clock()
    local peak=0
    for j=1,rounds do
        local prev=b.count.full
        b.measure(rigs,true)
        if j>1 then peak=math.max(peak,b.count.full-prev) end
    end
    local elapsed=(os.clock()-start)*1e3
    assert(b.count.native==n*rounds)
    return b.count.full,peak,elapsed
end
local fullperiod=new(input.current).period
assert(fullperiod>0)
local rounds=(fullperiod+1)*4
for _,n in ipairs({4,16,17,29,40,85})do
    local a,x,t=dense(input.old,n,rounds)
    local b,y,v=dense(input.current,n,rounds)
    print("roster",n,"checks",n*rounds,"old/new mesh",a,b,"hot peak",x,y,"ms",t,v)
    if n<=16 then assert(a==b)else assert(b*10<a and y<=2*math.ceil(n/(fullperiod+1)))end
end
local b=new(input.current)
local rigs={}
for i=1,36 do rigs[i]=b.entry(i,i%4==0) end
b.measure(rigs,true)
local first=rigs[1]
local r=first.parent
local origin=b.probe(r)
b.meta[r].child=b.node(87)
assert(b.probe(r)~=origin)
local change=b.probe(r)
b.roots[r].face=87
assert(b.probe(r)~=change)
local baseline=b.probe(r)
b.meta[r].bad=true
assert(b.probe(r)==baseline)
b.meta[r].bad,b.meta[r].degrade=nil,true
assert(b.probe(r)==baseline)
b.meta[r].degrade=nil
b.env.sks_native=nil
assert(b.probe(r)==baseline)
b.meta[r].path=5
local observed
for j=1,fullperiod+1 do if b.probe(r)~=baseline then observed=true;break end end
assert(observed)
rigs[1]={parent=r}
local before=b.count.full
b.watch(rigs)
b.probe(r)
assert(b.count.full>before)
local replaced=b.entry(1)
rigs[1]=replaced
b.watch(rigs)
assert(b.probe(replaced.parent)==origin)
b.watch(nil)
before=b.count.full
b.probe(replaced.parent)
assert(b.count.full>before)
b.watch(rigs)
local weak=setmetatable({rigs[3].parent,rigs[3]},{__mode="v"})
rigs[3]=b.entry(39)
collectgarbage("collect")
assert(not weak[1] and not weak[2],"a departed actor was retained")
b.measure(rigs)
print("PASS primary cache, party churn, same address, face and children, no native shortcut, invalid input, full check cadence, release")

-- A matching full examination must still take place. Keep its equal strings
-- and row only if no replacement intervened. Include a long path and an
-- opaque child key to avoid testing only interned strings.
assert(input.current:find("local function __wmp_read_key(",1,true))
do
    local old,cur = new(input.old),new(input.current)
    local roots={old.entry(22).parent,cur.entry(22).parent}
    local actors={old,cur}
    for j,t in ipairs(actors) do
        local unwrapped=t.env.sks_native.child_key
        t.env.sks_native.child_key=function(addr,val)
            local key=unwrapped(addr,val)
            if key then return (key..string.rep("LONG",80)) end
        end
        t.meta[roots[j]].path=string.rep("root",80)
    end
    local function compare()
        local expect=old.probe(roots[1])
        local current=cur.probe(roots[2])
        assert(expect==current and old.count.full==cur.count.full and old.count.native==cur.count.native)
    end
    compare()
    local saved=cur.cache()[220]
    assert(saved and saved.reuse==0)
    for j=1,3*(cur.period+1) do
        compare()
        assert(cur.cache()[220]==saved)
    end
    local visited=cur.count.full
    for j,t in ipairs(actors)do t.meta[roots[j]].path="replacement" end
    for i=1,cur.period+1 do compare() end
    assert(cur.count.full>visited and cur.cache()[220]~=saved)
    for j,t in ipairs(actors)do t.meta[roots[j]].bad=true end
    compare()
    for j,t in ipairs(actors)do t.meta[roots[j]].bad=false;t.meta[roots[j]].degrade=true end
    for i=1,2*(cur.period+1)do compare() end
end
print("PASS matching entries retained after full examination; changed and failing keys still refresh")
