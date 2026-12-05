-- Age cores retain their native motion banks; only absent shoulder helpers are supplied.
local Module = {}

local function read(object, method, ...)
    if not object then return nil end
    local ok, value = pcall(object.call, object, method, ...)
    if ok then return value end
end

local function address(object)
    if not object then return nil end
    local ok, value = pcall(object.get_address, object)
    if ok and math.type(value) == "integer" and value > 0 then return value end
end

local function normalized(path)
    return tostring(path or ""):gsub("\\", "/"):lower():gsub("^@", ""):gsub("%.%d+$", "")
end

local function resource(skeleton)
    return normalized(read(read(skeleton, "get_SkeletonResourceHandle"), "get_ResourcePath"))
end

function Module.new(env)
    local helper = {}
    local metrics = { prepared = 0, applied = 0, skipped = 0, errors = 0, checks = 0, recent = {} }
    helper.metrics = metrics

    local function record(entry, status, detail)
        entry.human_aux_pending = nil
        entry.human_aux = { status = status, detail = tostring(detail or "") }
        metrics.recent[#metrics.recent + 1] = { npc_id = entry.npc_id, generation = env.scene(),
            status = status, detail = tostring(detail or "") }
        if #metrics.recent > 16 then table.remove(metrics.recent, 1) end
        local key = status == "applied" and "applied" or status == "error" and "errors" or "skipped"
        metrics[key] = metrics[key] + 1
    end

    local function joint(root, name)
        local transform = read(root, "get_Transform")
        local value = read(transform, "getJointByName(System.String)", name)
        return value and read(value, "get_Valid") == true and value or nil
    end

    function helper.prepare(candidate, state, entry, data, body_id)
        if not entry or entry.human_aux or not state or not env.enabled() or data.FixBone == false
            or entry.scene_generation ~= env.scene() or not env.registered(entry) then return nil end
        local root = candidate.obj
        if address(read(entry.character, "get_GameObject")) ~= address(root) then return nil end
        local profile_ok, profile = pcall(env.profile, entry)
        if not profile_ok then return nil end
        if profile ~= "child" and profile ~= "old" then return nil end
        local gender = type(body_id) == "string" and body_id:match("^ch0([23])_")
        gender = gender == "3" and 1 or gender == "2" and 0 or nil
        local desired = env.desired(data)
        if gender == nil or not desired or normalized(desired) == resource(state.custom_skeleton) then return nil end
        -- Eligibility is sampled on the original chain, before BoneSystem builds the author rig.
        if not joint(root, "L_UpperArm") or not joint(root, "R_UpperArm") then return nil end
        if joint(root, "L_Deltoid_HJ_00") and joint(root, "R_Deltoid_HJ_00") then return nil end
        local component = env.component(root, "via.motion.JointConstraints")
        local r, m, s, c = address(root), address(state.motion), address(state.custom_skeleton), address(component)
        if not r or not m or not s or not c or address(read(component, "get_GameObject")) ~= r then return nil end
        metrics.prepared = metrics.prepared + 1
        return { root = r, motion = m, skeleton = s, constraints = c, desired = normalized(desired),
            gender = gender, profile = profile, generation = env.scene(),
            checks = 0, next_check = 0 }
    end

    function helper.finish(plan, bone_ok, entry)
        if not plan or not bone_ok then return end
        entry.human_aux_pending = plan
        entry.human_aux = { status = "pending", detail = "waiting for author shoulder chain" }
    end

    function helper.update(entry, now)
        local plan = entry.human_aux_pending
        if not plan or not env.enabled() or now < plan.next_check then return end
        plan.checks = plan.checks + 1
        metrics.checks = metrics.checks + 1
        local ok, status, detail = pcall(function()
            -- A catalog reread does not revoke a bone replacement already committed on this owner.
            if plan.generation ~= env.scene() or entry.scene_generation ~= plan.generation
                or not env.registered(entry) or entry.player_character_rejected then
                return "skipped", "native lifetime changed"
            end
            if now - entry.last_seen > env.recent_window() then return "pending", "NPC update paused" end
            local root = read(entry.character, "get_GameObject")
            if address(root) ~= plan.root then return "skipped", "root identity changed" end
            local motion = env.component(root, "via.motion.Motion")
            local skeleton = env.component(root, "via.motion.CustomSkeleton")
            local component = env.component(root, "via.motion.JointConstraints")
            if address(motion) ~= plan.motion or address(skeleton) ~= plan.skeleton
                or address(component) ~= plan.constraints then return "skipped", "component identity changed" end
            for _, object in ipairs({ motion, skeleton, component }) do
                if address(read(object, "get_GameObject")) ~= plan.root then return "skipped", "component owner changed" end
            end
            if resource(skeleton) ~= plan.desired then return "skipped", "target resource changed" end
            if read(motion, "get_JointsConstructed") ~= true then return "pending", "joints not constructed" end
            if not joint(root, "L_Deltoid_HJ_00") or not joint(root, "R_Deltoid_HJ_00")
                or not joint(root, "R_Shoulder_HJ_00") or not joint(root, "L_UpperArm")
                or not joint(root, "R_UpperArm") or not joint(root, "R_Shoulder") then
                return "pending", "author shoulder helpers not available"
            end
            local count = read(component, "getLayerCount")
            if math.type(count) ~= "integer" or count < 1 or count >= 16 then return "error", "invalid constraint layer count" end
            -- The native append owns holder/layer references and preserves every existing layer.
            local result = env.append(plan.root, plan.constraints, count, plan.gender)
            if result == 2 or result == 21 then return "pending", "native scene/layer changed; retry" end
            if result ~= 0 then return "error", "native auxiliary guard=" .. tostring(result) end
            return "applied", plan.profile .. " native core retained; missing shoulder drivers supplied"
        end)
        if not ok then status, detail = "error", tostring(status) end
        if status == "pending" then
            plan.next_check = now + (plan.checks <= 12 and 0.05 or math.max(0.5, env.retry_interval()))
            entry.human_aux.detail = detail
        else
            record(entry, status, detail)
        end
    end

    return helper
end

return Module
