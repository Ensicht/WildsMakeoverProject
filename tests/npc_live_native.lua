-- Run from the repository root: lua54 tests/npc_live_native.lua [runtime-root]
local runtime = arg[1] or "src/runtime"
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile(runtime .. "/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local Native = require("WildsMakeoverProject.NpcNative")
local Driver = require("WildsMakeoverProject.NpcDriver")
local Reload = require("WildsMakeoverProject.NpcLiveReload")
local HumanSize = require("WildsMakeoverProject.NpcHumanSize")
local FaceCodec = require("WildsMakeoverProject.StaticFaceCodec")
local npc, sequence = "NPC101_00_004", 0
local function equal(actual, expected, label)
    assert(actual == expected, (label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function definition(name)
    return {get_full_name=function() return name end, get_crc_hash=function() return 123 end}
end
local Object = {}
Object.__index = Object
function Object:get_field(name) return self.fields[name] end
function Object:set_field(name,value)
    if self.before_set then self.before_set(name,value) end
    self.fields[name]=value
end
function Object:get_type_definition() return self.definition end
function Object:get_size() return self.length end
function Object:get_element(index) return self.fields[index] end
function Object:call(name, ...)
    self.calls[#self.calls+1] = {name, ...}
    local value = self.methods[name]
    assert(value ~= nil, "unexpected engine method " .. name)
    if type(value) == "function" then return value(self, ...) end
    return value
end
local function object(name, fields, methods)
    sequence = sequence + 1
    return setmetatable({id=sequence, definition=definition(name), fields=fields or {}, methods=methods or {}, calls={}}, Object)
end

local function fixture(options)
    options = options or {}
    local env = {time=0, loading=false, loaded=true, requests=0, resolutions=0, scopes=0, scope_depth=0}
    env.root = object("via.GameObject", {}, {get_Valid=true})
    env.source = object("app.user_data.NpcVisualSetting", {_ParamPackOwCategory=9})
    env.owner = object("app.mcNpcVisualController", {_Owner=env.root, _VisualSetting=env.source, _IsDestroy=false},
        {["isBodyReady()"]=true, ["get_IsEnd()"]=true})
    env.creators, env.meshes = {}, {}
    for i=0,4 do
        local mesh = object("via.render.Mesh", {}, {["get_MeshReady()"]=true, ["get_MaterialReady()"]=true})
        env.meshes[i] = mesh
        local root = object("via.GameObject", {}, {get_Valid=true, ["getComponent(System.Type)"]=function(_, kind)
            equal(kind, "via.render.Mesh", "render component type")
            return env.meshes[i]
        end})
        env.creators[i] = object("app.ArmorCreator", {_Object=root,_VisualSetting=env.source}, {["get_IsReady()"]=true})
    end
    -- REFramework can return the armor array without the Lua array helpers.
    local array = object("app.mcNpcVisualController.cHunterEquipCreator.cArmorCreator[]", env.creators)
    array.length, array.get_size, array.get_element = 5, false, false
    function array.definition:get_method(signature)
        equal(signature, "Get(System.Int32)")
        return {call=function(_, receiver, index)
            equal(receiver, array)
            assert(index >= 0 and index < receiver.length, "armor slot out of bounds")
            return receiver.fields[index]
        end}
    end
    env.owner.fields._HunterEquipCreator = object("app.HunterEquipCreator", {_ArmorCreator=array})
    env.entity = object("app.cMasterNpcControllerEntity", {}, {
        get_VisualController=function() return env.owner end,
        ["requestVisualRecreate(System.Boolean, System.Boolean)"]=function(receiver, force, external)
            equal(env.scope_depth,1,"request must run inside the native global frame")
            equal(receiver, env.entity, "request receiver")
            equal(force, true, "force private USER reconstruction")
            equal(external, false, "retain native external source")
            env.requests = env.requests + 1
            if env.request_error then error(env.request_error,0) end
            if env.recreate then env.recreate() end
        end})
    local access = object("app.NpcAccessor", {}, {get_NpcEntity=function() return env.entity end})
    env.info = object("app.cNpcManageInfo", {}, {get_CharacterValid=true, get_NpcAccessor=access})
    local flow = object("app.GameFlowManager", {}, {get_Loading=function() return env.loading end})
    local sdk = {typeof=function(name) return name end,
        get_managed_singleton=function(name) equal(name,"app.GameFlowManager"); return flow end,
        find_type_definition=function(name)
            equal(name, "System.Array")
            return {get_method=function(_, signature)
                equal(signature, "GetLength(System.Int32)")
                return {call=function(_, receiver, dimension)
                    equal(receiver, array)
                    equal(dimension, 0)
                    return receiver.length
                end}
            end}
        end}
    local api = {identity=function(value) return value and value.id end,
        get_field=function(value, field) return value:get_field(field) end,
        retain=function(value)
            if env.check_appearance_scope then equal(env.scope_depth,1,"appearance snapshot retain scope") end
            value.refs=(value.refs or 0)+1; return true
        end,
        release=function(value)
            if env.check_appearance_scope then equal(env.scope_depth,1,"appearance snapshot release scope") end
            value.refs=value.refs-1; assert(value.refs>=0); return true
        end}
    local reader = {ordered_ids={npc}, resolve=function(_, id)
        equal(id,npc,"NPC identity")
        env.resolutions = env.resolutions+1
        return env.loaded and env.info or nil
    end}
    local scope = options.scope
    if scope == nil then
        scope = function(callback)
            env.scopes,env.scope_depth=env.scopes+1,env.scope_depth+1
            local result=table.pack(pcall(callback))
            env.scope_depth=env.scope_depth-1
            if not result[1] then error(result[2],0) end
            return table.unpack(result,2,result.n)
        end
    elseif scope == false then scope=nil end
    env.native = Native.new(sdk, api, reader, nil, nil, nil, scope)
    env.driver = Driver.new({native=env.native, api=api, service={policy={invalidate_npcs=function() end}}})
    env.reader, env.api, env.access = reader, api, access
    function env:token(outfit)
        return {owner=self.native:key(self.owner), actor=self.root.id, input=self.source.id, outfit=outfit}
    end
    return env
end

local function appearance_fixture()
    local env=fixture()
    env.authored=object("app.characteredit.protagonist.cXXAppearance")
    env.copied=object("app.characteredit.protagonist.cXXAppearance")
    env.source.fields._CharacterEditAppearance=object("app.user_data.CharacterEditAppearance",{_Appearance=env.authored})
    env.original=object("app.user_data.NpcVisualSetting",{_Gender=0})
    env.context=object("app.characteredit.cContext")
    env.editor=object("app.characteredit.cEditor")
    env.chara=object("app.mcCharaMakeController",{_Appearance=env.copied,_Context=env.context,
        _Editor=env.editor,IsUnapplicable=false})
    env.check_appearance_scope=true
    env.chara.before_set=function() equal(env.scope_depth,1,"appearance typed clear/rollback must remain in the native scope") end
    env.character=object("app.HunterCharacter",{}, {get_GameObject=env.root,get_CharaMakeController=env.chara})
    env.access.methods.get_Character=env.character
    env.extra_parts=0
    env.accepted=false
    env.acceptance=function() return env.accepted end
    env.recreate=function()
        env.owner.fields._VisualSetting=env.original
        env.accepted=true
        env.snapshot_refs_at_request=env.copied.refs or 0
        -- Native setupCharaMake(nil) only marks this flag; it keeps _Appearance.
        env.chara.fields.IsUnapplicable=true
        -- Native applyOnHeadJointsConstructed reads _Appearance even when that
        -- flag is true, generating player editing parts on the new native Face.
        if env.chara.fields._Appearance then env.extra_parts=env.extra_parts+1 end
    end
    return env
end

do
    local env = fixture()
    local chest, outfit = env.creators[1], "ch03_035_0012"
    chest.fields._Object.methods.get_Valid = true
    chest.fields._Object.methods.get_Name = "custom_author_breastplate"
    chest.fields._VisualSetting = nil
    assert(select(3,env.native:variant_target(npc,{[outfit]=true})) == "armor_pending")
    chest.fields._VisualSetting = env.source
    local slot = object("app.user_data.ArmorPartData",{_IsInstantiate=true,_ArmorID=35,_ArmorSubID=1})
    local slots = object("app.user_data.ArmorPartData[]",{[1]=slot})
    slots.length = 2
    env.source.fields._Gender = 1
    local equip = object("app.user_data.NpcHunterEquipData",{
        _ArmorData=object("app.user_data.ArmorData",{_ArmorParts=slots}),
    })
    env.source.fields._HunterEquipData = equip
    local accepted, token = env.native:variant_target(npc,{[outfit]=true})
    assert(accepted and token.variant_only and token.outfit==outfit and token.input==env.source.id)
    env.creators[0].fields._Object = nil
    assert(env.native:reload_status(npc,token),"a native hidden helmet blocked material refresh")
    assert(select(3,env.native:variant_target(npc,{ch03_057_0012=true})) == "variant_outfit_not_worn")
    assert(#chest.fields._Object.calls > 0)
    for _, call in ipairs(chest.fields._Object.calls) do
        assert(call[1] ~= "get_Name", "variant selection inferred outfit identity from the prefab root")
    end
    env.source.fields._HunterEquipData = nil
    chest.fields._Object = nil
    chest.methods["get_IsReady()"] = false
    assert(select(3,env.native:variant_target(npc,{[outfit]=true})) == "variant_outfit_not_worn",
        "ready native clothes without an instantiated armor chest appeared to be loading")
    env.source.fields._HunterEquipData = equip
    assert(select(3,env.native:variant_target(npc,{[outfit]=true})) == "armor_pending",
        "the selected chest was classified as unworn while its creator was pending")
    assert(env.requests == 0,"variant selection submitted a native model rebuild")
end

-- Reset Scripts loses Lua ownership tables while a private controller input
-- has no URI. Its own Access/ParamHolder still identifies the selected form.
local function source_fixture()
    local env = fixture()
    env.used = object("app.user_data.NpcVisualSetting", {}, {get_URI=function(self) return self.uri end})
    env.used.uri = "GameDesign/NPC/Character/Main/NPC101_00_004/Data/NPC101_00_004_VisualSetting_99.user"
    env.param = object("app.NpcParamHolder", {}, {get_UsedVisualSetting=function() return env.used end})
    env.access.methods.get_ParamHolder = function() return env.param end
    env.owner.fields._Access = env.access
    env.source.methods.get_URI = ""
    env.source_info = {owner=env.owner, key=env.native:key(env.owner), source=env.source,
        object=env.root, input_event=true, accept_field="_VisualSetting", bindings={}}
    return env
end
do
    local env = source_fixture()
    local uri = assert(env.native:reload_source_uri(env.source_info))
    equal(uri,env.used.uri,"form URI must come from the current ParamHolder")
    equal(env.source_info.source,env.source,"source discovery rewrote the input receipt")
    equal(env.owner.fields._VisualSetting,env.source,"source discovery changed the visible model")
    equal(env.requests,0,"source discovery submitted a rebuild")
end
for _, missing in ipairs({"access","holder","uri"}) do
    local env = source_fixture()
    if missing == "access" then env.owner.fields._Access = nil
    elseif missing == "holder" then env.param = nil
    else env.used.uri = "" end
    local uri,reason = env.native:reload_source_uri(env.source_info)
    equal(uri,nil,"missing form source")
    equal(reason,"baseline_source_pending","missing form source must remain retryable")
    equal(env.owner.fields._VisualSetting,env.source,"missing source changed the visible model")
end
for _, changed in ipairs({"entity","input","holder_during_read"}) do
    local env = source_fixture()
    if changed == "entity" then
        env.access.methods.get_NpcEntity = object("app.cMasterNpcControllerEntity", {}, {get_VisualController=object("other controller")})
    elseif changed == "input" then env.owner.fields._VisualSetting = object("app.user_data.NpcVisualSetting")
    else
        env.used.methods.get_URI = function(self)
            env.param = object("app.NpcParamHolder", {}, {get_UsedVisualSetting=env.used})
            return self.uri
        end
    end
    local uri,reason = env.native:reload_source_uri(env.source_info)
    equal(uri,nil,"changed source owner")
    equal(reason,"baseline_source_changed","another owner cannot provide the form source")
    equal(env.requests,0,"changed source submitted a rebuild")
end
print("PASS reset-private input recovers its current ParamHolder form URI without guessing or rebinding")

do
    local env=appearance_fixture()
    env.native:request_reload(assert(env.native:reload_target(npc)),env.original,env.source,env.acceptance)
    equal(env.extra_parts,0,"cancelled NPC generated independent player eyebrows on its native Face")
    equal(env.snapshot_refs_at_request,1,"copied appearance snapshot must survive typed clear and native request")
    equal(env.chara.fields._Appearance,nil,"native-only input retained copied player appearance")
    equal(env.chara.fields.IsUnapplicable,true,"native-only input must disable ordinary appearance application")
    equal(env.chara.fields._Context,env.context,"native context must not be raw-cleared")
    equal(env.chara.fields._Editor,env.editor,"unrelated native editor must not be raw-cleared")
    equal(env.copied.refs,0,"successful request releases the temporary appearance snapshot")
    assert(env.authored~=env.copied,"native setAppearance copy must have a distinct identity")
end

for _, failure in ipairs({"native_request","native_rejection","no_hook","scope_failure"}) do
    local env=appearance_fixture()
    if failure=="native_request" then env.request_error="recreate_error"
    elseif failure=="native_rejection" then env.recreate=function() end
    elseif failure=="no_hook" then
        env.recreate=function()
            -- An owner readback alone cannot replace the input hook's accepted receipt.
            env.owner.fields._VisualSetting=env.original
        end
    else env.native.with_global_frame=function() return nil,"scope_failed" end end
    local ok=pcall(env.native.request_reload,env.native,assert(env.native:reload_target(npc)),env.original,env.source,env.acceptance)
    equal(ok,failure=="native_rejection" or failure=="no_hook","request failure outcome")
    equal(env.chara.fields._Appearance,env.copied,failure.." lost the previous copied appearance")
    equal(env.chara.fields.IsUnapplicable,false,failure.." lost the previous apply flag")
    equal(env.copied.refs or 0,0,failure.." retained the temporary appearance snapshot")
end

do
    local env=appearance_fixture()
    local next_input=object("app.user_data.NpcVisualSetting",{
        _CharacterEditAppearance=object("app.user_data.CharacterEditAppearance")})
    env.recreate=function() env.owner.fields._VisualSetting=next_input end
    env.native:request_reload(assert(env.native:reload_target(npc)),next_input,env.source,env.acceptance)
    equal(env.chara.fields._Appearance,env.copied,"non-null replacement unnecessarily cleared appearance")
    equal(env.chara.fields.IsUnapplicable,false,"non-null replacement changed the apply flag")
end

-- A hot edit must discard the old copy even if both presets use the same
-- stock female prefab and the incoming appearance is non-null.
for _, accepted in ipairs({true,false}) do
    local env=appearance_fixture()
    local donor = object("app.characteredit.protagonist.cXXAppearance")
    local next_input=object("app.user_data.NpcVisualSetting",{
        _CharacterEditAppearance=object("app.user_data.CharacterEditAppearance",{_Appearance=donor})})
    env.recreate=function()
        equal(env.chara.fields._Appearance,nil,"old face survived into the new assembly")
        equal(env.chara.fields.IsUnapplicable,true,"old edit flag survived")
        if accepted then
            env.owner.fields._VisualSetting=next_input
            env.chara.fields._Appearance=donor
            env.chara.fields.IsUnapplicable=false
            env.accepted=true
        end
    end
    env.native:request_reload(assert(env.native:reload_target(npc)),next_input,env.source,env.acceptance,nil,true)
    equal(env.chara.fields._Appearance,accepted and donor or env.copied,"new copy lost or old copy not restored")
    equal(env.chara.fields.IsUnapplicable,false)
    equal(env.copied.refs,0)
end

for _, owned in ipairs({false,"different_input"}) do
    local env=appearance_fixture()
    local other=owned and object("app.user_data.NpcVisualSetting") or nil
    env.recreate=function() env.owner.fields._VisualSetting=env.original end
    env.native:request_reload(assert(env.native:reload_target(npc)),env.original,other,env.acceptance)
    equal(env.chara.fields._Appearance,env.copied,"unowned external appearance was cleared")
    equal(env.chara.fields.IsUnapplicable,false,"unowned external appearance apply flag was changed")
end
print("PASS native-only restore clears owned copied appearance before head callbacks and rolls back failed requests")

-- Loading and unfinished native reconstruction do not submit a second request.
do
    local env = fixture()
    env.driver.prepare = function() error("busy/loading NPC reached projection construction") end
    local reload = Reload.new({driver=env.driver, reader=env.reader, now=function() return env.time end,
        ready=function() return not env.native:loading() end, complete=function() return "ready" end})
    env.loading = true
    reload:configure({faces={[npc]=true}})
    assert(reload:work())
    equal(env.resolutions,0,"loading scene resolved actors")
    equal(env.requests,0,"loading scene submitted a rebuild")
    env.loading, env.time = false, 0.1
    env.owner.methods["isBodyReady()"] = false
    assert(reload:work())
    equal(env.requests,0,"busy controller submitted a rebuild")
    equal(reload.jobs[npc].reason,"npc_busy")
    local token = env:token("ch03_035_0012")
    local ready, reason = env.native:reload_status(npc,token)
    equal(ready,false); equal(reason,"model_pending")
    env.owner.methods["isBodyReady()"], env.owner.methods["get_IsEnd()"] = true,false
    local ok, _, why = env.driver:reload(npc)
    equal(ok,false); equal(why,"npc_busy")
    ready, reason = env.native:reload_status(npc,token)
    equal(ready,false); equal(reason,"model_pending")
    equal(env.requests,0)
    env.owner.methods["get_IsEnd()"] = true
    assert(env.native:reload_status(npc,token))
end

-- The verified high-level entity wrapper owns reconstruction and activation.
do
    local env = fixture()
    local target = assert(env.native:reload_target(npc))
    equal(target.entity,env.entity); equal(target.owner,env.owner); equal(target.source,env.source)
    env.native:request_reload(target)
    equal(env.requests,1)
    equal(env.scopes,1,"one native global frame per request")
    equal(env.scope_depth,0,"request closed its native global frame")
    for _, call in ipairs(env.owner.calls) do
        assert(not call[1]:find("requestVisualRecreate",1,true),"controller bypassed the entity activation wrapper")
    end
end

-- A missing native bridge must fail before the destructive entity request.
do
    local env=fixture({scope=false})
    local target=assert(env.native:reload_target(npc))
    local ok,reason=pcall(env.native.request_reload,env.native,target)
    equal(ok,false)
    assert(reason:find("native_global_frame_unavailable",1,true),"missing scope reason was lost")
    equal(env.requests,0,"missing bridge fell back to an unprotected request")
    equal(env.scopes,0)
    assert(env.native:reload_status(npc,env:token()),"missing hot-reload bridge blocked ordinary readiness reads")
end

-- Native entry rejection and entity errors do not trigger an unprotected retry.
do
    local env=fixture({scope=function() error("native_scope_rejected",0) end})
    local ok,reason=pcall(env.native.request_reload,env.native,assert(env.native:reload_target(npc)))
    equal(ok,false);equal(reason,"native_scope_rejected")
    equal(env.requests,0,"rejected scope still called the entity")
end
do
    local env=fixture({scope=function() return nil,"native_context_unavailable" end})
    local ok,reason=pcall(env.native.request_reload,env.native,assert(env.native:reload_target(npc)))
    equal(ok,false);equal(reason,"native_context_unavailable")
    equal(env.requests,0,"unavailable native context still called the entity")
end
do
    local env=fixture({scope=function() return nil end})
    local ok,reason=pcall(env.native.request_reload,env.native,assert(env.native:reload_target(npc)))
    equal(ok,false);equal(reason,"native_global_frame_not_accepted")
    equal(env.requests,0,"unaccepted scope still called the entity")
end
do
    local env=fixture()
    env.request_error="native_entity_failed"
    local ok,reason=pcall(env.native.request_reload,env.native,assert(env.native:reload_target(npc)))
    equal(ok,false);equal(reason,"native_entity_failed")
    equal(env.requests,1,"entity failure caused a second request")
    equal(env.scopes,1)
    equal(env.scope_depth,0,"entity error escaped without closing the scope")
end

-- An already-resolved controller might be replaced by a scene, a
-- configuration commit, or native reconstruction during prebuild.
for _, changed in ipairs({"owner","actor","input","scene","loading","job"}) do
    local env=fixture()
    local target=assert(env.native:reload_target(npc))
    if changed=="owner" then
        env.owner=object("app.mcNpcVisualController",{_Owner=env.root,_VisualSetting=env.source},
            {["isBodyReady()"]=true,["get_IsEnd()"]=true})
    elseif changed=="actor" then
        env.owner.fields._Owner=object("via.GameObject",{}, {get_Valid=true})
    elseif changed=="input" then
        env.owner.fields._VisualSetting=object("app.user_data.NpcVisualSetting")
    elseif changed=="scene" then
        env.native:scene()
    elseif changed=="loading" then
        env.loading=true
    end
    local ok,reason=pcall(env.native.request_reload,env.native,target,nil,nil,nil,function() return changed~="job" end)
    equal(ok,false,"obsolete request: "..changed)
    equal(reason,changed=="loading" and "reload_scene_pending" or "reload_owner_changed")
    equal(env.requests,0,"obsolete receiver got a native rebuild")
end
do
    local env=fixture()
    local queued=true
    local ticket={}
    env.driver.prepare=function()
        queued=false
        return ticket
    end
    env.driver.finish=function(_,tx,accepted)
        equal(tx,ticket)
        equal(accepted,false)
        tx.finished=true
    end
    local ok,_,reason=env.driver:reload(npc,nil,function() return queued end)
    equal(ok,false)
    equal(reason,"reload_owner_changed")
    equal(ticket.finished,true,"superseded prebuild was retained")
    equal(env.requests,0)
end

-- A fresh resolution must match the accepted controller, actor and input.
for _, changed in ipairs({"owner","actor","input"}) do
    local env = fixture()
    local token = env:token()
    if changed == "owner" then
        env.owner = object("app.mcNpcVisualController", {_Owner=env.root,_VisualSetting=env.source,_IsDestroy=false},
            {["isBodyReady()"]=true,["get_IsEnd()"]=true})
    elseif changed == "actor" then env.owner.fields._Owner = object("via.GameObject", {}, {get_Valid=true})
    else env.owner.fields._VisualSetting = object("app.user_data.NpcVisualSetting") end
    local ok, reason = env.native:reload_status(npc,token)
    equal(ok,false,changed .. " replacement"); equal(reason,"reload_owner_changed")
end
do
    local env = fixture()
    local token = env:token()
    env.loaded = false
    local ok, reason = env.native:reload_status(npc,token)
    equal(ok,false); equal(reason,"npc_not_loaded")
    env.loaded = true
    env.owner.fields._IsDestroy = true
    equal(env.native:reload_target(npc),nil,"destroyed controller")
end

-- An absent, incomplete, or unrelated list remains pending until native armor is ready.
do
    local env = fixture()
    local token = env:token("ch03_035_0012")
    local equip = env.owner.fields._HunterEquipCreator
    local array = equip.fields._ArmorCreator
    equip.fields._ArmorCreator = nil
    equal(select(2, env.native:reload_status(npc, token)), "armor_pending")
    equip.fields._ArmorCreator = object("System.Object")
    equal(select(2, env.native:reload_status(npc, token)), "armor_pending")
    equip.fields._ArmorCreator = array
    array.length = 4
    equal(select(2, env.native:reload_status(npc, token)), "armor_pending")
    array.length = 5
    assert(env.native:reload_status(npc, token))
end

-- Every rendered armor slot needs both its mesh and material to be ready.
for i=0,4 do
    local env = fixture()
    local token = env:token("ch03_035_0012")
    for _, pending in ipairs({"creator","mesh","material"}) do
        local node = pending == "creator" and env.creators[i] or env.meshes[i]
        local method = pending == "creator" and "get_IsReady()"
            or pending == "mesh" and "get_MeshReady()" or "get_MaterialReady()"
        node.methods[method] = false
        local ok, reason = env.native:reload_status(npc,token)
        equal(ok,false,"slot " .. i .. " " .. pending)
        equal(reason,pending == "creator" and "armor_pending" or "mesh_pending")
        node.methods[method] = true
        assert(env.native:reload_status(npc,token))
    end
end

-- Ready creators can briefly still belong to the previous visual input.
-- Each required slot must read back the accepted input before completion.
do
    local env = fixture()
    local old = object("app.user_data.NpcVisualSetting")
    local token = env:token("ch03_035_0012")
    for i=0,4 do
        local creator = env.creators[i]
        creator.fields._VisualSetting = old
        local ready, reason = env.native:reload_status(npc, token)
        equal(ready, false, "previous visual input completed slot " .. i)
        equal(reason, "armor_pending")
        creator.fields._VisualSetting = env.source
        local part = creator.fields._Object
        part.methods.get_Valid = false
        ready, reason = env.native:reload_status(npc, token)
        equal(ready, false, "destroyed object completed slot " .. i)
        equal(reason, "mesh_pending")
        part.methods.get_Valid = true
    end
    assert(env.native:reload_status(npc, token), "optional sixth slot blocked outfit completion")
end

-- Body meshes can finish before CharacterEdit creates its head-region parts.
-- Its native finish getter returns true early when IsUnapplicable is true.
for _, kind in ipairs({"app.NpcCharacter","app.HunterCharacter"}) do
    local env = fixture()
    local token = env:token("ch03_035_0012")
    env.source.fields._CharacterEditAppearance = object("app.user_data.CharacterEditAppearance")
    env.head_ready = false
    local chara = object("app.mcCharaMakeController", {IsUnapplicable=false}, {
        ["isFinishPartsSetup()"]=function(self) return self.fields.IsUnapplicable or env.head_ready end})
    local character = object(kind, {}, {get_GameObject=env.root,get_CharaMakeController=chara})
    env.access.methods.get_Character = character
    local ready,reason = env.native:reload_status(npc,token)
    equal(ready,false,"body-ready input completed before head parts finished")
    equal(reason,"head_parts_pending","head generation pending reason")
    env.head_ready,chara.fields.IsUnapplicable = true,true
    ready,reason = env.native:reload_status(npc,token)
    equal(ready,false,"unapplicable CharacterEdit finish shortcut completed the input")
    equal(reason,"head_parts_pending")
    chara.fields.IsUnapplicable = false
    assert(env.native:reload_status(npc,token),"finished head and body did not complete")
    character.methods.get_GameObject = object("via.GameObject", {}, {get_Valid=true})
    ready,reason = env.native:reload_status(npc,token)
    equal(ready,false,"another character supplied head completion")
    equal(reason,"head_parts_pending")
    env.source.fields._CharacterEditAppearance = nil
    env.access.methods.get_Character = function() error("native-only restore must not inspect old CharacterEdit") end
    assert(env.native:reload_status(npc,token),"native-only input waited for copied head parts")
end
print("PASS head-part completion waits for applied CharacterEdit regions on NPC and Hunter characters")

do
    local env = fixture()
    local token = env:token()
    token.unchanged = true
    env.source.fields._Gender = 0
    env.source.fields._CharacterEditAppearance = object("app.user_data.CharacterEditAppearance", {
        _Appearance=object("app.characteredit.tribes.cXYAppearance"),
    })
    env.access.methods.get_Character = function() error("already-native male must not be put through face work") end
    assert(env.native:reload_status(npc,token), "unmodified male original face was gated on CharacterEdit")
    env.owner.fields._VisualSetting = object("app.user_data.NpcVisualSetting")
    equal(select(2,env.native:reload_status(npc,token)),"reload_owner_changed",
        "unmodified receipt accepted a different native input")
end

do
    local env = appearance_fixture()
    local token = env:token("ch03_035_0012")
    token.edit_face,token.selected_face = true,true
    env.chara.methods["isFinishPartsSetup()"] = true
    env.authored.methods.get_PhysiqueStyle,env.copied.methods.get_PhysiqueStyle = 2,2
    local prefab = object("via.Prefab")
    local current_info = object("app.cFaceModelInfo",{_Prefab=prefab})
    local old_info = object("app.cFaceModelInfo",{_Prefab=prefab})
    env.source.fields._ModelData = object("app.cNpcBaseModelData",{_FaceInfo=current_info})
    local mesh, face
    face = object("via.GameObject",{}, {get_Valid=true,["getComponent(System.Type)"]=function(_, kind)
        equal(kind,"via.render.Mesh")
        return mesh
    end})
    mesh = object("via.render.Mesh",{}, {get_GameObject=face,["get_MeshReady()"]=true,["get_MaterialReady()"]=true})
    local creator = object("app.cFaceCreator", {
        _VisualSetting=object("app.user_data.NpcVisualSetting"),_ModelInfo=old_info,
        _Prefab=object("via.Prefab"),_Object=face,_Mesh=mesh}, {get_IsReady=true})
    env.owner.fields._FaceCreator = creator
    equal(select(2,env.native:reload_status(npc,token)),"face_creator_pending","old face input appeared complete")
    creator.fields._VisualSetting = env.source
    equal(select(2,env.native:reload_status(npc,token)),"face_creator_pending","old FaceInfo shared the same prefab")
    creator.fields._ModelInfo = current_info
    mesh.methods.get_GameObject = env.root
    equal(select(2,env.native:reload_status(npc,token)),"face_mesh_pending","stale Mesh owned by another object")
    mesh.methods.get_GameObject = face
    mesh.methods["get_MaterialReady()"] = false
    equal(select(2,env.native:reload_status(npc,token)),"face_mesh_pending")
    mesh.methods["get_MaterialReady()"] = true

    local capture = FaceCodec.capture_live_face
    FaceCodec.capture_live_face = function(_, appearance)
        if appearance.fields.face then return {face=appearance.fields.face} end
    end
    for _, style in ipairs({2,1,4,3}) do
        env.authored.methods.get_PhysiqueStyle,env.copied.methods.get_PhysiqueStyle = style,style
        env.authored.fields.face,env.copied.fields.face = nil,nil
        equal(select(2,env.native:reload_status(npc,token)),"face_appearance_pending","missing donor proof must stay pending")
        env.authored.fields.face,env.copied.fields.face = "preset:20","preset:17"
        equal(select(2,env.native:reload_status(npc,token)),"face_appearance_pending","old preset completed the correct face creator")
        env.copied.fields.face = "preset:20"
        assert(env.native:reload_status(npc,token),"same data in native detached copy did not finish")
    end
    FaceCodec.capture_live_face = capture

    token.selected_face = false
    env.source.fields._CharacterEditAppearance = nil
    env.access.methods.get_Character = function() error("independent native head has no editable appearance") end
    creator.fields._ModelInfo = old_info
    equal(select(2,env.native:reload_status(npc,token)),"face_creator_pending","clear completed before native Face arrived")
    creator.fields._ModelInfo = current_info
    assert(env.native:reload_status(npc,token),"restored native face did not finish")
end
print("PASS hot face readback distinguishes stale inputs, prefab assembly, detached preset values and native restore")

-- A throwing native readback fails one actor, does not mark it ready, and
-- leaves an unrelated queued NPC free to finish on its own live input.
do
    local good = "NPC112_00_040"
    local clock, complete = 0, {}
    local driver = {}
    function driver:reload(id)
        return true, {owner=id,actor=id,input=id,edit_face=true}
    end
    driver.native = {reload_status=function(_, id)
        if id == npc then error("native face lookup threw",0) end
        return true
    end}
    local reload = Reload.new({driver=driver, reader={ordered_ids={npc,good}}, now=function() return clock end,
        ready=function() return true end,complete=function(id)
            complete[id] = true
            return "ready"
        end})
    assert(reload:configure({faces={[npc]=true,[good]=true}}))
    for _=1,8 do
        clock = clock+0.1
        if not reload:work() then break end
    end
    local rows = reload:report().instances
    equal(rows[npc].status,"failed")
    equal(rows[npc].reason,"native face lookup threw")
    equal(rows[npc].model_ready,nil)
    equal(complete[npc],nil)
    equal(rows[good].status,"applied")
    equal(complete[good],true)
    assert(not reload:report().pending)
end
print("PASS a native NPC face readback error only fails its own queued actor")

do
    local env = fixture()
    local token = env:token("ch03_035_0012")
    env.meshes[4] = nil
    local ok, reason = env.native:reload_status(npc,token)
    equal(ok,false); equal(reason,"mesh_pending")
    env.creators[4] = nil
    ok, reason = env.native:reload_status(npc,token)
    equal(ok,false); equal(reason,"armor_pending")
    assert(env.native:reload_status(npc,env:token()),"restoring native equipment requires no hunter armor creators")
end

-- The live size consumer uses the verified original USER without a package event.
do
    local env = fixture()
    local original = object("app.user_data.NpcVisualSetting", {_ParamPackOwCategory=9,
        _BodySize=0, _OverwriteBodySize={_HasValue=false,_Value=1}})
    original.native_scale = 1
    local global_type, setting_type = definition("app.user_data.NpcGlobalParam"),
        definition("app.user_data.NpcGlobalParam.cModelSizeSetting")
    local global = object("app.user_data.NpcGlobalParam")
    global.definition = global_type
    local sizes = {[1]=1.7,[2]=1.4}
    local size = HumanSize.new({})
    local available = true
    size.metadata = {visual=original.definition, global=global_type, setting=setting_type, adult=1,
        global_get={call=function() return available and global or nil end},
        skeleton_get={call=function(_, source) equal(source,original,"size source"); return 2 end},
        setting_get={call=function(_, holder, kind)
            equal(holder,global)
            local setting = object("app.user_data.NpcGlobalParam.cModelSizeSetting", {_BodySize=sizes[kind]})
            setting.definition = setting_type
            return setting
        end},
        body={get_data=function(_, setting) return setting:get_field("_BodySize") end},
        scale_get={call=function(_, source, holder) equal(holder,global); return source.native_scale end}}
    env.native.size = size
    local info = {family="human", live_reload=true, input_event=true, route="recreate", source=env.source,
        owner=env.owner, object=env.root, key=env.native:key(env.owner), life_key="live:Nata", bindings={}}
    assert(not next(env.native.cores) and not next(env.native.size_pending))
    local plan = assert(env.native:human_size_plan(info,original))
    equal(plan.skeleton_type,2)
    assert(math.abs(plan.height-1.4) < 0.000001 and math.abs(plan.scale-1.4/1.7) < 0.000001)
    assert(info.human_size_plan ~= plan and info.human_size_plan.key == plan.key,"size receipt must contain detached scalars")
    equal(env.owner.fields._VisualSetting,env.source,"size planning replaced the current model")
    equal(original.fields._OverwriteBodySize._HasValue,false,"size planning modified the original USER")
    assert(not next(env.native.cores) and not next(env.native.size_pending),"live sizing required another package event")
    available = false
    local pending, reason = env.native:human_size_plan(info,original)
    equal(pending,nil)
    assert(reason:find("human_size_not_ready:",1,true)==1,"size pending reason was lost")
    equal(env.owner.fields._VisualSetting,env.source,"pending size planning replaced the current model")
    equal(env.requests,0,"pending size planning submitted a rebuild")
end

print("NPC live native target, completion and original-USER size consumers passed")
