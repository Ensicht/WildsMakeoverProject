-- Run at the project root with Lua 5.4. No engine or recorded files are required.
local runtime = "src/runtime/"
local data = assert(loadfile(runtime .. "NpcSmallGroundSitData.lua"))()
local sit = assert(loadfile(runtime .. "NpcSmallGroundSit.lua", "t", setmetatable({
    loadfile = function(path)
        assert(path:match("/NpcSmallGroundSitData%.lua$"))
        return function() return data end
    end
}, {__index=_G})))()
local phases = {}
for id, clip in pairs(data.primary) do phases[clip[1]] = {id=tonumber(id), length=clip[2]} end

local function vec(x,y,z) return {x=x,y=y,z=z} end
local function quat(w,x,y,z) return {w=w,x=x,y=y,z=z} end
-- 只在停用 GC 的分配窗口统计替身构造本身。真实 SDK 的值对象开销由实机另测。
local sdk_bytes
local function sdk_value(make, ...)
    if not sdk_bytes then return make(...) end
    local before = collectgarbage("count")
    local v = make(...)
    sdk_bytes = sdk_bytes + (collectgarbage("count")-before)*1024
    return v
end
local pose = assert(loadfile(runtime .. "NpcSmallLinkedPose.lua", "t", setmetatable({
    Vector3f={new=function(...) return sdk_value(vec,...) end},
    Quaternion={new=function(...) return sdk_value(quat,...) end}
}, {__index=_G})))()
local function pack(v) return string.pack("<dddd",v.x,v.y,v.z,v.w or 0) end
local function snapshot(poses)
    local result = {}
    for _, leg in ipairs(poses) do
        for _, bone in ipairs(leg) do result[#result+1] = pack(bone.p) .. pack(bone.q) end
    end
    assert(#result == 12)
    return table.concat(result)
end

local identity, zero = quat(1,0,0,0), vec(0,0,0)
local function address(j) return j end
local function joint(name, parent, p)
    return {Name=name, Parent=parent, Position=p, LocalPosition=p, BaseLocalPosition=p,
        Rotation=identity, LocalRotation=identity, BaseLocalRotation=identity, get_address=address}
end

-- 以 Lua 上值模拟轻量指针。每个绑定只认自己的关节，读失败前故意污染输出。
local function reader(sdk, tr, batch)
    if not batch then return false end
    local holders = {}
    function sdk.to_ptr(j)
        local function pin() return j end
        local id = debug.upvalueid(pin,1)
        holders[id] = pin
        return id
    end
    local hand_plan
    local function check(joints,spec,out,owner)
        for i,token in ipairs(joints) do
            if holders[token]().Name == "L_Hand" and spec:sub(i,i) == "P" then
                hand_plan = joints
                batch.hand_spec = spec
                if batch.deny_hands then return false end
                break
            end
        end
        batch.bound = holders[owner]() == tr and #joints == #spec and #out == #spec
        return batch.bound and not batch.deny
    end
    local fields = {P="Position",R="Rotation",p="LocalPosition",r="LocalRotation"}
    local function sample(joints,spec,out)
        batch.calls = batch.calls + 1
        local fail = batch.fail
        if joints == hand_plan then
            batch.hand_calls = batch.hand_calls + 1
            if batch.on_hands then batch.on_hands() end
            fail = batch.fail_hands or fail
        end
        if fail then
            for _,v in ipairs(out) do v.x = 1e6 end
            if fail == "throw" then error("partial read") end
            return false
        end
        for i,ptr in ipairs(joints) do
            local src = holders[ptr]()[fields[spec:sub(i,i)]]
            local dst = out[i]
            dst.x,dst.y,dst.z,dst.w = src.x,src.y,src.z,src.w
            if i == 1 and batch.callback then batch.callback() end
        end
        batch.items = batch.items + #spec
        return true
    end
    batch.calls,batch.items,batch.direct = 0,0,0
    batch.hand_calls,batch.left,batch.right = 0,0,0
    return sample,check,holders
end

-- 原生端替身与逐项路径共用同一个 setter，保留每笔写入的目标、顺序和数值。
local function writer(control, holders, tr, setter)
    if not control then return false end
    control.calls = 0
    local position = setter(nil,"set_LocalPosition(via.vec3)")
    local rotation = setter(nil,"set_LocalRotation(via.Quaternion)")
    return function(joints, owner)
        assert(holders[owner]() == tr and #joints == 12)
        return function(tokens, poses)
            assert(tokens == joints and #poses == 2)
            control.calls = control.calls + 1
            local fail = control.fail
            if fail == "preflight" or fail == "unknown" then return false,fail end
            if fail == 0 then error("setter failed",0) end
            for i,token in ipairs(tokens) do
                local joint = holders[token]()
                local pair = poses[i<=6 and 1 or 2][(i-1)%6+1]
                local p,q = pair.p,pair.q
                position:call(joint,vec(p.x,p.y,p.z))
                if fail == i*2-1 then error("setter failed",0) end
                rotation:call(joint,quat(q.w,q.x,q.y,q.z))
                if fail == i*2 then error("setter failed",0) end
            end
            return true
        end
    end
end

-- 上身旋转保持时间线顺序。发生部分提交时只能归还已写入的前缀。
local function rotation_writer(control, holders, tr, setter)
    if not control then return false end
    control.calls = 0
    local rotation = setter(nil,"set_LocalRotation(via.Quaternion)")
    return function(tokens, owner)
        assert(holders[owner]() == tr and #tokens == (control.count or 7))
        return function(joints, values)
            assert(tokens == joints and #values == #joints)
            control.calls = control.calls + 1
            if control.reject then return false,"preflight" end
            for i, token in ipairs(tokens) do
                if control.stop == i then return false,"partial",i-1 end
                local q = values[i]
                rotation:call(holders[token](),quat(q.w,q.x,q.y,q.z))
            end
            return true
        end
    end
end

-- 完整的 41 条上身轨道。左肩多一个不在时间线里的中间关节。
local function full_body(tr)
    local function link(name,parent)
        local x = #name*.007
        local j = joint(name,parent,vec(x,.47+x,.2))
        j.BaseLocalRotation = quat(math.cos(x),math.sin(x),0,0)
        tr[name] = j
        return j
    end
    local spine = tr.Hip
    for _,name in ipairs({"Spine_0","Spine_1","Spine_2","Neck_0","Neck_1","Head"}) do
        spine = link(name,spine)
    end
    for _,side in ipairs({"L_","R_"}) do
        local shoulder = link(side.."Shoulder",tr.Spine_2)
        tr[side.."UpperArm"].Parent = side=="L_" and link("Spacer",shoulder) or shoulder
        local palm = link(side.."Palm",tr[side.."Hand"])
        for _,finger in ipairs({"Thumb","IndexF","MiddleF","RingF"}) do
            local parent = palm
            for i=1,3 do parent = link(side..finger..i,parent) end
        end
    end
    assert(#data.bones == 41)
    for _,name in ipairs(data.bones) do assert(tr[name],name) end
end

local function actor(mode, thigh, observe, batch, setup)
    local state = {MotionBankID=10, current=true, writes={}}
    local tr = joint("Actor",nil,zero)
    local root = {Valid=true, Transform=tr}
    local hip = joint("Hip",joint("Root",nil,zero),vec(0,.68,0))
    tr.Hip, tr.Scale = hip, vec(1,1,1)
    local carrier = {COG=joint("COG",nil,zero)}
    carrier.Hip = joint("Hip",carrier.COG,vec(0,.64,0))
    local sockets = {L=vec(.11,-.03,0),R=vec(-.11,-.03,0)}
    local drivers = {"Thigh","Knee","Shin","Foot","Instep","Toe"}
    local proxies = {"ChainThigh","ChainKnee","ChainShin","SoleHeel","SoleFront","SoleToe"}
    for _, side in ipairs({"L","R"}) do
        local x = sockets[side].x
        local upper = joint(side.."_UpperArm",hip,vec(x*1.5,.99,0))
        local elbow = joint(side.."_Forearm",upper,vec(x*2.5,.85,.06))
        local hand = joint(side.."_Hand",elbow,vec(x*3,.72,.13))
        tr[upper.Name], tr[elbow.Name], tr[hand.Name] = upper, elbow, hand
        local rest = {sockets[side],vec(0,-thigh,0),vec(0,-.12,0),vec(0,thigh-.48,0),
            vec(0,-.03,.09),vec(0,-.01,.10)}
        local native, render = hip, carrier.Hip
        local prefix = "WMP_" .. side .. "_"
        for i,name in ipairs(drivers) do
            local key, target = side.."_"..name, prefix..proxies[i]
            native = joint(key,native,vec(x,.66-i*.1,.02*i))
            render = joint(key,render,rest[i])
            tr[key], carrier[key] = native, render
            tr[target] = joint(target,i==5 and tr[prefix.."SoleHeel"] or native,zero)
        end
    end
    if setup then setup(tr) end
    local function read(j, method, key)
        if method=="getJointByName(System.String)" then return j[key] end
        if method=="getLayer(System.UInt32)" then return state end
        if batch and method=="get_LocalPosition" and j==hip then batch.hip=(batch.hip or 0)+1 end
        if batch and method=="get_Rotation" and j==hip.Parent then batch.parent=(batch.parent or 0)+1 end
        if batch and method=="get_Position" then
            if j==tr.L_Knee then batch.direct = batch.direct+1 end
            if j==tr.L_Hand then batch.left = batch.left+1 end
            if j==tr.R_Hand then batch.right = batch.right+1 end
        end
        if state.callback and j==tr.L_Knee and method=="get_Position" then
            local run = state.callback
            state.callback = nil
            run()
        end
        return j[method:sub(5)]
    end
    local function setter(_,method)
        local field = method:match("^set_(%w+)")
        if field then return {call=function(_,j,value)
            j[field] = value
            local writes = state.writes
            if writes then writes[#writes+1] = j.Name .. field .. pack(value) end
        end} end
    end
    local sdk = {find_type_definition=function() return {get_method=setter} end}
    local function expose(result)
        if not state.first then state.first, state.frozen = result, snapshot(result) end
    end
    local sample, check, holders = reader(sdk,tr,batch)
    state.tick, state.reset = pose.bind(sdk,read,root,tr,carrier,sockets,observe and expose,
        function() return state.current end, {mode=mode, heights={L=.09,R=.08},
            joint_read_batch=sample, joint_read_bind=check,
            joint_write_bind=writer(batch and batch.writer,holders,tr,setter),
            joint_rotation_bind=rotation_writer(batch and batch.rotation,holders,tr,setter),
            ground_track=sit,ground_sample=sit.bind(state,read,{})})
    function state.step(phase, fraction)
        state.writes = {}
        if phase=="reset" then
            state.reset()
        else
            local route = phases[phase]
            state.MotionBankID = route and 1020 or 10
            state.MotionID = route and route.id or 1
            state.Frame = fraction and route and fraction*route.length or nil
            local result = state.tick()
            assert(result=="applied" and #state.writes>=24, phase .. " " .. tostring(result))
        end
        return table.concat(state.writes)
    end
    state.hip, state.tr = hip, tr
    return state
end

do
    local a = actor("ankle",.29,false,{ writer={} })
    local c = {}
    local b = actor("ankle",.29,false,{ writer={}, rotation=c })
    for _,phase in ipairs({"stand","enter","loop","exit","stand","reset"}) do
        assert(a.step(phase,.55)==b.step(phase,.55))
    end
    assert(c.calls==3)
    c.reject=true
    assert(a.step("loop",.4)==b.step("loop",.4) and c.calls==4)
    assert(a.step("reset")==b.step("reset"))
    for _,n in ipairs({1,4,7}) do
        local batch = { writer={}, rotation={stop=n} }
        local x = actor("ankle",.29,false,batch)
        local ok = pcall(x.step,"loop",.6)
        assert(not ok and #x.writes==n and batch.rotation.calls==1 and batch.writer.calls==0)
        x.step("reset")
        assert(batch.rotation.calls==1)
    end
end

-- 两种时间线接口输出一致。轮换演员并穿插过渡动作，防止临时结果跨绑定复用。
do
    local rotations = assert(sit.rotation_components)
    local count = 0
    local function sample(...)
        count = count + 1
        return rotations(...)
    end
    for _,mode in ipairs({"toe","ankle"}) do
        local fresh, legacy = actor(mode,.29),actor(mode,.29)
        local function compare_paths(phase,t)
            sit.rotation_components = sample
            local a1 = fresh.step(phase,t)
            sit.rotation_components = nil
            local a2 = legacy.step(phase,t)
            assert(a1==a2,"scalar rotation disagreement at "..mode.." "..phase)
        end
        compare_paths("stand")
        for _,phase in ipairs({"enter","loop","exit","enter","exit"}) do
            for _,t in ipairs({0,.03,.41,.75,.97,1}) do compare_paths(phase,t) end
        end
        compare_paths("stand")
        compare_paths("reset")
    end
    sit.rotation_components = rotations
    assert(count>0,"direct rotation path was not exercised")
end

-- Compare pooled writes with an observer that keeps independently owned poses.
local a, ref = actor("ankle",.29), actor("ankle",.29,true)
local other, other_ref = actor("toe",.19), actor("toe",.19,true)
a.callback = function()
    assert(a.tick()=="pending", "nested tick rewound the current pose")
    assert(other.step("loop",.42)==other_ref.step("loop",.42))
end
local function compare(phase, fraction)
    local result = a.step(phase,fraction)
    assert(result==ref.step(phase,fraction), "write stream changed at " .. phase)
    return result
end
compare("stand")
assert(a.callback==nil)
for _,phase in ipairs({"enter","loop","exit"}) do
    for _,time in ipairs({0,.03,.18,.54,.81,1}) do
        local writes = compare(phase,time)
        if phase=="loop" then assert(writes:find("L_Hand",1,true)) end
        assert(other.step("stand")==other_ref.step("stand"))
    end
end
compare("stand")
compare("loop",.5)
compare("loop") -- A missing clock reuses the pending sample.
compare("reset")
assert(pack(a.hip.LocalPosition)==pack(a.hip.BaseLocalPosition))
assert(pack(a.tr.L_Hand.LocalRotation)==pack(identity))
assert(snapshot(ref.first)==ref.frozen and snapshot(other_ref.first)==other_ref.frozen)
compare("loop",.6)
local native = quat(0,0,0,1)
a.tr.L_Hand.LocalRotation,ref.tr.L_Hand.LocalRotation = native,native
compare("reset")
assert(a.tr.L_Hand.LocalRotation==native, "reset overwrote a newer native rotation")
a.current = false
assert(a.tick()=="rebind")
a.current = true
a.callback = function() error("input error") end
local ok, message = pcall(a.tick)
assert(not ok and tostring(message):find("input error",1,true))
compare("stand")
print("PASS linked pose ownership, nested actors, transitions, interruption and recovery")

-- 同一调用栈内重入自身和另一角色。断言放在批读之外，避免被容错分支吞掉。
do
    local batch, nested = {}, {}
    local test, expected = actor("ankle",.29,false,batch), actor("ankle",.29)
    local inner, control = actor("toe",.19,false,nested), actor("toe",.19)
    local result, writes
    batch.callback = function()
        batch.callback = nil
        result = test.tick()
        writes = inner.step("loop",.42)
    end
    local function same(phase, fraction)
        assert(test.step(phase,fraction) == expected.step(phase,fraction), phase)
    end
    same("stand")
    assert(result == "pending" and writes == control.step("loop",.42))
    assert(batch.items == 23 and nested.items > 20 and batch.direct == 0 and nested.direct == 0)
    same("loop",.25)
    local good = batch.items
    assert(good > 43 and batch.direct == 0)
    for i,fault in ipairs({"reject","throw"}) do
        batch.fail = fault
        local p = vec(.11,.42,.02*i)
        test.tr.L_Knee.Position,expected.tr.L_Knee.Position = p,p
        local calls = batch.calls
        same("loop",.45)
        same("stand")
        assert(batch.calls >= calls+3 and batch.items == good and batch.direct == 2*i)
    end
    batch.fail = nil
    same("loop",.6)
    same("reset")
    assert(batch.items > good and batch.direct == 4)
    local calls = batch.calls
    test.current = false
    assert(test.tick() == "rebind" and batch.calls == calls)
    local denied = {deny=true}
    assert(actor("toe",.19,false,denied).step("stand") == actor("toe",.19).step("stand"))
    assert(denied.bound and denied.calls == 0 and denied.direct == 1)
    local observed = {}
    assert(actor("toe",.19,true,observed).step("stand") == actor("toe",.19).step("stand"))
    assert(observed.calls == 0 and observed.direct == 1)
    print("PASS joint batches, nested actors, partial failure, recovery and binding denial")
end

-- 同一批次必须使用本帧的髋位。拒绝、部分填充和抛错均须恢复原生读法。
for _,mode in ipairs({"ankle","toe"}) do
    local group = {}
    local test = actor(mode,.29,false,group,full_body)
    local control = actor(mode,.29,false,nil,full_body)
    for n=1,20 do
        local failed = n%5==1 or n%5==2
        group.fail = n%5==1 and "reject" or n%5==2 and "throw" or nil
        local h,p=group.hip or 0,group.parent or 0
        for _,t in ipairs({test,control}) do
            t.hip.Position = vec(.02*n,.68+n*.0031,.01*n)
            t.hip.LocalPosition = vec(.01*n,.60+n*.002,.005*n)
            t.hip.Rotation = quat(math.cos(n*.05),0,math.sin(n*.05),0)
            t.hip.Parent.Rotation = quat(math.cos(n*.02),math.sin(n*.02),0,0)
        end
        assert(test.step("loop",n*.041)==control.step("loop",n*.041))
        assert((group.hip or 0)-h==(failed and 1 or 0))
        if not failed then assert((group.parent or 0)==p) end
    end
    -- 原生读数暂时缺失时不得沿用上一帧的结果。
    group.fail = "reject"
    local saved = test.hip.LocalPosition
    test.hip.LocalPosition = nil
    test.writes = {}
    assert(test.tick()=="pending" and #test.writes==0)
    test.hip.LocalPosition = saved
    group.fail = nil
    assert(test.step("loop",.94)==control.step("loop",.94))
    assert(test.step("reset")==control.step("reset"))
end
print("PASS changing hip and parent rotations, both foot modes, failed batch recovery")

-- 两个绑定各自保存根朝向。重复、原位旋转、反向和还原都须与逐帧重算逐项相同。
for _,mode in ipairs({"ankle","toe"}) do
    local test = actor(mode,.29,false,{writer={},rotation={count=41}},full_body)
    local control = actor(mode,.29,true,nil,full_body)
    local input, ref = quat(1,0,0,0), quat(1,0,0,0)
    test.tr.Rotation, control.tr.Rotation = input, ref
    for n=1,60 do
        local a = ({0,.25,.6,math.pi/2,-.45,0})[(n-1)//10+1]
        if n==29 then a=a+1e-8 end
        for _,q in ipairs({input,ref}) do q.w,q.y=math.cos(a),math.sin(a) end
        local phase = n==1 and "enter" or n==60 and "exit" or "loop"
        assert(test.step(phase,n*.015)==control.step(phase,n*.015),n)
    end
    assert(test.step("reset")==control.step("reset"))
end
print("PASS stationary, in-place turn, subpixel rotation and return")

-- 同帧双腕与逐项读取比较所有有序写入，包括转场和归还。只让腕链失败，其余批读保持可用。
do
    local batch = {writer={},rotation={count=41}}
    local test = actor("ankle",.29,false,batch,full_body)
    local expected = actor("ankle",.29,false,nil,full_body)
    local writes = 0
    local function check(phase, time, calls, left, right)
        local c,l,r = batch.hand_calls,batch.left,batch.right
        assert(test.step(phase,time)==expected.step(phase,time),phase)
        assert(batch.hand_calls-c==calls and batch.left-l==left and batch.right-r==right,phase)
        writes = writes + #test.writes
    end
    check("stand",nil,0,0,0)
    check("enter",.9,0,0,0)
    check("loop",0,0,0,0)
    check("loop",.004,1,0,0)
    local _,positions = batch.hand_spec:gsub("P","")
    local _,rotations = batch.hand_spec:gsub("R","")
    assert(positions==12 and rotations==10 and #batch.hand_spec==22)

    local inner, control = actor("toe",.19,false,{}), actor("toe",.19)
    local nested, other_writes
    batch.on_hands = function()
        batch.on_hands = nil
        nested = test.tick()
        other_writes = inner.step("loop",.4)
    end
    check("loop",.25,1,0,0)
    assert(nested=="pending" and other_writes==control.step("loop",.4))
    for i,fault in ipairs({"reject","throw"}) do
        local p = vec(-.29,.72,.04*i)
        test.tr.L_Hand.Position,expected.tr.L_Hand.Position = p,p
        batch.fail_hands = fault
        check("loop",.35,1,1,1)
        batch.fail_hands = nil
        check("loop",.45,1,0,0)
    end
    local target = sit.hand_target
    for _,active in ipairs({"L","R","none"}) do
        sit.hand_target = function(frame,side,make)
            if side==active then return target(frame,side,make) end
        end
        check("loop",.6,0,active=="L" and 1 or 0,active=="R" and 1 or 0)
    end
    sit.hand_target = target
    check("loop",.7,1,0,0)
    check("exit",0,1,0,0)
    check("exit",.6,0,0,0)
    check("stand",nil,0,0,0)
    check("loop",.45,1,0,0)
    local calls = batch.calls
    test.current = false
    assert(test.tick()=="rebind" and batch.calls==calls)
    test.current = true
    check("reset",nil,0,0,0)

    local denied = {deny_hands=true}
    local plain = actor("toe",.19,false,denied)
    assert(plain.step("loop",.4)==actor("toe",.19).step("loop",.4))
    assert(denied.hand_spec and denied.hand_calls==0 and denied.left==1 and denied.right==1)
    local function one_arm(tr) tr.L_Hand = nil end
    local missing = {}
    local right = actor("toe",.19,false,missing,one_arm)
    assert(right.step("loop",.4)==actor("toe",.19,false,nil,one_arm).step("loop",.4))
    assert(not missing.hand_spec and missing.left==0 and missing.right==1)
    print(("PASS seated hands, 41 tracks, %d ordered writes, single arm and partial read recovery"):format(writes))
end

-- 同一绑定上，只有明确的预检拒绝允许回退。抬髋和身体写入位于 24 笔代理写入之前。
do
    local control = {}
    local test, expected = actor("ankle",.29,false,{writer=control}), actor("ankle",.29)
    local function compare_step(phase)
        local before = control.calls
        assert(test.step(phase,.42) == expected.step(phase,.42), phase)
        assert(control.calls == before + (phase=="reset" and 0 or 1))
    end
    for _,phase in ipairs({"stand","loop"}) do
        compare_step(phase)
        control.fail = "preflight"
        compare_step(phase)
        control.fail = nil
        compare_step(phase)
        compare_step("reset")
        -- 首笔之前抛错或状态不明也不能重试。逐项对比已提交的完整前缀和显式归还。
        for _,fault in ipairs({0,1,12,13,24,"unknown"}) do
            control.fail = fault
            expected.step(phase,.42)
            local before = control.calls
            local ok,err = pcall(test.step,phase,.42)
            assert(not ok and err == (fault=="unknown" and "Unknown proxy write status" or "setter failed"))
            local n = #expected.writes - 24 + (tonumber(fault) or 0)
            assert(control.calls==before+1 and #test.writes==n)
            assert(table.concat(test.writes)==table.concat(expected.writes,"",1,n))
            compare_step("reset")
            control.fail = nil
        end
    end
    test.current = false
    local calls = control.calls
    assert(test.tick()=="rebind" and control.calls==calls)
    print("PASS proxy writes, preflight fallback, no retry after errors and explicit reset")
end

-- 两边都要构造 SDK 输入，不能把替身本身的表分配算到求解器的复用比例中。
if arg[1]=="--allocation" then
    local function allocation(mode, phase, observe, batch, setup)
        local test = actor(mode,.29,observe,batch,setup)
        test.step(phase,.42)
        test.writes = nil
        for i=1,4 do assert(test.tick()=="applied") end
        collectgarbage("collect")
        local running = collectgarbage("isrunning")
        collectgarbage("stop")
        sdk_bytes = 0
        local before = collectgarbage("count")
        for i=1,64 do assert(test.tick()=="applied") end
        local bytes = (collectgarbage("count")-before)*1024/64
        if running then collectgarbage("restart") end
        local mock = sdk_bytes/64
        sdk_bytes = nil
        return bytes, mock
    end
    -- 替身 getter 直接返回已有表，只验批读没有增加逐帧分配，不推算实机节省。
    local direct = allocation("ankle","loop",false,{deny_hands=true},full_body)
    local batch = {}
    local grouped = allocation("ankle","loop",false,batch,full_body)
    print(("seated hands: direct %.0f, grouped %.0f B/tick"):format(direct,grouped))
    assert(batch.hand_calls==69 and grouped<=direct,"hand batch allocation grew")
    for _,mode in ipairs({"ankle","toe"}) do
        for _,phase in ipairs({"stand","loop"}) do
            local separate,a = allocation(mode,phase,true)
            local reused,b = allocation(mode,phase,false)
            print(("%s %s: independent %.0f, reused %.0f, SDK %.0f B/tick"):format(mode,phase,separate,reused,b))
            assert(a == b and a > 0 and reused >= b, "different SDK allocations")
            assert(reused-b < (separate-a)*.15, "unexpected solver allocation")
            -- 保留 test5 实测上限，防止 SDK 构造和求解开销同时增长。
            assert(reused <= (phase=="stand" and 4104 or 6864), "total allocation grew")
        end
    end
end
