-- Offline only: lua TestStage.lua <path/to/SksActorRetirement.lua>
local R = assert(loadfile(assert(arg[1], "SksActorRetirement.lua required")))()
local FIND = "findPlayerInfo_StableMemberIndex(System.Int32, app.net_session_manager.SESSION_TYPE)"
local LOBBY, QUEST, QUEST_POSITION = 11, 13, 71
local function object(kind, key)
    local o = {key=key}
    function o:get_address() return self.key end
    function o:get_type_definition() return {get_full_name=function() return kind end} end
    function o:get_field(name) return self[name] end
    function o:call(name, ...)
        local value = self[name]
        if type(value) == "function" then return value(...) end
        return value
    end
    return o
end

local function fixture()
    local s = {stage=502, quest=false, queries=0, owners=0, mesh_reads=0, faces=0, meshes=0, released=0}
    local a = object("app.HunterCharacter", 77)
    local holder, player, hunter = object("app.cPlayerContextHolder", 78),
        object("app.cPlayerContext", 79), object("app.cHunterContext", 80)
    local go, root, child = object("via.GameObject", 81), object("via.Transform", 82), object("via.Transform", 83)
    local mesh, face = object("via.render.Mesh", 84), object("via.Transform", 85)
    local info, mgr = object("app.PlayerInfo", 86), object("app.PlayerManager", 87)
    a["get_IsMaster()"], a._ContextHolder, a["get_HunterContext()"] = false, holder, hunter
    a.get_GameObject, a._IsFirstEquipBuildEnd = go, true
    holder["get_IsMaster()"], holder["get_IsDestroyed()"] = false, false
    holder.get_Pl, holder["get_Hunter()"] = player, hunter
    player["get_MemberIndexValid()"], player["get_StableMemberIndex()"] = true, 7
    player["get_NetworkLobbyIndex()"], player["get_CurrentStage()"] = 1, 103
    player.NpcJack = object("app.cPlayerModuleNpcJack", 88)
    player.NpcJack._State = 0
    go["get_Valid()"], go["get_Transform()"], root.get_Child = true, root, child
    mesh["get_MeshReady()"], mesh.get_BlendShapeChannelNum = true, 5
    s.actor, s.holder, s.player, s.owner, s.info, s.mgr = a, holder, player, a, info, mgr
    info["get_CharacterValid()"] = true
    info["get_Character()"] = function()
        s.owners = s.owners + 1
        if s.owner_error then error("character unavailable") end
        return s.owner
    end
    s.position, s.position_enum, s.position_reads = 0, QUEST_POSITION, 0
    mgr.get_CurrentNetworkPosition = function()
        s.position_reads=s.position_reads+1
        if s.position_error then error("position unavailable") end
        return s.position
    end
    mgr[FIND] = function(slot, session)
        s.queries = s.queries + 1
        if slot ~= 7 or session ~= (s.quest and QUEST or LOBBY) then s.bad_query = true; return nil end
        if s.lookup_error then error("slot unavailable") end
        return s.info
    end

    s.empty_releases = 0
    local sdk = {
        find_type_definition=function(name)
            if name=="app.HunterCharacter" then return {get_method=function(_,key) return key end} end
            return {get_field=function(_, member)
                local value = name == "app.net_session_manager.SESSION_TYPE" and ({LOBBY=LOBBY,QUEST=QUEST})[member]
                    or name == "app.PlayerDef.NETWORK_POSITION" and member == "QUEST" and s.position_enum
                    or name == "app.cPlayerModuleNpcJack.STATE" and member == "NONE" and 0
                if value ~= false and value ~= nil then return {get_data=function() return value end} end
            end}
        end,
        get_managed_singleton=function(name) if name == "app.PlayerManager" then return s.mgr end end,
    }
    local adapter = {id="mhwilds"}
    R.attach_remote(adapter, sdk, function() return s.stage, s.quest end, function() return true end,
        function() s.mesh_reads=s.mesh_reads+1; return mesh end, function() return "ch03" end)
    local scout = R.new()
    local own = {parent=root, face=face, __wmp_actor_root=82, parts={{mesh=mesh}}, targets={}}
    local other_mesh, other_root = object("via.render.Mesh", 94), object("via.Transform", 92)
    local other = {parent=other_root, face=object("via.Transform",95), __wmp_actor_root=92,
        parts={{mesh=other_mesh}}, targets={}}
    local ctx = {prog={}, frame=500, stage=502, last_gate="stable", parts={}, rigs={own,other},
        instances={{mesh=mesh,__wmp_actor_root=82},{mesh=other_mesh,__wmp_actor_root=92}},
        pending_zero={{mesh=mesh},{mesh=other_mesh}}}
    local scene = {no_targets={[root]=true,[other_root]=true}}
    local sculpt = {forget_meshes=function(m)
        assert(m[mesh] and not m[other_mesh]); s.meshes=s.meshes+1
    end}
    local hold = {forget=function(key) assert(key==85); s.faces=s.faces+1 end}
    local guard = {SETTLE_FRAMES=15, mesh_ready=function(m) return m==mesh end}
    s.ctx, s.scene, s.own, s.other, s.mesh, s.go = ctx, scene, own, other, mesh, go
    function s.rebuild()
        return scout:rebuild(ctx, adapter, s.actor, scene, sculpt, hold, guard.SETTLE_FRAMES, function(r,m)
            assert(r==root and not m[other_mesh])
            if s.released==0 then
                assert(m[mesh])
                for key in pairs(m) do assert(key==mesh) end
            else
                assert(next(m)==nil, "repeat callback exposed a new mesh")
                s.empty_releases=s.empty_releases+1
            end
            s.released=s.released+1
        end)
    end
    -- Real hook plumbing with inert SDK arguments. Keep failures observable
    -- even though the production post hook protects its own event dispatch.
    local before, after, result, storage
    sdk.hook = function(method, pre, post)
        assert(method=="onEquipBuildEnd()")
        before, after = pre, post
    end
    sdk.to_managed_object = function(receiver) return receiver end
    assert(R.hook_rebuilt(sdk, {get_hook_storage=function() return storage end},
        {rebuilt=function(receiver) assert(receiver==s.actor); result=s.rebuild() end}, function() return true end))
    function s.event()
        result, storage = false, {}
        before({[2]=s.actor})
        assert(after("preserve")=="preserve" and not next(storage) and result~=false)
        return result
    end
    function s.protect_primary_and_other()
        local master_root, master_mesh = object("via.Transform",102),object("via.render.Mesh",104)
        local master = {primary=true,parent=master_root,face=object("via.Transform",105),__wmp_actor_root=102,
            parts={{mesh=master_mesh}},targets={{mesh=master_mesh}}}
        local master_part = {mesh=master_mesh}
        ctx.parts[1],ctx.rigs[3] = master_part,master
        ctx.instances[3],ctx.pending_zero[3] = {mesh=master_mesh,__wmp_actor_root=102},{mesh=master_mesh}
        scene.no_targets[master_root]=true
        local other_binding, master_binding = ctx.instances[2],ctx.instances[3]
        local other_zero, master_zero = ctx.pending_zero[2],ctx.pending_zero[3]
        local snapshots = {}
        local function remember(t)
            if snapshots[t] then return end
            local copy = {}
            snapshots[t]=copy
            for k,v in pairs(t) do copy[k]=v; if type(v)=="table" then remember(v) end end
        end
        for _,t in ipairs({other,master,ctx.parts,other_binding,master_binding,other_zero,master_zero}) do remember(t) end
        return function()
            assert(#ctx.rigs==2 and ctx.rigs[1]==other and ctx.rigs[2]==master)
            assert(#ctx.parts==1 and ctx.parts[1]==master_part)
            assert(#ctx.instances==2 and ctx.instances[1]==other_binding and ctx.instances[2]==master_binding)
            assert(#ctx.pending_zero==2 and ctx.pending_zero[1]==other_zero and ctx.pending_zero[2]==master_zero)
            assert(not scene.no_targets[root] and scene.no_targets[master_root] and scene.no_targets[other_root])
            for t,copy in pairs(snapshots) do
                for k,v in pairs(copy) do assert(t[k]==v, "mutated protected binding") end
                for k,v in pairs(t) do assert(copy[k]==v, "unexpected protected field") end
            end
        end
    end
    function s.tick(frame)
        ctx.frame = frame
        local ready = scout:step(ctx,adapter,scene,guard,true)
        assert(not s.bad_query,"wrong session or stable member index")
        return ready
    end
    function s.waiting() return scout:waiting() ~= nil end
    function s.only_target_removed()
        assert(s.faces == 1 and s.meshes == 1 and s.released == 1)
        assert(#ctx.rigs==1 and ctx.rigs[1]==other and #ctx.instances==1 and ctx.instances[1].mesh==other_mesh)
        assert(#ctx.pending_zero==1 and ctx.pending_zero[1].mesh==other_mesh)
        assert(not scene.no_targets[root] and scene.no_targets[other_root])
    end
    function s.expect_rejection(label)
        assert(s.rebuild() == nil, label .. " accepted")
        assert(not s.waiting() and not s.bad_query and s.faces+s.meshes+s.released==0, label .. " side effect")
        assert(#ctx.rigs==2 and ctx.rigs[1]==own and ctx.rigs[2]==other, label .. " removed a rig")
        assert(#ctx.instances==2 and #ctx.pending_zero==2 and scene.no_targets[root] and scene.no_targets[other_root])
    end
    return s
end

-- Keep old same-stage behavior and all original proof gates.
for _, quest in ipairs({false,true}) do
    local s = fixture()
    s.quest = quest
    s.position = QUEST_POSITION -- same-stage logic must not require or query this mismatch-only gate
    s.player["get_CurrentStage()"] = 502
    assert(s.rebuild()==1 and s.waiting())
    s.only_target_removed()
    assert(not s.tick(514) and s.tick(515) and not s.waiting())
    assert(s.mesh_reads==1 and s.position_reads==0)
end
local reject = {
    quest=function(s) s.quest=true end,
    no_world=function(s) s.stage=nil end,
    no_stage=function(s) s.player["get_CurrentStage()"]=nil end,
    no_session=function(s) s.quest=nil end,
    mission_false_but_in_quest=function(s) s.quest=false; s.position=QUEST_POSITION end,
    unreadable_position=function(s) s.position=nil end,
    negative_position=function(s) s.position=-1 end,
    position_string=function(s) s.position="1" end,
    position_exception=function(s) s.position_error=true end,
    unresolved_quest_position=function(s) s.position_enum=nil end,
    invalid_quest_enum=function(s) s.position_enum="QUEST" end,
    negative_local_stage=function(s) s.stage=-1 end,
    negative_remote_stage=function(s) s.player["get_CurrentStage()"]=-1 end,
    invalid_local_stage=function(s) s.stage="502" end,
    different_player=function(s) s.owner=object("app.HunterCharacter", 88) end,
    absent_manager=function(s) s.mgr=nil end,
    absent_slot=function(s) s.info=nil end,
    absent_character=function(s) s.owner=nil end,
    lookup_exception=function(s) s.lookup_error=true end,
    owner_exception=function(s) s.owner_error=true end,
    npc=function(s) s.actor=object("app.NpcCharacter",77) end,
    npc_jack=function(s) s.player.NpcJack._State=1 end,
    unknown_jack=function(s) s.player.NpcJack=nil end,
    master=function(s) s.actor["get_IsMaster()"]=true end,
    master_holder=function(s) s.holder["get_IsMaster()"]=true end,
    destroyed=function(s) s.holder["get_IsDestroyed()"]=true end,
    wrong_context=function(s) s.actor["get_HunterContext()"]=object("app.cHunterContext",180) end,
    no_index=function(s) s.player["get_MemberIndexValid()"]=false end,
    bad_slot=function(s) s.player["get_StableMemberIndex()"]=-1 end,
    bad_lobby=function(s) s.player["get_NetworkLobbyIndex()"]=-1 end,
    invalid_gameobject=function(s) s.go["get_Valid()"]=false end,
    primary=function(s) s.own.primary=true end,
    shared_face=function(s) s.other.face=s.own.face end,
    shared_mesh=function(s) s.other.targets={{mesh=s.mesh}} end,
    shared_instance=function(s) s.ctx.instances[2].mesh=s.mesh end,
    unknown_instance=function(s) s.ctx.instances[1].__wmp_actor_root=nil end,
    protected_mesh=function(s) s.ctx.parts={{mesh=s.mesh}} end,
    preview=function(s) s.ctx.preview_open=true end,
    transition=function(s) s.ctx.last_gate="loading" end,
    cutscene=function(s) s.ctx.cs_scene_search=true end,
}
local n=0
for name, change in pairs(reject) do
    local s=fixture()
    change(s)
    s.expect_rejection(name)
    n=n+1
end
print("PASS same-stage lobby/quest and " .. n .. " guarded rejections")

-- The stable slot and its exact current instance prove only removal.
do
    local s=fixture()
    assert(s.rebuild()==1, "verified lobby remote with different stage must retire only its old rig")
    assert(s.position_reads>0 and s.queries>0 and s.owners>0 and not s.bad_query and s.waiting(), "missing PlayerManager actor proof")
    s.only_target_removed()
    assert(not s.tick(514) and not s.tick(515) and s.waiting(), "different stage became ready or was discarded")
    assert(not s.tick(530) and s.waiting() and s.mesh_reads==0, "inspected a foreign-stage mesh")
    s.player["get_CurrentStage()"]=502
    s.info["get_CharacterValid()"]=false
    assert(not s.tick(545) and s.waiting())
    s.info["get_CharacterValid()"]=true
    s.mesh["get_MeshReady()"]=false
    assert(not s.tick(560) and s.waiting())
    s.mesh["get_MeshReady()"]=true
    assert(not s.tick(574) and s.tick(575) and not s.waiting())
    assert(not s.tick(590), "same request became ready twice")
    s.only_target_removed()
end
-- Neither a replacement player nor a new local scene may inherit a queued proof.
for _, change in ipairs({"slot","stage","quest","position","slot_number"}) do
    local s=fixture()
    assert(s.rebuild()==1 and s.waiting())
    s.player["get_CurrentStage()"]=502
    if change=="slot" then s.owner=object("app.HunterCharacter", 177)
    elseif change=="stage" then s.stage=103
    elseif change=="slot_number" then s.player["get_StableMemberIndex()"]=8
    elseif change=="position" then s.player["get_CurrentStage()"]=103; s.position=QUEST_POSITION
    else s.quest=true end
    assert(not s.tick(515) and not s.waiting() and s.mesh_reads==0, "stale " .. change .. " proof")
end
print("PASS cross-stage lobby retirement, delayed readiness, slot/scene replacement, original settle schedule")

-- Replay actual equipment pre/post callbacks, including a same-frame burst.
-- Both protected rigs, their bindings and their cached state survive every step.
local function departures(s, spacing)
    local unchanged = s.protect_primary_and_other()
    local last
    for i = 1,4 do
        last = 500 + (i-1)*spacing
        s.ctx.frame = last
        assert(s.event() == (i==1 and 1 or 0), "unexpected retirement count at event " .. i)
        assert(s.faces==1 and s.meshes==1 and s.released==i and s.empty_releases==i-1)
        assert(s.waiting() and not s.tick(last) and s.mesh_reads==0)
        unchanged()
    end
    return last, unchanged
end
for _,spacing in ipairs({0,1}) do
    local s = fixture()
    local last, unchanged = departures(s,spacing)
    local expiry, scans = last + 15*12, 0
    for frame=last+1,expiry+30 do
        if s.tick(frame) then
            scans = scans+1
            assert(frame==expiry, "a superseded or early request triggered a scan")
        end
        assert(s.waiting()==(frame<expiry))
        assert(s.mesh_reads==0, "foreign-stage mesh was queried")
        unchanged()
    end
    assert(scans==1, "expiry must return control to normal discovery once")
    assert(s.faces==1 and s.meshes==1 and s.released==4 and s.empty_releases==3)
end
print("PASS four departures in one or four frames, one expiry rescan, zero foreign mesh reads")

do
    local s = fixture()
    local last, unchanged = departures(s,1)
    -- The first retry finds the same foreign-stage actor. Its next slot is
    -- last+30, but a return callback at last+24 must replace that schedule.
    for frame=last+1,last+23 do assert(not s.tick(frame) and s.waiting()) end
    assert(s.mesh_reads==0)
    local returned = last+24
    s.ctx.frame, s.player["get_CurrentStage()"] = returned, s.stage
    assert(s.owner==s.actor and s.event()==0 and s.waiting())
    assert(s.released==5 and s.empty_releases==4 and s.faces==1 and s.meshes==1)
    local queries, scans = s.queries, 0
    for frame=returned,returned+15*12+1 do
        if s.tick(frame) then
            scans = scans+1
            assert(frame==returned+15, "return callback did not replace the stale deadline")
        end
        if frame<returned+15 then
            assert(s.waiting() and s.mesh_reads==0 and s.queries==queries, "old retry survived the return")
        else
            assert(not s.waiting() and s.mesh_reads==1)
        end
        unchanged()
    end
    assert(scans==1 and s.faces==1 and s.meshes==1 and s.released==5)
end
print("PASS returning instance replaces old retry, one same-stage readiness scan, protected owners untouched")
