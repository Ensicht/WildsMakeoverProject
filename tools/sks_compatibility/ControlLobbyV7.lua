function Retirement.attach_remote(adapter, sdk, world, part_name, mesh_of, go_name)
    local session_ids, npc_none = {}
    local function session_id(in_quest)
        local session = in_quest and "QUEST" or "LOBBY"
        session_ids[session] = session_ids[session]
            or enumeration(sdk, "app.net_session_manager.SESSION_TYPE", session)
        return session_ids[session]
    end
    function adapter.wmp_remote_rebuild_owner(character)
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
            or math.type(slot) ~= "integer" or slot < 0 or math.type(lobby) ~= "integer" or lobby < 0
            or scalar(player:call("get_CurrentStage()")) ~= stage then return end
        local object = character:call("get_GameObject")
        if not object or object:call("get_Valid()") ~= true then return end
        local root = object:call("get_Transform()")
        local root_key, actor_key, holder_key = address(root), address(character), address(holder)
        if not root_key or not actor_key or not holder_key then return end
        return { slot = slot, actor = actor_key, holder = holder_key, root = root_key,
            hunter = hunter_key, stage = stage, quest = in_quest }, root
    end
    function adapter.wmp_remote_rebuild_ready(expected, mesh_ready)
        local stage, in_quest = world()
        if stage ~= expected.stage or in_quest ~= expected.quest then return "obsolete" end
        local session = session_id(in_quest)
        local manager = sdk.get_managed_singleton("app.PlayerManager")
        local info = manager and session and manager:call(
            "findPlayerInfo_StableMemberIndex(System.Int32, app.net_session_manager.SESSION_TYPE)",
            expected.slot, session)
        local character = info and info:call("get_Character()")
        if not character then return "wait" end
        local owner, root = adapter.wmp_remote_rebuild_owner(character)
        if not owner or owner.actor ~= expected.actor or owner.holder ~= expected.holder
            or owner.hunter ~= expected.hunter or owner.root ~= expected.root then return "obsolete" end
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
