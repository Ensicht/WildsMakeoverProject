-- Certify an already-bound human target without replacing its root again.
local Module = {}

local function copy(data)
    local result = {}
    for key, value in pairs(data) do result[key] = value end
    return result
end

local function construction_count(value)
    return type(value) == "number" and value >= 0 and value % 1 == 0
end

function Module.new(env)
    local function human_legs(root)
        local transform = env.transform(root)
        if not transform then return nil, "missing_transform" end
        for _, side in ipairs({ "L", "R" }) do
            local previous
            for _, suffix in ipairs({ "Thigh", "Knee", "Shin", "Foot", "Instep", "Toe" }) do
                local name = side .. "_" .. suffix
                local joint = env.joint(transform, name)
                if not joint or env.read(joint, "get_Valid") ~= true then
                    return nil, "invalid_human_joint:" .. name
                end
                if previous and env.read(env.read(joint, "get_Parent"), "get_Name") ~= previous then
                    return nil, "unexpected_human_parent:" .. name
                end
                previous = name
            end
        end
        for _, name in ipairs({ "COG", "Ground_Angle" }) do
            local joint = env.joint(transform, name)
            if not joint or env.read(joint, "get_Valid") ~= true then
                return nil, "invalid_ik_joint:" .. name
            end
        end
        return true
    end

    local function certificate(candidate, state, entry, data)
        if type(state) ~= "table" then return nil, "missing_state" end
        if not state.signature then return nil, "missing_signature" end
        if type(data) ~= "table" then return nil, "missing_data" end
        if data.FixBone == false then return nil, "fix_bone_disabled" end
        if not candidate or not candidate.obj or env.owner_valid(candidate, state, entry) ~= true then
            return nil, "invalid_owner"
        end
        local family = env.classify(candidate, state, entry)
        if not family or not family.ik_asset
            or (family.profile ~= "RYUJIN_NML" and family.profile ~= "RYUJIN_SML") then
            return nil, "unsupported_family"
        end
        -- A retained four-finger observation does not prove the original leg route.
        if family.leg_ok == true then return nil, "original_legs_present" end

        local current, target = state.resource_path, env.path(data)
        if type(current) ~= "string" or current == "" or type(target) ~= "string" or target == "" then
            return nil, "target_path_mismatch"
        end
        current, target = env.normalized(current), env.normalized(target)
        if type(current) ~= "string" or current == "" or type(target) ~= "string" or target == "" then
            return nil, "target_path_mismatch"
        end
        local selected, replacing_owned = data, false
        if current ~= target and env.owns_previous_bone
            and env.owns_previous_bone(candidate.obj, state, entry) == true then
            replacing_owned = true
        elseif current ~= target then
            local name = env.current_name(state.resource_path, family.profile)
            if type(name) ~= "string" or name == "" then return nil, "target_path_mismatch" end
            local reason
            selected, reason = env.select_neck(family.profile, candidate.obj, data, state, entry)
            if reason ~= "private_resource_retained" then
                return nil, reason or "private_resource_unconfirmed"
            end
            if type(selected) ~= "table" or selected.FixBone ~= false
                or env.normalized(env.path(selected)) ~= current then
                return nil, "private_resource_unconfirmed"
            end
        end

        local motion = state.motion
        if not motion or env.read(motion, "get_JointsConstructed") ~= true then
            return nil, "joints_not_constructed"
        end
        local before = env.read(motion, "get_SkeletonConstructCount")
        if not construction_count(before) then return nil, "construction_unavailable" end
        local valid, reason = human_legs(candidate.obj)
        if not valid then return nil, reason end

        -- Close the single topology sample with the live owner/construction tuple.
        if env.owner_valid(candidate, state, entry) ~= true then return nil, "invalid_owner" end
        if env.read(motion, "get_JointsConstructed") ~= true then return nil, "joints_not_constructed" end
        local after = env.read(motion, "get_SkeletonConstructCount")
        if not construction_count(after) or after ~= before then return nil, "construction_changed" end

        local root_data, repair_data = copy(selected), copy(selected)
        root_data.FixBone, repair_data.FixBone = replacing_owned, data.FixBone
        return { root_data = root_data, repair_data = repair_data, desired = current, profile = family.profile,
            private_resource = current ~= target and not replacing_owned },
            "target_helpers_resume"
    end

    return function(candidate, state, entry, data)
        local ok, plan, reason = pcall(certificate, candidate, state, entry, data)
        if not ok then return nil, plan end
        return plan, reason
    end
end

-- 普通作者骨架也能获得恢复凭证，但仍少了 WMP 的鞋底与接地骨。
-- 已校验过的私有骨架继续只恢复收尾，避免多写一次根骨架。
function Module.choose(data, resume, select_resource, ...)
    if not resume or not resume.private_resource then
        local selected, helpers = select_resource(data, resume ~= nil, ...)
        if selected ~= data or not resume then return selected, helpers or selected end
    end
    return resume.root_data, resume.repair_data
end

return Module
