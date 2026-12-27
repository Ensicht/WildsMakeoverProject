local Native = {}

local directory = assert(debug.getinfo(1, "S").source:match("^@(.+[\\/])"), "expression module path required")
local access = assert(loadfile(directory .. "ManagedAccess.lua", "t", _ENV))()
local managed_read, identity, object_type = access.call, access.identity, access.object_type
Native.managed_read, Native.identity = managed_read, identity

local RECITAL_NPC = "NPC202_01_018"
local RECITAL_REFRESH = 0.25
local QUEST_REFRESH = 0.25

local Roles = assert(loadfile(directory .. "ExpressionRoles.lua"))()

local function object_key(object)
    if access.has_address and type(object) == "userdata" then return identity(object) end
    return object and type(object.get_address) == "function" and math.tointeger(object:get_address()) or nil
end

local function registered_npc_root(sdk, id, manager, group)
    manager = manager or sdk.get_managed_singleton("app.NpcManager")
    local info = manager and manager:call("findNpcInfo_NpcId(app.NpcDef.ID_Fixed)", id)
    local holder = info and info:call("get_ContextHolder")
    if not holder or holder:call("get_Valid") ~= true or holder:call("get_IsDestroyed") ~= false then return end
    if group then
        local context = holder:call("get_Npc")
        if not context or context:call("get_GroupAIType()") ~= group then return end
    end
    local root = info:call("get_Object")
    if root and root:call("get_Valid") == true then return object_key(root), root end
end

local function recital_reader(sdk, context)
    local hub, singer_id
    local sampled_at, sampled_generation, singer_root
    local function read()
        local mini_events = sdk.get_managed_singleton("app.GameMiniEventManager")
        local viewing = mini_events and mini_events:call("get_LiveViewing")
        if not viewing or viewing:call("get_IsEnable") ~= true then return end

        hub = hub or sdk.find_type_definition("app.FieldDef.STAGE"):get_field("ST502"):get_data(nil)
        local environment = sdk.get_managed_singleton("app.EnvironmentManager")
        local flow = sdk.get_managed_singleton("app.GameFlowManager")
        if not environment or environment:get_field("_CurrentStage") ~= hub
            or not flow or flow:call("get_Loading") ~= false then return end
        singer_id = singer_id or sdk.find_type_definition("app.NpcDef.ID_Fixed"):get_field(RECITAL_NPC):get_data(nil)
        return registered_npc_root(sdk, singer_id)
    end

    -- One observation per interval in each VM. The cache stores only a scalar identity.
    return function(now)
        local _, generation = context.read()
        if sampled_at and generation == sampled_generation
            and now >= sampled_at and now - sampled_at < RECITAL_REFRESH then return singer_root end
        local ok, result = pcall(read)
        sampled_at, sampled_generation, singer_root = now, generation, ok and result or nil
        return singer_root
    end
end

-- Scalar context changes only at lifecycle events or an already observed SKS gate.
function Native.context(sdk, on_scene_load)
    local mode, generation, result_active, lifecycle_ready = "unknown", 0, false, false
    local world_generation = 0
    local hooks, hook_failures, last_hook_error = {}, 0, nil
    local results, result_identity_unknown = {}, false
    local function set(value, invalidate)
        if value ~= "gameplay" and value ~= "cinematic" then value = "unknown" end
        if value == "gameplay" and not lifecycle_ready then value = "unknown" end
        if result_active then value = "cinematic" end
        if mode ~= value or invalidate then mode, generation = value, generation + 1 end
    end
    local function refresh()
        local ok, busy, loading = pcall(function()
            local demo = sdk.get_managed_singleton("app.DemoMediator")
            if demo then return demo:call("get_IsBusy"), demo:call("get_IsBusyLoad") end
        end)
        if ok and (busy == true or loading == true) then set("cinematic")
        elseif ok and busy == false and loading == false and lifecycle_ready then set("gameplay")
        else set("unknown") end
    end
    local function hook(name, method, before, after)
        local key = name .. "." .. method
        local ok, installed = pcall(function()
            local td = sdk.find_type_definition(name)
            local fn = td and td:get_method(method)
            if not fn then return false end
            sdk.hook(fn, before, after and function(retval) after(); return retval end or nil)
            return true
        end)
        hooks[key] = ok and installed == true
        if not hooks[key] then
            hook_failures = hook_failures + 1
            last_hook_error = key .. ": " .. (ok and "method_unavailable" or tostring(installed):sub(1, 240))
        end
        return hooks[key]
    end
    local function action_key(args)
        local raw = args and args[2]
        if type(raw) == "number" then return raw ~= 0 and math.tointeger(raw) or nil end
        local ok, key = pcall(sdk.to_int64, raw)
        key = ok and type(key) == "number" and math.tointeger(key) or nil
        return key ~= 0 and key or nil
    end
    local started = hook("app.DemoMediator", "onPlayStartTimeline(System.Int32)",
        function() set("cinematic", true) end)
    local ended = false
    for _, name in ipairs({"requestSkip", "execSkip", "requestStop(ace.DemoMediatorBase.cParamBase)",
        "requestForceStop", "unload(ace.DemoMediatorBase.cParamBase)"}) do
        ended = hook("app.DemoMediator", name, nil, refresh) or ended
    end
    local result_enter = hook("app.PlayerCommonAction.cQuestClearBase", "doEnter", function(args)
        local key = action_key(args)
        if key then results[key] = true else result_identity_unknown = true end
        result_active = true; set("cinematic", true)
    end)
    local result_exit = hook("app.PlayerCommonAction.cQuestClearBase", "doExit", function(args)
        local key = action_key(args)
        if key then results[key] = nil else result_identity_unknown = true end
    end, function()
        result_active = result_identity_unknown or next(results) ~= nil
        refresh()
    end)
    lifecycle_ready = started and ended and result_enter and result_exit
    local function invalidate() set(mode, true) end
    hook("app.EventModelSetupper", "setupModelPartsNpc", nil, invalidate)
    hook("app.NpcVisualCreator", "doAwake", nil, invalidate)
    hook("app.EnvironmentManager", "evSceneLoadBefore", function()
        world_generation = world_generation + 1
        if on_scene_load then on_scene_load() end
        results, result_identity_unknown = {}, false
        result_active = false; set("unknown", true)
    end)
    hook("app.CameraManager", "onSceneLoadFadeIn", nil, refresh)
    -- Missing lifecycle coverage cannot certify a persistent gameplay scope.
    if lifecycle_ready then refresh() end
    local function snapshot()
        local evidence, count = {}, 0
        for key, installed in pairs(hooks) do evidence[key] = installed end
        for _ in pairs(results) do count = count + 1 end
        return {mode = mode, known = mode ~= "unknown", generation = generation,
            lifecycle_ready = lifecycle_ready, hooks = evidence, hook_failures = hook_failures,
            last_hook_error = last_hook_error, result_active = result_active,
            result_actions = count, result_identity_unknown = result_identity_unknown}
    end
    return { read = function() return mode, generation, world_generation end, set = set, refresh = refresh, snapshot = snapshot }
end

local function fixed_ids(sdk)
    local ok, definition = pcall(sdk.find_type_definition, "app.NpcDef.ID_Fixed")
    if not ok or not definition then return end
    return function(id)
        local resolved, value = pcall(function()
            local field = definition:get_field(id)
            return field and field:get_data(nil)
        end)
        if resolved and type(value) == "number" then return math.tointeger(value) end
    end
end

local function discover_roles(sdk)
    local fixed = fixed_ids(sdk)
    if not fixed then return end
    local known, by_fixed, supports = {}, {}, {}
    local ok, values = pcall(function()
        return sdk.find_type_definition("app.NpcDef.ID_Fixed"):get_fields()
    end)
    if ok and values then
        for _, entry in ipairs(values) do
            local name = entry:get_name()
            if name:match("^NPC%d%d%d_%d%d_%d%d%d$") then
                local value = fixed(name)
                if value then known[value] = true end
            end
        end
    end
    for _, role in ipairs(Roles) do
        for _, name in ipairs(role.ids) do
            local id = fixed(name)
            if id then
                by_fixed[id] = role
                if role.support then supports[name] = id end
            end
        end
    end
    return function(id)
        local role = by_fixed[id]
        if role then return role.quest == true, role.field == true, role.support == true end
        if known[id] then return false, false, false end
    end, supports
end

-- Read the NPC partner controller. PlayerManager's quest list contains the
-- master player even when all seven support slots are occupied.
local function quest_members(sdk, context, quest_state, supports)
    if not quest_state or not supports or not next(supports) then return end
    local ok, runtime_to_fixed, group = pcall(function()
        local runtime = sdk.find_type_definition("app.NpcDef.ID")
        local partner = sdk.find_type_definition("app.NpcDef.GROUP_AI_TYPE"):get_field("PARTNER"):get_data(nil)
        local ids = {}
        for name, id in pairs(supports) do
            local field = runtime and runtime:get_field(name)
            local value = field and field:get_data(nil)
            if type(value) == "number" then ids[value] = id end
        end
        return ids, partner
    end)
    if not ok or type(group) ~= "number" or not next(runtime_to_fixed) then return end

    local function read()
        local manager = sdk.get_managed_singleton("app.NpcManager")
        local partners = manager and manager:call("get_PartnerManager")
        local slots = partners and partners:get_field("_PartnerList")
        if not slots then return end
        local size = math.tointeger(slots:get_size())
        if not size or size < 0 then return end
        local members = {}
        for i = 0, size - 1 do
            local control = slots:get_element(i)
            if control and control:call("get_Valid") == true and control:call("get_IsRegisted") == true
                and control:call("get_IsQuestPartner") == true and control:call("get_IsRemoving") == false then
                local id = runtime_to_fixed[control:call("get_NpcID")]
                if id then
                    -- Confirm the active NPC root. A field copy with the same ID
                    -- does not inherit the active support instance's priority.
                    local root = registered_npc_root(sdk, id, manager, group)
                    members[id] = root or false
                end
            end
        end
        return members
    end

    local sampled_at, valid_at, members, epoch, world
    return function(root, id, now)
        local playing, current_epoch = quest_state(now)
        if playing ~= true then return end
        local _, _, current_world = context.read()
        if current_epoch ~= epoch or current_world ~= world then
            sampled_at, valid_at, members = nil, nil, nil
            epoch, world = current_epoch, current_world
        end
        if not sampled_at or now < sampled_at or now - sampled_at >= QUEST_REFRESH then
            if sampled_at and now < sampled_at then valid_at, members = nil, nil end
            local read_ok, values = pcall(read)
            sampled_at = now
            if read_ok and values then valid_at, members = now, values end
        end
        if not members or now - valid_at >= 2 * QUEST_REFRESH then return end
        local member = members[id]
        if member == false then return end -- A ready control may briefly precede its actor.
        return member == root and root ~= nil
    end
end

local function quest_reader(sdk, context)
    local ok, method, result, ending = pcall(function()
        local definition = sdk.find_type_definition("app.MissionManager")
        local function boolean_getter(name)
            local getter = definition and definition:get_method(name)
            if getter and not getter:is_static() and getter:get_num_params() == 0
                and getter:get_return_type():get_full_name() == "System.Boolean" then return getter end
        end
        return boolean_getter("get_IsPlayingQuest()"), boolean_getter("get_IsQuestResult()"),
            boolean_getter("get_IsQuestEndShowing()")
    end)
    if not ok or not method then return end
    local sampled_at, playing, world
    local epoch, active_before = 0, false
    return function(now)
        local mode, generation, lifecycle = context.read()
        local current_world = lifecycle or generation
        if mode ~= "gameplay" or current_world ~= world then
            sampled_at, playing, active_before, world = nil, nil, false, current_world
            if mode ~= "gameplay" then return end
        end
        if sampled_at and now >= sampled_at and now - sampled_at < QUEST_REFRESH then return playing, epoch end
        local read, value = pcall(function()
            local manager = sdk.get_managed_singleton("app.MissionManager")
            if not manager then return end
            local active = method:call(manager)
            if active == false then return false end
            if active == true and result and ending
                and result:call(manager) == false and ending:call(manager) == false then return true end
        end)
        sampled_at = now
        playing = nil
        if read and type(value) == "boolean" then
            playing = value
            if value and not active_before then epoch = epoch + 1 end
            active_before = value
        end
        return playing, epoch
    end
end

local function fixed_id(character)
    if not character then return end
    local ok, id = pcall(function()
        local context = character:call("get_NpcContext")
        return context and context:get_field("NpcID_Fixed")
    end)
    if ok and type(id) == "number" then return math.tointeger(id) end
end

function Native.new(sdk, origin_reader, context)
    context = context or Native.context(sdk)
    local types, game_object_methods = {}, {}
    for _, name in ipairs({ "app.HunterCharacter", "app.NpcCharacter", "app.EventModelSetupper", "app.NpcVisualCreator" }) do
        local ok, value = pcall(function()
            return sdk.find_type_definition(name) and sdk.typeof(name)
        end)
        types[name] = ok and value or nil
    end
    local function subject(value)
        if type(value) == "table" and type(value.call) ~= "function" then
            return value.root or value.face or value.object or value.parent
        end
        return value
    end
    -- 只复用两个常见类型的分类，不保留角色或位置。组件每次仍查当前根。
    local simple, component_type
    local function game_object(value)
        value = subject(value)
        if not value then return end
        local definition = object_type(value)
        if simple and simple == definition then return value end
        if component_type and component_type == definition then return managed_read(value, "get_GameObject") or value end
        local name = definition:get_full_name()
        local is_component = game_object_methods[name]
        if is_component == nil then
            is_component = definition:get_method("get_GameObject") ~= nil
            game_object_methods[name] = is_component
        end
        if type(definition) == "userdata" then
            if is_component then component_type = definition else simple = definition end
        end
        return is_component and managed_read(value, "get_GameObject") or value
    end
    local function component(object, name)
        return object and types[name] and managed_read(object, "getComponent(System.Type)", types[name])
    end
    local function hunter_npc(object)
        -- Some non-player actors, including the lobby Alma, use HunterCharacter.
        -- A matching name is useful for lookup only. Require the manager's live root.
        local ok, id, key = pcall(function()
            local name = managed_read(object, "get_Name")
            if type(name) ~= "string" or not name:match("^NPC%d%d%d_%d%d_%d%d%d$") then return end
            local def = sdk.find_type_definition("app.NpcDef.ID_Fixed")
            local field = def and def:get_field(name)
            local fixed = field and field:get_data(nil)
            local address = object_key(object)
            if type(fixed) == "number" and address and address == registered_npc_root(sdk, fixed) then
                return fixed, address
            end
        end)
        if ok then return id, key end
    end
    local function classify(value, identify)
        local object = game_object(value)
        local npc, character, cinematic = nil, nil, false
        for _ = 1, 12 do
            if not object or managed_read(object, "get_Valid") ~= true then break end
            -- A real player parent wins even when a child resembles an NPC model.
            if component(object, "app.HunterCharacter") then
                local id, address = hunter_npc(object)
                if id then return cinematic and "cinematic" or "npc", address, identify and id or nil end
                return "player"
            end
            if not npc then
                character = component(object, "app.NpcCharacter")
                if character then npc = object end
            end
            if component(object, "app.EventModelSetupper") or component(object, "app.NpcVisualCreator") then cinematic = true end
            local transform = managed_read(object, "get_Transform")
            if not transform then return cinematic and "cinematic" or nil end
            local parent = transform and managed_read(transform, "get_Parent")
            object = parent and managed_read(parent, "get_GameObject")
        end
        if cinematic then return "cinematic", object_key(npc) end
        if object then return nil end -- An incomplete ancestor walk cannot certify gameplay.
        if not types["app.HunterCharacter"] or not types["app.EventModelSetupper"]
            or not types["app.NpcVisualCreator"] then return nil end
        return npc and "npc" or nil, object_key(npc), identify and fixed_id(character) or nil
    end
    -- 距离策略和采样时机不变。组件、旧接口和未就绪的根仍按原路径读取。
    local session = _G.WMPStaticSession
    local world_position = session and session.bindings and session.bindings.wmp_expression_position
    local pointer = type(world_position) == "function" and sdk.to_ptr
    local function position(value)
        local object = game_object(value)
        if pointer and pointer == sdk.to_ptr and type(object) == "userdata" then
            local x, y, z = world_position(pointer(object))
            if x ~= nil then return x, y, z end
        end
        if not object or managed_read(object, "get_Valid") ~= true then return end
        local transform = managed_read(object, "get_Transform")
        local point = transform and managed_read(transform, "get_Position")
        if point then return point.x, point.y, point.z end
    end
    local function eye_position(view)
        local world = view:inverse()
        local eye = world[3]
        if eye and eye.w ~= 0 then return eye.x / eye.w, eye.y / eye.w, eye.z / eye.w end
    end
    local function view_projection(need_eye)
        local camera = sdk.get_primary_camera()
        if not camera then return end
        local view = managed_read(camera, "get_ViewMatrix()")
        local projection = managed_read(camera, "get_ProjectionMatrix()")
        if not view or not projection then return end
        local clip = projection * view
        if need_eye == false then return clip end
        local ok, x, y, z = pcall(eye_position, view)
        if ok then return clip, x, y, z end
        return clip
    end
    local function head_position(value, cached)
        local object = game_object(value)
        if not object or managed_read(object, "get_Valid") ~= true then return end
        local transform = managed_read(object, "get_Transform")
        if not transform then return end
        if cached and cached.transform == transform and managed_read(cached.joint, "get_Valid") == true then
            local point = managed_read(cached.joint, "get_Position")
            if point then return point.x, point.y, point.z, transform, cached.head, cached end
        end
        local head = managed_read(transform, "getJointByName(System.String)", "Head")
        local joint = head or managed_read(transform, "getJointByName(System.String)", "HeadAll_SCL")
        if joint and managed_read(joint, "get_Valid") == true then
            local point = managed_read(joint, "get_Position")
            if point then
                return point.x, point.y, point.z, transform, head,
                    {transform=transform, joint=joint, head=head}
            end
        end
    end
    local function joint_point(transform, name)
        local joint = managed_read(transform, "getJointByName(System.String)", name)
        if joint and managed_read(joint, "get_Valid") == true then return managed_read(joint, "get_Position") end
    end
    local function face_forward(transform, head, certified)
        if not transform then return end
        head = head or managed_read(transform, "getJointByName(System.String)", "Head")
        if not head or managed_read(head, "get_Valid") ~= true then return end
        local key = object_key(head)
        local rotation = managed_read(head, "get_Rotation")
        local matrix = rotation and rotation:to_mat4()
        local front = matrix and matrix[2]
        if not front then return end
        local x, y, z = front.x, front.y, front.z
        local side = x*x + z*z
        if side < 0.04 then return end
        if not key or key ~= certified then
            -- Wilds SKS's face mirror uses Head local +Z. Verify its sign and yaw
            -- from the anatomical eyes on this live joint before trusting it.
            local left = joint_point(transform, "L_EyeJ_LOD02")
            local right = joint_point(transform, "R_EyeJ_LOD02")
            if not (left and right) then return end
            local dx, dz = right.x-left.x, right.z-left.z
            local width = dx*dx + dz*dz
            if not (width > 0.02^2 and width < 0.28^2) then return end
            if x*dz - z*dx < 0.82*math.sqrt(width*side) then return end
        end
        return x, y, z, key
    end
    local priority_lookup, support_ids = discover_roles(sdk)
    local quest_state = quest_reader(sdk, context)
    local recital_target = recital_reader(sdk, context)
    return { classify = classify, position = position, context = context.read, actor_subject = subject,
        view_projection = view_projection, head_position = head_position, face_forward = face_forward,
        recital_target = recital_target,
        priority_lookup = priority_lookup, quest_state = quest_state,
        quest_member = quest_members(sdk, context, quest_state, support_ids),
        set_context = context.set, refresh_context = context.refresh, context_status = context.snapshot, origin = function()
        local point = origin_reader()
        if point then return point.x, point.y, point.z end
    end }
end

return Native
