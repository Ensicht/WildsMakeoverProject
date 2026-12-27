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

function Module.new(env)
    local resources, authored_derivatives = {}, {}
    local holder_type, resource_cell

    local function resolve_resource_layout()
        if holder_type then return true end
        local find = env.sdk.find_type_definition
        if not find then return false end
        local holder = find("via.motion.SkeletonResourceHolder")
        local base = holder and holder:get_parent_type()
        if not base or base:get_full_name() ~= "via.ResourceHolder" then return false end
        local size = holder:get_size()
        if math.type(size) ~= "integer" or size <= 8 or size ~= base:get_size() then return false end
        holder_type, resource_cell = holder, size - 8
        return true
    end

    local function holder_resource(holder)
        -- REF 按类型定义的身份比较。布局已在首次解析时核对，新建持有器时
        -- 反查完整类名可能抛错，且相同名称无法证明是同一个类型。
        if not holder or not holder_type or holder:get_type_definition() ~= holder_type then return nil end
        local address = holder:read_qword(resource_cell)
        return math.type(address) == "integer" and address > 0 and address or nil
    end

    local function current_resource(skeleton)
        return holder_resource(skeleton:call("get_SkeletonResourceHandle"))
    end

    local function resource_for(path)
        if type(path) ~= "string" or path == "" then return nil end
        local key = normalized(path)
        local known = resources[key]
        if known then return known end
        local object = env.sdk.create_resource("via.motion.SkeletonResource", path)
        local address = object and object:get_address()
        if not address or address == 0 then return nil end
        local entry = {object = object, address = address, path = path}
        resources[key] = entry
        return entry
    end
    local stats = { observed = 0, pending = 0, repaired = 0, retained = 0, failed = 0,
        private_preserved = 0, foot_ik_yielded = 0, foot_ik_refreshed = 0 }
    local result = {
        name = "ubs",
        new_variant_pass = VariantPass.new,
        prepare_face = function(root, data, component, call)
            return FaceData.prepare(root, data, component, call, FaceReceiver)
        end,
        matches = Module.matches,
        resource_path = Module.path,
    }

    -- Shared readiness and reload consumers use the same resource witness
    -- as the assignment, including before the private path getter settles.
    function result.skeleton_path(skeleton)
        local holder = skeleton and skeleton:call("get_SkeletonResourceHandle")
        if not holder then return nil end
        if resolve_resource_layout() then
            local mounted = holder_resource(holder)
            for _, resource in pairs(resources) do
                if resource.holder and mounted == resource.address then return resource.path end
            end
        end
        return holder:call("get_ResourcePath")
    end

    local function keep_stock_skeleton(actor, component)
        local api = env.WildsMakeoverProject
        if not result.owns_wyverian_rig or not api or not api.owns_npc_outfit
            or not actor.go or not actor.root or not actor.cs or not component
            or actor.cs:get_address() ~= component:get_address() then return false end
        local owned, binding = result.owns_wyverian_rig(actor.go, actor.name)
        if not owned or not binding or not binding.stock_body or not api.owns_npc_outfit(actor.go, binding.stock_body) then
            return false
        end
        local chest = actor.root:call("getPartsObject", 3471977595)
        -- 仅保留本次按装备槽确认的胸甲及其私有骨架。外观作者可以改对象名。
        if not binding.stock_chest or not chest or chest:get_address() ~= binding.stock_chest then return false end
        local known = resources[normalized(binding.desired)]
        return known and known.holder and resolve_resource_layout() and current_resource(component) == known.address
    end

    local selected = SelectedOutfit.new(env, function(...)
        if result.outfit_profile_changed then result.outfit_profile_changed(...) end
    end, keep_stock_skeleton)
    result.npc_bones_enabled = selected.npc_bones_enabled
    result.outfit_profile = selected.get
    result.outfit_profile_observed = selected.available
    result.refresh_outfit = selected.refresh
    result.outfit_refresh_ready = selected.refresh_ready

    function result.native_outfit_readback(root, chest, skeleton)
        local expected = selected.native_outfit_source(root, chest, skeleton)
        if not expected then return end
        local derived = resolve_resource_layout() and authored_derivatives[current_resource(skeleton)]
        if derived and Module.matches(derived.source, expected) then return derived.path, true end
        local actual = result.skeleton_path(skeleton)
        if Module.matches(actual, expected) then return actual, false end
    end

    local checked, sees_cbs, stopped
    local rig_paths, paused_rigs = {}, {}
    local make_before, make_wrapper, templates_before, templates_wrapper
    local feet_before, feet_wrapper

    -- applyCustomJoint 的当帧仍使用旧关节。等下次动作更新时让 UBS 自行取得
    -- 新重心和足关节，保留服装偏移及上一帧解算结果。只处理实际换骨的角色。
    local pending_feet
    local function mark_feet(root, skeleton)
        local actor = selected.original(root)
        if not actor or not actor.cs or type(actor.feet) ~= "table"
            or actor.cs:get_address() ~= skeleton:get_address() then return end
        pending_feet = pending_feet or {}
        pending_feet[actor] = {cs=actor.cs, offsets=actor.feet, joints=actor.feet_j, generation=actor.ngen}
    end

    local function restore_actor_rigs()
        if pending_feet then
            for actor, old in pairs(pending_feet) do
                if actor.cs == old.cs and actor.ngen == old.generation and actor.feet == old.offsets
                    and (not old.joints or actor.feet_j == old.joints) and type(actor.feet_j) == "table" then
                    actor.feet_j = nil
                    stats.foot_ik_refreshed = stats.foot_ik_refreshed + 1
                end
            end
            pending_feet = nil
        end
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

    function result.record_wyverian_skeleton(entry, body, original, desired, stock_body, chest)
        -- 记录随现有角色登记释放。已提交的 WMP 私有骨架可在同一套装的作者更新中保留。
        local is_private = type(desired) == "string" and normalized(desired):match("^wmpskeleton/wmp_")
        local is_author = type(original) == "string"
            and (normalized(original):match("^bonesystem/") or normalized(original):match("^unibonesystem/"))
        local stock_chest = stock_body and chest and chest:get_address()
        entry.ubs_private_skeleton = is_private and (is_author or stock_body) and type(body) == "string"
            and {body=body, original=original, desired=desired, stock_body=stock_body, stock_chest=stock_chest} or nil
    end

    local function keep_private_skeleton(actor, binding)
        local debug = env.debug
        if not debug or not debug.setlocal then return end
        local component = rawget(actor, "cs")
        local mounted = binding.desired
        local known = resources[normalized(mounted)]
        if not component or not known or not known.holder or current_resource(component) ~= known.address then return end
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
            if binding and not binding.stock_body then pcall(keep_private_skeleton, actor, binding) end
            -- Keep UBS's generic rig setter off this controller for the
            -- current update. Its skeleton, hiding and expression work continues.
            local rig = rawget(actor, "rr")
            if rig then paused_rigs[actor], actor.rr = rig, nil end
        end
    end

    local function restore_observer()
        pending_feet = nil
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
        if stopped then return nil, "uninstall_pending" end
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
    function result.stop_for_uninstall()
        if stopped then return end
        -- Restore the author's callbacks even if the last expression release fails.
        local ok, failure = pcall(expressions.close)
        stopped = true
        restore_observer()
        if not ok then error(failure, 0) end
    end
    if env.re.on_script_reset then
        env.re.on_script_reset(function()
            if stopped then return end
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
        if result.npc_bones_enabled then view.npc_bones_enabled = result.npc_bones_enabled() end
        for key, value in pairs(stats) do view[key] = value end
        return view
    end


    -- 上一轮已经确认还在等作者骨架。只有同一目标、构造签名和底层资源都不变时，
    -- 才复用这次等待结论。拿不到地址或接管状态变化，立即走完整装配。
    function result.waiting_on_outfit(entry, state, original, target, data)
        local wait = entry.outfit_wait
        if not wait or wait.key ~= entry.pending_key or wait.signature ~= state.signature
            or wait.path ~= original or not data or data.Enable == false or data.FixBone == false
            or target.stock_fallback ~= nil or target.wyverian_fallback ~= nil then return false end
        local ok, mounted = pcall(current_resource, state.custom_skeleton)
        if ok and mounted == wait.address then return "waiting_for_ubs_outfit_skeleton" end
    end

    function result.apply_outfit(skeleton, data, original, fallback, entry)
        local expected = Module.path(data)
        if data.Enable == false or data.FixBone == false then return true, "authored_skeleton_disabled" end
        if not expected then
            if data.ubs_selected then return true, "ubs_native_skeleton" end
            return false, "skeleton_path_unavailable"
        end
        local native, reason = provider()
        if not native then return false, reason end

        if not normalized(expected):match("^wmpskeleton/wmp_") then
            -- 普通服装骨架仍由 UBS 自己挂载和管理。
            local holder = skeleton:call("get_SkeletonResourceHandle")
            local current = holder and holder:call("get_ResourcePath")
            if Module.matches(current, expected) then
                if fallback or not Module.matches(expected, original) then stats.retained = stats.retained + 1
                else stats.observed = stats.observed + 1 end
                return true, "outfit_skeleton_ready"
            end
            if not fallback and not Module.matches(current, original) then
                stats.pending = stats.pending + 1
                return false, "waiting_for_ubs_outfit_skeleton"
            end
            return false, "unsupported_special_skeleton"
        end

        -- Getter 会新建 holder 包装。比较底层资源身份，避免挂骨后读取未稳定的路径。
        if not resolve_resource_layout() then return false, "wmp_skeleton_holder_layout_unavailable" end
        local mounted = current_resource(skeleton)
        local resource = resources[normalized(expected)]
        if resource and resource.holder and mounted == resource.address then
            stats.retained = stats.retained + 1
            return true, "outfit_skeleton_ready"
        end
        if not fallback then
            local source = resource_for(original)
            if not source or mounted ~= source.address then
                if entry and entry.pending_key and entry.readiness_signature and source and mounted and mounted ~= 0 then
                    entry.outfit_wait = {key=entry.pending_key, signature=entry.readiness_signature,
                        address=mounted, path=original}
                end
                stats.pending = stats.pending + 1
                return false, "waiting_for_ubs_outfit_skeleton"
            end
        end
        resource = resource or resource_for(expected)
        if not resource then return false, "wmp_skeleton_resource_unavailable" end
        if not resource.holder then
            local holder = resource.object:create_holder_global("via.motion.SkeletonResourceHolder")
            if holder_resource(holder) ~= resource.address then return false, "wmp_skeleton_holder_unavailable" end
            resource.holder = holder
        end
        resource.holder:add_ref() -- The engine owns this reference after assignment.
        skeleton:call("set_SkeletonResourceHandle", resource.holder)
        if current_resource(skeleton) ~= resource.address then
            stats.failed = stats.failed + 1
            return false, "wmp_skeleton_readback_mismatch"
        end
        skeleton:call("applyCustomJoint")
        -- 派生资源只有从实际已挂载的作者资源提交成功后才记录来源。
        if not fallback then authored_derivatives[resource.address] = {path=resource.path, source=original} end
        stats.repaired = stats.repaired + 1
        return true, "wmp_special_skeleton_applied"
    end

    local function original_path(path)
        local key = normalized(path)
        return type(path) == "string" and path ~= "" and not key:match("^bonesystem/")
            and not key:match("^unibonesystem/") and not key:match("^wmpskeleton/")
    end

    local function original_resource(kind, path)
        local object = env.sdk.create_resource("via.motion." .. kind .. "Resource", path)
        local holder = object and object:create_holder_global("via.motion." .. kind .. "ResourceHolder")
        if not holder or not Module.matches(holder:call("get_ResourcePath"), path) then return nil end
        holder:add_ref()
        return {object=object, holder=holder, path=path}
    end

    local function native_empty_rig(rig)
        local ok, empty = pcall(function()
            return rig:call("get_RetargetRigAsset") == nil and rig:call("get_SkeletonAsset") == nil
                and rig:call("get_IkCalcType") == 0 and rig:call("get_LegJointCount") == 0
        end)
        return ok and empty
    end

    local function original_skeleton_matches(skeleton, source)
        local holder = skeleton:call("get_SkeletonResourceHandle")
        if not holder then return false end
        if resolve_resource_layout() then
            local expected = holder_resource(source.bone.holder)
            if expected and holder_resource(holder) == expected then return true end
        end
        return Module.matches(holder:call("get_ResourcePath"), source.path)
    end

    local function original_rig_matches(rig, source)
        if not rig then return true end
        if source.rig_empty then return native_empty_rig(rig) end
        local holder = source.rig and rig:call("get_RetargetRigAsset")
        return holder and Module.matches(holder:call("get_ResourcePath"), source.rig.path)
    end

    -- 整套装备骨架由 UBS 安装；此处只核对已挂骨架，或接手 WMP 的私有派生资源。
    function result.initialize_skeleton(services)
        function result.capture_original(root, motion, skeleton, first_mount)
            local actor = selected.original(root)
            local component = services.get_component(root, "via.motion.RetargetRig")
            local rig_id = component and component:get_address()
            local bone_path, rig_path, region, pose_rate
            if actor and original_path(actor.own_skel)
                and tostring(actor.name):match("^NPC%d%d%d_%d%d_%d%d%d")
                and actor.cs and actor.cs:get_address() == skeleton:get_address() then
                local actor_rig = actor.rr or paused_rigs[actor]
                if rig_id ~= (actor_rig and actor_rig:get_address()) then return nil, "native_rig_component_pending" end
                bone_path, rig_path, region = actor.own_skel, actor.own_rig, actor.region
                pose_rate = actor.pose and actor.pose[2]
            elseif first_mount then
                local live_motion = services.get_component(root, "via.motion.Motion")
                local live_bone = services.get_component(root, "via.motion.CustomSkeleton")
                if not tostring(root:call("get_Name")):match("^NPC%d%d%d_%d%d_%d%d%d")
                    or not live_motion or live_motion:get_address() ~= motion:get_address()
                    or not live_bone or live_bone:get_address() ~= skeleton:get_address() then
                    return nil, "restore_baseline_unavailable"
                end
                -- 场景重建后的首次挂骨可能先于 UBS 登记。只此时读取同根的原版骨架。
                bone_path = result.skeleton_path(live_bone)
                if not normalized(bone_path):gsub("^natives/stm/", ""):match("^art/model/character/.+%.fbxskel$") then
                    return nil, "restore_baseline_unavailable"
                end
                local holder = component and component:call("get_RetargetRigAsset")
                rig_path = holder and holder:call("get_ResourcePath")
                if holder and not normalized(rig_path):gsub("^natives/stm/", ""):match("^motion/.+%.retargetrig%.?%d*$") then
                    return nil, "restore_rig_baseline_unavailable"
                end
                region = services.get_component(root, "app.CharacterEditRegion")
            else
                return nil, "restore_baseline_unavailable"
            end
            -- 原版 NPC 可以有 RetargetRig 组件但不分配资源。
            local empty = component and not rig_path and native_empty_rig(component)
            if component and not empty and not original_path(rig_path) then
                return nil, "restore_rig_baseline_unavailable"
            end
            local resource = original_resource("Skeleton", bone_path)
            if not resource then return nil, "native_bone_resource_pending" end
            local rig = component and not empty and original_resource("RetargetRig", rig_path) or nil
            if component and not rig and not empty then return nil, "native_rig_resource_pending" end
            local layer = region and region:get_field("_SequentialPoseBlendLayer")
            return {root=root:get_address(), motion=motion:get_address(), skeleton=skeleton:get_address(),
                rig_id=rig_id, bone=resource, path=resource.path, rig=rig, rig_empty=empty or nil,
                pose_rate=pose_rate or layer and layer:call("get_BlendRate")}
        end

        function result.prepare_stock(root, motion, skeleton, source, entry, body)
            if root:get_address() ~= source.root or motion:get_address() ~= source.motion
                or skeleton:get_address() ~= source.skeleton then return "failed", "bone_components_changed" end
            local rig = services.get_component(root, "via.motion.RetargetRig")
            if (rig and rig:get_address() or nil) ~= source.rig_id then
                return "failed", "native_rig_components_changed"
            end
            if rig and not source.rig and not source.rig_empty then return "failed", "restore_rig_baseline_unavailable" end
            if source.rig_empty and not original_rig_matches(rig, source) then
                return "failed", "native_rig_readback_mismatch"
            end
            local region = services.get_component(root, "app.CharacterEditRegion")
            local layer = region and region:get_field("_SequentialPoseBlendLayer")
            if not entry.stock_prepared then
                if rig and source.rig then
                    source.rig.holder:add_ref()
                    rig:call("set_RetargetRigAsset", source.rig.holder)
                end
                if layer and source.pose_rate ~= nil then layer:call("set_BlendRate", source.pose_rate) end
                local cleared, reason = selected.restored(root, source, body)
                if not cleared then return "failed", reason end
                entry.stock_prepared = true
            end
            if not original_rig_matches(rig, source) then return "failed", "native_rig_readback_mismatch" end
            if layer and source.pose_rate ~= nil and layer:call("get_BlendRate") ~= source.pose_rate then
                return "failed", "native_pose_readback_mismatch"
            end
            if selected.restore_pending(root) then return "pending", "waiting_for_native_pose_cleanup" end
            return "ready", "native_motion_ready"
        end

        function result.restore_original(root, motion, skeleton, source, task, original_input_current)
            if root:get_address() ~= source.root or motion:get_address() ~= source.motion
                or skeleton:get_address() ~= source.skeleton then return "failed", "bone_components_changed" end
            local rig = services.get_component(root, "via.motion.RetargetRig")
            if (rig and rig:get_address()) ~= source.rig_id then return "failed", "rig_component_changed" end
            if rig and not source.rig and not source.rig_empty then return "failed", "restore_rig_baseline_unavailable" end
            if source.rig_empty and not original_rig_matches(rig, source) then
                return "failed", "native_rig_readback_mismatch"
            end
            if not task.backend_restore_epoch then
                local epoch = motion:call("get_SkeletonConstructCount")
                if type(epoch) ~= "number" then return "failed", "native_bone_epoch_unavailable" end
                if not original_skeleton_matches(skeleton, source) then
                    source.bone.holder:add_ref()
                    skeleton:call("set_SkeletonResourceHandle", source.bone.holder)
                end
                if rig and source.rig then
                    source.rig.holder:add_ref()
                    rig:call("set_RetargetRigAsset", source.rig.holder)
                end
                local region = services.get_component(root, "app.CharacterEditRegion")
                local layer = region and region:get_field("_SequentialPoseBlendLayer")
                if layer and source.pose_rate ~= nil then layer:call("set_BlendRate", source.pose_rate) end
                local cleared, reason = selected.restored(root, source, nil, original_input_current)
                if not cleared then return "failed", reason end
                task.backend_restore_epoch = epoch
                skeleton:call("applyCustomJoint")
                return "pending", "waiting_for_native_joint_construction"
            end
            local epoch = motion:call("get_SkeletonConstructCount")
            if type(epoch) ~= "number" or epoch == task.backend_restore_epoch
                or motion:call("get_JointsConstructed") ~= true then
                return "pending", "waiting_for_native_joint_construction"
            end
            -- 读取原生挂载结果前等待新一代关节就绪，避免把重建中的旧骨架当作失败。
            if not original_skeleton_matches(skeleton, source) then return "failed", "native_bone_readback_mismatch" end
            if not original_rig_matches(rig, source) then return "failed", "native_rig_readback_mismatch" end
            local region = services.get_component(root, "app.CharacterEditRegion")
            local layer = region and region:get_field("_SequentialPoseBlendLayer")
            if layer and source.pose_rate ~= nil and layer:call("get_BlendRate") ~= source.pose_rate then
                return "failed", "native_pose_readback_mismatch"
            end
            if selected.restore_pending(root) then return "pending", "waiting_for_native_pose_cleanup" end
            return "ready", "native_restored", source.path
        end

        function result.apply_skeleton(candidate, _, skeleton, target, data, original, _, operation, entry)
            if entry then entry.outfit_wait = nil end
            local called, accepted, reason = services.measure_root(operation, result.apply_outfit,
                skeleton, data, original, target.wyverian_fallback ~= nil or target.stock_fallback ~= nil,
                candidate and candidate.label == "root" and entry or nil)
            if called and accepted and reason == "wmp_special_skeleton_applied"
                and candidate and candidate.obj and env.re.on_application_entry then
                pcall(mark_feet, candidate.obj, skeleton)
            end
            return called and accepted == true, tostring(called and reason or accepted)
        end
    end

    return result
end

return Module
