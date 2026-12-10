-- Detached appearance data only. No character, context or manager is retained.
local Codec = require("WildsMakeoverProject.StaticFaceCodec")
local Appearance = {}
Appearance.__index = Appearance
local base_type = "app.characteredit.protagonist.cBaseAppearance"
local edit_values_type = "app.characteredit.cEditValues"
local incoming_edit_fields = {"_FaceDetails", "_BodyDetails"}
local stock_edit_layouts = {"preset:17", "npc:NPC112_00_040", "npc:NPC112_01_040"}
local load_method = "load(app.characteredit.cBaseEdit)"
local physique_factory = "create(app.characteredit.Definition.PHYSIQUE_STYLE)"
local protected = { _Helm=true, _Chest=true, _Arms=true, _Waist=true, _Legs=true,
    _Slinger=true, _Weapon=true, _Amulet=true }
local weapon_fields = {"_Type", "_ID", "_OverrideModelId", "_Charm", "_KinsectID",
    "_ArtianPerformance", "_ArtianBonusList", "_OverwriteAttr"}
local function address(value) return value and value:get_address() or 0 end

function Appearance.new(sdk_api, api)
    return setmetatable({ sdk=sdk_api, api=api, entries={}, count=0, history={}, history_count=0,
        stats={templates=0, converted=0, restored=0, reused=0, source_copies=0, compare_fallbacks=0,
            detached_copies=0, resumed_templates=0, snapshot_retries=0, snapshot_recoveries=0,
            skipped={}, errors=0} }, Appearance)
end

-- Validate once before creating a detached appearance template.
function Appearance:prepare()
    if self.fields then return end
    assert(not self.unavailable, self.unavailable)
    local definition = assert(self.sdk.find_type_definition(base_type), "appearance metadata missing")
    local fields, edit_fields, found = {}, {}, {}
    for _, field in ipairs(definition:get_fields()) do
        local name = field:get_name()
        assert(not found[name], "duplicate appearance field")
        found[name] = true
        fields[#fields+1] = name
        if field:get_type():get_full_name() == edit_values_type then
            edit_fields[#edit_fields+1] = name
        end
    end
    assert(#fields == 48 and found._VoiceQuality and found._VoiceTone and found._GenderExpression,
        "appearance layout changed")
    for name in pairs(protected) do assert(found[name], "missing protected appearance node") end
    assert(definition:get_method(load_method), "appearance load overload missing")
    self.compare_method = definition:get_method("compare(app.characteredit.protagonist.cBaseAppearance)")
    local factory = assert(self.sdk.find_type_definition("app.characteredit.cAppearance"), "appearance factory missing")
    self.style_factory = factory:get_method(physique_factory)
    if not self.style_factory then
        self.copy_method = assert(factory:get_method("create(app.characteredit.cAppearance)"), "appearance copy overload missing")
    end
    local weapon = assert(self.sdk.find_type_definition("app.characteredit.protagonist.cWeaponEdit"), "weapon metadata missing")
    local members = weapon:get_fields()
    assert(#members == #weapon_fields, "weapon layout changed")
    for _, name in ipairs(weapon_fields) do assert(weapon:get_field(name), "weapon field missing " .. name) end
    local gender = assert(self.sdk.find_type_definition("app.characteredit.Definition.GENDER_EXPRESSION"), "motion enum missing")
    self.female_motion = assert(gender:get_field("FEMALE"), "female motion enum missing"):get_data(nil)
    assert(type(self.female_motion) == "number" and self.female_motion == 1, "unexpected motion enum")
    self.fields, self.edit_fields = fields, edit_fields
end

-- Native appearance comparison omits five WeaponEdit fields. Keep scalar
-- evidence for every weapon field, including mutable bonus-array contents.
local function weapon_values(value)
    local node = value:get_field("_Weapon")
    local values = {}
    for _, name in ipairs(weapon_fields) do
        local field = node:get_field(name)
        if name == "_ArtianBonusList" then
            if field then
                local size = field:get_size()
                if type(size) ~= "number" or size % 1 ~= 0 or size < 0 or size > 256 then return nil end
                local bonuses = {}
                for index=0,size-1 do
                    local bonus = field:get_element(index)
                    if type(bonus) ~= "number" then return nil end
                    bonuses[index+1] = bonus
                end
                values[name] = bonuses
            else values[name] = false end
        elseif type(field) == "number" then values[name] = field
        else return nil end
    end
    return values
end

local function same_weapon(value, values)
    if not values then return false end
    local node = value:get_field("_Weapon")
    for _, name in ipairs(weapon_fields) do
        local field = node:get_field(name)
        if name == "_ArtianBonusList" then
            local bonuses = values[name]
            if bonuses == false then
                if field ~= nil then return false end
            else
                if not field or field:get_size() ~= #bonuses then return false end
                for index=1,#bonuses do
                    if field:get_element(index-1) ~= bonuses[index] then return false end
                end
            end
        elseif field ~= values[name] then return false end
    end
    return true
end

-- Failure of this optional fast path falls back to the verified conversion.
-- Compare contents even for the same address: native input nodes are mutable.
function Appearance:same(value, saved, weapon)
    if not self.compare_method or not value or not saved or not weapon then return false end
    local ok, same = pcall(function()
        for _, name in ipairs(self.fields) do
            if not value:get_field(name) or not saved:get_field(name) then return false end
        end
        return same_weapon(value, weapon)
            and value:call("get_PhysiqueStyle") == saved:call("get_PhysiqueStyle")
            and self.compare_method:call(value, saved) == true
    end)
    if not ok then
        self.compare_method = nil
        self.stats.compare_fallbacks = self.stats.compare_fallbacks+1
        return false
    end
    return same
end

function Appearance:weapon_snapshot(value)
    if not self.compare_method then return nil end
    local ok, values = pcall(weapon_values, value)
    if not ok then self.stats.compare_fallbacks = self.stats.compare_fallbacks+1 end
    return ok and values or nil
end

-- Native WeaponEdit.load omits five fields. Clone the data node instead; its
-- bonus array stays read-only, just like the original create-info arrays.
function Appearance:copy_weapon(source, target)
    local node = source:get_field("_Weapon")
    assert(self.api:managed(node, "app.characteredit.protagonist.cWeaponEdit"), "weapon node unavailable")
    local copy = assert(self.api.clone_method:call(node), "weapon clone failed")
    assert(self.api:managed(copy, "app.characteredit.protagonist.cWeaponEdit")
        and address(copy) ~= address(node), "shared weapon clone")
    copy:add_ref()
    for _, name in ipairs(weapon_fields) do
        assert(copy:get_field(name) == node:get_field(name), "weapon clone mismatch " .. name)
    end
    target:set_field("_Weapon", copy)
    assert(address(target:get_field("_Weapon")) == address(copy), "weapon assignment failed")
end

local function empty_edit_hash(self)
    if self.empty_edit_hash == nil then
        local name_hash = assert(self.sdk.find_type_definition("app.cNameHash"))
        self.empty_edit_hash = assert(name_hash:get_field("EmptyHash"):get_data(nil), "empty edit key missing")
    end
    return self.empty_edit_hash
end

local function copy_edit_values(self, source)
    return Codec.copy_edit_values(self.sdk, source, empty_edit_hash(self))
end

local function clone_appearance(self, source)
    local detached = assert(self.api.clone_method:call(source), "appearance input clone failed")
    assert(address(detached) ~= address(source)
        and detached:get_type_definition():get_full_name() == source:get_type_definition():get_full_name(),
        "invalid appearance input clone")
    return detached
end

-- 官版候选只提供参数布局。只有来包出现空键才读取候选，角色的
-- 捏脸来源配置、主角以及候选的实际捏脸数值均不参与补键。
function Appearance:repaired_edit_field(name, node)
    local values = node:get_field("_Values")
    if not values then
        self.empty_edits = self.empty_edits or Codec.copy_edit_values(self.sdk)
        return self.empty_edits
    end
    local empty_hash = empty_edit_hash(self)
    if not Codec.has_unnamed_edit(self.sdk, values, empty_hash) then return node end
    for _, id in ipairs(stock_edit_layouts) do
        local reference = self:fixed_face(id)
        local field = reference and reference:get_field(name)
        if field then
            local repaired = Codec.repair_edit_values(self.sdk, values, field, empty_hash)
            if repaired then return repaired, true end
        end
    end
    return nil, "native_edit_layout_unavailable"
end

function Appearance:prepare_edit_input(source, fields)
    local shadow, repaired
    for _, name in ipairs(fields) do
        local node = source:get_field(name)
        if node and node:get_type_definition():get_full_name() == edit_values_type then
            local safe, reason = self:repaired_edit_field(name, node)
            if not safe then return nil, reason end
            if address(safe) ~= address(node) then
                shadow = shadow or clone_appearance(self, source)
                shadow:set_field(name, safe)
                assert(address(shadow:get_field(name)) == address(safe), "appearance input edit assignment failed")
                if reason == true then repaired = true end
            end
        end
    end
    return shadow or source, repaired
end

function Appearance:load_appearance(target, source)
    local input, reason = self:prepare_edit_input(source, self.edit_fields or {})
    assert(input, reason)
    if target then
        target:call(load_method, input)
    else
        target = assert(self.copy_method:call(nil, input), "native appearance copy failed")
        assert(address(target) ~= address(source) and address(target) ~= address(input), "shared appearance copy")
    end
    return target
end

function Appearance:copy(value, preserve_weapon)
    assert(value and self.sdk.is_managed_object(value), "appearance unavailable")
    local copy, style
    -- The source-object create overload can fault on native reload. Use the
    -- same detached, by-physique constructor already used for NPC face donors.
    if self.style_factory then
        style = value:call("get_PhysiqueStyle")
        assert(style == 1 or style == 2, "appearance physique unavailable")
        copy = assert(self.style_factory:call(nil, style), "detached appearance allocation failed")
        assert(copy:get_type_definition():get_full_name() == value:get_type_definition():get_full_name(),
            "detached appearance changed native type")
    else
        copy = self:load_appearance(nil, value)
    end
    assert(address(copy) ~= address(value), "shared appearance copy")
    copy:add_ref()
    for _, name in ipairs(self.fields) do
        local child, source = copy:get_field(name), value:get_field(name)
        assert(child and source and address(child) ~= address(source), "shared appearance node " .. name)
    end
    if style then
        self:load_appearance(copy, value)
        assert(copy:call("get_PhysiqueStyle") == style, "detached appearance changed physique")
    end
    if preserve_weapon ~= false then self:copy_weapon(value, copy) end
    if style then self.stats.detached_copies = self.stats.detached_copies + 1 end
    return copy
end

function Appearance:local_appearance()
    local manager = assert(self.sdk.get_managed_singleton("app.PlayerManager"), "local manager unavailable")
    local info = assert(manager:call("getMasterPlayer"), "local hunter unavailable")
    assert(info:call("get_IsRequestedDestroy") == false, "local hunter departing")
    local holder = assert(info:call("get_ContextHolder"), "local holder unavailable")
    assert(holder:call("get_IsDestroyed") == false and holder:call("get_IsMaster") == true,
        "local ownership unproven")
    local hunter = assert(holder:call("get_Hunter"), "local hunter context unavailable")
    local create = hunter:get_field("<CreateInfo>k__BackingField")
    assert(self.api:managed(create, "app.cHunterCreateInfo"), "local creation data unavailable")
    return assert(create:call("get_Appearance"), "local appearance unavailable"), create:call("get_Gender"),
        address(hunter), address(create)
end

function Appearance:bind_fixed_faces(api, json)
    self.fixed_api = api and api.early_face_source
    self.fixed_json = json
    self.fixed_faces, self.fixed_face_graphs = {}, {}
end

function Appearance:fixed_face_available(id)
    return self.fixed_api and self.fixed_api(id, "available") == true
end

-- 内置图谱按来源缓存。NPC 装配使用自己创建的原生对象。
function Appearance:materialize_fixed_face(id)
    if not self.fixed_api then return nil, "fixed_face_source_unavailable" end
    local graph = self.fixed_face_graphs[id]
    if not graph then
        local bytes, reason = self.fixed_api(id, "appearance")
        if not bytes then return nil, reason end
        graph = self.fixed_json.load_string(bytes)
        self.fixed_face_graphs[id] = graph
    end
    self:prepare()
    local factory = assert(self.style_factory, "appearance physique factory missing")
    local style = id == "preset:1" and 1 or 2
    local root = assert(factory:call(nil, style), "cannot create fixed hunter appearance")
    root:add_ref()
    return Codec.restore_fixed(self.sdk, graph, root, style)
end

function Appearance:fixed_face(id)
    local faces = self.fixed_faces
    local face = faces and faces[id]
    local style = id == "preset:1" and 1 or 2
    if face and self.sdk.is_managed_object(face) and face:call("get_PhysiqueStyle") == style then return face end
    local reason
    face, reason = self:materialize_fixed_face(id)
    if face then faces[id] = face end
    return face, reason
end

function Appearance:discard_fixed_face(id)
    if self.fixed_faces then self.fixed_faces[id] = nil end
end

function Appearance:preset17()
    return assert(self:fixed_face("preset:17"))
end

function Appearance:live_female_source()
    local local_face, gender, local_hunter, local_input = self:local_appearance()
    assert(gender == 0 or gender == 1, "local physique unknown")
    local donor = gender == 1 and local_face or self:preset17()
    assert(donor:call("get_PhysiqueStyle") == 2, "female template unavailable")
    return donor, gender == 1 and "local_female" or "preset_17", local_face, local_hunter, local_input
end

local quality_type = "app.characteredit.Definition.VOICE_QUALITY"
local preset_voice_type, preset_voice_tone = 5, 0

local function voice_get(object, name, result_type)
    local method = assert(object:get_type_definition():get_method(name), "voice getter missing: " .. name)
    assert(#method:get_param_types() == 0 and method:get_return_type():get_full_name() == result_type,
        "voice getter contract changed: " .. name)
    return method:call(object)
end

local function voice_nodes(self, value)
    assert(value and self.sdk.is_managed_object(value), "voice appearance unavailable")
    local quality, tone = value:get_field("_VoiceQuality"), value:get_field("_VoiceTone")
    assert(self.api:managed(quality, "app.characteredit.protagonist.cVoiceQuality")
        and self.api:managed(tone, "app.characteredit.cVoiceTone"), "voice nodes unavailable")
    return quality, tone
end

-- Only alter the owned remote template. The resident preset and the NPC face
-- donor remain available in their original form.
function Appearance:remote_copy(donor, kind)
    local template = self:copy(donor, false)
    if kind == "preset_17" then
        local quality, tone = voice_nodes(self, template)
        quality:call("set_Value(" .. quality_type .. ")", preset_voice_type)
        tone:call("set_Value(System.Int32)", preset_voice_tone)
        assert(voice_get(quality, "get_Value", quality_type) == preset_voice_type
            and voice_get(tone, "get_Value", "System.Int32") == preset_voice_tone,
            "preset voice readback failed")
    end
    return template
end

function Appearance:session_source()
    local session = self.session
    if session.snapshot then return session.snapshot end
    assert(not session.capturing, "local appearance capture in progress")
    session.capturing = true
    local ok, result = pcall(function()
        local donor, kind = self:live_female_source()
        self:prepare()
        local face = self:copy(donor, false)
        assert(self.session == session, "local appearance session ended during capture")
        return {face=face, kind=kind}
    end)
    session.capturing = false
    assert(ok, result)
    session.snapshot = result
    self.stats.session_captures = (self.stats.session_captures or 0) + 1
    return result
end

local function local_voice(self)
    local face, gender, local_hunter, local_input = self:local_appearance()
    assert(gender == 0 or gender == 1, "local physique unknown")
    local quality, tone = preset_voice_type, preset_voice_tone
    if gender == 1 then
        assert(face:call("get_PhysiqueStyle") == 2, "local female voice unavailable")
        local q, t = voice_nodes(self, face)
        quality, tone = voice_get(q, "get_Value", quality_type), voice_get(t, "get_Value", "System.Int32")
    end
    return {quality=quality, tone=tone, local_hunter=local_hunter, local_input=local_input}
end

function Appearance:voice_source()
    local session = self.session
    if not session then return local_voice(self) end
    if session.voice then return session.voice end
    assert(not session.capturing, "local appearance capture in progress")
    session.capturing = true
    local ok, result = pcall(local_voice, self)
    session.capturing = false
    assert(ok, result)
    assert(self.session == session, "local appearance session ended during capture")
    -- A session retains scalars; validate native ownership at each request.
    session.voice = {quality=result.quality, tone=result.tone}
    return session.voice
end

-- The intro may supply a master before save selection. Only a successful
-- native read seals the session; later scenes never replace that capture.
function Appearance:capture_session()
    local session = self.session
    if not session or session.capturing then return end
    if self.face_sources then
        if not session.voice then pcall(self.voice_source, self) end
    elseif not session.snapshot then
        pcall(self.session_source, self)
    end
end

-- NPC and player templates have different root types. Copy the 25 compatible
-- face/body fields into a fresh female hunter root, retaining only owned nodes.
-- Any unknown or unequal field makes this donor unavailable.
local tribe_type = "app.characteredit.tribes.cXXAppearance"
local body_nodes = {"_GenderIdentity", "_BodyDetails"}
local tribe_nodes = {"_GenderIdentity","_HairStyle","_EyebrowStyle","_BeardStyle","_MoustacheStyle",
    "_FacialTextureStyle","_WrinkleTextureStyle","_WrinkleExpression","_PaintStyles","_Hair","_Eyebrow",
    "_Beard","_Moustache","_Eyes","_LeftEye","_RightEye","_Mouth","_Skin","_Paints","_EyeDetail",
    "_NoseDetail","_MouthDetail","_ContourDetail","_FaceDetails","_BodyDetails"}

local function load_nodes(self, target, source, names, remote)
    for _, name in ipairs(names) do
        local src = assert(source:get_field(name))
        local dst = assert(target:get_field(name))
        local kind = src:get_type_definition():get_full_name()
        if kind ~= dst:get_type_definition():get_full_name() then
            return nil, "unsupported"
        end
        assert(address(src) ~= address(dst), "shared NPC face field " .. name)
        if kind == edit_values_type and remote then
            local safe, reason = self:repaired_edit_field(name, src)
            if not safe then return nil, reason end
            dst:call(load_method, safe)
        elseif kind == edit_values_type then
            target:set_field(name, copy_edit_values(self, src))
        else
            dst:call(load_method, src)
        end
    end
    return true
end

-- These getter contracts are checked once per provider. A save that is still
-- loading is retryable; a method missing from an initialized TDB is not.
local source_contracts = {
    ["local"] = {
        {"app.PlayerManager", "getMasterPlayer"},
        {"app.cPlayerContextHolder", "get_Hunter"},
        {"app.cHunterCreateInfo", "get_Appearance"},
    },
    saved = {
        {"app.SaveDataManager", "get_IsSaveLoadFlowRunning", "get_SystemSaveData"},
        {"app.savedata.cSystemSaveParam", "get_SystemCommon"},
        {"app.savedata.cSystemCommonParam", "get_CharaMakeRecipes"},
        {"app.savedata.cCharaMakeRecipesParam", "get_HunterRecipes"},
        {"app.savedata.cCharaMakeRecipe_Hunter", "get_Metadata", "get_Data"},
        {"app.savedata.cCharaMakeRecipe_Metadata", "get_IsFilled"},
        {"ace.Bitset", "any"},
        {"app.savedata.cCharacterEdit_Hunter", "convertFromSave"},
    },
}

function Appearance:face_source_support(kind)
    if not self.sdk.find_type_definition("System.Object") then return nil end
    for _, contract in ipairs(source_contracts[kind]) do
        local definition = self.sdk.find_type_definition(contract[1])
        if not definition then return false end
        for i=2,#contract do
            if not definition:get_method(contract[i]) then return false end
        end
    end
    if kind == "saved" then
        return self.sdk.find_type_definition("app.savedata.cCharacterEdit_Hunter"):get_field("PhysiqueStyle") ~= nil
    end
    return true
end

function Appearance:snapshot_face_source(source, kind)
    self:prepare()
    if kind ~= "npc" then return self:copy(source, false) end
    local create = assert(self.style_factory, "appearance physique factory missing")
    local target = assert(create:call(nil, 2), "cannot create female appearance")
    target:add_ref()
    assert(target:call("get_PhysiqueStyle") == 2)
    local loaded, why = load_nodes(self, target, source, tribe_nodes)
    if not loaded then return nil, why end
    return target
end

function Appearance:configure_female_faces(enabled, compatibility)
    enabled = enabled == true
    self.face_compatibility = compatibility
    if (self.female_face_pool == true) ~= enabled then
        self.face_source_revision = (self.face_source_revision or 0) + 1
    end
    self.female_face_pool = enabled
end

-- Build a private same-sex appearance without importing the donor's body,
-- motion, equipment, voice, or identity. Independent heads may have no edit
-- UserData. Their neutral body comes from the female physique constructor.
function Appearance:face_on_female(recipient, donor, remote)
    self:prepare()
    local target
    local subtype = recipient and recipient:get_type_definition():get_full_name()
    if subtype == "app.characteredit.protagonist.cXXAppearance" then
        target = self:copy(recipient)
    else
        local factory = assert(self.style_factory, "appearance physique factory missing")
        target = assert(factory:call(nil, 2), "cannot create neutral female appearance")
        target:add_ref()
        -- Tribal characters carry native body edits. Independent and age
        -- templates without these fields retain their assembly's size.
        if subtype == tribe_type then
            local copied, why = load_nodes(self, target, recipient, body_nodes)
            if not copied then return nil, why end
        end
    end
    assert(target:call("get_PhysiqueStyle") == 2, "expected female recipient")
    local loaded, why = load_nodes(self, target, donor, assert(self.face_nodes, "face pool fields unavailable"), remote)
    if not loaded then return nil, why end
    return target
end

function Appearance:configure_face_sources(module, ids, seed)
    local sources, reason = module.new(self, ids, seed)
    if not sources then return nil, reason end
    self.face_sources, self.face_nodes = sources, module.face_nodes
    self.face_source_revision = (self.face_source_revision or 0) + 1
    return sources
end

function Appearance:bind_static_face_sources(module, plan)
    local seed = type(plan) == "table" and type(plan.seed) == "number" and math.tointeger(plan.seed)
    if not seed or seed < 0 or seed > 0xffffffff then
        return nil, "invalid_static_face_plan"
    end
    local ids = plan.face_sources
    if ids == nil and plan.face_sources_empty == true then ids = {} end
    local sources, reason = module.new(self, ids, seed)
    if not sources then return nil, reason end
    local current = self.static_face_sources
    if current then
        if current.seed ~= sources.seed or table.concat(current.ids, "|") ~= table.concat(sources.ids, "|") then
            return nil, "static_face_plan_already_bound"
        end
        return current
    end
    self.static_face_sources = sources
    return sources
end

function Appearance:female_source(actor, static, capture_private, native_female)
    if static then
        if not self.static_face_sources or not actor then return nil, "static_face_plan_unavailable" end
        return self.static_face_sources:choose("npc/" .. actor)
    end
    if self.face_sources and actor then return self.face_sources:choose("npc/" .. actor, true, capture_private, native_female) end
    if not self.session then return self:live_female_source() end
    local result = self:session_source()
    return result.face, result.kind
end

function Appearance:needs_face_reload(record)
    if not (self.face_source_revision and record.target_gender == "female" and record.source) then return false end
    return (record.source.gender == "male" or self.female_face_pool or record.face_source_revision ~= nil)
        and record.face_source_revision ~= self.face_source_revision
end

local function pending_template(self, hunter_id, reason)
    if reason ~= "face_sources_pending" then return end
    local saved = self.history[hunter_id]
    if not saved or not saved.template or saved.template_revision ~= self.face_source_revision then return end
    local checked, valid = pcall(self.sdk.is_managed_object, saved.template)
    if checked and valid == true then return saved end
    saved.template = nil
end

-- A native donor can still have a valid managed root after its edit data
-- becomes unreadable. Refresh that snapshot once in the current native event.
local function remote_face_copy(self, hunter_id, alias, wait_for_preferred)
    local sources, actor = self.face_sources, "hunter/" .. tostring(hunter_id)
    local donor, id = sources:choose(actor, true, nil, false, alias, wait_for_preferred)
    if not donor then return nil, id end
    local ok, target = pcall(self.copy, self, donor, false)
    if ok then return target, id end
    local failure = {step="selected_face_snapshot", source=id, reason=tostring(target):sub(1, 256)}
    if sources:discard_snapshot(id, donor) then
        self.stats.snapshot_retries = self.stats.snapshot_retries + 1
        donor, id = sources:choose(actor, true, nil, false, alias, wait_for_preferred)
        if donor then
            ok, target = pcall(self.copy, self, donor, false)
            if ok then
                self.stats.snapshot_recoveries = self.stats.snapshot_recoveries + 1
                return target, id
            end
            sources:discard_snapshot(id, donor)
            failure.retry_reason = tostring(target):sub(1, 256)
        else
            failure.retry_reason = id
        end
    end
    return nil, "face_sources_pending", failure
end

function Appearance:template(hunter_id, voice, alias, wait_for_preferred)
    if self.face_sources and hunter_id then
        local target, kind, failure = remote_face_copy(self, hunter_id, alias, wait_for_preferred)
        if not target then
            -- Scene creation can precede face-source readiness. The last
            -- accepted template is private and contains no current equipment.
            local saved = pending_template(self, hunter_id, kind)
            if not saved then return nil, kind, nil, nil, nil, failure end
            self.stats.resumed_templates = self.stats.resumed_templates + 1
            return saved.template, saved.template_kind, saved.template_local_hunter,
                saved.template_local_input, saved.template_voice
        end
        -- Changing the source of the face must not change the established
        -- voice policy. Only copy scalar voice values to this private template.
        voice = voice or self:voice_source()
        local q, t = voice_nodes(self, target)
        q:call("set_Value(" .. quality_type .. ")", voice.quality)
        t:call("set_Value(System.Int32)", voice.tone)
        assert(voice_get(q, "get_Value", quality_type) == voice.quality and voice_get(t, "get_Value", "System.Int32") == voice.tone)
        self.stats.templates = self.stats.templates+1
        return target, kind, voice.local_hunter, voice.local_input, voice
    end
    local session = self.session
    if session then
        local result = self:session_source()
        if result.kind == "preset_17" and not result.remote then
            local copy = self:remote_copy(result.face, result.kind)
            assert(self.session == session and session.snapshot == result, "voice template superseded")
            result.remote = copy
        end
        -- Hunter/creation addresses are deliberately omitted for the frozen
        -- template. Native ownership is validated on each request.
        self.stats.templates = self.stats.templates + 1
        return result.remote or result.face, result.kind
    end
    local donor, kind, _, local_hunter, local_input = self:female_source()
    local template = self:remote_copy(donor, kind)
    self.stats.templates = self.stats.templates + 1
    return template, kind, local_hunter, local_input
end

function Appearance:forget(key, clear_history, hunter_id)
    local entry = self.entries[key]
    if entry then self.entries[key], self.count = nil, self.count-1 end
    local id = entry and entry.hunter_id or hunter_id
    if clear_history and id then self:forget_history(id) end
end

function Appearance:failed(reason)
    reason = tostring(reason):sub(1, 256)
    self.stats.errors = self.stats.errors+1
    self.last_error = reason
    local skipped = self.stats.skipped
    local total = 0
    for _ in pairs(skipped) do total = total+1 end
    if skipped[reason] or total < 16 then skipped[reason] = (skipped[reason] or 0)+1 end
end

function Appearance:reset(clear_history)
    self.entries, self.count = {}, 0
    if clear_history then
        self.history, self.history_count, self.history_head, self.history_tail = {}, 0, nil, nil
    end
end

function Appearance:close()
    self.session, self.face_sources, self.static_face_sources = nil, nil, nil
    self:reset(true)
end

function Appearance:forget_history(id)
    local previous = self.history[id]
    if not previous then return end
    if previous.previous then self.history[previous.previous].next = previous.next
    else self.history_head = previous.next end
    if previous.next then self.history[previous.next].previous = previous.previous
    else self.history_tail = previous.previous end
    self.history[id], self.history_count = nil, self.history_count-1
end

-- A native context can outlive a scene/control. Keep only our detached source
-- and roots as identity evidence, bounded to 128 hunters, never the scene object.
function Appearance:remember(entry, source, applied)
    local id = entry.hunter_id
    self:forget_history(id)
    if self.history_count == 128 then self:forget_history(self.history_head) end
    self.history[id] = {original=entry.original, outputs=entry.outputs, provenance=entry.provenance, source=source, applied=applied,
        template=entry.template, template_kind=entry.template_kind, template_revision=entry.template_revision,
        template_local_hunter=entry.template_local_hunter, template_local_input=entry.template_local_input,
        template_voice=entry.template_voice, previous=self.history_tail}
    if self.history_tail then self.history[self.history_tail].next = id else self.history_head = id end
    self.history_tail, self.history_count = id, self.history_count+1
end

function Appearance:accepted(plan)
    local record = plan.record
    if plan.restore_female_face then
        self:forget(record.key, true, record.hunter_id)
        record.template_kind, record.face_source_revision = nil, nil
        return
    end
    local entry = self.entries[record.key]
    if entry and entry.instance_key == record.instance_key and entry.generation == plan.generation
        and entry.encounter_serial == plan.encounter_serial then
        local pending = entry.pending_cache
        if pending and pending.token == plan.appearance_token then
            entry.cache, entry.pending_cache = pending, nil
        end
        record.face_source_revision = plan.face_source_revision
        self:remember(entry, record.source, record.applied)
    end
end

function Appearance:has_owned_face(key, id)
    return self.entries[key] ~= nil or self.history[id] ~= nil
end

local function owns(entry, value)
    if entry then
        for index, mapped in ipairs(entry.outputs) do
            if address(value) == address(mapped) then return index end
        end
    end
    return nil
end

-- Only a root we own can turn an already mapped female packet back into male provenance.
function Appearance:read_source(key, current, original, state, kind, owner)
    if not current then return current end
    local entry = self.entries[key]
    local record = state.records[key]
    local id = owner and owner.hunter_id or (record and record.hunter_id)
    local saved = id and self.history[id]
    if not entry and not saved then return current end
    local value = original:call("get_Appearance")
    local index = owns(entry, value)
    local proof = index and entry.provenance[index]
    if proof and record and record.hunter_id == entry.hunter_id
        and (not owner or owner.hunter_id == entry.hunter_id)
        and record.instance_key == entry.instance_key and state.slots.same(current.slots, proof.applied) then
        -- startReload consumes this owned root even when no new clone is needed.
        if kind == "reload" then entry.anchor = value end
        if kind == "request" then return proof.source end
        return {gender=proof.source.gender, body_id=proof.source.body_id, slots=current.slots}
    end
    index = owns(saved, value)
    proof = index and saved.provenance[index]
    if proof and state.slots.same(current.slots, proof.applied) then
        if kind == "request" then return proof.source end
        return {gender=proof.source.gender, body_id=proof.source.body_id, slots=current.slots}
    end
    if current.gender == "female" then
        self:forget(key)
        if id then self:forget_history(id) end
    end
    return current
end

function Appearance:source(key, current, original, state, kind, owner)
    if not current then return current end
    local record = state.records[key]
    local id = owner and owner.hunter_id or (record and record.hunter_id)
    if not self.entries[key] and not (id and self.history[id]) then return current end
    local ok, source = pcall(self.read_source, self, key, current, original, state, kind, owner)
    if ok then return source end
    self:failed(source)
    return nil, "gender_source_unavailable"
end

function Appearance:remember_output(key, entry, target, source, wanted, kind)
    target:add_ref()
    if not self.entries[key] then self.count = self.count + 1 end
    self.entries[key] = entry
    -- Keep the last native create/reload plus two pending roots, each tied to
    -- its own slot readback across requests and scene changes.
    if kind == "create" or kind == "reload" then entry.anchor = target end
    if #entry.outputs == 3 then
        local oldest = entry.outputs[1] == entry.anchor and 2 or 1
        table.remove(entry.outputs, oldest)
        table.remove(entry.provenance, oldest)
    end
    entry.outputs[#entry.outputs+1] = target
    entry.provenance[#entry.provenance+1] = {source=source, applied=wanted}
end

function Appearance:apply_female(owner, original, replacement, plan, state, kind, entry, saved)
    local pool = self.female_face_pool and not plan.restore and self.face_sources
    if not pool and not entry and not saved then return true end
    local key, record, revision = owner.control_key, plan.record, self.face_source_revision
    local assigned = false
    local ok, accepted, pending = pcall(function()
        local input = assert(original:call("get_Appearance"), "remote appearance unavailable")
        local owned = owns(entry, input) and entry or owns(saved, input) and saved
        if pool and self.face_compatibility then
            local head, hair = self.face_compatibility:visibility(plan.body_id)
            if head or hair then pool = nil end
        end
        if not pool and not owned then return true end

        local target, source
        if pool and (entry or self.count < 128) then
            target, source = pool:choose("hunter/" .. tostring(owner.hunter_id), true, function(_, donor, _, id)
                -- Fixed donors arrive as an ID so NPC graphs can stay detached.
                -- A remote hunter's private edit input needs the managed donor here.
                if not donor then
                    local reason
                    donor, reason = self:fixed_face(id)
                    if not donor then return nil, "pending", reason end
                end
                return self:face_on_female(input, donor, true)
            end, true, owner.assignment_id, plan.live_face)
        end
        -- The clone still carries its incoming appearance. A pending face
        -- source should not remove cosmetics already submitted for this hunter.
        if not target and source == "face_sources_pending" and plan.live_face then
            return false, source
        end
        if not target and (not owned or source == "face_sources_pending") then return true end
        local original_face = owned and owned.original or self:copy(input)
        if not target then
            -- Remove our prior cosmetic fields while keeping the incoming
            -- packet's latest equipment, voice, body and motion.
            source = nil
            target = assert(self:face_on_female(input, original_face, true))
        end
        if self.face_source_revision ~= revision or not state:is_current(plan) then return false end
        assigned = true
        replacement:set_field("_Appearance", target)
        assert(address(replacement:call("get_Appearance")) == address(target), "female face assignment failed")
        assert(replacement:call("get_Gender") == 1
            and replacement:call("get_MotionGender") == original:call("get_MotionGender"),
            "female face changed physique or motion")
        assert(self.api:equipment_unchanged(original, replacement), "female face changed protected equipment")
        if source then
            entry = entry or {hunter_id=owner.hunter_id, instance_key=record.instance_key,
                generation=plan.generation, encounter_serial=plan.encounter_serial, outputs={}, provenance={}}
            entry.original, entry.template_kind = original_face, source
            self:remember_output(key, entry, target, record.source, plan.wanted, kind)
            record.template_kind, plan.face_source_revision = source, revision
            self.stats.female_faces = (self.stats.female_faces or 0) + 1
        else
            plan.restore_female_face, plan.face_source_revision = true, revision
        end
        return true
    end)
    if ok then return accepted, pending or (not accepted and "superseded_female_face" or nil) end
    self:failed(accepted)
    -- A missing optional face can keep the outfit. Any failed assignment is
    -- discarded by the caller along with the private create-info clone.
    if assigned or plan.live_face then
        return false, assigned and "female_face_assignment_failed" or "female_face_prepare_failed",
            {step="female_face", reason=tostring(accepted):sub(1, 256)}
    end
    return true
end

-- Factory-created XX nodes receive only cosmetic data. Equipment nodes retain the packet's values.
local function apply_selected_appearance(self, owner, original, replacement, plan, state, kind)
    local key, record = owner.control_key, plan.record
    local entry = self.entries[key]
    if entry and (entry.hunter_id ~= owner.hunter_id or entry.instance_key ~= record.instance_key
        or entry.generation ~= plan.generation or entry.encounter_serial ~= plan.encounter_serial) then
        self:forget(key); entry = nil
    end
    local converting = record.source.gender == "male" and plan.target_gender == "female"
    local saved = self.history[owner.hunter_id]
    if record.source.gender == "female" then
        return self:apply_female(owner, original, replacement, plan, state, kind, entry, saved)
    end
    if not converting and not entry and not saved then return true end
    local revision = self.face_source_revision
    local step = "appearance_input"
    local ok, result, face_reason, face_failure = pcall(function()
        self:prepare()
        local input = assert(original:call("get_Appearance"), "remote appearance unavailable")
        local original_gender = original:call("get_Gender")
        local fresh = original_gender == 0
        if not converting and fresh then
            self:forget(key)
            self:forget_history(owner.hunter_id)
            return true
        end
        if not entry then
            assert(fresh or owns(saved, input), "male provenance unavailable")
            assert(self.count < 128, "template capacity")
            entry = {hunter_id=owner.hunter_id, instance_key=record.instance_key, generation=plan.generation,
                encounter_serial=plan.encounter_serial,
                outputs={}, provenance={}, original=saved and saved.original}
        end
        local template, template_kind, voice = entry.template, entry.template_kind, entry.template_voice
        local local_hunter, local_input = entry.template_local_hunter, entry.template_local_input
        if converting and (not template or entry.template_revision ~= revision) then
            step = "selected_face_template"
            local failure
            template, template_kind, local_hunter, local_input, voice, failure = self:template(
                owner.hunter_id, voice, owner.assignment_id, plan.live_face)
            if not template then return false, template_kind, failure end
        end
        assert(not local_hunter or address(owner.hunter) ~= local_hunter,
            "remote conversion aliases local hunter")
        assert(not local_input or address(original) ~= local_input,
            "remote conversion aliases local input")
        step = "original_appearance_snapshot"
        local original_same = fresh and self:same(input, entry.original, entry.original_weapon)
        if fresh and not original_same then
            entry.original = self:copy(input)
            entry.original_weapon = self:weapon_snapshot(input)
            self.stats.source_copies = self.stats.source_copies+1
        end
        step = "replacement_appearance"
        local cache = entry.cache
        if converting and cache and cache.face_source_revision == revision and cache.revision == plan.selection_revision
            and cache.source_revision == plan.source_revision and owns(entry, cache.root)
            and state.slots.same(cache.applied, plan.wanted)
            and self:same(cache.root, cache.guard, cache.weapon)
            and (fresh and (original_same and cache.source == entry.original and cache.source_weapon == entry.original_weapon
                    or self:same(input, cache.source, cache.source_weapon))
                or not fresh and owns(entry, input) and self:same(input, cache.guard, cache.weapon)) then
            -- Only the detached appearance is reused. The new create-info clone
            -- still carries this packet's latest weapons, flags and all fields.
            replacement:set_field("_Appearance", cache.root)
            assert(address(replacement:call("get_Appearance")) == address(cache.root), "cached appearance assignment failed")
            assert(replacement:call("get_Gender") == 1 and replacement:call("get_MotionGender") == 1,
                "cached physique conversion failed")
            assert(self.api:equipment_unchanged(original, replacement), "reuse changed protected equipment")
            if self.face_source_revision ~= revision or not state:is_current(plan) then return false end
            if kind == "create" or kind == "reload" then entry.anchor = cache.root end
            record.template_kind = entry.template_kind
            plan.face_source_revision = revision
            self.stats.reused = self.stats.reused+1
            return true
        end
        local donor = converting and template or assert(entry.original, "original appearance unavailable")
        -- 原生 set_Gender 会额外复制来包的捏脸。直接用同体型的来源
        -- 建立私有外观，下方只恢复来包持有的装备字段。
        local target = self:copy(donor, false)
        assert(address(target) ~= address(input) and address(target) ~= address(donor), "shared target appearance")
        local equipment = {}
        for _, name in ipairs(self.fields) do
            local node, original_node, donor_node = target:get_field(name), input:get_field(name), donor:get_field(name)
            assert(node and original_node and donor_node and address(node) ~= address(original_node)
                and address(node) ~= address(donor_node), "shared target node " .. name)
            if protected[name] then equipment[name] = {target=node, source=original_node} end
        end
        -- Keep native armor/motion node types. Only WeaponEdit needs a complete
        -- node copy; load is sufficient for the two-field armor/amulet values.
        for name, nodes in pairs(equipment) do
            if name ~= "_Weapon" then nodes.target:call(load_method, nodes.source) end
        end
        self:copy_weapon(input, target)
        if converting then
            target:get_field("_GenderExpression"):call("set_Value(app.characteredit.Definition.GENDER_EXPRESSION)", self.female_motion)
        end
        replacement:set_field("_Appearance", target)
        assert(address(replacement:call("get_Appearance")) == address(target), "converted appearance assignment failed")
        assert(replacement:call("get_Gender") == (converting and 1 or 0), "physique conversion failed")
        if converting then assert(replacement:call("get_MotionGender") == 1, "female motion conversion failed") end
        assert(self.api:equipment_unchanged(original, replacement), "conversion changed protected equipment")
        local pending
        if converting and self.compare_method then
            local weapon = self:weapon_snapshot(target)
            if weapon then
                -- This guard is private, never submitted or modified later.
                -- A changed submitted root cannot silently contaminate reuse.
                local guarded, guard = pcall(self.copy, self, target)
                if guarded then
                    pending = {root=target, guard=guard, weapon=weapon,
                        source=entry.original, source_weapon=entry.original_weapon,
                        revision=plan.selection_revision, source_revision=plan.source_revision, applied=plan.wanted,
                        face_source_revision=revision}
                else
                    self.compare_method = nil
                    self.stats.compare_fallbacks = self.stats.compare_fallbacks+1
                end
            end
        end
        if self.face_source_revision ~= revision or not state:is_current(plan) then return false end
        entry.template, entry.template_kind, entry.template_revision, entry.template_voice = template, template_kind, revision, voice
        entry.template_local_hunter, entry.template_local_input = local_hunter, local_input
        self:remember_output(key, entry, target, record.source, plan.wanted, kind)
        entry.cache_serial = (entry.cache_serial or 0)+1
        plan.appearance_token = entry.cache_serial
        if pending then pending.token = entry.cache_serial end
        entry.pending_cache = pending
        record.template_kind = entry.template_kind
        plan.face_source_revision = converting and revision or nil
        self.stats[converting and "converted" or "restored"] = self.stats[converting and "converted" or "restored"]+1
        return true
    end)
    if not ok or result ~= true then
        local reason = not ok and tostring(result):sub(1, 256)
            or face_failure and face_failure.reason or face_reason or "superseded_conversion"
        if not self.fields then self.unavailable = reason end
        self:failed(reason)
        return false, face_reason or "gender_conversion_unavailable", face_failure or {step=step, reason=reason}
    end
    return true
end

-- 仅换装的来包仍持有原脸。需要补键时，将独立的外观随本次
-- 装备请求交给引擎。已由 WMP 完成捏脸装配的输入已核对过键。
local function repair_unchanged_input(self, original, replacement)
    local source = original:call("get_Appearance")
    if not source or address(source) ~= address(replacement:call("get_Appearance")) then return true end
    local ready, repaired = self:prepare_edit_input(source, incoming_edit_fields)
    if not ready then return false, repaired end
    if address(ready) ~= address(source) then
        ready:add_ref()
        replacement:set_field("_Appearance", ready)
        assert(address(replacement:call("get_Appearance")) == address(ready), "repaired appearance assignment failed")
    end
    if repaired then self.stats.repaired_inputs = (self.stats.repaired_inputs or 0) + 1 end
    return true
end

function Appearance:repair_unchanged_input(original, replacement)
    assert(address(original) ~= address(replacement), "appearance input clone is not independent")
    -- 读取或写入私有副本失败时，当前请求退回原始输入。
    local ok, ready, reason = pcall(repair_unchanged_input, self, original, replacement)
    if not ok then
        local message = type(ready) == "table" and ready.message or ready
        return false, "native_edit_input_read_failed", {step="incoming_edit", reason=tostring(message):sub(1, 256)}
    end
    return ready, reason
end

function Appearance:apply(owner, original, replacement, plan, state, kind)
    local accepted, reason, failure = apply_selected_appearance(self, owner, original, replacement, plan, state, kind)
    if not accepted then return accepted, reason, failure end
    return self:repair_unchanged_input(original, replacement)
end

-- Manual diagnostics use typed getters, not serialized Fixed IDs or raw offsets.
local function voice_values(self, value)
    local quality, tone = voice_nodes(self, value)
    local voice = voice_get(quality, "get_Value", quality_type)
    local pitch = voice_get(tone, "get_Value", "System.Int32")
    assert(type(voice) == "number" and voice % 1 == 0 and voice >= 0 and voice <= 5,
        "voice type unknown")
    assert(type(pitch) == "number" and pitch % 1 == 0 and pitch >= -2147483648 and pitch <= 2147483647,
        "voice tone unknown")
    return {voice_type=voice, voice_tone=pitch}
end

local function same_voice(a, b)
    return a and b and a.voice_type == b.voice_type and a.voice_tone == b.voice_tone or false
end

-- Current local values may differ from a template fixed earlier in the encounter.
function Appearance:voice_reference()
    local result = {manual_only=true, status="unconfirmed"}
    local ok, values, gender = pcall(function()
        local value, physique = self:local_appearance()
        return voice_values(self, value), physique
    end)
    if ok then
        result.status, result.current, result.physique = "sampled", values, gender
    else
        result.read_error = tostring(values):sub(1, 256)
    end
    return result
end

-- Only the manual report calls this. Resolve actors afresh, retain scalars,
-- and never scan children or rebuild a sound component to obtain evidence.
function Appearance:voice_record(row, reference, state)
    local result = {manual_only=true, status="unconfirmed", audible_verified=false}
    local record = state.records[row.control_key]
    local entry = self.entries[row.control_key]
    if not record or record.hunter_id ~= row.hunter_id or not record.source or record.source.gender ~= "male"
        or not entry or entry.hunter_id ~= row.hunter_id or not entry.template then return nil end
    result.template_kind = entry.template_kind
    if not row.scene_membership or row.scene_membership.same_scene ~= true then
        result.reason="not_current_scene"; return result
    end
    local ok, why = pcall(function()
        local generation, revision = state.selection.generation, state.selection.revision
        assert(entry.generation == generation and entry.instance_key == record.instance_key,
            "voice template superseded")
        local encounter = state.selection.encounters[record.hunter_id]
        assert(encounter and encounter.serial == entry.encounter_serial, "voice encounter superseded")
        result.template = voice_values(self, entry.template)
        if reference and reference.current then
            result.local_current = reference.current
            result.local_current_matches_template = same_voice(reference.current, result.template)
        end
        local control = assert(self.api:control_at(row.slot), "voice control unavailable")
        assert(tostring(address(control)) == row.control_key, "voice slot reused")
        local owner = assert(self.api:identify(control), "voice hunter unavailable")
        assert(owner.hunter_id == row.hunter_id, "voice hunter changed")
        local create = assert(self.api:context_info(owner), "voice context unavailable")
        local current = assert(create:call("get_Appearance"), "voice input unavailable")
        result.current = voice_values(self, current)
        result.current_matches_template = same_voice(result.current, result.template)
        if not owner.has_instance or not self.api:manual_ready(control) then
            result.reason="instance_not_ready"; return
        end
        local character = owner.info:get_field("<Character>k__BackingField")
        assert(self.api:managed(character, "app.HunterCharacter"), "voice character unavailable")
        assert(address(character:call("get_HunterContext")) == address(owner.hunter), "voice character owner changed")
        local go = assert(character:call("get_GameObject"), "voice game object unavailable")
        local charamake = character:call("get_CharaMakeController")
        local rendered
        if self.api:managed(charamake, "app.mcCharaMakeController") then
            rendered = charamake:call("get_HunterAppearance")
            result.rendered = voice_values(self, rendered)
            result.rendered_matches_template = same_voice(result.rendered, result.template)
        end
        local definition = self.sdk.find_type_definition("app.SoundPlayerCharaMakeVoiceController")
        if not definition then result.reason="sound_type_unavailable"; return end
        local controller = go:call("getComponent(System.Type)", definition:get_runtime_type())
        if not self.api:managed(controller, "app.SoundPlayerCharaMakeVoiceController") then
            result.reason="sound_controller_unavailable"; return
        end
        assert(address(controller:call("get_GameObject")) == address(go), "sound component owner changed")
        local binding = controller:get_field("_CharaMakeCtrl")
        result.charamake_binding = binding and "matched" or "absent"
        assert(not binding or address(binding) == address(charamake), "sound charamake owner changed")
        local function controller_values()
            local voice = voice_get(controller, "get_VoiceType", "app.characteredit.Definition.VOICE_QUALITY")
            local pitch = voice_get(controller, "get_VoiceTone", "System.Int32")
            assert(type(voice) == "number" and voice % 1 == 0 and voice >= 0 and voice <= 5
                and type(pitch) == "number" and pitch % 1 == 0 and pitch >= -2147483648 and pitch <= 2147483647,
                "sound voice values unknown")
            return {voice_type=voice, voice_tone=pitch}
        end
        result.controller = controller_values()
        result.controller_matches_template = same_voice(result.controller, result.template)
        result.bank_handler_present = controller:get_field("_Handler") ~= nil
        result.bank_readiness = "not_verified"
        -- SDK calls can dispatch lifecycle events. A changing sample is not a
        -- confirmed mismatch, even when its initial values disagree.
        local final_owner = self.api:identify(control)
        local stable = state.selection.generation == generation and state.selection.revision == revision
            and state.records[row.control_key] == record and self.entries[row.control_key] == entry
            and state.selection.encounters[record.hunter_id] == encounter
            and address(self.api:control_at(row.slot)) == address(control)
            and address(control:call("get_PlayerInfo")) == address(owner.info)
            and address(owner.info:get_field("<Character>k__BackingField")) == address(character)
            and final_owner and final_owner.hunter_id == row.hunter_id
            and address(self.api:context_info(final_owner)) == address(create)
            and address(create:call("get_Appearance")) == address(current)
            and address(character:call("get_HunterContext")) == address(owner.hunter)
            and address(character:call("get_CharaMakeController")) == address(charamake)
            and address(go:call("getComponent(System.Type)", definition:get_runtime_type())) == address(controller)
            and address(controller:get_field("_CharaMakeCtrl")) == address(binding)
            and same_voice(result.current, voice_values(self, current))
            and same_voice(result.template, voice_values(self, entry.template))
            and same_voice(result.controller, controller_values())
        if stable and rendered then
            stable = address(charamake:call("get_HunterAppearance")) == address(rendered)
                and same_voice(result.rendered, voice_values(self, rendered))
        end
        stable = stable and state.selection.generation == generation and state.selection.revision == revision
            and state.records[row.control_key] == record and self.entries[row.control_key] == entry
            and state.selection.encounters[record.hunter_id] == encounter
            and encounter.serial == entry.encounter_serial and encounter.instance_key == record.instance_key
        result.sample_stable = stable == true
        if not stable then result.reason="sample_changed"; return end
        result.owner_verified = true
        if result.current_matches_template == false or result.rendered_matches_template == false
            or result.controller_matches_template == false then result.status="parameters_mismatch"
        elseif result.rendered then result.status="parameters_match"
        else result.reason="rendered_appearance_unavailable" end
    end)
    if not ok then
        result.status, result.reason, result.read_error = "unconfirmed", "read_error", tostring(why):sub(1, 256)
    end
    return result
end

function Appearance:report()
    local session = self.session
    return {cached_templates=self.count, source_histories=self.history_count, stats=self.stats, last_error=self.last_error, fallback="female_preset_17",
        session_face=session and (self.face_sources and "per_actor" or session.snapshot and session.snapshot.kind or "pending"),
        session_voice=session and self.face_sources and (session.voice and "frozen" or "pending") or nil,
        voice="local_female_or_preset", preset_voice_type=preset_voice_type, preset_voice_tone=preset_voice_tone,
        processing="native_input_events_only"}
end

return Appearance
