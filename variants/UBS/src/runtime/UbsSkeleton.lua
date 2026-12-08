-- The outfit's ordinary skeleton is written by UBS. This adapter observes it
-- and can attach a WMP-derived resource for roles that need additional repair.
local prefix = "WildsMakeoverProject."
local VariantPass = require(prefix .. "VariantPass")
local FaceData = require(prefix .. "FaceData")
local RigResource = require(prefix .. "NpcNeckResource")
local FaceReceiver = require(prefix .. "NpcFaceReceiver")
local Expressions = require(prefix .. "UbsExpressions")
local HunterGate = require(prefix .. "UbsHunterFaceGate")
local SelectedOutfit = require(prefix .. "UbsSelectedOutfit")
local Module = {}

local function normalized(path)
    return tostring(path or ""):gsub("\\", "/"):gsub("^@", ""):lower():gsub("%.fbxskel%.7$", ".fbxskel")
end

function Module.path(data)
    local path = type(data) == "table" and data.FbxPath
    return RigResource.game_path(path, true)
end

function Module.matches(path, expected)
    return type(path) == "string" and type(expected) == "string"
        and normalized(path) == normalized(expected)
end

local function current_path(skeleton)
    local holder = skeleton:call("get_SkeletonResourceHandle")
    local path = holder and holder:call("get_ResourcePath")
    return path and tostring(path)
end

function Module.new(env)
    local resources = {}
    local stats = { observed = 0, pending = 0, repaired = 0, retained = 0, failed = 0,
        private_preserved = 0, foot_ik_yielded = 0 }
    local result = {
        name = "ubs",
        new_variant_pass = VariantPass.new,
        prepare_face = function(root, data, component, call)
            return FaceData.prepare(root, data, component, call, FaceReceiver)
        end,
        matches = Module.matches,
        resource_path = Module.path,
    }

    local selected = SelectedOutfit.new(env, function(...)
        if result.outfit_profile_changed then result.outfit_profile_changed(...) end
    end)
    result.outfit_profile = selected.get
    result.outfit_profile_observed = selected.available

    local checked, sees_cbs
    local rig_paths, paused_rigs = {}, {}
    local make_before, make_wrapper, templates_before, templates_wrapper
    local feet_before, feet_wrapper

    local function restore_actor_rigs()
        for actor, rig in pairs(paused_rigs) do
            if rawget(actor, "rr") == nil then actor.rr = rig end
            paused_rigs[actor] = nil
        end
    end

    local function skeleton_actor_id(actor)
        local name = rawget(actor, "name")
        -- 小型龙人的原生根节点可能没有 RetargetRig，仍会接收服装骨架。
        return rawget(actor, "go") and rawget(actor, "cs") and type(name) == "string"
            and name:match("^NPC%d+_%d+_%d+")
    end

    local function owned_skeleton_actor()
        local actor = HunterGate.find_upstream_actor(env.debug, skeleton_actor_id)
        if not actor then return end
        -- 同一实例也可能出现在外层更新回调。只询问最接近本次挂骨的实例一次。
        local owned, binding = result.owns_wyverian_rig(rawget(actor, "go"), skeleton_actor_id(actor))
        if owned then return actor, binding end
    end

    function result.record_wyverian_skeleton(entry, body, original, desired)
        -- 记录随现有角色登记释放。只有已提交的、从作者骨架派生的私有路径需要保留。
        local is_private = type(desired) == "string" and normalized(desired):match("^wmpskeleton/wmp_")
        local is_author = type(original) == "string"
            and (normalized(original):match("^bonesystem/") or normalized(original):match("^unibonesystem/"))
        entry.ubs_private_skeleton = is_private and is_author and type(body) == "string"
            and {body = body, original = original, desired = desired} or nil
    end

    local function keep_private_skeleton(actor, binding)
        local debug = env.debug
        if not debug or not debug.setlocal then return end
        local component = rawget(actor, "cs")
        local mounted = component and current_path(component)
        if not Module.matches(mounted, binding.desired) then return end
        local depth = 2
        while true do
            local frame = debug.getinfo(depth, "S")
            if not frame then return end
            local path = frame.source:gsub("\\", "/"):lower()
            if path == "@unifiedbonesystem.lua" or path:match("/unifiedbonesystem%.lua$") then
                local has_actor, body, requested, request_slot
                local index = 1
                while true do
                    local name, value = debug.getlocal(depth, index)
                    if not name then break end
                    if value == actor then has_actor = true end
                    if name == "body" then body = value end
                    if name == "skel" then requested, request_slot = value, index end
                    index = index + 1
                end
                if has_actor and request_slot then
                    -- 保留同套装已挂好的派生骨架，UBS 的显隐、表情及换装仍按原流程执行。
                    if body == binding.body and Module.matches(requested, binding.original)
                        and debug.setlocal(depth, request_slot, mounted) == "skel" then
                        selected.preserve(actor, binding.original, mounted)
                        stats.private_preserved = stats.private_preserved + 1
                    end
                    return
                end
            end
            depth = depth + 1
        end
    end

    local function preserve_wyverian_rig()
        if not result.owns_wyverian_rig or not env.re.on_application_entry then return end
        local ok, actor, binding = pcall(owned_skeleton_actor)
        if ok and actor then
            if binding then pcall(keep_private_skeleton, actor, binding) end
            -- Keep UBS's generic rig setter off this controller for the
            -- current update. Its skeleton, hiding and expression work continues.
            local rig = rawget(actor, "rr")
            if rig then paused_rigs[actor], actor.rr = rig, nil end
        end
    end

    local function restore_observer()
        restore_actor_rigs()
        selected.close()
        if checked then
            if make_wrapper and checked.make_rig == make_wrapper then checked.make_rig = make_before end
            if templates_wrapper and checked.templates_ready == templates_wrapper then checked.templates_ready = templates_before end
            if feet_wrapper and checked.foot_offsets == feet_wrapper then checked.foot_offsets = feet_before end
        end
        rig_paths, make_before, make_wrapper, templates_before, templates_wrapper = {}, nil, nil, nil, nil
        feet_before, feet_wrapper = nil, nil
    end

    local function observe_rigs(native)
        if type(native.make_rig) ~= "function" then return end
        local make = native.make_rig
        make_before = make
        make_wrapper = function(path, npc, ...)
            local generated, reason = make(path, npc, ...)
            if npc == true and type(path) == "string" and type(generated) == "string"
                and normalized(generated):gsub("%.retargetrig%.9$", ".retargetrig")
                    :match("^unibonesystem/rig/[%w_%.%-]+%.retargetrig$") then
                rig_paths[normalized(path)] = generated
            end
            -- Both a CBS-style source and an UBS-generated outfit skeleton
            -- reach this same rig setter.
            preserve_wyverian_rig()
            return generated, reason
        end
        native.make_rig = make_wrapper

        local templates = native.templates_ready
        if type(templates) == "function" then
            templates_before = templates
            templates_wrapper = function(...)
                local ready, reason = templates(...)
                -- UBS may choose its player rig without calling make_rig.
                if not ready then preserve_wyverian_rig() end
                return ready, reason
            end
            native.templates_ready = templates_wrapper
        end
    end
    local function observe_foot_ik(native)
        local offsets = native.foot_offsets
        if type(offsets) ~= "function" then return end
        feet_before = offsets
        feet_wrapper = function(...)
            -- UBS 只在装配时询问偏移。已有 WMP 龙人控制器归属的实例沿用 WMP 的腿脚校正。
            if result.owns_wyverian_rig then
                local ok, actor = pcall(owned_skeleton_actor)
                if ok and actor then
                    stats.foot_ik_yielded = stats.foot_ik_yielded + 1
                    return {}
                end
            end
            return offsets(...)
        end
        native.foot_offsets = feet_wrapper
    end

    local function provider()
        local native = env.ubs_native
        if type(native) ~= "table" or type(native.scan) ~= "function" then return nil, "ubs_native_unavailable" end
        if checked ~= native then
            local ok, present = pcall(function()
                return type(native.cbs_loaded) == "function" and native.cbs_loaded()
            end)
            if not ok then return nil, "ubs_provider_check_failed" end
            restore_observer()
            checked, sees_cbs = native, present == true
            if not sees_cbs then
                observe_rigs(native)
                observe_foot_ik(native)
            end
        end
        if sees_cbs then return nil, "old_bonesystem_loaded" end
        return native
    end

    local expressions = Expressions.new(env, provider, selected.scan)
    result.bind_npc_face = expressions.bind
    result.allow_result_face = expressions.allow_result_face
    result.configure_expressions = expressions.configure
    result.set_instance_enabled = expressions.set_instance_enabled
    if env.re.on_pre_application_entry then
        env.re.on_pre_application_entry("UpdateMotion", expressions.arbitrate)
        env.re.on_pre_application_entry("UpdateConstraintsEnd", expressions.update)
    end
    if env.re.on_application_entry then
        env.re.on_application_entry("UpdateMotion", restore_actor_rigs)
    end
    if env.re.on_script_reset then
        env.re.on_script_reset(function()
            expressions.close()
            restore_observer()
        end)
    end

    -- Resolve only a path generated by UBS for this source skeleton. The
    -- native transaction matches the resource pointer under the scene lock.
    function result.with_backend_rig(source, use)
        if not provider() then return nil end
        local path = rig_paths[normalized(source)]
        if not path then return nil end
        local resource = env.sdk.create_resource("via.motion.RetargetRigResource", path)
        if not resource then return nil end
        local ok, value = pcall(function() return use(resource:get_address()) end)
        resource:release()
        if not ok then error(value, 0) end
        return value
    end

    function result.dependency_issue()
        local _, reason = provider()
        return reason
    end

    function result.snapshot()
        local native, reason = provider()
        local view = { provider = "ubs", available = native ~= nil, reason = reason, expressions = expressions.snapshot() }
        for key, value in pairs(stats) do view[key] = value end
        return view
    end

    function result.apply_outfit(skeleton, data, original, fallback)
        local expected = Module.path(data)
        if data.Enable == false or data.FixBone == false then return true, "authored_skeleton_disabled" end
        if not expected then
            if data.ubs_selected then return true, "ubs_native_skeleton" end
            return false, "skeleton_path_unavailable"
        end
        local native, reason = provider()
        if not native then return false, reason end

        local current = current_path(skeleton)
        if Module.matches(current, expected) then
            if fallback or not Module.matches(expected, original) then stats.retained = stats.retained + 1
            else stats.observed = stats.observed + 1 end
            return true, "outfit_skeleton_ready"
        end
        if not fallback and not Module.matches(current, original) then
            stats.pending = stats.pending + 1
            return false, "waiting_for_ubs_outfit_skeleton"
        end
        -- The shared outfit resource is UBS's to set. Only already-derived WMP
        -- variants and the verified native Wyverian fallback enter this branch.
        if not normalized(expected):match("^wmpskeleton/wmp_") then return false, "unsupported_special_skeleton" end

        local resource = resources[expected]
        if not resource then
            local object = env.sdk.create_resource("via.motion.SkeletonResource", expected)
            if not object then return false, "wmp_skeleton_resource_unavailable" end
            local holder = object:create_holder_global("via.motion.SkeletonResourceHolder")
            if not holder then return false, "wmp_skeleton_holder_unavailable" end
            resource = { object = object, holder = holder }
            resources[expected] = resource
        end
        resource.holder:add_ref() -- The engine owns this reference after assignment.
        skeleton:call("set_SkeletonResourceHandle", resource.holder)
        if not Module.matches(current_path(skeleton), expected) then
            stats.failed = stats.failed + 1
            return false, "wmp_skeleton_readback_mismatch"
        end
        skeleton:call("applyCustomJoint")
        stats.repaired = stats.repaired + 1
        return true, "wmp_special_skeleton_applied"
    end

    -- 整套装备骨架由 UBS 安装；此处只核对已挂骨架，或接手 WMP 的私有派生资源。
    function result.initialize_skeleton(services)
        function result.apply_skeleton(_, _, skeleton, target, data, original, _, operation)
            local called, accepted, reason = services.measure_root(operation, result.apply_outfit,
                skeleton, data, original, target.wyverian_fallback ~= nil)
            return called and accepted == true, tostring(called and reason or accepted)
        end
    end

    return result
end

return Module
