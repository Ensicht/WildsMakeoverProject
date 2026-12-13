-- Own the boundary between persisted preferences and this process's NPC mode.
-- The native session outlives Lua resets. It owns only JSON and private bytes.
local External = require("WildsMakeoverProject.ExternalRules")
local Plan = require("WildsMakeoverProject.NpcStaticPlan")
local Compatibility = require("WildsMakeoverProject.NpcCompatibility")
local LegacyWeapon = require("WildsMakeoverProject.LegacyWeapon")
local Schema = require("WildsMakeoverProject.Config.Schema")
local RemoteSettings = require("WildsMakeoverProject.Remote.Settings")
local PersonalCache = require("WildsMakeoverProject.PersonalFaceCache")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local Armor = require("WildsMakeoverProject.ArmorProfile")
local Assembly = {}
Assembly.__index = Assembly
local hunter_face_type = "app.characteredit.protagonist.cXXAppearance"
local male_hunter_face_type = "app.characteredit.protagonist.cXYAppearance"
local tribal_face_type = "app.characteredit.tribes.cXXAppearance"

local function load_api(env)
    if env.WMPStaticSession then return env.WMPStaticSession end
    if not env.package or not env.package.loadlib then return nil end
    local open = env.package.loadlib("reframework/plugins/WMPStaticSession.dll", "luaopen_WMPStaticSession")
    if type(open) == "function" then return open() end
end

local function resource_key(name)
    if type(name) ~= "string" or name == "" then return nil end
    return name:lower():gsub("^@", ""):gsub("\\", "/"):gsub("^natives/stm/", ""):gsub("%.3$", "")
end

local function make_snapshot(self, store, saved_outfits)
    local external = store.external or {}
    local value = store.value
    local sources = value.face_matching and FaceRules.references(value.face_matching) or value.general.face_sources
    local personal_faces, personal_status = PersonalCache.freeze(self.api, self.json, sources)
    return {schema="wmp.static-inputs.v1", settings=store.value,
        external={rules=external.rules or {}, rows=external.rows or {}},
        previous_personal_faces=personal_faces, personal_face_initial=personal_status,
        saved_outfits_deferred=store.outfit_source == "saved" and saved_outfits
            and not saved_outfits.cached_at_start or nil}
end

function Assembly.open(env, store, saved_outfits)
    local self = setmetatable({json=env.json, sdk=env.sdk, stage="unavailable", accepted={}, count=0}, Assembly)
    local step = "load_session_api"
    local ok, failure = pcall(function()
        self.api = assert(load_api(env), "static_session_unavailable")
        step = "start_session"
        local mode, seed = self.api.start(store.value.npc.replacement_mode or "static")
        assert((mode == "static" or mode == "dynamic") and type(seed) == "number", seed or "invalid_session_mode")
        self.mode, self.seed = mode, seed
        if mode == "dynamic" then self.stage = "dynamic"; return end
        -- Resolve optional face libraries in this script's autorun search scope.
        -- Building faces still happens only for an admitted converted state.
        self.face_service = require("WildsMakeoverProject.StaticFaces")
        self.face_recipients = require("WildsMakeoverProject.StaticFaceRecipients")
        self.native_face_provider = require("WildsMakeoverProject.NativeFaceProvider")
        step = "read_session"
        local state = self.api.peek()
        assert(type(state) == "table" and state.seed == seed and state.mode == mode, "session_identity_changed")
        self.stage = state.stage
        if state.stage == "failed" then self.reason = state.reason; return end
        -- Freeze admission as well as selection. A menu save or a fresh Lua VM
        -- must not change which already-dressed NPCs keep their skeletons.
        step = "freeze_inputs"
        local bytes = state.inputs or assert(self.api.inputs(self.json.dump_string(make_snapshot(self, store, saved_outfits))))
        step = "decode_inputs"
        local input = self.json.load_string(bytes)
        assert(type(input) == "table" and input.schema == "wmp.static-inputs.v1", "invalid_input_snapshot")
        self.previous_personal_faces = PersonalCache.normalize(input.previous_personal_faces, self.api.sha256)
        self.personal_face_initial = input.personal_face_initial
        -- REF encodes empty Lua tables as JSON null. The regular schema restores
        -- empty rules, weights, and optional groups from this frozen value.
        step = "normalize_frozen_settings"
        assert(type(input.settings) == "table" and input.settings.schema == Schema.RULE_SCHEMA,
            "invalid_frozen_settings")
        self.settings = assert(Schema.normalize_rules(input.settings, RemoteSettings))
        step = "compile_frozen_external_rules"
        assert(input.external == nil or type(input.external) == "table", "invalid_frozen_external")
        local ext = input.external or {}
        assert((ext.rules == nil or type(ext.rules) == "table") and (ext.rows == nil or type(ext.rows) == "table"),
            "invalid_frozen_external")
        ext.rules, ext.rows = ext.rules or {}, ext.rows or {}
        ext.index = External.index(ext.rules)
        self.index = External.compile(self.settings.replacement, ext)
        self.frozen_settings, self.frozen_index = self.settings, self.index
        self.admission = {npc=self.settings.npc, general=self.settings.general, disabled=self.index.npc.disabled}
        if state.plan then
            step = "decode_frozen_plan"
            self.plan = self.json.load_string(state.plan)
            assert(type(self.plan) == "table" and self.plan.seed == seed and self.plan.schema == "wmp.static-plan.v1"
                and type(self.plan.states) == "table", "invalid_frozen_plan")
            self.settings, self.index = nil, nil
        else
            assert(state.stage == "selected", "invalid_session_stage")
            -- 首次没有保存套装缓存时，只为下一次游戏启动准备缓存。
            -- 标志随静态输入冻结，读档、切图和 REF 重载都不会迟装或切换到动态方案。
            if input.saved_outfits_deferred == true then
                self.saved_outfits_deferred, self.stage = true, "deferred"
                self:update_saved_outfit_state(saved_outfits)
            end
        end
    end)
    if not ok then self.stage, self.reason, self.failure_stage = "unavailable", tostring(failure), step end
    return self
end

function Assembly:update_saved_outfit_state(source)
    if not self.saved_outfits_deferred then return false end
    local reason = "waiting_for_saved_outfits"
    if source and source.write_failed then reason = "saved_outfit_cache_write_failed"
    elseif source and source.snapshot then reason = "saved_outfits_restart_required" end
    local changed = self.reason ~= reason
    self.reason = reason
    return changed
end

local function verified_rows(plan, coverage)
    assert(coverage.schema == "wmp.static-coverage.v1", "unknown_materialization_report")
    local planned, accepted, counts = {}, {}, {materialized=0, retained=0, unsupported=0}
    for _, row in ipairs(plan.states) do planned[assert(resource_key(row.asset))] = row end
    for _, row in ipairs(coverage.states or {}) do
        local key = assert(resource_key(row.asset), "missing_visual_path")
        local original = planned[key]
        assert(original and original.npc == row.npc and original.canonical == row.canonical
            and original.outfit == row.outfit and original.source_visual == row.source_visual, "materialized_identity_changed")
        local status = row.status
        assert(counts[status] and ((status == "retained") == (original.outfit == nil)), "invalid_state_outcome")
        if status == "materialized" then
            if row.body_assembly ~= nil then
                local source = original.material_source
                assert((row.body_assembly == "empty_direct_body" and row.expected_unique == false)
                    or (row.body_assembly == "retained_author_helper" and row.expected_unique == true
                        and source and source.kind == "author_graph" and math.type(row.author_fixed_id) == "integer"),
                    "unverified_materialized_body_assembly")
            end
            assert(row.gender == original.gender and type(row.slots) == "table" and #row.slots == 5,
                "materialized_gear_changed")
            for i, slot in ipairs(original.slots) do
                assert(row.slots[i] and slot[1] == row.slots[i][1] and slot[2] == row.slots[i][2],
                    "materialized_slot_changed")
            end
            local equipment = assert(resource_key(row.private_equipment), "missing_private_equipment")
            local owned = equipment:match("^gamedesign/npc/character/wmps/")
                or equipment:match("^gamedesign/npc/character/wmpstatic/private/")
            assert(owned and not equipment:find("..", 1, true), "equipment_not_private")
            if row.body_assembly == "retained_author_helper" then
                local stem = equipment:match("^(gamedesign/npc/character/wmpstatic/private/[%w_]+/%x+)_equip%.user$")
                local helper, appearance = resource_key(row.helper_uri), resource_key(row.author_appearance)
                assert(stem and helper and helper:match("^" .. stem .. "_author%d%d%.pfb%.18$")
                    and appearance and appearance:match("^" .. stem .. "_author%d%d%.user$"),
                    "unverified_private_author_asset")
                row.helper_uri, row.author_appearance = helper:gsub("%.18$", ""), appearance
            end
            -- 保存栏位的规则 ID 与实际装备编号各自保留。骨架和显隐使用已验明的胸甲。
            local chest = row.slots[2]
            row.body_id = string.format("ch%02d_%03d_%03d2", row.gender + 2, chest[1], chest[2])
            row.equipment, accepted[key] = equipment, row
        end
        if row.runtime_size then
            assert(row.requires_runtime_size == false and row.body_assembly == "empty_direct_body"
                and (row.face_route == "preserve_native" or row.face_route == "preserve_native_age_head"
                    or row.retained_native_age and row.retained_native_age.selected_face and row.face_route == "process_private_face")
                and type(row.runtime_size) == "table"
                and math.type(row.runtime_size.fixed_id) == "integer", "invalid_runtime_size_material")
        end
        if row.small_wyverian then
            local preserved_head = not original.hunter_face_required
                and row.face_route == "preserve_native_small_wyverian" and not row.private_face
            local hunter_head = row.face_route == "process_private_face" and type(row.hunter_face_prefab) == "string"
                and row.private_face and row.face_generation
                and (row.gender == 1 and row.independent_full_stock_donor == true
                    or row.gender == 0 and row.fixed_face_source == "preset:1")
            assert(status == "materialized" and (preserved_head or hunter_head)
                and row.body_assembly == "empty_direct_body"
                and (row.native_core == 19 or row.native_core == 20)
                and type(row.small_wyverian) == "table" and math.type(row.small_wyverian.fixed_id) == "integer"
                and (row.small_wyverian.native_gender == -1 or row.small_wyverian.native_gender == 0
                    or row.small_wyverian.native_gender == 1),
                "invalid_small_wyverian_material")
        end
        if row.retained_native_age then
            local selected = row.retained_native_age.selected_face
            assert(status == "materialized"
                and (selected and row.face_route == "process_private_face" and row.private_face and row.face_generation
                    or not selected and row.face_route == "preserve_native_age_head" and not row.private_face)
                and original.native_head_hidden == row.retained_native_age.head_hidden
                and math.type(row.retained_native_age.fixed_id) == "integer", "invalid_retained_age_material")
        end
        counts[status], planned[key] = counts[status] + 1, nil
    end
    assert(not next(planned), "incomplete_materialization_report")
    for name, count in pairs(counts) do assert(coverage[name] == count, "materialization_total_changed") end
    return accepted, counts
end

local function owned_visual_key(row)
    local prefix = "gamedesign/npc/character/wmpstatic/private/" .. row.npc:lower() .. "/"
    local suffix = row.face_generation and ("_" .. row.face_generation) or ""
    local stem = row.equipment:match("^" .. prefix .. "(%x+)" .. suffix .. "_equip%.user$")
    if stem and #stem == 16 then return prefix .. stem .. "_visualsetting.user" end
end

-- The plan already uses an actor-owned alias for a shared VisualSetting. Other
-- native parent routes redirect an official VisualSetting to a new private URI.
local function published_instance_key(row, record, key, materials, verified)
    local route = record.route
    if route ~= "owned_parent_relay" and route ~= "alma_01_private_relay"
        and route ~= "owned_composite_parent_relay" and route ~= "owned_shared_catalog_relay" then
        return key
    end
    local alias = resource_key(record.instance_visual)
    if not alias or alias ~= owned_visual_key(row)
        or math.type(record.fixed_id) ~= "integer" or verified[alias] then return nil end
    if key == alias then
        local source = resource_key(row.source_visual)
        if materials[key] ~= row or not source or source == alias
            or (route == "owned_shared_catalog_relay" and resource_key(record.source_visual) ~= source) then return nil end
    elseif materials[alias] or route == "owned_shared_catalog_relay" then
        return nil
    end
    row.relay_fixed_id, row.instance_visual = record.fixed_id, record.instance_visual
    return alias
end

local function published_setup_key(row, record, key, instance_key, materials, verified)
    local setup = resource_key(record.setup_visual)
    local source = resource_key(row.source_visual or row.asset)
    if not setup or not source or verified[setup] or (materials[setup] and materials[setup] ~= row) then return nil end
    local alias = row.equipment:gsub("_equip%.user$", "_input.user")
    if setup == alias and alias ~= row.equipment then return setup, source end
    if setup ~= instance_key then return nil end
    if row.relay_fixed_id then return setup, source end
    -- 普通共享 VisualSetting 已是角色私有路径，发布器无需另造 _input 或提供中继身份。
    if record.route == nil and row.source_visual and source ~= key and key == owned_visual_key(row) then
        return setup, source, true
    end
end

local function sealed_publication(self, bytes, coverage, materials)
    local published = assert(self.json.load_string(bytes), "invalid_native_publication")
    assert(published.schema == "wmp.static-publication.v1" and published.plan_sha256 == coverage.plan_sha256
        and type(published.states) == "table" and type(published.published) == "number",
        "native_publication_plan_changed")
    local pending, verified, count, faces_pending = {}, {}, 0, 0
    local setup_inputs, closed_setup_ids = {}, {}
    local face_states, face_index, staged, binding_rejections = {}, {}, {}, {}
    for _, row in ipairs(self.face_states or {}) do staged[resource_key(row.asset)] = row end
    for key, row in pairs(materials) do pending[key] = row end
    for _, record in ipairs(published.states) do
        local key = assert(resource_key(record.asset), "publication_visual_missing")
        local row = assert(pending[key], "publication_scope_changed")
        local native_face_retained = row.same_gender_face and record.private_face == nil
        if native_face_retained then
            row.private_equipment, row.equipment = row.base_equipment, resource_key(row.base_equipment)
            row.visual_sha256 = row.base_visual_sha256
            row.private_face, row.face_generation, row.hunter_face_prefab, row.same_gender_face = nil, nil, nil, nil
            face_states[#face_states+1] = {asset=row.asset, npc=row.npc, status="native_face_retained",
                reason=staged[key] and staged[key].reason or record.reason or "optional_face_not_published"}
        end
        assert(resource_key(record.private_equipment) == row.equipment and record.visual_sha256 == row.visual_sha256,
            "publication_resource_changed")
        if row.small_wyverian then
            assert(record.small_wyverian_native_gender == row.small_wyverian.native_gender,
                "small_wyverian_publication_source_changed")
        end
        pending[key] = nil
        local face_state
        if row.face_generation then
            assert(record.face_generation == row.face_generation and record.private_face == row.private_face
                and (record.public_lookup_observation == "unknown" or record.public_lookup_observation == "query_observed"),
                "publication_face_generation_changed")
            face_state = {asset=row.asset, npc=row.npc, generation=row.face_generation,
                public_lookup=record.public_lookup_observation, preparation_detail=staged[key] and staged[key].detail}
            face_states[#face_states+1], face_index[key] = face_state, face_state
        end
        if record.status == "leased" then
            assert(record.equipment_sha256 == row.equipment_sha256, "publication_equipment_changed")
            if row.private_face then
                local selected = row.fixed_face_source ~= nil and record.face_source == row.fixed_face_source
                for _, id in ipairs(self.plan.face_sources or {}) do
                    if id == record.face_source then selected = true; break end
                end
                local proof = face_state and (record.face_publication == "private_verified_before_redirect"
                        or record.face_publication == "private_verified_for_setup" and record.public_entrance_closed)
                    or not face_state and record.before_first_lookup == true
                assert(selected and proof
                    and resource_key(record.private_face) == resource_key(row.private_face)
                    and type(record.face_sha256) == "string" and #record.face_sha256 == 64
                    and record.face_sha256:match("^[0-9a-f]+$"), "publication_face_changed")
                row.face = resource_key(row.private_face)
                row.face_source = record.face_source
                local typename = record.face_selected_appearance_type or record.face_selected_stock_type
                if typename or row.independent_full_stock_donor or row.shared_full_stock_donor
                    or row.retained_native_age and row.retained_native_age.selected_face then
                    local kind = record.face_source:match("^([^:]+):")
                    local resolution = record.face_source_resolution
                    -- A complete fixed NPC face has already passed through the
                    -- hunter factory. Its source token still identifies the NPC.
                    local fixed_delivery = resolution == "verified_stock" and not record.face_selected_appearance_type
                        or resolution == "managed_capture" and not record.face_selected_stock_type
                    local stock_type = row.fixed_face_source and male_hunter_face_type or hunter_face_type
                    local fixed = (kind == "npc" or kind == "preset") and typename == stock_type and fixed_delivery
                    local personal = resolution == "previous_session_cache" and not record.face_selected_stock_type
                        and (record.face_source == "local" or kind == "saved")
                        and (typename == tribal_face_type or typename == hunter_face_type)
                    assert(fixed or personal, "whole_face_selected_type_changed")
                    assert(face_state, "whole_face_requires_private_generation")
                    row.face_selected_appearance_type = typename
                    face_state.source_appearance_type = typename
                end
                if face_state then
                    face_state.source, face_state.status = record.face_source, "published_pending_instance"
                    face_state.source_resolution = record.face_source_resolution
                    face_state.face_sha256, face_state.equipment_sha256 = record.face_sha256, record.equipment_sha256
                    face_state.visual_sha256 = record.visual_sha256
                end
            end
            local instance_key = published_instance_key(row, record, key, materials, verified)
            local setup_key, setup_source, setup_native_id
            local binding_reason = not instance_key and "publication_parent_relay_changed" or nil
            if instance_key and record.setup_visual ~= nil then
                setup_key, setup_source, setup_native_id = published_setup_key(row, record, key,
                    instance_key, materials, verified)
                if not setup_key or setup_inputs[row.npc .. ":" .. setup_source] then
                    binding_reason = "private_setup_visual_changed"
                end
            end
            if not binding_reason then
                verified[instance_key], count = row, count + 1
                if face_state then
                    faces_pending = faces_pending + 1
                    if instance_key ~= key then face_index[key], face_index[instance_key] = nil, face_state end
                end
                if setup_key then
                    row.setup_visual, row.setup_source, row.setup_native_id = setup_key, setup_source, setup_native_id
                    row.setup_warmup = record.public_entrance_closed ~= nil or record.route == "owned_shared_catalog_relay"
                    setup_inputs[row.npc .. ":" .. row.setup_source] = row
                    if record.public_entrance_closed then
                        row.setup_public_closed = true
                        closed_setup_ids[row.npc] = true
                    end
                    verified[setup_key], face_index[setup_key] = row, face_state
                    if record.public_entrance_closed and instance_key ~= setup_key then
                        verified[instance_key] = nil
                    end
                end
            else
                -- Native files are already leased. Keep their journal for cleanup
                -- and reject only the registration whose actor path did not match.
                binding_rejections[#binding_rejections+1] = {asset=row.asset, npc=row.npc, reason=binding_reason}
                if face_state then face_state.status, face_state.reason = "binding_unavailable", binding_reason end
            end
        else
            assert(record.status == "blocked" and type(record.reason) == "string" and record.reason ~= "",
                "invalid_native_publication_outcome")
            if face_state then
                face_state.status, face_state.reason = "blocked", record.reason
                face_state.preparation_reason = staged[key] and staged[key].reason
            end
        end
    end
    assert(published.published == count + #binding_rejections and not next(pending) and
        published.publication_evidence == (published.published > 0 and "files_leased" or "no_files_leased"),
        "publication_total_changed")
    for _, row in ipairs(coverage.states) do
        if row.status == "unsupported" and row.material_reason == "face_candidate_qualification_required" then
            face_states[#face_states+1] = {asset=row.asset, npc=row.npc, reason=row.material_reason,
                qualification=row.face_qualification}
        end
    end
    -- Direct settlement prefabs point to one actor's private input even when
    -- several NPC entries share the same original appearance.
    for _, route in ipairs(published.settlement_entrances or {}) do
        local state = resource_key(route.state)
        local row = verified[state]
        if row and row.setup_native_id and state == resource_key(route.target)
            and (route.status == "leased" or route.status == "prefab_lookup_closed") then
            row.settlement_prefab, row.setup_warmup = resource_key(route.prefab), true
        end
    end
    self.publication = published
    self.binding_rejections = #binding_rejections > 0 and binding_rejections or nil
    self.stage = published.published > 0 and "published" or "frozen"
    self.reason = self.binding_rejections and "partial_instance_binding" or
        (published.published == 0 and (published.reason or "no_files_leased") or nil)
    self.accepted, self.count, self.prepared = verified, count-faces_pending, true
    self.setup_inputs, self.closed_setup_ids = setup_inputs, closed_setup_ids
    if #face_states > 0 then self.face_states, self.face_index = face_states, face_index end
end

-- USER deserialization can finish after create_userdata_global returns. Poll
-- the same engine object so the setup callback can use its whole native graph.
function Assembly:setup_input(row)
    local input = row.setup_root
    if not input then
        local create = self.sdk and self.sdk.create_userdata_global
        if not create then return nil, "static_userdata_loader_unavailable" end
        input = create("app.user_data.NpcVisualSetting", row.setup_visual)
        row.setup_root = input
    end
    local equip = input and input:get_field("_HunterEquipData")
    local armor = equip and equip:get_field("_ArmorData")
    local face = row.face and input and input:get_field("_CharacterEditAppearance")
    if not input or not input:get_field("_ModelData") or not armor or not armor:get_field("_ArmorParts")
        or row.face and (not face or not face:get_field("_Appearance")) then
        return nil, "static_userdata_pending"
    end
    return input
end

function Assembly:warm_setup_inputs()
    for _, row in pairs(self.setup_inputs or {}) do
        if row.setup_warmup then
            pcall(self.setup_input, self, row)
        end
    end
end

-- Menu overrides use original data from a distinct resource path. The frozen
-- publication and its already-held inputs remain immutable.
function Assembly:closed_setup(id, uri)
    local key = resource_key(uri)
    local row = key and self.setup_inputs and self.setup_inputs[id .. ":" .. key]
    return row and row.setup_public_closed == true
end

function Assembly:live_source(asset, family, reader)
    if not self.api or type(self.api.baseline) ~= "function" then return nil, "baseline_api_unavailable" end
    local key = resource_key(asset)
    if not key then return nil, "baseline_unknown_asset" end
    local row = self.accepted[key]
    if row and key == row.setup_visual then key = row.setup_source end
    local path, original = self.api.baseline("natives/STM/" .. key .. ".3")
    if not path then return nil, original end
    self.live_sources = self.live_sources or {}
    local source = self.live_sources[path]
    if not source then
        source = self.sdk.create_userdata("app.user_data.NpcVisualSetting", path)
        if not source then return nil, "baseline_pending" end
        source:add_ref()
        self.live_sources[path] = source
    end
    if not source:get_field("_ModelData") then return nil, "baseline_pending" end
    local gender = source:get_field("_Gender")
    if gender ~= 0 and gender ~= 1 then
        -- 小型龙人的原版外观表可以不指定性别，恢复时保留游戏提供的原值。
        if gender ~= -1 or family ~= "wyverian_small" or not reader then return nil, "baseline_pending" end
        local ok, source_family = pcall(function()
            return reader:family(source:call("get_Species"), source:call("get_SkeletonType"))
        end)
        if not ok or source_family ~= family then return nil, "baseline_pending" end
    end
    return source, original
end

function Assembly:retained_original(id, uri)
    local key = resource_key(uri)
    if not key then return false end
    for _, row in ipairs(self.plan and self.plan.states or {}) do
        if row.npc == id and not row.outfit
            and (resource_key(row.asset) == key or resource_key(row.source_visual) == key) then return true end
    end
    return false
end

function Assembly:encounter_input(id, uri)
    local key = resource_key(uri)
    return key and self.encounter_inputs and self.encounter_inputs[id .. ":" .. key] == true
end

function Assembly:live_profile(id, uri)
    local key = resource_key(uri)
    for _, row in ipairs(self.plan and self.plan.states or {}) do
        if row.npc == id and (resource_key(row.asset) == key or resource_key(row.source_visual) == key) then
            if not row.outfit then return nil, "random_disabled" end
            local body = row.slots[2]
            local profile = {gender=row.gender, resources_validated=true, parts={},
                body_id=string.format("ch0%d_%03d_%03d2", row.gender+2, body[1], body[2])}
            for i, name in ipairs(Armor.parts) do
                profile.parts[name] = {id=row.slots[i][1], sub_id=row.slots[i][2]}
            end
            return profile, "static_live_face"
        end
    end
    return nil, "static_state_unavailable"
end

local function private_face_path(row)
    local path = type(row.private_face) == "string" and row.private_face:lower()
    local directory = "natives/stm/gamedesign/npc/character/wmpstatic/private/" .. row.npc:lower() .. "/"
    return path and path:sub(1, #directory) == directory and path:sub(#directory+1):match("^[%w_%-]+_face%.user%.3$")
        and path or nil
end

local function withhold_face(coverage, bindings, counts, key, row, reason)
    bindings[key] = nil
    row.status, row.material_reason = "unsupported", reason
    row.private_equipment, row.equipment, row.private_face = nil, nil, nil
    counts.materialized, counts.unsupported = counts.materialized-1, counts.unsupported+1
    coverage.materialized, coverage.unsupported = counts.materialized, counts.unsupported
end

local function face_proof(provider, api)
    if type(provider) ~= "table" or type(provider.face_receipts) ~= "function" then return {} end
    local ok, receipts = pcall(provider.face_receipts, api)
    return ok and type(receipts) == "table" and receipts or {}
end

local function matches_face_receipt(receipt, path, source)
    return type(receipt) == "table" and receipt.before_first_lookup == true and receipt.private_face == path
        and type(receipt.source) == "string" and (source == nil or receipt.source == source)
end

local function base_material_ready(api, row)
    if type(api.material) ~= "function" then return false end
    local ok, gear, gear_path, visual = pcall(api.material, row.asset)
    return ok and type(gear) == "string" and gear ~= "" and type(visual) == "string" and visual ~= ""
        and resource_key(gear_path) == row.equipment
end

local function read_face_recipient(recipients, provider, row, api)
    if type(provider.face_inputs) ~= "function" then return provider.face_recipient(row, api) end
    local proof, why = provider.face_inputs(row, api)
    if not proof then return nil, why end
    return recipients.read(row, proof)
end

-- Same-gender rows retain the native face and do not initialize the selector.
-- A converted row reaches publication only with all three private assets
-- ready inside its provider-confirmed first-lookup window.
local function prepare_faces(self, coverage, bindings, counts, provider, appearance, restored)
    local materials, diagnostics = {}, {}
    local service, service_reason, receipts, restricted
    for _, row in ipairs(coverage.states or {}) do
        if row.status == "materialized" and (row.private_face ~= nil or row.face_route == "private_face_required") then
            restricted = true
            local key, path = resource_key(row.asset), private_face_path(row)
            local reason, source
            if not path or row.gender ~= 1 then
                reason = "private_face_template_unavailable"
            elseif restored then
                receipts = receipts or face_proof(provider, self.api)
                local receipt = receipts[row.asset]
                if matches_face_receipt(receipt, path) then
                    row.face, source = resource_key(path), receipt.source
                else reason = "face_publication_unverified" end
            elseif type(provider) ~= "table" or type(provider.publish) ~= "function"
                or (type(provider.face_recipient) ~= "function" and type(provider.face_inputs) ~= "function")
                or type(provider.face_receipts) ~= "function" then
                reason = "face_publication_unavailable"
            elseif not base_material_ready(self.api, row) then
                reason = "face_base_material_unavailable"
            else
                local ok, recipient, why = pcall(read_face_recipient, self.face_recipients, provider, row, self.api)
                if not ok or type(recipient) ~= "table" then
                    reason = ok and type(why) == "string" and why or "face_recipient_unavailable"
                elseif recipient.lookup_unread ~= true then reason = "face_lookup_window_unverified"
                elseif not appearance then reason = "face_sources_unavailable"
                else
                    if not service and not service_reason then
                        local opened, value, failure = pcall(function()
                            return self.face_service.prepare_faces(self, appearance)
                        end)
                        service = opened and value or nil
                        if not service then service_reason = opened and failure or "face_sources_unavailable" end
                    end
                    if not service then reason = service_reason
                    else
                        local captured, bytes, donor = pcall(service.material, service, row, recipient)
                        if captured and type(bytes) == "string" and bytes ~= "" and type(donor) == "string" then
                            materials[row.asset] = {path=path, bytes=bytes, source=donor}
                            source = donor
                        else reason = captured and type(donor) == "string" and donor or "face_material_unavailable" end
                    end
                end
            end
            if reason then withhold_face(coverage, bindings, counts, key, row, reason) end
            diagnostics[#diagnostics+1] = {asset=row.asset, npc=row.npc, source=source, reason=reason}
        elseif row.status == "unsupported" and (row.material_reason == "opposite_face_publication_unverified"
                or row.material_reason == "face_lookup_window_unverified" or row.material_reason == "face_candidate_qualification_required") then
            diagnostics[#diagnostics+1] = {asset=row.asset, npc=row.npc, reason=row.material_reason,
                qualification=row.face_qualification}
        end
    end
    return materials, diagnostics, restricted
end

local function seal_faces(coverage, bindings, counts, materials, diagnostics, receipts)
    for _, readback in ipairs(diagnostics) do
        local asset = readback.asset
        local expected = materials[asset]
        if expected then
            local key = resource_key(asset)
            local row, actual = bindings[key], receipts[asset]
            if matches_face_receipt(actual, expected.path, expected.source) then
                row.face = resource_key(expected.path)
            else
                readback.source, readback.reason = nil, "face_publication_unverified"
                withhold_face(coverage, bindings, counts, key, row, readback.reason)
            end
        end
    end
end

local function publication_api(api, bindings)
    return {peek=api.peek, material=function(asset)
        if not bindings[resource_key(asset)] then return nil, "asset_not_admitted" end
        return api.material(asset)
    end}
end

-- This may run again when the native equipment catalog becomes readable. An
-- already frozen plan is always restored byte-for-byte, even after a Lua reset.
function Assembly:prepare(resolve_catalog, inventory, compatibility, publisher, appearance, timing, initial_preparation)
    if self.mode ~= "static" or self.saved_outfits_deferred
        or self.stage == "failed" or self.stage == "unavailable" or self.prepared then return end
    local step = "resolve_catalog"
    local ok, err = pcall(function()
        if not self.plan then
            local catalog, reason = resolve_catalog()
            if not catalog then self.reason = reason or "waiting_for_outfit_catalog"; return end
            step = "compile_plan"
            if timing then timing:advance(step) end
            local plan = Plan.compile(self.settings, self.index, catalog, compatibility, inventory(), self.seed)
            step = "freeze_plan"
            if timing then timing:advance(step) end
            local encoded = self.json.dump_string(plan)
            assert(type(encoded) == "string" and encoded ~= "", "static_plan_serialization_failed")
            -- REF emits null for an empty Lua table. The native plan requires
            -- this specific wire field to be an array even when no states exist.
            if #plan.states == 0 then encoded = encoded:gsub('("states"%s*:%s*)null', '%1[]', 1) end
            assert(self.api.publish(encoded))
            self.plan = plan
            self.settings, self.index = nil, nil
            self.stage = "frozen"
        end
        step = "stage_author_materials"
        if timing then timing:advance(step) end
        local before = self.api.peek()
        -- An empty publication can keep the native stage frozen. Its decisions
        -- and material bytes still belong to this process after a Lua reload.
        if before.stage == "frozen" and before.materialization_us == nil and not before.publication then
            for _, row in ipairs(self.plan.states) do
                if row.material_source and row.material_source.kind == "author_graph" then
                    self.author_states = self.author_states or {}
                    local ok, staged, why = false, nil, "author_graph_provider_unavailable"
                    if type(self.api.stage_author) == "function" then ok, staged, why = pcall(self.api.stage_author, row.asset) end
                    local admitted = ok and staged == true
                    local result = {asset=row.asset, staged=admitted}
                    if not admitted then result.reason = why or "author_graph_stage_failed" end
                    self.author_states[#self.author_states+1] = result
                end
            end
        end
        step = "materialize_plan"
        if timing then timing:advance(step) end
        local bytes = assert(self.api.materialize())
        step = "verify_material_coverage"
        if timing then timing:advance(step) end
        local coverage = assert(self.json.load_string(bytes), "invalid_materialization_report")
        local bindings, counts = verified_rows(self.plan, coverage)
        self.coverage = counts
        -- Only a planned encounter draw can enter the live selector here.
        -- A refused static publication keeps its original input.
        for _, row in ipairs(self.plan.states) do
            if row.reason == "encounter_random" and not row.outfit then
                self.encounter_inputs = self.encounter_inputs or {}
                self.encounter_inputs[row.npc .. ":" .. resource_key(row.source_visual or row.asset)] = true
            end
        end
        step = "restore_publication"
        local snapshot = self.api.peek()
        self.native_materialization_us = snapshot.materialization_us
        if snapshot.publication then
            sealed_publication(self, snapshot.publication, coverage, bindings)
            return
        end
        local restored = snapshot.stage == "active"
        step = "prepare_private_faces"
        if timing then timing:advance(step) end
        local materials, diagnostics, restricted
        if not publisher and not restored and self.native_face_provider.available(self.api) then
            diagnostics = self.native_face_provider.stage(self, coverage, appearance)
        else
            materials, diagnostics, restricted = prepare_faces(self, coverage, bindings, counts, publisher, appearance, restored)
        end
        self.face_states = #diagnostics > 0 and diagnostics or nil
        if counts.materialized == 0 then
            self.prepared = true
            self.reason = counts.unsupported > 0 and "unsupported_target_states"
                or self.encounter_inputs and "encounter_runtime" or "all_targets_retain_original"
            return
        end
        -- Generating bytes is insufficient to register a live instance. Only
        -- publish a mode as active after the resource provider verifies timing.
        if not restored then
            step = "publish_materials"
            if timing then timing:advance(step) end
            local active, reason
            local publisher_api = restricted and publication_api(self.api, bindings) or self.api
            -- A provider offering face material must commit the visual, gear
            -- and private face together before the first native lookup. Its
            -- readback must remain available after the current Lua VM closes.
            if type(publisher) == "table" and type(publisher.publish) == "function" then
                active, reason = publisher.publish(self.plan, coverage, publisher_api, materials)
            elseif type(publisher) == "function" then
                active, reason = publisher(self.plan, coverage, publisher_api)
            elseif not restricted and type(self.api.activate) == "function" then
                local codec = require("WildsMakeoverProject.StaticFaceCodec")
                local types = #diagnostics > 0 and codec.live_resource_types(self.sdk)
                if types and self.api.live_face_types then
                    active, reason = self.api.activate(initial_preparation == true, types)
                else
                    active, reason = self.api.activate(initial_preparation == true)
                end
                if type(active) == "string" then
                    step = "verify_publication_receipt"
                    if timing then timing:advance(step) end
                    sealed_publication(self, active, coverage, bindings)
                    return
                end
            end
            if not active and (reason == nil or reason == "publisher_unavailable") then
                self.prepared, self.reason = true, "awaiting_resource_publication"
                return
            end
            if not active then
                self.reason = reason or "resource_publication_refused"
                assert(self.api.finish(false, self.reason))
                self.stage, self.prepared = "failed", true
                return
            end
            if materials and next(materials) then
                seal_faces(coverage, bindings, counts, materials, diagnostics, face_proof(publisher, self.api))
            end
            if counts.materialized == 0 then
                self.prepared, self.reason = true, "face_publication_unverified"
                return
            end
            assert(self.api.finish(true))
        end
        self.accepted, self.count = bindings, counts.materialized
        self.stage, self.prepared = "active", true
        self.reason = counts.unsupported > 0 and "partial_static_coverage" or nil
    end)
    if not ok then
        if timing then timing:advance(nil, nil, "failed") end
        self.stage, self.reason, self.prepared, self.failure_stage = "failed", tostring(err), true, step
        self.accepted, self.count = {}, 0
    end
end

-- Let a natural change of state retire only this controller's previous
-- registration, and only after the engine confirms the incoming original.
local function retire_after_setup(driver, info, previous)
    if previous and previous.static_input then
        return {info=info, replacement=info.source, previous=previous,
            passthrough=true, acknowledges_rule=false, generation=driver.generation}
    end
end

-- A settlement creator can resolve an original VisualSetting through a
-- VisualSelector. Only the current publication can tie that pair to this
-- actor's prefab and this exact state. Never infer it from a filename alone.
local function settlement_selector(assembly, native, info, row, witness, expected, fixed_id)
    local entrances = assembly.publication and assembly.publication.settlement_entrances
    local data = info.visual_data
    if info.route ~= "creator" or not entrances or not data or not info.object
        or assembly.accepted[expected] ~= row
        or not native:same(info.creator:get_field("_VisualData"), data)
        or data:get_type_definition():get_full_name() ~= "app.user_data.NpcVisualSelector"
        or resource_key(data:call("get_URI")) ~= witness then return false end
    local name = info.object:call("get_Name")
    if not name or not name:match("^Acc%d%d%d_%d%d%d$") then return false end
    local prefab = "gamedesign/accessory/_prefab/player/" .. name:lower() .. ".pfb.18"
    local npc = row.npc:lower()
    for _, route in ipairs(entrances) do
        -- The prefab names the default. A costume chosen by its selector
        -- can be another published state of that same actor.
        local main = assembly.accepted[resource_key(route.state)]
        if resource_key(route.prefab) == prefab and main and main.npc == row.npc
            and ((main == row and row.setup_visual == expected and resource_key(route.state) == expected)
                or (main ~= row and main.relay_fixed_id == fixed_id and row.setup_source == expected)) then
            local target = resource_key(route.target)
            local stem = target and target:match("^gamedesign/npc/character/wmpstatic/private/" .. npc
                .. "/(%x+)_selector%.user$")
            if not stem or #stem ~= 16 then return false end
            if witness == target then return route.status == "leased" end
            local stock = "gamedesign/npc/character/main/" .. npc .. "/data/" .. npc .. "_visualselector.user"
            return witness == stock and (route.status == "leased" or route.status == "prefab_lookup_closed")
        end
    end
    return false
end

-- Gallery controllers can identify a character by their original VisualSetting even
-- when the native event ID is absent. Use the same resolved URI as the dynamic
-- reader and require it to belong to this actor and this published state.
local function registered_actor(assembly, native, info, row, fixed_id)
    local reader = native.reader
    if not reader or math.type(fixed_id) ~= "integer" or row.npc ~= info.npc_id
        or reader.fixed_ids[info.npc_id] ~= fixed_id then return false end
    if info.state_native_id ~= false then return true end
    if info.context or info.holder or not info.input_event
        or not ((info.route == "event" and info.setupper) or (info.route == "creator" and info.creator)) then
        return false
    end
    local witness = resource_key(info.state_actor_uri)
    local expected = resource_key(row.instance_visual or row.asset)
    local source = resource_key(info.source_uri)
    if not witness or not source or (source ~= expected and source ~= row.setup_source and source ~= row.setup_visual) then
        return false
    end
    if witness ~= expected and witness ~= resource_key(row.asset)
        and witness ~= row.setup_source and witness ~= row.setup_visual then
        local ok, matched = pcall(settlement_selector, assembly, native, info, row, witness, expected, fixed_id)
        if not ok or not matched then return false end
        info.settlement_selector = true
        return true
    end
    local actor = witness:match("^gamedesign/npc/character/wmpstatic/private/([^/]+)/")
        or witness:match("^gamedesign/npc/character/[^/]+/([^/]+)/data/")
    return actor == row.npc:lower()
end

local function verify_process_face(assembly, row, input, native, info, visual)
    if info.route ~= "setup" and info.route ~= "recreate"
        and info.route ~= "creator" and info.route ~= "event" then
        return nil, "native_face_setup_unverified"
    end
    if not registered_actor(assembly, native, info, row, row.face_fixed_id) then
        return nil, "native_face_receiver_unverified"
    end
    if resource_key(input:call("get_URI")) ~= resource_key(visual)
        or input:get_field("_Gender") ~= row.gender or input:get_field("_ParamPackOwCategory") ~= row.native_core then
        return nil, "native_face_visual_readback_mismatch"
    end
    local face = input:get_field("_CharacterEditAppearance")
    if not face or resource_key(face:call("get_URI")) ~= row.face then
        return nil, "native_face_readback_mismatch"
    end
    local appearance = face:get_field("_Appearance")
    local definition = appearance and appearance:get_type_definition()
    local expected_face_type = row.face_selected_appearance_type or tribal_face_type
    if not definition or definition:get_full_name() ~= expected_face_type then
        return nil, "native_face_type_readback_mismatch"
    end
    if row.face_selected_appearance_type then
        local details = appearance:get_field("_BodyDetails")
        local definition = details and details:get_type_definition()
        local values = definition and definition:get_full_name() == "app.characteredit.cEditValues"
            and details:get_field("_Values")
        if not values or (values:get_size() or 0) < 1 then
            return nil, "whole_face_body_instance_unverified"
        end
    end
    local retained = row.retained_native_age
    if retained and retained.selected_face then
        local model = input:get_field("_ModelData")
        local head = model and model:get_field("_FaceInfo")
        local prefab = head and head:get_field("_Prefab")
        if not prefab or resource_key(prefab:call("get_Path")) ~= resource_key(retained.face) then
            return nil, "selected_age_native_head_readback_mismatch"
        end
    end
    local expected_head = row.hunter_face_prefab
        or row.retained_head_package_policy and row.preserved_native_face_uri
    if expected_head then
        local model = input:get_field("_ModelData")
        local head = model and model:get_field("_FaceInfo")
        local prefab = head and head:get_field("_Prefab")
        if not prefab or resource_key(prefab:call("get_Path")) ~= resource_key(expected_head) then
            return nil, "independent_native_face_head_readback_mismatch"
        end
    end
    if row.retained_head_package_policy then
        local expect_body = row.face_selected_appearance_type ~= nil or row.preserved_native_appearance_uri ~= nil
        if (appearance:get_field("_BodyDetails") ~= nil) ~= expect_body then
            return nil, "independent_native_face_body_readback_mismatch"
        end
    end
    local equip = input:get_field("_HunterEquipData")
    if not equip or resource_key(equip:call("get_URI")) ~= row.equipment
        or equip:get_field("_IsUnique") ~= (row.expected_unique == true) then
        return nil, "native_equipment_readback_mismatch"
    end
    local armor = equip:get_field("_ArmorData")
    local slots = armor and armor:get_field("_ArmorParts")
    if not slots or slots:get_size() ~= 6 then return nil, "native_equipment_slot_shape_mismatch" end
    for i, pair in ipairs(row.slots) do
        local part = slots:get_element(i-1)
        if not part or part:get_field("_IsInstantiate") ~= true
            or part:get_field("_ArmorID") ~= pair[1] or part:get_field("_ArmorSubID") ~= pair[2] then
            return nil, "native_equipment_slot_readback_mismatch"
        end
    end
    local phase = assembly.face_index and assembly.face_index[resource_key(visual)]
    local service = assembly.face_service
    if phase and service and type(service.verify_instance_identity) == "function" then
        local accepted, reason, matched = service.verify_instance_identity(assembly, row, phase, appearance, native.sdk)
        if not accepted then return nil, reason end
        if row.retained_head_package_policy and not matched then
            return nil, "selected_donor_instance_identity_unavailable"
        end
        return true, nil, matched
    end
    if row.retained_head_package_policy then return nil, "selected_donor_instance_source_unverified" end
    return true
end

-- The same readback qualifies a resource delivered by a relay or by setup.
local function observe_input(self, driver, info, row, input, key)
    local old = driver.entries[info.key]
    local function reject(reason)
        self.readback = self.readback or {}
        self.readback[key] = reason
        local state = self.face_index and self.face_index[key]
        if state then state.last_instance_reason = reason end
        return retire_after_setup(driver, info, old)
    end
    local root = driver.api.identity(input)
    local expected_visual = key == row.setup_visual and row.setup_visual or row.instance_visual or row.asset
    local rebound = not driver.native:same(info.source, input)
    if rebound and resource_key(input:call("get_URI")) ~= key then return reject("private_setup_uri_mismatch") end
    local body_id = row.body_id or row.outfit
    if row.relay_fixed_id then
        if not registered_actor(self, driver.native, info, row, row.relay_fixed_id) then
            return reject("parent_relay_native_identity_unverified")
        end
    end
    -- Keep instance ownership tied to the actual actor even when the visual input is shared.
    local reused = old and old.static_input and old.life_key == info.life_key and old.root_key == root
        and old.info.actor_key == info.actor_key and old.outfit == body_id and old.visual_asset == expected_visual
    local entry = old
    if row.face_generation then
        local ok, validated, reason = pcall(verify_process_face, self, row, input, driver.native, info, expected_visual)
        if not ok or not validated then return reject(ok and reason or "native_face_readback_failed") end
    end
    if row.legacy_native_route then
        local ok, retained = pcall(function()
            local source, reader = input, driver.native.reader
            local model = source:get_field("_ModelData")
            local face = model and model:get_field("_FaceInfo")
            local prefab = face and face:get_field("_Prefab")
            return info.state_native_id ~= false and reader and reader.fixed_ids[info.npc_id] == row.legacy_native_fixed_id
                and source:get_field("_ParamPackOwCategory") == row.native_core
                and source:get_field("_CharacterEditAppearance") == nil
                and prefab and resource_key(prefab:call("get_Path")) == resource_key(row.legacy_native_face_uri)
        end)
        if not ok or not retained then return reject("legacy_native_face_or_core_readback_mismatch") end
    end
    if not reused and row.face_route == "preserve_native_opposite_core" then
        local ok, retained = pcall(function()
            local source = input
            local model = source:get_field("_ModelData")
            local face = model and model:get_field("_FaceInfo")
            local prefab = face and face:get_field("_Prefab")
            local size = driver.api.get_field(source, "_OverwriteBodySize")
            local appearance = source:get_field("_CharacterEditAppearance")
            local native_appearance = row.preserved_native_appearance_uri
            local appearance_matches = row.face_generation or
                (native_appearance and appearance and
                 resource_key(appearance:call("get_URI")) == resource_key(native_appearance)) or
                (not native_appearance and appearance == nil)
            return registered_actor(self, driver.native, info, row, row.preserved_native_fixed_id)
                and source:get_field("_ParamPackOwCategory") == row.native_core
                and appearance_matches
                and prefab and resource_key(prefab:call("get_Path")) == resource_key(row.hunter_face_prefab or row.preserved_native_face_uri)
                and size._HasValue == (row.preserved_native_size_enabled ~= false)
                and size._Value == row.preserved_native_size
                and (not row.retained_head_package_policy or source:get_field("_Gender") == 1)
        end)
        if not ok or not retained then return reject("preserved_native_face_core_or_size_readback_mismatch") end
        if row.retained_head_package_policy then
            local face, hair = false, false
            if driver.outfit_policy then face, hair = driver.outfit_policy:visibility(body_id) end
            if (not Compatibility.preserve_native_head(face,hair)) ~= row.native_head_hidden then
                return reject("independent_native_head_visibility_changed")
            end
        end
    end
    if not reused and row.body_assembly == "retained_author_helper" then
        local ok, matched = pcall(function()
            local source, reader = input, driver.native.reader
            local model = source:get_field("_ModelData")
            local body = model and model:get_field("_ModelInfo")
            local prefab = body and body:get_field("_Prefab")
            local chara = source:get_field("_CharacterEditAppearance")
            local appearance = chara and chara:get_field("_Appearance")
            return info.state_native_id ~= false and reader and reader.fixed_ids[info.npc_id] == row.author_fixed_id
                and source:get_field("_ParamPackOwCategory") == row.native_core
                and prefab and resource_key(prefab:call("get_Path")) == row.helper_uri
                and chara and resource_key(chara:call("get_URI")) == row.author_appearance
                and appearance and appearance:get_type_definition():get_full_name() == "app.characteredit.tribes.cXXAppearance"
        end)
        if not ok or not matched then return reject("author_helper_or_appearance_readback_mismatch") end
    end
    if not reused then
        if not old and driver.count + #driver.cleanup >= driver.max_entries then return nil end
        if input:get_field("_Gender") ~= row.gender then return reject("native_gender_readback_mismatch") end
        if row.face and not row.face_generation then
            local face = input:get_field("_CharacterEditAppearance")
            if not face or resource_key(face:call("get_URI")) ~= row.face then return reject("native_face_readback_mismatch") end
        end
        local equip = input:get_field("_HunterEquipData")
        if not equip or resource_key(equip:call("get_URI")) ~= row.equipment
            or equip:get_field("_IsUnique") ~= (row.expected_unique == true) then
            return reject("native_equipment_readback_mismatch")
        end
        local armor = equip:get_field("_ArmorData")
        local parts = armor and armor:get_field("_ArmorParts")
        if not parts or parts:get_size() ~= 6 or #row.slots ~= 5 then return reject("native_equipment_slot_shape_mismatch") end
        for i, pair in ipairs(row.slots) do
            local part = parts:get_element(i-1)
            if not part or part:get_field("_IsInstantiate") ~= true or part:get_field("_ArmorID") ~= pair[1]
                or part:get_field("_ArmorSubID") ~= pair[2] then return reject("native_equipment_slot_readback_mismatch") end
        end
        if row.legacy_extra_slot or row.legacy_weapon then
            local extra, expected = parts:get_element(5), row.legacy_extra_slot
            if not extra or type(expected) ~= "table" or extra:get_field("_IsInstantiate") ~= expected[1]
                or extra:get_field("_ArmorID") ~= expected[2] or extra:get_field("_ArmorSubID") ~= expected[3] then
                return reject("legacy_extra_slot_readback_mismatch")
            end
            local weapon = LegacyWeapon.read(equip:get_field("_WeaponData"))
            if not LegacyWeapon.matches(weapon, row.legacy_weapon_value) then
                return reject("legacy_weapon_readback_mismatch")
            end
        end
        if row.independent_armament then
            local extra, expected = parts:get_element(5), row.independent_armament.sixth_slot
            if not extra or type(expected) ~= "table" or extra:get_field("_IsInstantiate") ~= expected[1]
                or extra:get_field("_ArmorID") ~= expected[2] or extra:get_field("_ArmorSubID") ~= expected[3]
                or not LegacyWeapon.matches_author(equip:get_field("_WeaponData"), row.independent_armament.weapon) then
                return reject("independent_native_armament_readback_mismatch")
            end
        end
        if row.body_assembly == "retained_author_helper" then
            local extra, expected = parts:get_element(5), row.author_extra_slot
            if not extra or type(expected) ~= "table" or extra:get_field("_IsInstantiate") ~= expected[1]
                or extra:get_field("_ArmorID") ~= expected[2] or extra:get_field("_ArmorSubID") ~= expected[3]
                or not LegacyWeapon.matches_author(equip:get_field("_WeaponData"), row.author_weapon) then
                return reject("author_native_armament_readback_mismatch")
            end
        end
        entry = {key=info.key, life_key=info.life_key, info=info, replacement=input,
            source=input, root_key=root, outfit=body_id, visual_asset=expected_visual,
            outfit_rule=row.outfit ~= body_id and row.outfit or nil,
            reason=rebound and "static_prepared_input" or "static_native", static_input=true,
            static_rebound=rebound or nil, face_generation=row.face_generation, face_template=row.face_source,
            size_plan=row.runtime_size, core_category=row.runtime_size and row.native_core, retained_native_age=row.retained_native_age,
            small_wyverian=row.small_wyverian}
        if driver.outfit_policy then
            entry.hide_native_face, entry.hide_native_hair = driver.outfit_policy:visibility(body_id)
        end
        assert(driver.api.retain(input) == true, "static_source_retain_failed")
        entry.source_held = true
    end
    return {info=info, replacement=input, entry=entry, previous=old, reused=reused,
        passthrough=not rebound, rebound=rebound, acknowledges_rule=false, generation=driver.generation}
end

-- Keep shared map appearances gated by their native ID. For a direct settlement
-- the published prefab identifies the receiver of that same creator input.
local function setup_receiver(row, info, native)
    if not row.setup_native_id or info.state_native_id ~= false then return true end
    if not row.settlement_prefab or info.route ~= "creator" or not info.object
        or not native:same(info.visual_data, info.source)
        or info.source:get_type_definition():get_full_name() ~= "app.user_data.NpcVisualSetting" then return false end
    local name = info.object:call("get_Name")
    if not name or row.settlement_prefab ~= "gamedesign/accessory/_prefab/player/" .. name:lower() .. ".pfb.18" then return false end
    info.settlement_selector = true
    return true
end

function Assembly:observe(driver, info)
    if (self.stage ~= "active" and self.stage ~= "published") or not info.input_event then return nil end
    local key = resource_key(info.source_uri)
    local row = self.accepted[key]
    local setup = key and self.setup_inputs and self.setup_inputs[info.npc_id .. ":" .. key]
    local old = driver.entries[info.key]
    if not row and not setup and not old then return nil end
    if not driver.native:valid(info) then return nil end
    local observed
    if row and row.npc == info.npc_id then
        observed = observe_input(self, driver, info, row, info.source, key)
        if observed and observed.entry then return observed end
    end
    if setup and setup_receiver(setup, info, driver.native) then
        local input, reason = self:setup_input(setup)
        if input then return observe_input(self, driver, info, setup, input, setup.setup_visual) end
        self.readback = self.readback or {}
        self.readback[setup.setup_visual] = reason
        return observed or retire_after_setup(driver, info, old), reason
    end
    return observed or retire_after_setup(driver, info, old)
end

function Assembly:face_received(entry, info, driver)
    local key = resource_key(entry.visual_asset)
    local row = self.accepted[key]
    local state = self.face_index and self.face_index[key]
    if not row or not state or entry.face_generation ~= row.face_generation
        or entry.life_key ~= info.life_key or not driver.native:owns_input(info, entry.replacement) then
        if state then state.last_instance_reason = "native_face_receiver_changed" end
        return false
    end
    local ok, result, reason, matched = pcall(function()
        return verify_process_face(self, row, info.owner:get_field("_VisualSetting"), driver.native, info, entry.visual_asset)
    end)
    if not ok or not result then
        state.last_instance_reason = ok and reason or "native_face_readback_failed"
        return false
    end
    state.selected_donor_identity_verified = matched or nil
    return true
end

function Assembly:size_received(entry, info, driver)
    local row = self.accepted[resource_key(entry.visual_asset)]
    local size = row and row.runtime_size
    local retained = row and row.retained_native_age
    local expected = size or retained
    local native = driver.native
    local function reject(reason)
        self.readback = self.readback or {}
        self.readback[resource_key(entry.visual_asset)] = reason
        return false
    end
    if not expected or entry.size_plan ~= size or entry.retained_native_age ~= retained
        or entry.life_key ~= info.life_key or info.family ~= "human"
        or not native.reader or native.reader.fixed_ids[info.npc_id] ~= expected.fixed_id
        or not native:owns_input(info, entry.replacement) then
        return reject("runtime_size_receiver_unverified")
    end
    if info.state_native_id == false and (info.route ~= "event" or info.context or info.holder or not info.setupper) then
        return reject("runtime_size_receiver_unverified")
    end
    local input = info.owner:get_field("_VisualSetting")
    if resource_key(input:call("get_URI")) ~= resource_key(row.instance_visual or row.asset)
        or input:get_field("_ParamPackOwCategory") ~= row.native_core or input:get_field("_Gender") ~= row.gender then
        return reject("runtime_size_core_or_visual_mismatch")
    end
    if size and (not native.size or not native.size:verify(input, size, driver.api)) then
        return reject("runtime_size_native_scale_mismatch")
    end
    if retained then
        if driver.outfit_policy then
            local face, hair = driver.outfit_policy:visibility(entry.outfit)
            if (not Compatibility.preserve_native_head(face,hair)) ~= retained.head_hidden then
                return reject("retained_age_visibility_changed")
            end
        end
        local original = driver.api.get_field(input, "_OverwriteBodySize")
        if input:get_field("_BodySize") ~= retained.body_size or not original
            or original._HasValue ~= retained.size_override or original._Value ~= retained.size_value then
            return reject("retained_age_size_readback_mismatch")
        end
        local model = input:get_field("_ModelData")
        local head = model and model:get_field("_FaceInfo")
        local prefab = head and head:get_field("_Prefab")
        local appearance = input:get_field("_CharacterEditAppearance")
        local portrait = appearance and appearance:get_field("_Appearance")
        local definition = portrait and portrait:get_type_definition()
        if not prefab or resource_key(prefab:call("get_Path")) ~= resource_key(retained.face) then
            return reject("retained_age_head_readback_mismatch")
        end
        if retained.selected_face then
            if not row.face or not appearance or resource_key(appearance:call("get_URI")) ~= row.face then
                return reject("retained_age_face_readback_mismatch")
            end
        elseif not definition or definition:get_full_name():gsub("%+", ".") ~= retained.appearance_type
            or resource_key(appearance:call("get_URI")) ~= resource_key(retained.appearance) then
            return reject("retained_age_head_readback_mismatch")
        end
    end
    return true
end

function Assembly:small_wyverian_received(entry, info, driver)
    local key = resource_key(entry.visual_asset)
    local row = self.accepted[key]
    local proof = row and row.small_wyverian
    local native = driver.native
    local function reject(reason)
        self.readback = self.readback or {}
        self.readback[key] = reason
        return false
    end
    if not proof or entry.small_wyverian ~= proof or entry.life_key ~= info.life_key
        or info.family ~= "wyverian_small" or not registered_actor(self, native, info, row, proof.fixed_id)
        or not native:owns_input(info, entry.replacement) then
        return reject("small_wyverian_receiver_unverified")
    end
    local visual = info.owner:get_field("_VisualSetting")
    if resource_key(visual:call("get_URI")) ~= key or visual:get_field("_Gender") ~= row.gender
        or visual:get_field("_ParamPackOwCategory") ~= row.native_core
        or native.reader:family(visual:call("get_Species"), visual:call("get_SkeletonType")) ~= "wyverian_small" then
        return reject("small_wyverian_core_or_skeleton_mismatch")
    end
    local size = driver.api.get_field(visual, "_OverwriteBodySize")
    if visual:get_field("_BodySize") ~= proof.body_size or not size
        or size._HasValue ~= proof.size_override or size._Value ~= proof.size_value then
        return reject("small_wyverian_size_readback_mismatch")
    end
    local model = visual:get_field("_ModelData")
    local head = model and model:get_field("_FaceInfo")
    local prefab = head and head:get_field("_Prefab")
    local appearance = visual:get_field("_CharacterEditAppearance")
    if not prefab or resource_key(prefab:call("get_Path")) ~= resource_key(row.hunter_face_prefab or proof.face) then
        return reject("small_wyverian_face_readback_mismatch")
    end
    if row.hunter_face_prefab then
        if not appearance or resource_key(appearance:call("get_URI")) ~= row.face then
            return reject("small_wyverian_appearance_readback_mismatch")
        end
    elseif proof.appearance ~= "" then
        local value = appearance and appearance:get_field("_Appearance")
        local td = value and value:get_type_definition()
        if not td or td:get_full_name():gsub("%+", ".") ~= "app.characteredit.wyverian_elder.cAppearance"
            or resource_key(appearance:call("get_URI")) ~= resource_key(proof.appearance) then
            return reject("small_wyverian_appearance_readback_mismatch")
        end
    elseif appearance then
        return reject("small_wyverian_appearance_readback_mismatch")
    end
    local equipment = visual:get_field("_HunterEquipData")
    if not equipment or resource_key(equipment:call("get_URI")) ~= row.equipment then
        return reject("small_wyverian_equipment_readback_mismatch")
    end
    local armor = equipment:get_field("_ArmorData")
    local slots = armor and armor:get_field("_ArmorParts")
    if not slots or slots:get_size() ~= 6 or #row.slots ~= 5 then
        return reject("small_wyverian_equipment_readback_mismatch")
    end
    for i, expected in ipairs(row.slots) do
        local part = slots:get_element(i-1)
        if not part or part:get_field("_IsInstantiate") ~= true or part:get_field("_ArmorID") ~= expected[1]
            or part:get_field("_ArmorSubID") ~= expected[2] then
            return reject("small_wyverian_equipment_readback_mismatch")
        end
    end
    return true
end

function Assembly:instance_verified(entry)
    local key = resource_key(entry.visual_asset)
    if key and self.accepted[key] then
        self.readback = self.readback or {}
        self.readback[key] = "verified"
        local state = self.face_index and self.face_index[key]
        if state then
            if state.status ~= "instance_verified" then self.count = self.count + 1 end
            state.status, state.last_instance_reason = "instance_verified", nil
            state.instances = (state.instances or 0) + 1
        end
        self.verified_instances = (self.verified_instances or 0) + 1
        if entry.static_rebound then self.rebound_instances = (self.rebound_instances or 0) + 1 end
    end
end

function Assembly:report(include_files)
    local publication = self.publication
    if publication and not include_files then
        -- Keep per-file hashes available for explicit reports and the startup journal.
        publication = {schema=publication.schema, plan_sha256=publication.plan_sha256,
            publication_evidence=publication.publication_evidence, published=publication.published,
            lease_us=publication.lease_us, reason=publication.reason}
    end
    return {mode=self.mode, stage=self.stage, reason=self.reason, seed=self.seed, coverage=self.coverage,
        native_bindings=self.count, face_states=self.face_states, publication=publication,
        author_states=self.author_states, binding_rejections=self.binding_rejections,
        verified_instances=self.verified_instances or 0, readback=self.readback, failure_stage=self.failure_stage,
        rebound_instances=self.rebound_instances or 0,
        early_catalog=self.early_catalog, materialization_us=self.native_materialization_us,
        retained_reasons=self.plan and self.plan.retained_reasons}
end

return Assembly
