-- Only Lua model values. Cases alternate two independent roots, stale and reused identities.
local make_window = assert(loadfile(arg[1]))()
local a,b,c,d
local angle,unavailable,singular=0,false,false
local function lens()
    local r=math.rad(angle)
    local s,k=math.sin(r),math.cos(r)
    -- Horizontal half-FOV 45 degrees. Camera forward basis and its right-hand side.
    local rows={{x=k,w=s},{x=0,w=0},{x=-s,w=k},{x=0,w=0}}
    if singular then rows[1].w,rows[3].w=0,0 end
    local m={[0]=rows[1],rows[2],rows[3],rows[4]}
    return setmetatable(m,{__mul=function(x,y)return y end})
end
local sdk={get_primary_camera=function()
    if unavailable then return end
    return {call=function()return lens()end}
end}
local live,anchor={},{}
local reader=make_window(sdk,live,anchor)
local function actor(id)
    local t={x=0,y=1,z=4}
    local joint={call=function(j,s)assert(s=="get_Position");if t.broken then error(5)end;return t end}
    local row={{joint=joint}}
    local part={__wmp_wilds=true,phase="hold",target_sig="",joints=row,
        __wmp_witness=row,__wmp_first=joint,
        __wmp_animated_pose_batch={source={joints=row,animated=true}}}
    local user={face={get_address=function()return id end},label="Player_Replica_"..id,
        parent={get_address=function()return id+80 end},__wmp_actor_root=id+80,primary=false}
    anchor[part],live[id]=user.face,part
    return t,part,user
end
local p,e,who=actor(1)
local other,guest,who2=actor(2)
local scene={who,who2}
local function yes()return true end
local function step(on,check)
    reader(scene,on~=false,check or yes,false)
    local deferred=e.__wmp_outside
    e.__wmp_deferred=deferred
    reader(scene,on~=false,check or yes,true)
    return deferred and e.__wmp_late
end
local function rejoin()
    assert(not step())
    for i=1,9 do if step() then return true end end
    error("unseen was never admitted")
end
assert(not step())
p.x=100
assert(rejoin())
assert(not guest.__wmp_late and not guest.__wmp_outside)
-- Camera turns right after motion. The visible frame must still be neutralized.
reader(scene,true,yes,false)
assert(e.__wmp_outside)
e.__wmp_deferred=true; angle=90
reader(scene,true,yes,true)
assert(not e.__wmp_late)
assert(not step())
angle=0; assert(rejoin())
assert(not step(false) and not step() and step())
unavailable=true; assert(not step())
unavailable=false;singular=true; assert(not step())
singular=false; assert(rejoin())
local n=0
for _,f in ipairs({
    function()p.x=0/0 end,function()p.z=-math.huge end,function()p.broken=true end,
    function()who.actor=true end,function()who.primary=true end,function()who.label="NPC1"end,
    function()who.__wmp_sks_retired=true end,function()who.__wmp_actor_root=99 end,
    function()scene[3]=who end,function()e.joints={} end,function()e.target_sig="3"end,
    function()e.__wmp_wilds=nil end,function()e.__wmp_first=nil end,function()e.__wmp_witness=nil end,
    function()e.__wmp_animated_pose_batch.target={}end,function()e.layers={}end,function()e.resume={}end,
    function()e.targets={}end,function()e.phase="await"end,function()e.phase="capture"end,
    function()e.phase="release"end,function()anchor[e]=who2.face end,
    function()who.face={}end,function()e.__wmp_animated_pose_batch.source.animated=nil end})do
    f()
    assert(not step() and not step())
    anchor[e]=nil; p,e,who=actor(1)
    scene={who,who2}
    p.x=100; assert(rejoin())
    n=n+1
end
assert(not step(true,function()return false end))
assert(not step(true,function()error(5)end))
-- Losing the activation between updates must not carry permission into a menu.
assert(rejoin())
reader(scene,true,yes,false)
assert(e.__wmp_outside)
e.__wmp_deferred=true
reader(scene,false,yes,true)
assert(not e.__wmp_outside and not e.__wmp_previous and not e.__wmp_late)
-- Do not ask the camera for matrices when there are no remote players.
local queries,orig=0,sdk.get_primary_camera
sdk.get_primary_camera=function() queries=queries+1;return orig() end
who.primary,who2.actor=true,true
for i=1,32 do assert(not step()) end
assert(queries==0)
who.primary,who2.actor=false,nil
sdk.get_primary_camera=orig
assert(rejoin())
assert(not step(true,function()return false end))
assert(not step(true,function()error(5)end))
local fast=0
for i=1,12000 do
    local cam=i*3.2
    angle=cam
    local target=math.rad(i*1.7)
    local size=.125+i%27
    p.x,p.z=math.sin(target)*size,math.cos(target)*size
    reader(scene,true,yes,false)
    e.__wmp_deferred=e.__wmp_outside
    angle=angle+((i%11==0) and 125 or 0)
    reader(scene,true,yes,true)
    local function visible(deg)
        local r=target-math.rad(deg)
        return math.cos(r)>=0 and math.abs(math.sin(r))<=math.cos(r)
    end
    assert(not visible(cam) or not e.__wmp_deferred)
    assert(not e.__wmp_outside)
    assert(not visible(angle) or not e.__wmp_late)
    if e.__wmp_late then fast=fast+1 end
end
assert(fast>5000)
-- Nothing in the scratch tables retains a retired actor.
local watcher=setmetatable({e},{__mode="v"})
live[1],anchor[e],e=nil,nil,nil
scene[1]=who2;who=nil
collectgarbage("collect")
assert(not watcher[1])
print("PASS",n,12000,fast)