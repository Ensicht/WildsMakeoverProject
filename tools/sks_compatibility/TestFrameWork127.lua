-- Reuse the actual call expressions from the two tick sites. Count require
-- calls, not a simulated duration for REFramework's searcher setup.
local function read(path)
    local f=assert(io.open(path,"rb"))
    local v=f:read("a"):gsub("\r\n","\n")
    f:close()
    return v
end
local function slice(s,a,b)
    local i=assert(s:find(a,1,true),a)
    local j=assert(s:find(b,i+#a,true),b)
    return s:sub(i,j-1)
end
local key="WMPDependencyCompatibility.SksOutfitProfiles"
local function new(src,active)
    local lib=assert(load(read(arg[3]),"=companion","t",{require=function()return {}end}))()
    local C={rigs={},prog={id="primary",n=2}}
    local cnt=0
    local env=setmetatable({
        C=C,X={channel_gains=function()end},Profile={signals={has_bone=true}},
        BoneReads={},cfg={eyes={sets={}},expression={}},package={loaded={}},
        SKS={adapter={}}, state={runtime={}},live={weight={},eye_angle={L={},R={}}}
    },{__index=_G})
    env.require=function(name)
        assert(name==key)
        cnt=cnt+1
        local cache=env.package.loaded
        if not cache[key] then cache[key]=lib end
        return cache[key]
    end
    local intro=active and slice(src,"local __wmp_outfit_module\n","\nend\n").."\nend\n" or ""
    local focus=slice(src,"local __wmp_sks_focus = ","local face = __wmp_sks_focus")
    local live=slice(src,"local function update_live()","\nend\n").."\nend\n"
    local setup=slice(src,"local function source_switches()","\nlocal function label_of(")
    if not setup:find("function recompute_gains",1,true) then error("source controls missing") end
    local plan=slice(src,"local __wmp_sks_plan = ","local res = Scene.scan(")
    local exec=intro..live..setup.."\nreturn function()\n"..focus.."\nupdate_live()\nreturn __wmp_sks_focus end,"..
       "recompute_gains,function()\n"..plan.."\nreturn __wmp_sks_plan end"
    local step,refresh,program=assert(load(exec,"=outfit","t",env))()
    return {lib=lib,env=env,C=C,step=step,count=function()return cnt end,
            refresh=refresh,program=program}
end
local before,after=read(arg[1]),read(arg[2])
assert(select(2,before:gsub('require%("WMPDependencyCompatibility%.SksOutfitProfiles"%)',''))==6)
assert(select(2,after:gsub('__wmp_outfit_module%(%)',''))==6)
assert(not after:find('require("WMPDependencyCompatibility.SksOutfitProfiles")',1,true))
local a,b=new(before,false),new(after,true)
assert(a.count()==0 and b.count()==0)
local function rig(v)
    return {primary=true,W={v,0},face={},angles={L={v,2},R={3,4}}}
end
local r1,r2,remote=rig(1),rig(2),rig(3)
remote.primary=false
local function test(list,parts,expected)
    for _,run in ipairs({a,b}) do
        run.C.rigs,run.C.primary_parts=list,parts
        assert(run.step()==expected)
        assert(run.env.live.weight[1]==(expected and expected.W[1] or 0))
    end
end
test({},nil,nil)
test({r1},nil,r1)
test({r2,r1},nil,r2)
test({remote},{},nil)
test({remote},nil,remote)
test({},nil,nil)
test({r1},{},r1)
for i=1,1000 do
    if i%2==0 then test({r1},{},r1) else test({r2},{},r2) end
end
assert(a.count()==2014 and b.count()==1)
print("requires",1007,a.count(),b.count())
local e=b.env
local first=b.lib.focus
local n=0
b.lib.focus=function(rigs,parts)n=n+1;return r2 end
assert(b.step()==r2 and n==2)
b.lib.focus=first
local snapshots={}
b.lib.refresh_sources=function(rigs,reader,sw)
    assert(rigs==b.C.rigs and reader==e.X.channel_gains)
    snapshots[#snapshots+1]=sw
end
b.refresh();b.refresh()
e.cfg.expression_shape_enabled=false
b.refresh()
assert(#snapshots==3 and snapshots[1]~=snapshots[2] and snapshots[1].shape and not snapshots[3].shape)
b.lib.plan=function(adapter,id,ex,eyes,sw)
    assert(adapter==e.SKS.adapter and id=="primary" and sw.bones and not sw.shape)
    return sw
end
assert(b.program()~=b.program())
e.package.loaded[key]={focus=function()return r2 end}
assert(b.step()==r2)
e.package.loaded[key]=nil
assert(b.step()==r1)
local prior=e.require
e.require=function(k)assert(k==key);return {focus=function()return remote end}end
assert(b.step()==remote)
e.require=prior
assert(b.step()==r1)
print("PASS empty cast, primary swap, remote, changed focus/plan/refresh fields, distinct gains, reload")
