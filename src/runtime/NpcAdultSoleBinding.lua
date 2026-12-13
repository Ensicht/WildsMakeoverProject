-- Render-only shoe orientation. The native Foot and IkLeg2 remain the drivers.
local Binding = {}

function Binding.new(sdk, read, root_transform, owns_joints, sole, profile)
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

    local function solve(shoe)
        local driven = rotation(read(shoe.ankle,"get_Rotation"))
        if not driven then return end
        if shoe.solve then return shoe.solve(driven) end
        local q = sole.local_heel(shoe.reference,driven)
        if q then return q.x,q.y,q.z,q.w end
    end

    local new_rotation = Quaternion.new
    local left,right = shoes[1],shoes[2]
    local function missing_pose(shoe)
        local current, reason = owns_joints(true, shoe)
        if not current then return reason or "rebind" end
        return "pending"
    end

    local function tick()
        local owned, reason = owns_joints(false)
        if not owned then return reason or "rebind" end
        -- 两侧都就绪才写入。中间值只保留在本次调用的局部变量中。
        local lx,ly,lz,lw = solve(left)
        if not lx then return missing_pose(left) end
        local rx,ry,rz,rw = solve(right)
        if not rx then return missing_pose(right) end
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
