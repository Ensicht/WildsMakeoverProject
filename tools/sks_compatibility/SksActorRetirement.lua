-- Remove only one proven actor's Lua registrations. Native objects stay owned by the game.
local Retirement = {}
Retirement.__index = Retirement

local function address(value)
    if value == nil then return nil end
    local ok, key = pcall(function() return value:get_address() end)
    if ok and type(key) == "number" and key ~= 0 then return key end
end

function Retirement.new()
    return setmetatable({ pending = {} }, Retirement)
end

Retirement.address = address

function Retirement:clear()
    if next(self.pending) then self.pending = {} end
end

function Retirement:waiting()
    if next(self.pending) then return self.pending end
end

local function gameplay(context, adapter, scene)
    return adapter.id == "mhwilds" and context.last_gate == "stable"
        and not (context.menu or context.preview_open or context.cs_scene_search or scene.override)
end

local function touches(meshes, rig)
    for _, part in ipairs(rig.parts or {}) do
        if meshes[part.mesh] then return true end
    end
    for _, target in ipairs(rig.targets) do
        if meshes[target.mesh] then return true end
    end
    return false
end

local function collect_meshes(meshes, rig)
    for _, part in ipairs(rig.parts or {}) do
        meshes[part.mesh] = true
    end
    for _, target in ipairs(rig.targets) do
        meshes[target.mesh] = true
    end
end

local function invalidate(context, root, key, scene, sculpt, face_hold, forget_actor)
    if type(sculpt.forget_meshes) ~= "function" or type(face_hold.forget) ~= "function"
        or type(scene.no_targets) ~= "table" then return nil end
    local meshes, selected, faces = {}, {}, {}
    local instances = context.instances or {}
    for index, rig in ipairs(context.rigs) do
        if rig.__wmp_actor_root == key then
            if rig.primary or rig.parent ~= root then return nil end
            selected[index] = true
            faces[rig.face] = true
            collect_meshes(meshes, rig)
        end
    end
    for _, part in ipairs(instances) do
        if part.__wmp_actor_root == key then meshes[part.mesh] = true end
    end
    -- The same wrapper may appear under multiple owners. Leave all of them alone
    -- if stock would need to reconstruct their shared state.
    for index, rig in ipairs(context.rigs) do
        if not selected[index] and (faces[rig.face] or touches(meshes, rig)) then return nil end
    end
    for _, part in ipairs(instances) do
        if meshes[part.mesh] and part.__wmp_actor_root ~= key then return nil end
    end
    for _, part in ipairs(context.parts or {}) do
        if meshes[part.mesh] then return nil end
    end
    local retired = 0
    for index = #context.rigs, 1, -1 do
        if selected[index] then
            local rig = table.remove(context.rigs, index)
            local face = address(rig.face)
            if face then face_hold.forget(face) end
            retired = retired + 1
        end
    end
    if next(meshes) then
        for index = #instances, 1, -1 do
            if instances[index].__wmp_actor_root == key then table.remove(instances, index) end
        end
        sculpt.forget_meshes(meshes)
        for index = #context.pending_zero, 1, -1 do
            if meshes[context.pending_zero[index].mesh] then table.remove(context.pending_zero, index) end
        end
    end
    scene.no_targets[root] = nil
    if type(forget_actor) == "function" then forget_actor(root, meshes) end
    return retired
end

function Retirement:retire_rig(context, adapter, index, scene, sculpt, face_hold, forget_actor)
    if not gameplay(context, adapter, scene) then return false end
    local rig = context.rigs[index]
    if not rig or rig.primary or not rig.__wmp_actor_root or address(rig.parent) ~= rig.__wmp_actor_root then
        return false
    end
    return invalidate(context, rig.parent, rig.__wmp_actor_root, scene, sculpt, face_hold, forget_actor) ~= nil
end

function Retirement:rebuild(context, adapter, character, scene, sculpt, face_hold, settle, forget_actor)
    if not character or not context.prog or not gameplay(context, adapter, scene)
        or type(adapter.wmp_remote_rebuild_owner) ~= "function"
        or type(adapter.wmp_remote_rebuild_ready) ~= "function" then return nil end
    local ok, proof, root = pcall(adapter.wmp_remote_rebuild_owner, character)
    if not ok or not proof then return nil end
    local retired = invalidate(context, root, proof.root, scene, sculpt, face_hold, forget_actor)
    if retired == nil then return nil end
    proof.due = context.frame + settle
    proof.expiry = context.frame + settle * 12
    self.pending[proof.root] = proof
    return retired
end

function Retirement:step(context, adapter, scene, guard, enabled)
    if not next(self.pending) then return false end
    if not enabled or not gameplay(context, adapter, scene) then
        self:clear()
        return false
    end
    local ready = false
    for key, row in pairs(self.pending) do
        if context.frame >= row.due then
            local ok, status = pcall(adapter.wmp_remote_rebuild_ready, row, guard.mesh_ready)
            if ok and status == "ready" then
                self.pending[key], ready = nil, true
            elseif ok and status == "obsolete" or context.frame >= row.expiry then
                self.pending[key] = nil
                -- Expiry hands discovery back to the existing SKS scan.
                ready = ready or status ~= "obsolete"
            else
                row.due = context.frame + guard.SETTLE_FRAMES
            end
        end
    end
    return ready
end

local function kind(value, type_name)
    return value and value:get_type_definition():get_full_name() == type_name
end

local function scalar(value)
    if type(value) == "number" then return value end
    return value and value:get_field("value__")
end

local function enumeration(sdk, name, member)
    local definition = sdk.find_type_definition(name)
    local field = definition and definition:get_field(member)
    return field and field:get_data(nil)
end

function Retirement.attach_remote(adapter, sdk, world, part_name, mesh_of, go_name)
    local session_ids, npc_none, quest_position = {}
    local function session_id(in_quest)
        local session = in_quest and "QUEST" or "LOBBY"
        session_ids[session] = session_ids[session]
            or enumeration(sdk, "app.net_session_manager.SESSION_TYPE", session)
        return session_ids[session]
    end
    local function member_character(slot, session)
        local manager = sdk.get_managed_singleton("app.PlayerManager")
        local info = manager and session and manager:call(
            "findPlayerInfo_StableMemberIndex(System.Int32, app.net_session_manager.SESSION_TYPE)",
            slot, session)
        return info, info and info:call("get_Character()")
    end
    function adapter.wmp_remote_rebuild_owner(character, confirmed_slot)
        local stage, in_quest = world()
        if stage == nil or type(in_quest) ~= "boolean" or not kind(character, "app.HunterCharacter")
            or character:call("get_IsMaster()") ~= false or session_id(in_quest) == nil then return end
        local holder = character:get_field("_ContextHolder")
        if not kind(holder, "app.cPlayerContextHolder") or holder:call("get_IsMaster()") ~= false
            or holder:call("get_IsDestroyed()") ~= false then return end
        local player, hunter = holder:call("get_Pl"), holder:call("get_Hunter()")
        if not kind(player, "app.cPlayerContext") or player:call("get_MemberIndexValid()") ~= true
            or not kind(hunter, "app.cHunterContext") then return end
        local hunter_key = address(hunter)
        if not hunter_key or address(character:call("get_HunterContext()")) ~= hunter_key then return end
        npc_none = npc_none or enumeration(sdk, "app.cPlayerModuleNpcJack.STATE", "NONE")
        local npc = player:get_field("NpcJack")
        local slot, lobby = player:call("get_StableMemberIndex()"), player:call("get_NetworkLobbyIndex()")
        if npc_none == nil or not npc or scalar(npc:get_field("_State")) ~= scalar(npc_none)
            or math.type(slot) ~= "integer" or slot < 0 or math.type(lobby) ~= "integer" or lobby < 0 then return end
        -- A lobby character may rebuild while moving between areas. A stable
        -- slot alone cannot identify its current occupant. Only retire the
        -- confirmed receiver. Hold discovery until both stages agree.
        local remote_stage = scalar(player:call("get_CurrentStage()"))
        if remote_stage ~= stage then
            if in_quest or math.type(remote_stage) ~= "integer" or remote_stage < 0
                or math.type(stage) ~= "integer" or stage < 0 then return end
            local manager = sdk.get_managed_singleton("app.PlayerManager")
            local position = manager and manager:call("get_CurrentNetworkPosition")
            quest_position = quest_position or enumeration(sdk, "app.PlayerDef.NETWORK_POSITION", "QUEST")
            if math.type(position) ~= "integer" or position < 0 or math.type(quest_position) ~= "integer"
                or position == quest_position then return end
            if confirmed_slot ~= slot then
                local _, occupant = member_character(slot, session_id(in_quest))
                if not occupant or address(occupant) ~= address(character) then return end
            end
        end
        local object = character:call("get_GameObject")
        if not object or object:call("get_Valid()") ~= true then return end
        local root = object:call("get_Transform()")
        local root_key, actor_key, holder_key = address(root), address(character), address(holder)
        if not root_key or not actor_key or not holder_key then return end
        return { slot = slot, actor = actor_key, holder = holder_key, root = root_key,
            hunter = hunter_key, stage = stage, remote_stage = remote_stage, quest = in_quest }, root
    end
    function adapter.wmp_remote_rebuild_ready(expected, mesh_ready)
        local stage, in_quest = world()
        if stage ~= expected.stage or in_quest ~= expected.quest then return "obsolete" end
        local session = session_id(in_quest)
        local info, character = member_character(expected.slot, session)
        if not character then return "wait" end
        local owner, root = adapter.wmp_remote_rebuild_owner(character, expected.slot)
        if not owner or owner.slot ~= expected.slot or owner.actor ~= expected.actor or owner.holder ~= expected.holder
            or owner.hunter ~= expected.hunter or owner.root ~= expected.root then return "obsolete" end
        if owner.remote_stage ~= stage then return "wait" end
        if info:call("get_CharacterValid()") ~= true or character:get_field("_IsFirstEquipBuildEnd") ~= true then
            return "wait"
        end
        local child, found = root:call("get_Child"), false
        while child do
            if part_name(go_name(child)) then
                found = true
                local mesh = mesh_of(child)
                if not mesh or mesh:call("get_MeshReady()") ~= true then return "wait" end
                local count = mesh:call("get_BlendShapeChannelNum")
                if type(count) ~= "number" or count > 0 and mesh_ready(mesh) ~= true then return "wait" end
            end
            child = child:call("get_Next")
        end
        return found and "ready" or "wait"
    end
end

function Retirement.hook_rebuilt(sdk, thread, events, enabled)
    if not thread or type(thread.get_hook_storage) ~= "function" then return false end
    local owner = sdk.find_type_definition("app.HunterCharacter")
    local method = owner and owner:get_method("onEquipBuildEnd()")
    if not method then return false end
    local slot = "WMPDependencyCompatibility.SksActorRetirement.receiver"
    return sdk.hook(method, function(args)
        if enabled() then thread.get_hook_storage()[slot] = args[2] end
    end, function(result)
        if not enabled() then pcall(events.rebuilt); return result end
        local storage = thread.get_hook_storage()
        local receiver = storage[slot]
        storage[slot] = nil
        local ok, actor = pcall(sdk.to_managed_object, receiver)
        pcall(events.rebuilt, ok and actor or nil)
        return result
    end) ~= false
end

return Retirement

