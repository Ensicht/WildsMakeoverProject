-- Offline verification only. The loader supplies transformed API and Profile
-- source from the previous and proposed builds. No installed profiles required.
local src=...
local function synthetic(name,n,shift)
    local channels={}
    for i=1,n do
        local row={name="ch"..i}
        if i%10==0 then row.ref="ch"..(i-1)
        else row.p=(i*7+shift)%181 end
        channels[i]=row
    end
    return {id=name,channels=channels}
end
local data={short=synthetic('short',34,0),wide=synthetic('wide',42,41),partial=synthetic('partial',45,61)}
local host=setmetatable({require=function(name)
    if name=="ShapeKeySystem_Core.I18n" then return {f=string.format,tr=function(s)return s end} end
    if name=="WMPDependencyCompatibility.SksOutfitProgramCache" then return {register_profile=function()end} end
    if name=="ShapeKeySystem_Core.Util" or name=="ShapeKeySystem_Core.Procedural"
        or name=="WMPDependencyCompatibility.SksCompanion" then return {} end
    error("unexpected Profile dependency "..name)
end},{__index=_G})
local function loadmodule(name,e)
    return assert(load(assert(src[name]),'='..name,'t',e))()
end
local raw={parse=tonumber,label=tostring}
local function graph()
    return {id='graph',channels={
        {fn=true,params={4,3,1},deps={2,3,4}},
        {fn=true,params={4,1,17},deps={1},is_eye=true},
        {fn=true,params={1,3},deps={4,5}},
        {fn=true,params={1,3,1},deps={}},
        {fn=false}, {fn=true,params={},deps={},is_eye=true}
    }}
end
local function setup(which,rows)
    local P=loadmodule(which..'Profile',host)
    P.adapter={id='mhwilds',raw=raw}; P.load_signals({})
    local prog={graph=graph()}
    for _,name in ipairs({'short','wide','partial'}) do prog[name]=assert(P.compile(data[name])) end
    local c={prog=prog.short,rigs={},dict_params={15,17,15,16,1}}
    local s={c=c,P=P,prog=prog,calls=0,addr=0,seen={},ext={},saved={},origin=P.needs}
    local function get(face)
        s.addr=s.addr+1
        if s.trigger then s.trigger(s,face) end
        if face.bad then error("unavailable") end
        return face.id
    end
    for i,row in ipairs(rows) do
        local name,p,n=row[1],row[2],row[3]
        local t={count=n,slots={}}
        for k=1,n do t.slots[k]=k end
        c.rigs[i]={label=name,face={id=1000+i,get_address=get},primary=false,psig='sig'..i,targets={t},
                   __wmp_sks_outfit_plan={program=prog[p]}}
    end
    function s.save()
        s.saved={}
        for _,r in ipairs(c.rigs) do
            s.saved[r.face.id]={params=r.params,dict_params=r.dict_params,n_bound=r.n_bound,psig=r.psig,primary=r.primary,params_key=r.params_key}
        end
    end
    local function bind(face,keys)
        s.calls=s.calls+1
        if s.track then
            assert(not s.seen[keys],"must hand out fresh params")
            s.seen[keys]=true
        end
        return {owner=face.id,list=keys},#keys
    end
    function s.custom(prog,slots)
        assert(not s.ext[slots])
        s.ext[slots]=true
        local params,eyes=s.origin(prog,slots)
        params[#params+1]=1800
        return params,not eyes
    end
    s.run=loadmodule(which..'API',setmetatable({C=c,Profile=P,bind_raw=bind},{__index=host}))
    return s
end
local function snapshot(s)
    local t={s.calls,s.addr}
    for i,r in ipairs(s.c.rigs) do
        local old=s.saved[r.face.id]
        t[#t+1]=r.label..'/'..r.params_key..'/'..tostring(r.use_eyes)..'/'..r.n_bound..'/'..r.n_reads
        for _,k in ipairs({'params','dict_params'}) do
            local a=r[k]
            t[#t+1]=a and (a.owner..'/'..table.concat(a.list,',')..'/'..tostring(old and old[k]==a)) or '-'
        end
    end
    return table.concat(t,';')
end
local testrows={{"root","short",34},{"copy","short",34},{"alt","graph",6},{"short","graph",1},{"missing","wide",42},{"x","partial",39}}
local x,y=setup('old',testrows),setup('new',testrows)
assert(not x.P.__wmp_rig_batch)
local factory=assert(y.P.__wmp_rig_batch)
local batches,passes=0,0
y.P.__wmp_rig_batch=function()
    batches=batches+1
    local original,compute=factory()
    return original,function(...)
        passes=passes+1
        return compute(...)
    end
end
local function check(name,tweak,noreuse)
    local start=batches
    local count=passes
    for _,s in ipairs({x,y}) do
        s.track=true
        if tweak then tweak(s,s.c.rigs) end
        local before=s.addr
        if noreuse then s.run() else s.run(s.saved) end
        assert(s.addr-before==#s.c.rigs+(name=="nested refresh" and 2 or 0))
    end
    assert(snapshot(x)==snapshot(y),name)
    local need=#y.c.rigs
    assert(batches-start==(need<2 and 0 or name=="nested refresh" and 2 or 1),name)
    if name=="external-needs-entire" or need<2 then
        assert(passes==count,name)
    elseif name=="external-needs-mid" then
        assert(passes-count==need-3,name)
    else
        assert(passes-count==need+(name=="nested refresh" and 2 or 0),name)
    end
    print("PASS",name,x.calls,x.addr)
    x.save(); y.save()
end
check("initial",function(s,r) r[1].primary=true;r[2].__wmp_sks_outfit_plan=nil;r[3].targets[2]={slots={1,2,3,4,1,6,99},count=7} end,true)
check("all-reused"); assert(x.calls==7)
check("psig+current-program+dict",function(s,r)
    r[2].psig="new";s.c.dict_params[3]=6;r[4].__wmp_sks_outfit_plan.program=s.prog.partial
    r[3].targets={};r[5].face.bad=true
end)
check("address+primary+repeat",function(s,r)
    r[2].face.id=7643;r[5].face.bad=nil;r[6].primary=true
    r[4].targets={{slots={6,6,4,1},count=4}};r[4].__wmp_sks_outfit_plan.program=s.prog.graph
end)
check("mutable-graph-within-call",function(s,r)
    r[1].__wmp_sks_outfit_plan.program=s.prog.graph
    s.trigger=function(u,face)
        if face.id==1001 then u.prog.graph.channels[1].params={88,17,3};u.prog.graph.channels[2].is_eye=false end
    end
end)
check("external-needs-entire",function(s) s.trigger=nil;s.P.needs=s.custom end)
check("external-needs-mid",function(s)
    s.P.needs=s.origin
    s.trigger=function(u,face)
        if face.id==1001 then u.P.needs=u.custom elseif face.id==1004 then u.P.needs=u.origin end
    end
end,true)
check("new-actor",function(s,r)
    s.trigger=nil; s.P.needs=s.origin
    r[7]={label="late",targets={{slots={1,1,8},count=3}},face={id=2000,get_address=r[1].face.get_address},psig="late"}
end)
check("leave",function(s,r) table.remove(r,3) end)
check("dependency-loop+fullset",function(s,r)
    r[1].__wmp_sks_outfit_plan.program=s.prog.graph
    r[2].__wmp_sks_outfit_plan={program=s.prog.graph}
    r[1].targets={{slots={1},count=1}}
    r[2].targets={{slots={3,1,3,1},count=4}}
    s.prog.graph.channels[2].is_eye=true
    s.prog.graph.channels[2].params={111,51,99,47}
    s.trigger=function(u,face)
        if face.id==1001 then u.prog.graph.channels[2].params={7,6,5,111} end
    end
end,true)
check("nested refresh",function(s,r)
    s.trigger=function(u,face)
        u.trigger=nil
        local outer=u.c.rigs
        u.c.rigs={outer[2],outer[3]}
        u.run()
        u.c.rigs=outer
    end
end,true)
check("only-one",function(s,r) s.c.rigs={r[1]} end)
check("empty",function(s,r) s.c.rigs={} end)
-- A third-party source patch immediately following the stock definition
-- must still be authoritative even though the body itself matches.
for _,which in ipairs({'old','new'}) do
    local k=which..'Profile'
    src[k]=src[k]:gsub("local function uses_p%(t%)",[=[
local original=P.needs
P.needs=function(p,s)
    local out=original(p,s)
    out[#out+1]=4953
    return out,true
end
local function uses_p(t)]=],1)
end
for _,which in ipairs({'old','new'}) do
    local r=setup(which,testrows)
    r.run()
    for _,v in ipairs(r.c.rigs) do assert(v.use_eyes and v.params.list[#v.params.list]==4953) end
end
print("PASS","source-wrapper-ownership")
print("BATCH",batches,passes,x.calls,x.addr)
