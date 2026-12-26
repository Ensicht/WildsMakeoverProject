-- Isolate the actual actor option assignment in a transformed API.lua.
-- Run with lua -E TestActorSources.lua OLD-API NEW-API. No game or live sampling.
local function read(path)
    local file=assert(io.open(path,"rb"))
    local body=file:read("a"):gsub("\r\n","\n")
    file:close()
    return body
end
local function between(src,a,b)
    local i=assert(src:find(a,1,true),a)
    local j=assert(src:find(b,i+#a,true),b)
    return src:sub(i,j-1)
end
local function instance(text,patched)
    local env=setmetatable({
        cfg={}, Profile={signals={}},
        ActorInstances={tick=function()end},
        X={source_gains=function()end,channel_gains=function()end}
    },{__index=_G})
    local factory=between(text,"local function source_switches()","\nend").."\nend\n"
    local setup=patched and between(text,"local __wmp_actor_source_snapshot\n","local function tick()") or ""
    local assign=between(text,"o.sources", "o.inv_full, o.clamp")
    local call=assert(load(factory..setup.."\nlocal o={}\nreturn function()\n"..assign..
        "\nreturn o.sources end,source_switches,o", "=actor-sources","t",env))
    local apply,original,o=call()
    return {env=env,apply=apply,original=original,o=o}
end

local baseline=instance(read(assert(arg[1])),false)
local candidate=instance(read(assert(arg[2])),true)
local function configure(unit,b,s,k)
    unit.env.Profile.signals.has_bone=b
    unit.env.cfg.expression_shape_enabled=s
    unit.env.cfg.expression_bone_enabled=k
end
local function check(t,b,s,k)
    assert(type(t)=="table" and getmetatable(t)==nil)
    assert(t.bones==(b==true) and t.shape==(s~=false) and t.bone==(k~=false))
    local n=0;for _ in next,t do n=n+1 end
    assert(n==3)
end
local old={}
local function compare(b,s,k)
    configure(baseline,b,s,k)
    configure(candidate,b,s,k)
    local first=baseline.apply()
    local now=candidate.apply()
    assert(baseline.apply()~=first and candidate.apply()==now)
    check(first,b,s,k);check(now,b,s,k)
    local prev=old[#old] and old[#old][1]
    if prev then
        local equal=(prev.bones==now.bones and prev.bone==now.bone and prev.shape==now.shape)
        assert(equal==rawequal(prev,now),"wrong snapshot lifetime")
    end
    old[#old+1]={now,b,s,k}
    -- No aliasing with setup, outfit plans and gain refresh, even for the same flags.
    local a,b0=candidate.original(),candidate.original()
    assert(a~=b0 and a~=now and b0~=now)
end
for round=1,2 do
    for i=0,7 do compare(i&4~=0,i&2~=0,i&1~=0) end
end
compare(nil,nil,nil);compare(1,0,0);compare("yes","",nil);compare(true,nil,true)
for _,r in ipairs(old) do check(r[1],r[2],r[3],r[4]) end

local function tamper(edit)
    local prev=candidate.apply()
    edit(prev)
    local nextrow=candidate.apply()
    assert(prev~=nextrow);check(nextrow,true,nil,true)
end
tamper(function(t)t.shape=false end)
tamper(function(t)t.extra=true end)
tamper(function(t)t.bone=nil end)
tamper(function(t)setmetatable(t,{__metatable=false,__index=function()error("foreign")end}) end)
tamper(function()candidate.o.sources={bones=true,shape=true,bone=true} end)
for _,p in ipairs({{candidate.env.ActorInstances,"tick"},
                    {candidate.env.X,"source_gains"},{candidate.env.X,"channel_gains"}}) do
    local owner,key=p[1],p[2]
    local fn=owner[key]
    local before=candidate.apply()
    owner[key]=function()end
    local a,b=candidate.apply(),candidate.apply()
    assert(a~=before and a~=b)
    owner[key]=fn
    local live=candidate.apply()
    assert(live~=a and live~=b and candidate.apply()==live)
end

-- Same Lua process, same options, short fixed samples. No collection during either side.
local function sample(unit,n,changing)
    local f=unit.apply
    local cfg=unit.env.cfg
    cfg.expression_shape_enabled=true
    local last=f()
    collectgarbage("collect")
    collectgarbage("stop")
    local start=collectgarbage("count")
    local clock=os.clock()
    local changes=0
    for i=1,n do
        if changing then cfg.expression_shape_enabled=(i%2==0) end
        local row=f()
        if row~=last then changes=changes+1 end
        last=row
    end
    local dt=os.clock()-clock
    local delta=(collectgarbage("count")-start)*1024/n
    collectgarbage("restart")
    return {delta,changes,dt*1000}
end
for _,changing in ipairs({false,true}) do
    for i=1,4 do
        local a,b
        if i%2==0 then a=sample(baseline,2048,changing);b=sample(candidate,2048,changing)
        else b=sample(candidate,2048,changing);a=sample(baseline,2048,changing) end
        assert(a[2]==2048 and b[2]==(changing and 2048 or 0))
        if not changing then assert(b[1]<a[1]/10) end
        print("sample",changing and "switch" or "stable",2048,a[1],b[1],a[2],b[2],a[3],b[3])
    end
end
print("PASS",#old,"snapshot cases, 5 mutation and 3 replacement cases")
