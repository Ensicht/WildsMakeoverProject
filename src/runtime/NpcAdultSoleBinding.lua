-- Render-only shoe orientation. The native Foot and IkLeg2 remain the drivers.
local Binding = {}

-- 批读和批写只在本次挂接时准备。左右脚的数据表由当前角色独占。
-- 当前参考值随帧传入。两脚均能读取且求解成功后才允许写入。
local function prepare_pair(sdk, owner, left, right, access)
    if type(sdk.to_ptr) ~= "function" or not access
        or type(access.read_bind) ~= "function" or type(access.read) ~= "function"
        or type(access.rotate_bind) ~= "function" then return end
    local source = {sdk.to_ptr(left.ankle), sdk.to_ptr(right.ankle)}
    local target = {sdk.to_ptr(left.heel), sdk.to_ptr(right.heel)}
    local transform = sdk.to_ptr(owner)
    local a,b,c,d = {},{},{},{}
    local input, output = {a,b},{c,d}
    if access.read_bind(source, "RR", input, transform) ~= true then return end
    local write = access.rotate_bind(target, transform)
    if type(write) ~= "function" then return end

    local read = access.read
    local function sample()
        local ok, reason, at = read(source, "RR", input)
        if ok then return a,b end
        if (reason == "invoke" or reason == "nonfinite") and (at == 1 or at == 2) then
            return nil,nil,at == 1 and left or right
        end
    end
    local function submit(lx,ly,lz,lw,rx,ry,rz,rw)
        c.x,c.y,c.z,c.w = lx,ly,lz,lw
        d.x,d.y,d.z,d.w = rx,ry,rz,rw
        local done, stage = write(target, output)
        if done == true then return true end
        if done == false and stage == "preflight" then return false end
        -- setter 一旦开始，沿用原来的错误处理，不能在同一帧把左脚重复写一遍。
        error("Invoke threw an exception",0)
    end
    local drive
    if type(access.drive) == "function" then
        if access.actor and access.motion and access.sequence then
            local ok, update, checked = pcall(access.drive, target, transform, source,
                access.actor, access.motion, access.sequence)
            if ok and checked == true and type(update) == "function" then
                return sample, submit, nil, update
            end
        end
        local ok, update = pcall(access.drive, target, transform, source)
        if ok and type(update) == "function" then
            drive = function() return update(target, source, left.reference, right.reference) end
        end
    end
    return sample, submit, drive
end

function Binding.new(sdk, read, root_transform, owns_joints, sole, profile, access)
    local joint_type = assert(sdk.find_type_definition("via.Joint"))
    local set_rotation = assert(joint_type:get_method("set_LocalRotation(via.Quaternion)"))
    local function joint(name)
        return read(root_transform,"getJointByName(System.String)",name)
    end
    local function rotation(value)
        if not value then return end
        local norm = value.x^2+value.y^2+value.z^2+value.w^2
        if norm > 0 and norm < math.huge then return value end
    end
    local shoes = {}
    for _,side in ipairs({"L","R"}) do
        local ankle, heel = joint(side.."_Foot"),joint("WMP_"..side.."_SoleHeel")
        if not ankle or not heel then return end
        local parent = read(heel,"get_Parent")
        if not parent or ankle:get_address() ~= parent:get_address() then return end
        local rest = rotation(read(heel,"get_BaseLocalRotation"))
        if not rest then return end
        local reference = profile[side].foot
        shoes[#shoes+1] = {ankle=ankle,heel=heel,rest=rest,reference=reference,
            solve=sole.bind_heel and sole.bind_heel(reference)}
    end

    local function solve(shoe, value)
        local driven = rotation(value or read(shoe.ankle,"get_Rotation"))
        if not driven then return end
        if shoe.solve then return shoe.solve(driven) end
        local q = sole.local_heel(shoe.reference,driven)
        if q then return q.x,q.y,q.z,q.w end
    end

    local new_rotation = Quaternion.new
    local left,right = shoes[1],shoes[2]
    local ready, sample, submit, drive, checked_drive = pcall(prepare_pair, sdk, root_transform, left, right, access)
    if not ready then sample, submit = nil, nil end
    local function missing_pose(shoe)
        local current, reason = owns_joints(true, shoe)
        if not current then return reason or "rebind" end
        return "pending"
    end

    local function tick()
        -- 已核对当前归属的批次直接返回。接口缺失才回到原逐项路径，提交中断不重试。
        if checked_drive then
            local applied, detail = checked_drive(left.reference, right.reference)
            if applied == true then return "applied" end
            if applied == false then
                if detail == "retired" or detail == "rebind" then return detail end
                return missing_pose(detail == 1 and left or right)
            end
        end
        local owned, reason = owns_joints(false)
        if not owned then return reason or "rebind" end
        -- 两侧都就绪才写入。中间值只保留在本次调用的局部变量中。
        if drive then
            local applied, side = drive()
            if applied then return "applied" end
            if applied == false then return missing_pose(side == 1 and left or right) end
        end
        local a,b,missing
        if sample then
            a,b,missing = sample()
            if missing then return missing_pose(missing) end
        end
        local lx,ly,lz,lw = solve(left,a)
        if not lx then return missing_pose(left) end
        local rx,ry,rz,rw = solve(right,b)
        if not rx then return missing_pose(right) end
        if a and submit(lx,ly,lz,lw,rx,ry,rz,rw) then return "applied" end
        set_rotation:call(left.heel,new_rotation(lw,lx,ly,lz))
        set_rotation:call(right.heel,new_rotation(rw,rx,ry,rz))
        return "applied"
    end

    local function reset()
        if not owns_joints(true) then return end
        for _,shoe in ipairs(shoes) do
            local q=shoe.rest
            set_rotation:call(shoe.heel,new_rotation(q.w,q.x,q.y,q.z))
        end
    end

    return tick,reset
end

return Binding
