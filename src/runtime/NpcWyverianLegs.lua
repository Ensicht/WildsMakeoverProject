-- Reuse the existing nonhuman IK completion, without Lua-owned resource holders.
local Module = {}
local human_leg_profiles = {
    [0] = { "male", "art/model/character/ch04/2/00/90/ch04_200_9000.fbxskel" },
    [1] = { "female", "art/model/character/ch04/2/01/90/ch04_201_9000.fbxskel" },
}

local function normalized(path)
    if type(path) == "string" then return path:gsub("\\", "/"):lower():gsub("^@", ""):gsub("%.%d+$", "") end
end

local function path_of(rig, read, getter)
    return normalized(read(read(rig, getter), "get_ResourcePath"))
end

local function existing_profile(rig, sex, read)
    local profile = human_leg_profiles[sex]
    if not (profile and read(rig, "get_Enabled") == true and read(rig, "get_IkCalcType") == 3
            and read(rig, "get_LegJointCount") == 6) then return false end
    local minimum = read(rig, "get_EffectorMinLimitRate")
    return type(minimum) == "number" and minimum >= 0 and minimum <= 1.1920931e-7
        and path_of(rig, read, "get_RetargetRigAsset") == "motion/npc/decorate/retargetrig/_rig/npcrig_humadl_"
            .. profile[1] .. ".retargetrig"
        and path_of(rig, read, "get_SkeletonAsset") == profile[2]
end

function Module.sex(profile, body_id, npc_id)
    -- HugeBench needs stable foot targets even when its native ground IK is off.
    -- Ordinary small Wyverians retain their original work-motion retargeting.
    local huge_bench = profile == "RYUJIN_SML" and npc_id == "NPC201_00_035"
    if (profile ~= "RYUJIN_NML" and not huge_bench) or type(body_id) ~= "string" then return nil end
    local route = body_id:match("^ch0([23])_%d+_%d+$")
    if route then return tonumber(route) - 2 end
end

function Module.new(env)
    local native
    return function(root, sex, source_skeleton)
        local rig = env.component(root, "via.motion.RetargetRig")
        local address = env.address(rig)
        if not address then return "no_owned_rig" end
        if native == nil then
            native = env.load("wmp_resource_wyverian_legs") or false
        end
        if not native then return "native_unavailable" end
        local root_id = env.address(root)
        local result = native(0x42534638, root_id, address, sex, 0, 0, 0)
        -- A successful direct apply proves that both original native assets were empty.
        local native_empty = result == 0
        if result == 40 and env.with_backend_rig and source_skeleton then
            local handoff = env.with_backend_rig(source_skeleton, function(resource)
                return native(0x42534638, root_id, address, sex, resource, 0, 0)
            end)
            if handoff ~= nil then result = handoff end
        end
        if result == 0 then return "applied", address, native_empty end
        if result == 2 then return "scene_busy" end
        if result == 40 then
            if existing_profile(rig, sex, env.read) then return "existing_profile", address end
            return "occupied_profile"
        end
        return "native_" .. tostring(result)
    end
end

function Module.new_release(env)
    local native
    return function(root, expected, sex)
        local rig = env.component(root, "via.motion.RetargetRig")
        local address = env.address(rig)
        if not address then return "pending", "native_rig_component_pending" end
        if address ~= expected then return "ready" end
        if native == nil then native = env.load("wmp_resource_wyverian_legs_release") or false end
        if not native then return "failed", "native_rig_release_unavailable" end
        local result = native(0x42534638, env.address(root), address, sex, 0, 0, 0)
        if result == 0 then return "ready" end
        if result == 2 then return "pending", "native_rig_release_pending" end
        return "failed", result == 40 and "native_rig_resource_changed" or "native_rig_release_" .. tostring(result)
    end
end

function Module.contact_admitted(parts)
    for _, part in ipairs(parts) do
        if part.status == "applied" and part.adult_sole then return true end
    end
    return false
end

local function actor_height(transform, read, adaptive)
    local scale = read(transform, "get_Scale")
    local height = scale and scale.y
    if type(height) ~= "number" or not (height > 0 and height < math.huge) then return end
    if adaptive or (height >= 0.5 and height <= 3.0) then return height end
end

local fixed_support = "wildsmakeoverproject/constraints/wmpadultsupport"
local measured_support = "wmpskeleton/constraints/wmpadultsupport"
local before_late, after_late, last = 0, 1, 2 -- via.motion.ConstraintsUpdate
local support_readback_failed = 20 -- WMPAdultSupport native ABI

local function support_layer(constraints, read, index, asset, measured, verified)
    local layer = read(constraints, "getLayer(System.Int32)", index)
    local path = read(read(layer, "get_JointConstraintsAsset"), "get_ResourcePath")
    -- 每次仍读两层实际资源及控制状态。仅在原路径逐字相同时沿用上次的路径解析。
    if type(path) ~= "string" then return end
    if not verified or verified[index] ~= path then
        if normalized(path) ~= (measured and measured_support or fixed_support) .. asset then return end
        if verified then verified[index] = path end
    end
    if verified and verified.check and verified.check(layer) then return layer end
    if read(layer, "get_EnabledOverrideUpdateTiming") == true
        and read(layer, "get_Pause") == false and read(layer, "get_BlendRate") == 1 then
        return layer
    end
end

local function placement_metres(value)
    if type(value) == "table" then return value.metres end
    return value / 1000
end

local function owned_placement(constraints, first, mm, read, verified)
    local reset = support_layer(constraints, read, first, "reset.jcns", false, verified)
    if not reset or read(reset, "get_OverrideUpdateTiming") ~= before_late then return end
    local suffix = type(mm) == "table" and mm.suffix or ("place%02d.jcns"):format(mm)
    return support_layer(constraints, read, first + 1, suffix, type(mm) == "table", verified)
end

local function matches_offset(value, y)
    return value and math.abs(value.x) < 1e-5 and math.abs(value.y - y) < 1e-5
        and math.abs(value.z) < 1e-5
end

-- 接地高度和前后补偿必须由同一个 IkLeg2 写入。原版脚锁和其他作者的目标不属于 WMP。
-- LocalOffset 随角色转向，WorldOffset 仅供不含鞋形投影的旧贴地数据。
local local_offset, world_offset = 1, 2
local function controls_for(env, ik, read, lift, height, shifts)
    local mode = "FootPositionCtrl"
    local left, right = "LeftFootPos", "RightFootPos"
    -- IkLeg2 的局部偏移会跟随角色转向，不会再次乘角色缩放。左右脚的投影可以不同。
    local left_z = shifts and shifts.L * height or 0
    local right_z = shifts and shifts.R * height or 0
    local forward = left_z ~= 0 or right_z ~= 0
    local desired = forward and local_offset or world_offset
    local function matches(key, y, z)
        local value = read(ik, "get_" .. key)
        if key == mode then return value == y end
        return value and math.abs(value.x) < 1e-5 and math.abs(value.y - y) < 1e-5 and math.abs(value.z - z) < 1e-5
    end
    local function put(key, y, z)
        env.call(ik, "set_" .. key, key == mode and y or env.vector(0, y, z))
        return matches(key, y, z)
    end
    local function current()
        if env.check and env.check(ik, desired, lift, left_z, right_z) then return true end
        return matches(mode, desired) and matches(left, lift, left_z) and matches(right, lift, right_z)
    end
    local function release()
        -- 归还只限本次提交的成对值。其他控制器后来写入的目标原样保留。
        if not matches(left, lift, left_z) or not matches(right, lift, right_z) then return true end
        if matches(mode, desired) then
            if not put(mode, 0) then return false end
        elseif not matches(mode, 0) then
            return true
        end
        local reset = put(right, 0, 0)
        return put(left, 0, 0) and reset
    end
    local function apply()
        if not matches(mode, 0) or not matches(left, 0, 0) or not matches(right, 0, 0) then return false end
        if put(left, lift, left_z) and put(right, lift, right_z) and put(mode, desired) and current() then return true end
        if matches(mode, 0) then
            if matches(right, lift, right_z) then put(right, 0, 0) end
            if matches(left, lift, left_z) then put(left, 0, 0) end
        end
        return false
    end
    -- 相同对象在换装、延后应用身高时会保留原有的落脚控制器。
    -- 始终由未缩放的尺寸重算，避免连续换装时把偏移反复相乘。
    local function change(to, scale, y)
        if desired == to and scale == height then return current() end
        if not current() or not release() then return false end
        local prev, old_scale, old_y, a, b = desired, height, lift, left_z, right_z
        desired, height, lift = to, scale, y
        left_z = to == local_offset and shifts.L * scale or 0
        right_z = to == local_offset and shifts.R * scale or 0
        if apply() then return true end
        desired, height, lift, left_z, right_z = prev, old_scale, old_y, a, b
        apply()
        return false
    end
    local function toggle(enable)
        return change(enable and local_offset or world_offset, height, lift)
    end
    local function resize(scale, y)
        return change(desired, scale, y)
    end
    return current, apply, release, forward and toggle or nil, resize
end

local function coherent_placement(env, root, transform, ik, constraints, first, mm, height, place, read, shifts)
    if not env.vector then return end
    local root_id, ik_id = env.address(root), env.address(ik)
    local constraints_id, layer_id = env.address(constraints), env.address(place)
    local reset_id = env.address(read(constraints, "getLayer(System.Int32)", first))
    if not (root_id and ik_id and constraints_id and layer_id and reset_id) then return end
    if env.address(read(ik, "get_GameObject")) ~= root_id then return end
    local lift = placement_metres(mm) * height
    local timing = "get_OverrideUpdateTiming"
    local set_timing = "set_OverrideUpdateTiming(via.motion.ConstraintsUpdate)"
    local current_targets, apply_targets, restore_targets, toggle, resize = controls_for(env, ik, read, lift, height, shifts)

    local verified = {check=env.check}
    local function owned_layer(current_root)
        if env.address(current_root) ~= root_id
            or env.address(env.component(current_root, "via.motion.JointConstraints")) ~= constraints_id then return end
        local current = owned_placement(constraints, first, mm, read, verified)
        if env.address(current) == layer_id then return current end
    end

    local function same_ik(current_root)
        return env.address(env.component(current_root, "via.motion.IkLeg2")) == ik_id
    end

    local function restore(current_root)
        local current = owned_layer(current_root)
        if not current then return false end
        local phase = read(current, timing)
        if phase == before_late then
            env.call(current, set_timing, after_late)
            if read(current, timing) ~= after_late then return false end
        elseif phase ~= after_late then
            return false
        end
        return not same_ik(current_root) or restore_targets()
    end

    local function release(current_root)
        local current = owned_layer(current_root)
        if not current or not restore(current_root) then return false end
        local reset = read(constraints, "getLayer(System.Int32)", first)
        if env.address(reset) ~= reset_id or not owned_layer(current_root) then return false end
        -- 只有仍处于末尾的两个 WMP 私有层可一起移除，不能丢弃后来加上的层。
        if read(constraints, "getLayerCount") == first + 2 then
            env.call(constraints, "setLayerCount(System.Int32)", first)
            if read(constraints, "getLayerCount") == first then return true end
            current = owned_layer(current_root)
            reset = read(constraints, "getLayer(System.Int32)", first)
            if not current or env.address(reset) ~= reset_id then return false end
        end
        env.call(current, "set_Pause", true)
        env.call(reset, "set_Pause", true)
        return read(current, "get_Pause") == true and read(reset, "get_Pause") == true
    end

    local binding = {
        restore = restore, release = release,
        curve = type(mm) == "table" and mm.token or mm, projection = shifts,
        forward = toggle and function(current_root, enabled)
            return owned_layer(current_root) and same_ik(current_root) and toggle(enabled)
        end,
        current = function(current_root, synchronize)
            local current = owned_layer(current_root)
            if not current or read(current, timing) ~= before_late
                or not same_ik(current_root) or not current_targets() then return false end
            local scale = actor_height(transform, read, type(mm) == "table")
            if scale == height then return true end
            if not scale or not synchronize or not resize(scale, placement_metres(mm) * scale) then
                return false
            end
            height = scale
            return true
        end,
    }

    local phase = read(place, timing)
    if phase == after_late then
        if not apply_targets() then return end
        env.call(place, set_timing, before_late)
        local recorded = read(place, timing)
        if recorded ~= before_late then
            if restore(root) then return end
            -- Keep both inputs together if an active layer cannot be read back
            -- or restored yet. The actor's existing ownership check can retry.
            return binding
        end
    elseif phase == before_late then
        if not current_targets() and not apply_targets() then return end
    else
        return
    end

    return binding
end

local function placement_timing(constraints, first, mm, read, call, can_retime)
    local place = owned_placement(constraints, first, mm, read)
    if not place then return end

    local timing = read(place, "get_OverrideUpdateTiming")
    if timing == last and can_retime then
        call(place, "set_OverrideUpdateTiming(via.motion.ConstraintsUpdate)", after_late)
        place = owned_placement(constraints, first, mm, read)
        timing = read(place, "get_OverrideUpdateTiming")
    end
    if timing == after_late then return "after_late_update", place end
    if timing == last and can_retime then return "last" end
end

function Module.new_support(env)
    local native
    return function(root, transform, ik, read, measured, shifts, previous)
        local adaptive = measured ~= nil
        local height = actor_height(transform, read, adaptive)
        if not height then return "unavailable_scale" end
        if read(ik, "get_EnableGroundAdjust") ~= true then return "ground_adjust_disabled" end
        local constraints = env.component(root, "via.motion.JointConstraints")
        local count = read(constraints, "getLayerCount")
        if type(count) ~= "number" or count % 1 ~= 0 or count < 0 or count > 16 then
            return "constraints_unavailable"
        end
        local root_id, component_id = env.address(root), env.address(constraints)
        if not root_id or not component_id then return "constraints_unavailable" end
        local mm = adaptive and env.prepare_placement(measured) or nil
        if adaptive and not mm then return "sole_resource_unavailable" end
        if not adaptive then mm = math.floor(math.min(48, 50 / height) + 0.5) end
        local lift = placement_metres(mm) * height
        -- 换装或装备几何晚到时，旧接地点仍可能挂在同一实例上。
        -- 先核对本次绑定，目标一致可以直接复用，不碰原生或其他部件后来写入的值。
        if previous and previous.current(root, true) then
            local prior = previous.projection
            if previous.curve == (adaptive and mm.token or mm)
                and (prior == shifts or (prior and shifts and prior.L == shifts.L and prior.R == shifts.R)) then
                return "post_solve", lift, "before_late_update_with_targets", previous
            end
            if previous.release(root) then
                count = read(constraints, "getLayerCount")
                if type(count) ~= "number" then return "constraints_unavailable" end
            end
        end
        -- The pair/targets can survive a session cache refresh for this actor.
        if count >= 2 then
            local existing = owned_placement(constraints, count - 2, mm, read)
            if existing and read(existing, "get_OverrideUpdateTiming") == before_late then
                local binding = coherent_placement(env, root, transform, ik, constraints, count - 2, mm, height, existing, read, shifts)
                if binding then return "post_solve", lift, "before_late_update_with_targets", binding end
                env.call(existing, "set_OverrideUpdateTiming(via.motion.ConstraintsUpdate)", after_late)
                if read(existing, "get_OverrideUpdateTiming") == after_late then
                    return "post_solve", lift, "after_late_update"
                end
            end
        end
        if read(ik, "get_FootPositionCtrl") ~= 0 then return "native_offset_in_use" end
        if native == nil then native = env.load("wmp_adult_support_apply") or false end
        if not native then return "native_unavailable" end
        local token = adaptive and mm.token or mm
        local result = native(0x42534638, root_id, component_id, count, token, adaptive and 1 or 0, 0)
        if result == 0 or result == support_readback_failed then
            local current_count = read(constraints, "getLayerCount")
            local first
            if result == 0 and type(current_count) == "number" and current_count >= count + 2
                and current_count <= 16 then
                first = count
            elseif current_count == count and count >= 2 then
                first = count - 2
            end
            -- Native Applied can also mean that an older Last pair was reused.
            -- Inspect the pair it owns and confirm the timing after any write.
            local timing, place
            if first then timing, place = placement_timing(constraints, first, mm, read, env.call, result == 0) end
            if place then
                local binding = coherent_placement(env, root, transform, ik, constraints, first, mm, height, place, read, shifts)
                if binding then return "post_solve", lift, "before_late_update_with_targets", binding end
            end
            if result == 0 or timing then
                return "post_solve", lift, timing or "unverified"
            end
        end
        if result == 2 then return "scene_busy" end
        return "native_" .. tostring(result)
    end
end

-- The same adult rig uses the same lift at a given actor scale.
function Module.sole_contact(transform, ik, read, call, vector)
    local height = actor_height(transform, read)
    if not height then return "unavailable_scale" end
    if read(ik, "get_EnableGroundAdjust") ~= true then return "ground_adjust_disabled" end

    local left, right = "LeftFootPos", "RightFootPos"
    local mode = "FootPositionCtrl"
    local lift = math.min(0.048 * height, 0.05)
    local before = read(ik, "get_" .. mode)
    if before == 2 and matches_offset(read(ik, "get_" .. left), lift)
        and matches_offset(read(ik, "get_" .. right), lift) then return "existing", lift end
    if before ~= 0 or not matches_offset(read(ik, "get_" .. left), 0)
        or not matches_offset(read(ik, "get_" .. right), 0) then return "native_offset_in_use" end

    -- None -> WorldOffset. Commit only after both component-local inputs are set.
    local offset = vector(0, lift, 0)
    if call(ik, "set_" .. left, offset) and call(ik, "set_" .. right, offset)
        and call(ik, "set_" .. mode, 2) and read(ik, "get_" .. mode) == 2
        and matches_offset(read(ik, "get_" .. left), lift) and matches_offset(read(ik, "get_" .. right), lift) then
        return "applied", lift
    end
    local zero = vector(0, 0, 0)
    call(ik, "set_" .. mode, 0)
    call(ik, "set_" .. right, zero)
    call(ik, "set_" .. left, zero)
    return "setter_failed"
end

return Module
