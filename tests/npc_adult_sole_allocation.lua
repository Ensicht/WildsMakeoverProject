-- 在项目根目录用 Lua 5.4 执行。只需要源码和随附的两组站姿参考。
local path = "src/runtime/"
local Sole = assert(loadfile(path.."NpcAdultSolePose.lua"))()
local reference = assert(loadfile(path.."NpcAdultSoleReference.lua"))()
local function quat(x,y,z,w) return {x=x,y=y,z=z,w=w} end
local function packed(q) return q and string.pack("<dddd",q.x,q.y,q.z,q.w) end
local function copy(q) return quat(q.x,q.y,q.z,q.w) end

-- 82afa49 的原始计算作为独立对照，包含两次四元数乘法及四个表。
local function heading(q)
    local x,z = 1-2*(q.y*q.y+q.z*q.z), 2*(q.x*q.z-q.y*q.w)
    local length = math.sqrt(x*x+z*z)
    if length <= 1e-8 then
        x,z = 1-2*(q.x*q.x+q.y*q.y), -2*(q.x*q.z+q.y*q.w)
        length = math.sqrt(x*x+z*z)
    end
    if length > 0 and length < math.huge then return x/length,z/length end
end

local function multiply(a,b)
    return {
        x=a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
        y=a.w*b.y+a.y*b.w+a.z*b.x-a.x*b.z,
        z=a.w*b.z+a.z*b.w+a.x*b.y-a.y*b.x,
        w=a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z,
    }
end

local function original(ref,driven)
    local ax,az = heading(ref)
    local bx,bz = heading(driven)
    if not ax or not bx then return end
    local half = math.atan(az*bx-ax*bz,ax*bx+az*bz)*.5
    local yaw = quat(0,math.sin(half),0,math.cos(half))
    local inverse = quat(-driven.x,-driven.y,-driven.z,driven.w)
    return multiply(inverse,multiply(yaw,ref))
end

local identity = quat(0,0,0,1)
local inputs = {
    identity, quat(-0.0,0.0,0.0,-1.0), quat(0,-0.0,0,1), quat(0,1,0,0),
    quat(.5,.5,.5,.5), quat(.5,-.5,.5,-.5), quat(0,0,math.sqrt(.5),math.sqrt(.5)),
    quat(0,0,0,0), quat(math.huge,0,0,1), quat(0,0/0,0,1),
}
for _,e in ipairs({-1.01e-8,-.99e-8,.99e-8,1.01e-8}) do
    inputs[#inputs+1] = quat(0,0,math.sqrt((1-e)/2),math.sqrt((1+e)/2))
end
for i=1,128 do
    local a,b = i*.037,i*.113
    inputs[#inputs+1] = quat(math.sin(a)*math.sin(b),math.cos(a)*math.sin(b),
        math.sin(a)*math.cos(b),math.cos(a)*math.cos(b))
end

local checks = 0
local function check(solve,ref,driven)
    local expected = packed(original(ref,driven))
    local direct = Sole.local_heel(ref,driven)
    assert(packed(direct)==expected)
    local x,y,z,w = solve(driven)
    assert((x and string.pack("<dddd",x,y,z,w))==expected)
    checks = checks+1
end
for _,profile in ipairs({reference.idle,reference.inspect}) do
    for _,side in ipairs({"L","R"}) do
        local ref = copy(profile[side].foot)
        local solve = Sole.bind_heel(ref)
        local first = Sole.local_heel(ref,identity)
        local frozen = packed(first)
        assert(first~=Sole.local_heel(ref,identity))
        for _,driven in ipairs(inputs) do check(solve,ref,driven) end
        for _,next_ref in ipairs(inputs) do
            ref.x,ref.y,ref.z,ref.w = next_ref.x,next_ref.y,next_ref.z,next_ref.w
            check(solve,ref,profile[side].foot)
        end
        assert(packed(first)==frozen)
    end
end

-- 整数、同值浮点数及带符号零在 Lua 中可比较相等，乘积与 atan 仍可能不同。
local mutable = quat(-1,0,0,0)
local bound_mutable = Sole.bind_heel(mutable)
mutable.x,mutable.y,mutable.z,mutable.w = -1.0,0.0,0.0,0.0
check(bound_mutable,mutable,inputs[4])
mutable.z = -0.0
check(bound_mutable,mutable,inputs[4])

-- 模拟 SDK 传值，每次真实写出仍构造一个独立 Quaternion。
local Binding = assert(loadfile(path.."NpcAdultSoleBinding.lua","t",setmetatable({
    Quaternion={new=function(w,x,y,z) return quat(x,y,z,w) end}
},{__index=_G})))()
local function address(j) return j end
local function fixture(math_api,profile,access)
    local state = {reads=0,writes=0,current=true}
    local root = {}
    for _,side in ipairs({"L","R"}) do
        local ankle = {get_address=address,rotation=identity}
        local heel = {parent=ankle,rest=reference.inspect[side].foot}
        root[side.."_Foot"],root["WMP_"..side.."_SoleHeel"] = ankle,heel
        state[side] = heel
    end
    local function read(j,method,name)
        if method=="getJointByName(System.String)" then return j[name] end
        if method=="get_BaseLocalRotation" then return j.rest end
        if method=="get_Parent" then return j.parent end
        assert(method=="get_Rotation")
        state.reads = state.reads + 1
        return j.rotation
    end
    local function write(_,j,q)
        assert(j==(state.writes%2==0 and state.L or state.R))
        state.writes,j.value = state.writes+1,q
    end
    local sdk = {find_type_definition=function()
        return {get_method=function(_,name)
            assert(name=="set_LocalRotation(via.Quaternion)")
            return {call=write}
        end}
    end}
    local function owns()
        if access then state.probes = (state.probes or 0)+1 end
        return state.current
    end
    if access then sdk.to_ptr = address end
    function state.bind() return Binding.new(sdk,read,root,owns,math_api,profile,access) end
    state.tick,state.reset = state.bind()
    return state
end

-- 兼容只有旧式三参数入口的插件。合并检查若已明确要求重绑，禁止重复执行旧提交。
do
    local mode, attempts, commits = "ok", 0, 0
    local profile = reference.idle
    local access = {
        actor={}, motion={}, sequence=0,
        read_bind=function() return true end, read=function() end,
        rotate_bind=function() return function() error("unexpected submit") end end,
    }
    function access.drive(target,owner,source,root,motion,count)
        if mode=="old" then
            if root then return end
            return function(a,b)
                assert(a==target and b==source)
                commits=commits+1
                return true
            end
        end
        assert(root==access.actor and motion==access.motion and count==0)
        return function(left,right)
            assert(left==profile.L.foot and right==profile.R.foot)
            attempts=attempts+1
            if mode=="unavailable" then return end
            if mode=="partial" then error("partial") end
            if mode=="ok" then commits=commits+1; return true end
            return false,mode
        end, true
    end
    local s=fixture(Sole,profile,access)
    assert(s.tick()=="applied" and not s.probes and commits==1)
    for _,reason in ipairs({"rebind","retired"}) do
        mode=reason
        assert(s.tick()==reason and not s.probes)
    end
    mode=2
    assert(s.tick()=="pending" and s.probes==1)
    mode="partial"
    assert(not pcall(s.tick) and attempts==5 and commits==1 and s.writes==0 and s.probes==1)
    mode="unavailable"
    assert(s.tick()=="applied" and s.probes==2 and s.writes==2 and s.reads==2)
    s.current=false
    assert(s.tick()=="rebind" and s.writes==2)
    s.reset()
    assert(s.writes==2)
    mode="old"
    local b=fixture(Sole,profile,access)
    assert(b.tick()=="applied" and b.probes==1 and commits==2)
    b.current=false
    assert(b.tick()=="rebind" and b.probes==2 and commits==2)
    print("PASS owned heel outcome, fallback, no double commit, legacy interface")
end

local fallback = {local_heel=original}
for _,api in ipairs({Sole,fallback}) do
    local pair = {L={foot=copy(reference.idle.L.foot)},R={foot=copy(reference.idle.R.foot)}}
    local s = fixture(api,pair)
    for i=15,#inputs do
        local l,r = inputs[i],inputs[#inputs+15-i]
        s.L.parent.rotation,s.R.parent.rotation = l,r
        if i==40 then pair.L.foot.y = -pair.L.foot.y end
        assert(s.tick()=="applied" and s.reads==2*(i-14) and s.writes==s.reads)
        assert(packed(s.L.value)==packed(original(pair.L.foot,l)))
        assert(packed(s.R.value)==packed(original(pair.R.foot,r)))
    end
    local writes = s.writes
    for _,invalid in ipairs({false,inputs[8],inputs[9],inputs[10]}) do
        s.R.parent.rotation = invalid
        assert(s.tick()=="pending" and s.writes==writes)
    end
    s.R.parent.rotation = identity
    pair.R.foot.y = 0/0
    assert(s.tick()=="pending" and s.writes==writes)
    pair.R.foot.y = 0
    assert(s.tick()=="applied" and s.writes==writes+2)
    s.current = false
    local reads = s.reads
    assert(s.tick()=="rebind" and s.reads==reads)
    s.reset()
    assert(s.writes==writes+2)
    s.current = true
    s.reset()
    assert(s.writes==writes+4)
    assert(packed(s.L.value)==packed(s.L.rest) and packed(s.R.value)==packed(s.R.rest))
    s.R.parent = s.L.parent
    assert(not s.bind())
end

-- 分开测独立求解、绑定后单脚标量求解与含两个 SDK 替身值的完整 tick。
local function bytes(fn,a,b)
    for i=1,16 do assert(fn(a,b)) end
    collectgarbage("collect")
    local running = collectgarbage("isrunning")
    collectgarbage("stop")
    local before = collectgarbage("count")
    for i=1,256 do assert(fn(a,b)) end
    local n = (collectgarbage("count")-before)*1024/256
    if running then collectgarbage("restart") end
    return n
end
local ref,driven = reference.idle.L.foot,inputs[16]
local old,direct = bytes(original,ref,driven),bytes(Sole.local_heel,ref,driven)
local bound = bytes(Sole.bind_heel(ref),driven)
local a,b = fixture(fallback,reference.idle),fixture(Sole,reference.idle)
local old_tick,new_tick = bytes(a.tick),bytes(b.tick)
assert(old>0 and direct<=old*.26 and bound<1)
assert(new_tick<=old_tick*.21 and a.reads==b.reads and a.writes==b.writes)
print(("PASS %d binary comparisons, both feet and reset. B/call %.1f -> %.1f (bound %.1f), B/tick %.1f -> %.1f")
    :format(checks,old,direct,bound,old_tick,new_tick))
