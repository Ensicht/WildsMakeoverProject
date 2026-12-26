local Armor = require("WildsMakeoverProject.ArmorProfile")
local FaceCodec = require("WildsMakeoverProject.StaticFaceCodec")

local Native = {}
Native.__index = Native
local event_proof
local armor_creator_array = "app.mcNpcVisualController.cHunterEquipCreator.cArmorCreator[]"
local adult_female = { [1] = 5, [2] = 6, [3] = 7, [4] = 8 }
local adult_male = { [5] = 1, [6] = 2, [7] = 3, [8] = 4 }
local sized_humans = { [9] = true, [10] = true, [11] = true, [13] = true }
local native_face = "GameDesign/NPC/_Prefab/Model/HumanFace/ch00_900_"
local hunter_face_references = {
    [0] = "GameDesign/NPC/Character/Lobby/NPC111_01_003/Data/NPC111_01_003_01_VisualSetting.user",
    [1] = "GameDesign/NPC/Character/Main/NPC112_00_040/Data/NPC112_00_040_02_VisualSetting.user",
}
local default_male_face = "preset:1"
local default_female_face = "preset:17"

local function size_snapshot(plan)
    assert(type(plan) == "table" and type(plan.key) == "string", "invalid human size plan")
    local out, count = {}, 0
    for key, value in pairs(plan) do
        count = count + 1
        assert(count <= 16 and type(key) == "string" and (type(value) == "string" or type(value) == "boolean"
            or type(value) == "number" and value > -math.huge and value < math.huge), "non-scalar human size plan")
        out[key] = value
    end
    return out
end

local function access_key(context)
    local value = assert(context:get_field("TargetAccessKey"), "NPC access key unavailable")
    -- Reflected value types are fresh wrappers. Compare the native key's fields,
    -- not Lua wrapper identity, and use the same key when retiring the actor.
    local category, index = value:get_field("Category"), value:get_field("UniqueIndex")
    assert(math.type(category) == "integer" and category >= -2147483648 and category <= 2147483647
        and math.type(index) == "integer" and index >= -2147483648 and index <= 2147483647,
        "NPC access key fields unavailable")
    return tostring(category) .. ":" .. tostring(index)
end

local function read_uri(object)
    local ok, uri = pcall(function() return object:call("get_URI") end)
    if not ok then return nil, "error" end
    if uri == nil then return nil, "missing" end
    if type(uri) ~= "string" then return nil, "invalid_type" end
    return uri, uri == "" and "empty" or "value"
end

local function canonical_id(uri)
    if type(uri) ~= "string" then return nil end
    local id
    for value in uri:upper():gmatch("NPC%d%d%d_%d%d_%d%d%d") do
        if id and id ~= value then return nil, true end
        id = value
    end
    return id
end

local function native_npc_id(owner, reader)
    local function resolve(value)
        if type(value) == "number" then return reader.native_names[value] end
        if type(value) == "string" then return value:match("^NPC%d%d%d_%d%d_%d%d%d$") end
        if value == nil then return nil end
        return reader.fixed_names[value:get_field("_Value")]
    end
    local ok, id = pcall(function() return resolve(owner:call("get_NpcID")) end)
    if ok and id then return id end
    -- Stored serializable IDs and runtime IDs are different native enums.
    ok, id = pcall(function() return resolve(owner:get_field("_NpcID")) end)
    if ok then return id end
end

function Native.new(sdk, api, reader, binding, size, appearance_source, with_global_frame)
    local self = setmetatable({ sdk = sdk, api = api, reader = reader, binding = binding,
        size = size, appearance_source = appearance_source, with_global_frame = with_global_frame,
        components = {}, cores = {}, size_pending = {}, generation = 0 }, Native)
    for _, name in ipairs({ "app.NpcCharacterCore", "app.NpcPackageHolder", "app.NpcVisualCreator", "app.EventModelSetupper",
        "via.motion.Motion", "app.MeshSetting", "via.render.Mesh" }) do
        self.components[name] = assert(sdk.typeof(name), "NPC component type unavailable: " .. name)
    end
    return self
end

function Native:reload_target(id)
    local info = self.reader:resolve(id)
    if not info or info:call("get_CharacterValid") ~= true then return nil, "npc_not_loaded" end
    local access = info:call("get_NpcAccessor")
    local entity = access and access:call("get_NpcEntity")
    local owner = entity and entity:call("get_VisualController")
    local root = owner and owner:get_field("_Owner")
    local source = owner and owner:get_field("_VisualSetting")
    if not root or root:call("get_Valid") ~= true or not source or owner:get_field("_IsDestroy") == true then
        return nil, "npc_not_loaded"
    end
    if owner:call("isBodyReady()") ~= true or owner:call("get_IsEnd()") ~= true then return nil, "npc_busy" end
    return {id=id, generation=self.generation, entity=entity, owner=owner, source=source,
        actor=self.api.identity(root), access=access}
end

function Native:armor_creators(owner)
    local equip = owner:get_field("_HunterEquipCreator")
    local creators = equip and equip:get_field("_ArmorCreator")
    local definition = creators and creators:get_type_definition()
    if not definition or definition:get_full_name():gsub("%+", ".") ~= armor_creator_array then return nil end
    -- 装备列表可能以普通托管对象返回，通过原生数组方法读回。
    if not self.armor_creator_at then
        local array = self.sdk.find_type_definition("System.Array")
        local length = array and array:get_method("GetLength(System.Int32)")
        local get = definition:get_method("Get(System.Int32)")
        if not length or not get then return nil end
        self.armor_creator_length, self.armor_creator_at = length, get
    end
    return creators, self.armor_creator_length:call(creators, 0)
end

function Native:variant_target(id, outfits)
    local target, reason = self:reload_target(id)
    if not target then return false, nil, reason end
    local creators, count = self:armor_creators(target.owner)
    local chest = count and count >= 2 and self.armor_creator_at:call(creators, 1)
    local object = chest and chest:get_field("_Object")
    if not object or object:call("get_Valid") ~= true then
        local expected, instantiated = self:source_body_id(target.source,true)
        if instantiated == false or expected and not outfits[expected] then return false, nil, "variant_outfit_not_worn" end
        return false, nil, "armor_pending"
    end
    if chest:call("get_IsReady()") ~= true
        or not self:same(chest:get_field("_VisualSetting"),target.source) then return false, nil, "armor_pending" end
    local body, instantiated = self:source_body_id(target.source, true)
    if not body or instantiated ~= body or not outfits[body] then return false, nil, "variant_outfit_not_worn" end
    return true, {owner=self:key(target.owner), actor=target.actor, input=self.api.identity(target.source),
        outfit=body, variant_only=true}
end

function Native:reload_source_uri(info)
    if not info.input_event or not self:valid(info)
        or not self:same(info.owner:get_field("_VisualSetting"),info.source) then
        return nil,"baseline_source_changed"
    end
    local access = info.owner:get_field("_Access")
    if not access then return nil,"baseline_source_pending" end
    local entity = access:call("get_NpcEntity")
    if not entity or not self:same(entity:call("get_VisualController"),info.owner) then
        return nil,"baseline_source_changed"
    end
    local holder = access:call("get_ParamHolder")
    local candidate = holder and holder:call("get_UsedVisualSetting")
    local uri = candidate and read_uri(candidate)
    if not uri or uri == "" then return nil,"baseline_source_pending" end
    -- A main-VM reset can leave a URI-less private input on this controller.
    -- Use its actual native selector as an entrance, never as the baseline root.
    if not self:same(info.owner:get_field("_Access"),access)
        or not self:same(access:call("get_NpcEntity"),entity)
        or not self:same(entity:call("get_VisualController"),info.owner)
        or not self:same(access:call("get_ParamHolder"),holder)
        or not self:same(holder:call("get_UsedVisualSetting"),candidate)
        or not self:same(info.owner:get_field("_VisualSetting"),info.source) or not self:valid(info) then
        return nil,"baseline_source_changed"
    end
    return uri
end

local function check_reload_scope(native, target, is_current)
    local loading = native:loading()
    if target.generation ~= native.generation or is_current and not is_current() then
        error("reload_owner_changed", 0)
    end
    if loading then error("reload_scene_pending", 0) end
end

function Native:request_reload(target, replacement, owned_input, is_accepted, is_current, edit_face)
    if type(self.with_global_frame) ~= "function" then error("native_global_frame_unavailable",0) end
    local character, controller, appearance, unapplicable, root, cleared, held
    local function rollback_appearance()
        if cleared and target.generation == self.generation and not self:loading()
            and root:call("get_Valid") == true and self:same(target.owner:get_field("_Owner"),root)
            and self:same(character:call("get_CharaMakeController"),controller)
            and controller:get_field("_Appearance") == nil then
            controller:set_field("_Appearance",appearance)
            assert(self:same(controller:get_field("_Appearance"),appearance),"NPC appearance rollback failed")
            if controller:get_field("IsUnapplicable") == true then
                controller:set_field("IsUnapplicable",unapplicable)
            end
        end
    end
    local function finish_appearance(accepted)
        if not held then return end
        local restored, failure = true, nil
        if not accepted then restored, failure = pcall(rollback_appearance) end
        held = false
        assert(self.api.release(appearance)==true,"NPC appearance snapshot release failed")
        if not restored then error(failure, 0) end
    end
    -- The entity reselects UsedVisualSetting, requests the controller rebuild,
    -- and reactivates its ordered mini-component in the native update container.
    local called, ok, reason = pcall(self.with_global_frame,function()
        local submitted, failure=pcall(function()
            check_reload_scope(self, target, is_current)
            -- A projection may load resources and pump callbacks. Resolve the
            -- receiver again before writing to its controller or appearance.
            local current, unavailable = self:reload_target(target.id)
            if not current then error(unavailable, 0) end
            if current.actor ~= target.actor or not self:same(current.entity, target.entity)
                or not self:same(current.owner, target.owner) or not self:same(current.source, target.source) then
                error("reload_owner_changed", 0)
            end
            check_reload_scope(self, target, is_current)
            local previous_face = owned_input and self:same(owned_input, target.source)
                and owned_input:get_field("_CharacterEditAppearance")
            local replacement_face = replacement and replacement:get_field("_CharacterEditAppearance")
            if replacement and previous_face
                and (replacement_face == nil or edit_face and not self:same(previous_face, replacement_face)) then
                assert(type(is_accepted)=="function","NPC appearance acceptance unavailable")
                root=target.owner:get_field("_Owner")
                assert(self:same(target.owner:get_field("_VisualSetting"),target.source)
                    and self.api.identity(root)==target.actor,"NPC appearance owner changed")
                character=target.access and target.access:call("get_Character")
                assert(character and self:same(character:call("get_GameObject"),root),"NPC appearance character changed")
                controller=assert(character:call("get_CharaMakeController"),"NPC appearance controller unavailable")
                appearance=controller:get_field("_Appearance")
                if appearance then
                    unapplicable=controller:get_field("IsUnapplicable")
                    assert(type(unapplicable)=="boolean","NPC appearance apply flag unavailable")
                    assert(self.api.retain(appearance)==true,"NPC appearance snapshot retain failed")
                    held=true
                    cleared=true
                    -- 原生入口可保留旧捏脸。清除或更换已接管的捏脸时，
                    -- 先撤掉旧数据，再让本次原生重建初始化脸部。
                    controller:set_field("_Appearance",nil)
                    controller:set_field("IsUnapplicable",true)
                    assert(controller:get_field("_Appearance")==nil
                        and controller:get_field("IsUnapplicable")==true,"NPC appearance clear failed")
                end
            end
            check_reload_scope(self, target, is_current)
            target.entity:call("requestVisualRecreate(System.Boolean, System.Boolean)", true, false)
        end)
        finish_appearance(submitted and (not cleared or is_accepted()==true))
        if not submitted then error(failure,0) end
        return true
    end)
    if not called or ok ~= true then
        error(not called and ok or reason or "native_global_frame_not_accepted",0)
    end
end

function Native:reload_face_status(target, token, appearance, chara)
    local model = target.source:get_field("_ModelData")
    local head = model and model:get_field("_FaceInfo")
    local creator = target.owner:get_field("_FaceCreator")
    -- 已完成的脸部创建器必须使用本次输入和脸部资料。原生会复制 Prefab。
    if not head or not creator or not head:get_field("_Prefab") or not creator:get_field("_Prefab")
        or not self:same(creator:get_field("_VisualSetting"),target.source)
        or not self:same(creator:get_field("_ModelInfo"),head) or creator:call("get_IsReady") ~= true then
        return false, "face_creator_pending"
    end
    local face, mesh = creator:get_field("_Object"), creator:get_field("_Mesh")
    if not face or face:call("get_Valid") ~= true or not mesh
        or not self:same(self:component(face,"via.render.Mesh"),mesh)
        or not self:same(mesh:call("get_GameObject"),face)
        or mesh:call("get_MeshReady()") ~= true or mesh:call("get_MaterialReady()") ~= true then
        return false, "face_mesh_pending"
    end
    if token.selected_face then
        local expected = appearance and appearance:get_field("_Appearance")
        local applied = chara and chara:get_field("_Appearance")
        local style = expected and expected:call("get_PhysiqueStyle")
        if math.type(style) ~= "integer" or style <= 0 or not applied or applied:call("get_PhysiqueStyle") ~= style then
            return false, "face_appearance_pending"
        end
        if not self:same(expected,applied) then
            -- 只比较脸部字段。游戏可按接收者调整身体、语音和装备。
            local requested = FaceCodec.capture_live_face(self.sdk,expected)
            local actual = requested and FaceCodec.capture_live_face(self.sdk,applied)
            if not actual or not FaceCodec.same_live_face(requested,actual) then
                return false,"face_appearance_pending"
            end
        end
    end
    if self.api.identity(target.owner:get_field("_Owner")) ~= target.actor
        or not self:same(target.owner:get_field("_VisualSetting"),target.source)
        or not self:same(target.owner:get_field("_FaceCreator"),creator) then
        return false, "reload_owner_changed"
    end
    return true
end

function Native:reload_status(id, token)
    local target, reason = self:reload_target(id)
    if not target then return false, reason == "npc_busy" and "model_pending" or reason end
    if self:key(target.owner) ~= token.owner or target.actor ~= token.actor
        or self.api.identity(target.source) ~= token.input then return false, "reload_owner_changed" end
    -- 原生角色未被修改时，已经核对当前模型与输入，无需读取游戏原脸的编辑控制器。
    if token.unchanged and not token.needs_restore then return true end
    if token.outfit and not token.variant_only then
        local creators, count = self:armor_creators(target.owner)
        if not count or count < 5 then return false, "armor_pending" end
        -- WMP outfit inputs instantiate the first five armor slots. The
        -- independent sixth slot can remain absent on the original actor.
        for i=0,4 do
            local creator = self.armor_creator_at:call(creators, i)
            if not creator or creator:call("get_IsReady()") ~= true
                or not self:same(creator:get_field("_VisualSetting"), target.source) then
                return false, "armor_pending"
            end
            local object = creator:get_field("_Object")
            local mesh = object and object:call("get_Valid") == true and self:component(object,"via.render.Mesh")
            if not mesh or mesh:call("get_MeshReady()") ~= true or mesh:call("get_MaterialReady()") ~= true then
                return false, "mesh_pending"
            end
        end
    end
    local appearance = target.source:get_field("_CharacterEditAppearance")
    local chara
    if appearance then
        local character = target.access and target.access:call("get_Character")
        local root = character and character:call("get_GameObject")
        chara = root and self.api.identity(root) == target.actor and character:call("get_CharaMakeController")
        -- Body meshes can be ready while editing parts are still being built.
        -- The native finish getter short-circuits for an unapplicable source.
        if not chara or chara:get_field("IsUnapplicable") ~= false or chara:call("isFinishPartsSetup()") ~= true then
            return false,"head_parts_pending"
        end
    end
    if token.edit_face then return self:reload_face_status(target,token,appearance,chara) end
    return true
end

function Native:wrap_hunter_face(appearance)
    local wrapper = assert(self.sdk.create_instance("app.user_data.CharacterEditAppearance", false))
    wrapper:call("set_Appearance(app.characteredit.cAppearance)", appearance)
    assert(self:same(wrapper:call("get_Appearance"), appearance), "NPC appearance assignment failed")
    return wrapper
end

function Native:face_appearance(npc_id, same_gender, recipient, required, live)
    local service = self.appearance_source
    local function appearance_userdata(_, original, source_kind, source_id)
        local copy, reason
        local fixed = source_id and service.fixed_face_available and service:fixed_face_available(source_id)
        local donor = original
        if fixed then
            donor, reason = service:materialize_fixed_face(source_id)
            if not donor then return nil, reason, "npc_detached_face_unavailable" end
        end
        if same_gender then
            local original_edit = recipient and recipient:call("get_Appearance")
            copy, reason = service:face_on_female(original_edit, donor)
        elseif fixed then
            copy = donor
        else
            copy, reason = service:snapshot_face_source(original, source_kind)
        end
        if not copy then return nil, reason, "npc_detached_face_unavailable" end
        assert(not self:same(copy, original) and copy:call("get_PhysiqueStyle") == 2, "invalid NPC appearance copy")
        return self:wrap_hunter_face(copy)
    end
    if service.face_sources and npc_id then
        -- Copy once from the live source into this projection's private USER.
        -- The selection is committed only after the wrapper is usable.
        local appearance, source, detail = service:female_source(npc_id, false, appearance_userdata, same_gender == true)
        if live and source == "face_sources_pending" then return nil, source, detail end
        if appearance or not required then return appearance, source, detail end
        local donor, reason = self:builtin_hunter_appearance(1)
        if not donor then return nil, reason, detail end
        return self:wrap_hunter_face(donor), default_female_face
    end
    local donor, source, detail = service:female_source(npc_id)
    if not donor then return nil, source, detail end
    local wrapper, reason, step = appearance_userdata(service, donor, "hunter")
    if not wrapper then return nil, reason, {source=source, managed_step=step} end
    return wrapper, source
end

function Native:is_generic_male_face(prefab)
    local path = prefab and prefab:call("get_Path")
    return type(path) == "string" and path:lower() == native_face:lower() .. "0000.pfb"
end

function Native:hunter_face_prefab(gender)
    local expected = native_face .. (gender == 1 and "0001.pfb" or "0000.pfb")
    if not self.hunter_faces then self.hunter_faces = {} end
    local template = self.hunter_faces[gender]
    if not template then
        -- CreateUserData may return before its fields are deserialized. Keep
        -- this resource root alive and retry it instead of starting a new load.
        local resource = self.sdk.create_userdata("app.user_data.NpcVisualSetting", hunter_face_references[gender])
        if not resource then return nil,"hunter_face_reference_pending" end
        resource:add_ref()
        template = {resource=resource}
        self.hunter_faces[gender] = template
    end
    local resource = template.resource
    local actual_gender = resource:get_field("_Gender")
    if actual_gender == nil or actual_gender == -1 then return nil,"hunter_face_reference_pending" end
    if actual_gender ~= gender then return nil,"hunter_face_reference_mismatch" end
    local model = resource:get_field("_ModelData")
    local info = model and model:get_field("_FaceInfo")
    if not info then return nil,"hunter_face_reference_pending" end
    local stock = info:get_field("_Prefab")
    if not stock then return nil,"hunter_face_prefab_pending" end
    local path = stock:call("get_Path")
    if path ~= nil and path ~= "" and path ~= expected then return nil,"hunter_face_prefab_mismatch" end
    if path == expected and not template.standby then
        stock:call("set_Standby(System.Boolean)",true)
        template.standby = true
    end
    if stock:call("get_Ready") ~= true then return nil,"hunter_face_prefab_pending" end
    if path ~= expected then return nil,"hunter_face_prefab_mismatch" end
    template.prefab = stock
    -- Native BaseCreator duplicates this definition while setting up its own
    -- instance. Keep the USER-owned definition shared and read-only in Lua.
    return stock,expected
end

function Native:female_face_prefab(prefab, replace_independent)
    if not replace_independent and not self:is_generic_male_face(prefab) then return end
    return self:hunter_face_prefab(1)
end

function Native:builtin_hunter_appearance(gender)
    local service = self.appearance_source
    if not service.materialize_fixed_face then return nil, "built_in_hunter_face_unavailable" end
    local donor = service:materialize_fixed_face(gender == 0 and default_male_face or default_female_face)
    if not donor then
        return nil, gender == 0 and "built_in_male_face_pending" or "built_in_female_face_pending"
    end
    assert(donor:call("get_PhysiqueStyle") == gender + 1, "built-in hunter face has the wrong physique")
    return donor
end

function Native:replacement_hunter_face(npc_id, gender, live)
    local appearance, source
    if gender == 1 then
        appearance, source = self:face_appearance(npc_id, false, nil, true, live)
    else
        -- 使用与静态发布相同的内置 01 号数据，每次装配独立创建。
        local donor, reason = self:builtin_hunter_appearance(0)
        if not donor then return nil, reason end
        appearance = self:wrap_hunter_face(donor)
        source = default_male_face
    end
    if not appearance then return nil, source end
    local prefab, path = self:hunter_face_prefab(gender)
    if not prefab then return nil,path end
    return appearance, source, prefab, path
end

function Native:same(a, b)
    if a == nil or b == nil then return a == b end
    local id = self.api.object_id or self.api.identity
    return id(a) == id(b)
end

function Native:component(object, name)
    return object and object:call("getComponent(System.Type)", self.components[name]) or nil
end

function Native:key(owner)
    return owner:get_type_definition():get_full_name() .. ":" .. tostring(self.api.identity(owner))
end

function Native:context(holder)
    if not holder or holder:call("get_IsDestroyed") == true then return nil end
    return holder:call("get_Npc")
end

function Native:source_body_id(source, read_original)
    return Armor.source_body_id(source, read_original)
end

function Native:inspect(event, owner, incoming, accessor, strict_identity)
    if not owner then return nil end
    local info = { owner = owner, key = self:key(owner), route = event, bindings = {} }
    local function binding(object, field)
        local expected = object:get_field(field)
        info.bindings[#info.bindings + 1] = { expected = expected,
            get = function() return object:get_field(field) end,
            set = function(value) object:set_field(field, value) end }
        return expected
    end
    if event == "context" or event == "package" then
        info.holder = owner:get_field("<ContextHolder>k__BackingField")
        info.current_holder = function() return owner:get_field("<ContextHolder>k__BackingField") end
        info.source = binding(owner, "_VisualSetting")
        info.package = event == "package" and self:component(incoming, "app.NpcPackageHolder") or owner:get_field("_PackageHolder")
        if event == "package" then info.object = incoming end
    elseif event == "external" or event == "reselect" then
        if event == "external" then info.package = incoming end
        info.object = owner:call("get_GameObject")
        local core = self:component(info.object, "app.NpcCharacterCore")
        accessor = core and core:call("get_Access")
        if not accessor or not self:same(accessor:call("get_ParamHolder"), owner) then return nil end
        info.holder = accessor:call("get_ContextHolder")
        local expected_access = accessor
        info.current_holder = function()
            local current_core = self:component(owner:call("get_GameObject"), "app.NpcCharacterCore")
            local current_access = current_core and current_core:call("get_Access")
            if not self:same(current_access, expected_access) or not self:same(current_access:call("get_ParamHolder"), owner) then return nil end
            return current_access:call("get_ContextHolder")
        end
        local slot = self.binding:slot(owner)
        info.bindings[#info.bindings + 1] = slot
        info.source = slot.expected
    elseif event == "setup" or event == "recreate" then
        if owner:get_field("_IsDestroy") == true then return nil end
        info.object, info.source = owner:get_field("_Owner"), incoming
        accessor = accessor or owner:get_field("_Access")
        if accessor then
            info.holder = accessor:call("get_ContextHolder")
            local expected_access, initial_access = accessor, owner:get_field("_Access")
            info.current_holder = function()
                local current = owner:get_field("_Access")
                -- setup may receive Access before the original method stores it.
                if not self:same(current, expected_access) and not self:same(current, initial_access) then return nil end
                return expected_access:call("get_ContextHolder")
            end
        else
            -- These are components on the exact native controller owner, not a scene search.
            local creator = self:component(info.object, "app.NpcVisualCreator")
            local setupper = self:component(info.object, "app.EventModelSetupper")
            if creator and self:same(creator:get_field("_VisualSetting"), incoming) then
                binding(creator, "_VisualSetting")
                info.creator, info.visual_data, info.route = creator, creator:get_field("_VisualData"), "creator"
            elseif setupper and self:same(setupper:get_field("_VisualController"), owner)
                and self:same(setupper:get_field("_NPCVisualSetting"), incoming) then
                binding(setupper, "_NPCVisualSetting")
                info.route, info.setupper = "event", setupper
            else
                return nil
            end
        end
    else
        return nil
    end
    if not info.source then return nil end
    info.context = self:context(info.holder)
    local row, uri, uri_status
    if info.context then
        row = self.reader:describe(info.context)
        info.context_key = self.api.identity(info.context)
        info.access_key = access_key(info.context)
    else
        if info.holder then return nil end
        uri, uri_status = read_uri(info.source)
        -- A shared prefab or VisualSetting URI describes the appearance, not
        -- necessarily the event actor whose fixed replacement is being chosen.
        local id = info.setupper and native_npc_id(info.setupper, self.reader)
        if not id and strict_identity and info.creator then
            id = native_npc_id(info.creator, self.reader)
        end
        if not id then info.state_native_id = false end
        if not id and info.visual_data and not self:same(info.visual_data, info.source) then
            local visual_uri = read_uri(info.visual_data)
            local ambiguous
            id, ambiguous = canonical_id(visual_uri)
            if id then info.state_actor_uri = visual_uri end
            if strict_identity and ambiguous then return nil end
        end
        -- The creator's original data identifies the actor before a runtime
        -- VisualSetting borrowed from another NPC can influence selection.
        if not id then
            id = canonical_id(uri)
            if id then info.state_actor_uri = uri end
        end
        if not id or not self.reader.fixed_ids[id] then return nil end
        local family = self.reader:family(info.source:call("get_Species"), info.source:call("get_SkeletonType"))
        if family then row = { kind = "npc", npc_id = id, family = family, source_gender = info.source:get_field("_Gender") } end
    end
    if not row then return nil end
    for key, value in pairs(row) do info[key] = value end
    -- Context identity does not depend on optional resource-path diagnostics.
    if not uri_status then uri, uri_status = read_uri(info.source) end
    info.source_uri, info.uri_status = uri, uri_status
    info.life_key = table.concat({ info.npc_id, tostring(info.context_key), tostring(info.access_key),
        tostring(not info.context and info.object and self.api.identity(info.object) or nil) }, ":")
    if info.object then info.actor_key = self.api.identity(info.object) end
    if info.package then info.assembly_key = self.api.identity(info.package) end
    if event == "context" or event == "package" then info.accept_field = "_VisualSetting" end
    if event == "setup" or event == "recreate" then info.accept_field = "_VisualSetting" end
    info.input_event = event == "setup" or event == "recreate"
    return info
end

function Native:alive(info)
    if self:key(info.owner) ~= info.key then return false end
    if info.current_holder and not self:same(info.current_holder(), info.holder) then return false end
    if info.context then
        local context = self:context(info.holder)
        if not self:same(context, info.context) or access_key(context) ~= info.access_key then return false end
        if self.reader.identity_family then
            local npc, family = self.reader:identity_family(context)
            if not npc or npc ~= info.npc_id or family ~= info.family then return false end
        else
            local row = self.reader:describe(context)
            if not row or row.npc_id ~= info.npc_id or row.family ~= info.family then return false end
        end
    end
    if info.input_event and (info.owner:get_field("_IsDestroy") == true
        or not self:same(info.owner:get_field("_Owner"), info.object)) then return false end
    if info.creator and (info.owner:get_field("_Access") ~= nil
        or not self:same(self:component(info.object, "app.NpcVisualCreator"), info.creator)) then return false end
    -- A selector verified in place of a fixed ID must still belong to this creator.
    if info.settlement_selector and not self:same(info.creator:get_field("_VisualData"), info.visual_data) then
        return false
    end
    if info.setupper and (info.owner:get_field("_Access") ~= nil
        or not self:same(self:component(info.object, "app.EventModelSetupper"), info.setupper)
        or not self:same(info.setupper:get_field("_VisualController"), info.owner)) then return false end
    return true
end

function Native:owns_input(info, input)
    return info.input_event == true and info.accept_field == "_VisualSetting" and self:alive(info)
        and self:same(info.owner:get_field(info.accept_field), input)
end

-- Main work only. Exact accepted input, NOT a Body/joint readiness receipt.
function Native:skeleton_description(entry, generation)
    if type(entry) ~= "table" or type(entry.info) ~= "table" then return nil, "skeleton_entry_missing" end
    local info = entry.info
    if math.type(generation) ~= "integer" or generation ~= self.generation or info.generation ~= generation
        or entry.disposed or entry.inflight or entry.source_held ~= true
        or not entry.replacement or not entry.source or entry.key ~= info.key or entry.life_key ~= info.life_key then
        return nil, "skeleton_entry_changed"
    end
    if info.route == "event" and info.setupper and info.context == nil and info.holder == nil
        and info.object and info.owner and info.input_event == true and info.accept_field == "_VisualSetting" then
        local replacement, npc, outfit = entry.replacement, info.npc_id, entry.outfit
        if type(npc) ~= "string" or not npc:match("^NPC%d%d%d_%d%d_%d%d%d$")
            or type(outfit) ~= "string" or not outfit:match("^ch0[23]_%d%d%d_%d%d%d2$") then
            return nil, "skeleton_description_invalid"
        end
        if not event_proof then
            event_proof = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcEventProof.lua"))()
        end
        local token = { npc = npc, life = entry.life_key, outfit = outfit,
            root = self.api.identity(info.object), owner = self.api.identity(info.owner),
            input = self.api.identity(replacement) }
        if entry.root_key ~= token.input then return nil, "skeleton_identity_changed" end
        local ok, exact, reason = pcall(event_proof.prove, info.object, info.owner, info.setupper,
            entry.replacement, token, { identity = self.api.identity, valid = self.sdk.is_managed_object,
                component = function(...) return self:component(...) end })
        if not ok then return nil, "skeleton_event_read_failed" end
        if not exact then return nil, reason end
        if generation ~= self.generation or info.generation ~= generation or entry.info ~= info or entry.disposed
            or entry.inflight or not entry.source_held or entry.life_key ~= info.life_key
            or info.npc_id ~= npc or entry.outfit ~= outfit or entry.key ~= info.key
            or entry.root_key ~= token.input or not self:same(entry.replacement, replacement) then
            return nil, "skeleton_event_changed"
        end
        return token
    end
    if not info.context or not info.holder or not info.object or not info.owner or info.input_event ~= true
        or (info.route ~= "setup" and info.route ~= "recreate") or info.accept_field ~= "_VisualSetting" then
        return nil, "skeleton_not_normal_controller"
    end
    if type(info.npc_id) ~= "string" or not info.npc_id:match("^NPC%d%d%d_%d%d_%d%d%d$")
        or type(entry.outfit) ~= "string" or not entry.outfit:match("^ch0[23]_%d%d%d_%d%d%d2$") then
        return nil, "skeleton_description_invalid"
    end
    local npc, outfit, replacement = info.npc_id, entry.outfit, entry.replacement
    local stage = "ownership"
    local ok, result, reason = pcall(function()
        if not self:owns_input(info, entry.replacement) then return nil, "skeleton_owner_changed" end
        local root, owner = info.object, info.owner
        stage = "core_access"
        local core = self:component(root, "app.NpcCharacterCore")
        local access = core and core:call("get_Access")
        if not access or not self:same(core:call("get_GameObject"), root)
            or not self:same(owner:get_field("_Access"), access)
            or not self:same(access:call("get_ContextHolder"), info.holder)
            or info.holder:call("get_Valid") ~= true or info.holder:call("get_IsDestroyed") ~= false then
            return nil, "skeleton_access_changed"
        end
        -- Inspector's guarded normal route: the native getters dereference these intermediates.
        stage = "entity"
        local controller = access:get_field("<Controller>k__BackingField")
        local holders = controller and controller:get_field("<ControllerEntityHolders>k__BackingField")
        if not holders then return nil, "skeleton_entity_not_ready" end
        local entity = access:call("get_NpcEntity")
        local entity_core = entity and entity:get_field("_EntityCore")
        if not entity_core or not self:same(entity:call("get_VisualController"), owner) then
            return nil, "skeleton_controller_changed"
        end
        stage = "identity"
        local input, root_id, owner_id = self.api.identity(replacement), self.api.identity(root), self.api.identity(owner)
        local life = table.concat({ npc, tostring(self.api.identity(info.context)), access_key(info.context), "nil" }, ":")
        local function identity(v) return type(v) == "string" and #v <= 32
            and v:match("^[a-f0-9]+$") and v:find("[1-9a-f]") end
        if not identity(input) or not identity(root_id) or not identity(owner_id)
            or input ~= entry.root_key or life ~= entry.life_key then return nil, "skeleton_identity_changed" end
        stage = "readback"
        if generation ~= self.generation or info.generation ~= generation or entry.info ~= info
            or entry.disposed or entry.inflight or entry.source_held ~= true
            or info.npc_id ~= npc or entry.outfit ~= outfit or not self:same(entry.replacement, replacement)
            or entry.key ~= info.key or entry.life_key ~= life or entry.root_key ~= input
            or not self:owns_input(info, entry.replacement)
            or self.api.identity(entry.replacement) ~= input or self.api.identity(info.object) ~= root_id
            or self.api.identity(info.owner) ~= owner_id or not self:same(owner:get_field("_Access"), access)
            or not self:same(self:component(root, "app.NpcCharacterCore"), core)
            or not self:same(core:call("get_Access"), access)
            or not self:same(access:get_field("<Controller>k__BackingField"), controller)
            or not self:same(controller:get_field("<ControllerEntityHolders>k__BackingField"), holders)
            or not self:same(access:call("get_NpcEntity"), entity)
            or not self:same(entity:get_field("_EntityCore"), entity_core)
            or not self:same(entity:call("get_VisualController"), owner) then return nil, "skeleton_owner_changed" end
        return { npc = npc, life = life, input = input, outfit = outfit, root = root_id, owner = owner_id }
    end)
    if not ok then return nil, "skeleton_read_failed:" .. stage end
    return result, reason
end

function Native:restore_info(event, owner, incoming, accessor, origin)
    if not owner or (event ~= "setup" and event ~= "recreate") or origin.disposed or not origin.source
        or origin.info.route ~= "creator" or origin.key ~= self:key(owner)
        or not self:same(origin.replacement, incoming) or not self:owns_input(origin.info, incoming) then return nil end
    -- Undo may have restored only the companion. Re-inspect that exact original
    -- resource; this proof authorizes restoration, never another projection.
    local info = self:inspect(event, owner, origin.source, accessor)
    if not info or info.route ~= "creator" or info.life_key ~= origin.life_key
        or not self:same(info.creator, origin.info.creator) then return nil end
    info.source, info.restore_only = incoming, true
    return info
end

function Native:valid(info)
    if not self:alive(info) then return false end
    if info.restore_only and not self:same(info.owner:get_field(info.accept_field), info.source) then return false end
    for _, slot in ipairs(info.bindings) do
        if not self:same(slot.get(), slot.expected) then return false end
    end
    return true
end

function Native:core_category(info, source, gender)
    local category = source:get_field("_ParamPackOwCategory")
    -- Only the package-ready boundary proves whether the native independent Core
    -- overrides this category. Later visual rebuilds must not pretend to swap it.
    if info.route ~= "package" or not info.package then
        local core = self.cores[info.life_key]
        return core and core.category or category
    end
    local package = info.package:get_field("_Package")
    if not package then return category end
    local prefab = package:get_field("_OverwriteMainPrefab")
    if prefab and not self.api.prefab_is_empty(prefab) then return category end
    if info.family == "human" then
        local adult = (gender == 1 and adult_female or adult_male)[category]
        if adult then return adult end
        return category
    end
    if info.family == "wyverian_normal" then
        if gender == 1 and category == 17 then return 18 end
        if gender == 0 and category == 18 then return 17 end
    end
    return category
end

function Native:human_size_plan(info, source, origin)
    if not self.size or info.family ~= "human" then return nil end
    local category = source:get_field("_ParamPackOwCategory")
    if not sized_humans[category] then return nil end
    if info.live_reload and info.input_event and self:valid(info) then
        -- The explicit operation has the current controller and the verified
        -- original USER; it does not need another package creation event.
        local plan, reason = self.size:plan(source,self.api)
        if not plan then return nil, reason end
        info.human_size_plan = size_snapshot(plan)
        return plan
    end
    local accepted, pending = self.cores[info.life_key], self.size_pending[info.life_key]
    local event_input = info.route == "event"
    if event_input then
        -- A contextless cutscene actor receives its original visual directly from
        -- EventModelSetupper. It never reaches the resident package boundary.
        if info.generation ~= self.generation or info.context or info.holder or not info.setupper
            or not info.input_event or not self:valid(info) then
            return nil, "human_size_not_ready: event input"
        end
        if not self:same(source, info.source) then
            -- A nested setup can see our own projection. Resolve it only through
            -- the caller's still-retained entry for this exact controller and life.
            local previous = origin and origin.info
            if not previous or previous.route ~= "event" or previous.generation ~= info.generation
                or origin.disposed or origin.source_held ~= true or origin.key ~= info.key
                or origin.life_key ~= info.life_key or not self:same(previous.setupper, info.setupper)
                or not self:same(origin.replacement, info.source) or not self:same(origin.source, source) then
                return nil, "human_size_not_ready: original input changed"
            end
        end
    elseif info.route == "package" then
        local package = info.package and info.package:get_field("_Package")
        if not package then return nil, "human_size_not_ready: package" end
        local prefab = package:get_field("_OverwriteMainPrefab")
        if prefab and not self.api.prefab_is_empty(prefab) then
            info.human_size_exempt = true
            return nil
        end
        -- Only detached scalars survive a temporary readiness failure. A later
        -- natural creation event can retry without freezing a failed outfit choice.
        pending = { category = category, source = self.api.identity(source) }
        self.size_pending[info.life_key] = pending
    elseif not pending then
        if accepted and accepted.size_exempt then return nil end
        if accepted and accepted.size_plan then
            info.human_size_plan = size_snapshot(accepted.size_plan)
            return info.human_size_plan
        end
        return nil, "human_size_not_ready: package boundary"
    end
    if not event_input and (pending.category ~= category or pending.source ~= self.api.identity(source)) then
        return nil, "human_size_not_ready: original input changed"
    end
    local plan, reason = self.size:plan(source, self.api)
    if not plan then return nil, reason or "human_size_not_ready: native size" end
    info.human_size_plan, info.human_size_initial = size_snapshot(plan), not event_input
    return info.human_size_plan
end

function Native:bind(info, replacement, options)
    assert(self:valid(info), "NPC input changed before commit")
    options = options or {}
    local written, gender_write = {}, nil
    local function undo()
        local errors = {}
        for i = #written, 1, -1 do
            local row = written[i]
            local ok, err = pcall(function()
                if row.scalar then
                    if row.object:get_field(row.field) == row.value then row.object:set_field(row.field, row.previous) end
                elseif self:same(row.slot.get(), row.value) then
                    row.slot.set(row.previous)
                end
            end)
            if not ok then errors[#errors + 1] = tostring(err) end
        end
        if #errors > 0 then error(table.concat(errors, "; "), 0) end
    end
    local ok, err = pcall(function()
        for _, slot in ipairs(info.bindings) do
            if not self:same(slot.expected, replacement) then
                local row = { slot = slot, previous = slot.expected, value = replacement }
                written[#written + 1] = row
                slot.set(replacement)
                assert(self:same(slot.get(), replacement), "NPC binding readback failed")
            end
        end
        if info.context and (info.route == "context" or info.route == "package") then
            local previous = info.context:get_field("Gender")
            local prior = options.gender_write
            local owned = prior and prior.generation == info.generation and prior.life_key == info.life_key
                and self:same(prior.object, info.context) and previous == prior.value
            local gender
            -- Source Gender alone grants no scalar restore ownership.
            if options.restore then
                if owned then gender = prior.previous end
            else
                gender = replacement:get_field("_Gender")
                if owned then gender_write = prior end
            end
            if gender ~= nil and previous ~= gender then
                written[#written + 1] = { object = info.context, field = "Gender", previous = previous, value = gender, scalar = true }
                info.context:set_field("Gender", gender)
                assert(info.context:get_field("Gender") == gender, "NPC gender readback failed")
                if not options.restore then
                    gender_write = { object = info.context, previous = owned and prior.previous or previous,
                        value = gender, generation = info.generation, life_key = info.life_key }
                end
            end
        end
    end)
    if not ok then
        local restored, failure = pcall(undo)
        if restored then error(err, 0) end
        return undo, tostring(err) .. "; rollback failed: " .. tostring(failure), gender_write
    end
    return undo, nil, gender_write
end

function Native:accepted(info, replacement)
    if not self:alive(info) then return false end
    if info.accept_field and not self:same(info.owner:get_field(info.accept_field), replacement) then return false end
    for _, slot in ipairs(info.bindings) do
        if not self:same(slot.get(), replacement) then return false end
    end
    if info.route == "package" or info.human_size_initial then
        self.cores[info.life_key] = { category = replacement:get_field("_ParamPackOwCategory"),
            gender = replacement:get_field("_Gender"),
            size_plan = info.human_size_plan and size_snapshot(info.human_size_plan) or nil,
            size_exempt = info.human_size_exempt == true }
        self.size_pending[info.life_key] = nil
    end
    return true
end

-- Only a terminal controller boundary may restore this persistent seed. The
-- ParamHolder/controller inputs used by an existing native actor are untouched.
function Native:restore_controller_input(entry, generation)
    local info = entry and entry.info
    if not info or (info.route ~= "package" and info.route ~= "context") then return true end
    if entry.disposed then return true end
    if info.accept_field ~= "_VisualSetting" or not info.owner
        or info.owner:get_type_definition():get_full_name() ~= "app.cContextInstanceController_Npc"
        or self:key(info.owner) ~= entry.key or info.key ~= entry.key
        or entry.life_key ~= info.life_key or not self:alive(info) then return true, "owner_changed" end
    local current = info.owner:get_field("_VisualSetting")
    if not self:same(current, entry.replacement) then return true, "not_owned" end
    if entry.terminal_restore_attempted then return false, "controller_restore_uncertain_no_replay" end
    if entry.source_held ~= true or not entry.source or not entry.replacement or entry.inflight
        or info.generation ~= generation or self.generation ~= generation then
        return false, "controller_restore_proof_changed"
    end
    entry.terminal_restore_attempted = true
    local submitted = pcall(info.owner.set_field, info.owner, "_VisualSetting", entry.source)
    local read, value = pcall(info.owner.get_field, info.owner, "_VisualSetting")
    if read and self:same(value, entry.source) then
        return true, submitted and "restored" or "restored_after_setter_error"
    end
    if read and not self:same(value, entry.replacement) then return true, "superseded" end
    return false, "controller_restore_uncertain_no_replay"
end

function Native:scene(generation)
    self.cores, self.size_pending = {}, {}
    self.generation = generation or self.generation + 1
end

function Native:retire_life(key)
    self.cores[key], self.size_pending[key] = nil, nil
end

function Native:destroy_keys(event, owner)
    if not owner then return {} end
    local life
    if event == "context_destroy" then
        local holder = owner:get_field("<ContextHolder>k__BackingField")
        local context = holder and holder:call("get_Npc")
        local row = context and self.reader:describe(context)
        if row then life = table.concat({ row.npc_id, tostring(self.api.identity(context)),
            access_key(context), "nil" }, ":") end
    end
    return { self:key(owner) }, life
end

function Native:nearby()
    return self.reader:nearby()
end

function Native:loading()
    local flow = self.sdk.get_managed_singleton("app.GameFlowManager")
    return not flow or flow:call("get_Loading") ~= false
end

return Native
