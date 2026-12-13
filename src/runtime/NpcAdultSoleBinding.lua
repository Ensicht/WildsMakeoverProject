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
        shoes[#shoes+1] = {ankle=ankle,heel=heel,rest=rest,reference=profile[side].foot}
    end

    local function missing_pose(shoe)
        local current, reason = owns_joints(true, shoe)
        if not current then return reason or "rebind" end
        return "pending"
    end

    local function tick()
        local owned, reason = owns_joints(false)
        if not owned then return reason or "rebind" end
        for _,shoe in ipairs(shoes) do
            local driven = rotation(read(shoe.ankle,"get_Rotation"))
            if not driven then return missing_pose(shoe) end
            local delta = sole.local_heel(shoe.reference,driven)
            if not delta then return "pending" end
            shoe.delta = delta
        end
        for _,shoe in ipairs(shoes) do
            local q=shoe.delta
            set_rotation:call(shoe.heel,Quaternion.new(q.w,q.x,q.y,q.z))
        end
        return "applied"
    end

    local function reset()
        if not owns_joints(true) then return end
        for _,shoe in ipairs(shoes) do
            local q=shoe.rest
            set_rotation:call(shoe.heel,Quaternion.new(q.w,q.x,q.y,q.z))
        end
    end

    return tick,reset
end

return Binding
