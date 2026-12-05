local SkeletonSettings = require("WildsMakeoverProject.Config.SkeletonSettings")
local Identity = require("WildsMakeoverProject.NpcIdentity")
local PerformanceSettings = require("WildsMakeoverProject.PerformanceSettings")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Values = require("WildsMakeoverProject.Config.Values")
local Legacy = require("WildsMakeoverProject.Config.Legacy")
local default_language = require("WildsMakeoverProject.Config.DefaultLanguage")

local FaceSources = require("WildsMakeoverProject.Remote.FaceSources")
local FaceRules = require("WildsMakeoverProject.FaceRules")

local Schema = { SCHEMA = 2, RULE_SCHEMA = SkeletonSettings.SCHEMA, PATH = SkeletonSettings.PATH }
local object, copy, same = Values.object, Values.copy, Values.same
local random_keys, hunter_keys = Legacy.RANDOM_FIELDS, Legacy.HUNTER_FIELDS

local function assignments(value, valid)
    local result = {}
    for id, outfit in pairs(object(value)) do
        if valid(id) and Schema.outfit_id(outfit) then result[id] = outfit end
    end
    return result
end

Schema.hunter_id = Rules.hunter_id
Schema.npc_id = Rules.npc_id
Schema.outfit_id = Rules.outfit_id
Schema.disabled_npcs = Rules.legacy_disabled

function Schema.normalize(raw, remote_settings)
    if raw ~= nil and type(raw) ~= "table" then return nil, "invalid_config" end
    raw = raw or {}
    if raw.schema ~= nil and raw.schema ~= 1 and raw.schema ~= Schema.SCHEMA then return nil, "unsupported_schema" end
    local npc, hunters, general = object(raw.npc), object(raw.hunters), object(raw.general)
    local language = general.language
    if language ~= "zh" and language ~= "en" then language = default_language end
    local editor = general.replacement_editor
    if editor ~= "advanced" then editor = "basic" end
    -- 旧胸甲模式的开关直接退役。保留旧配置的抽选开关，分别迁入直接随机或仅按指定。
    local mode = npc.replacement_mode
    if mode == nil then mode = "static" end
    if mode ~= "static" and mode ~= "dynamic" then return nil, "invalid_npc_replacement_mode" end
    local saved_faces = general.face_sources
    -- REF may decode an empty JSON array as nil. Preserve an intentional empty selection.
    if saved_faces == nil and general.face_sources_empty == true then saved_faces = {} end
    local faces, face_error = FaceSources.normalize(saved_faces == nil and FaceSources.defaults() or saved_faces)
    if not faces then return nil, face_error end
    local legacy = raw.schema ~= Schema.SCHEMA
    local random = remote_settings.normalize(legacy and hunters or object(raw.random))
    local skeleton, failure = SkeletonSettings.normalize(raw.skeleton or {})
    if not skeleton then return nil, failure end
    local performance, performance_failure = PerformanceSettings.normalize(raw.performance)
    if not performance then return nil, performance_failure end
    local compatibility, compatibility_failure = PerformanceSettings.compatibility(raw.compatibility)
    if not compatibility then return nil, compatibility_failure end
    local result = {
        schema = Schema.SCHEMA,
        general = { enabled = general.enabled ~= false, face_sources = faces,
            face_sources_empty = #faces == 0 or nil, female_face_pool = general.female_face_pool == true,
            language = language, replacement_editor = editor },
        random = {},
        hunters = { enabled = hunters.enabled ~= false, random_enabled = hunters.random_enabled ~= false,
            male_to_female = hunters.male_to_female ~= false,
            auto_error_report = hunters.auto_error_report == true,
            assignments = assignments(hunters.assignments, Schema.hunter_id), names = {} },
        skeleton = skeleton,
        npc = { enabled = npc.enabled ~= false, replacement_mode = mode, random_enabled = npc.random_enabled ~= false,
            male_to_female = npc.male_to_female ~= false,
            wyverian_enabled = npc.wyverian_enabled ~= false,
            small_wyverian_enabled = SkeletonSettings.small_wyverian_enabled(npc),
            small_foot_pose = SkeletonSettings.small_foot_pose(npc.small_foot_pose),
            assignments = Identity.assignments(assignments(npc.assignments, Schema.npc_id)),
            disabled_ids = Schema.disabled_npcs(npc.disabled_ids) },
        performance = performance, compatibility = compatibility,
    }
    for _, key in ipairs(random_keys) do result.random[key] = copy(random[key]) end
    local pool_source = legacy and hunters or object(raw.random)
    for _, key in ipairs({ "pool_exclusions_enabled", "rare_pool_enabled", "common_pool_enabled" }) do
        result.random[key] = pool_source[key] ~= false
    end
    for id, name in pairs(object(hunters.names)) do
        if Schema.hunter_id(id) and type(name) == "string" and #name <= 512 then
            result.hunters.names[id] = name:gsub("[%c]", " ")
        end
    end
    return result
end

function Schema.remote(value, remote_settings, index)
    if value.schema == Schema.RULE_SCHEMA then
        index = index or Rules.compile(value.replacement)
        local result = copy(value.hunters)
        result.enabled = value.general.enabled
        result.language = value.general.language
        result.random_mode = value.replacement.random_mode
        result.rule_scope, result.weights = index.hunter, value.replacement.weights
        return result
    end
    local result = copy(value.random)
    for _, key in ipairs(hunter_keys) do result[key] = copy(value.hunters[key]) end
    result.enabled = value.general.enabled and value.hunters.enabled
    result.language = value.general.language
    return remote_settings.normalize(result)
end

function Schema.npc(value, index)
    local result = copy(value.npc)
    if value.schema == Schema.RULE_SCHEMA then
        result.enabled = value.general.enabled
        index = index or Rules.compile(value.replacement)
        result.rule_scope, result.disabled_ids = index.npc, index.npc.disabled
        result.random_mode = value.replacement.random_mode
    else
        result.enabled = value.general.enabled and result.enabled
        result.random_mode = value.random.random_mode
    end
    return result
end

function Schema.normalize_rules(raw, remote_settings, previous)
    if raw ~= nil and type(raw) ~= "table" then return nil, "invalid_config" end
    raw = raw or {}
    if raw.schema ~= nil and raw.schema ~= 1 and raw.schema ~= 2 and raw.schema ~= Schema.RULE_SCHEMA then
        return nil, "unsupported_schema"
    end
    local replacement, failure, migration
    local prior = previous and previous.replacement
    if raw.schema == Schema.RULE_SCHEMA then
        if prior and raw.replacement == prior then replacement = prior
        else
            replacement, failure = Rules.normalize(raw.replacement)
            if prior and replacement then
                if same(prior.rules, replacement.rules) then replacement.rules = prior.rules end
                if same(prior.weights, replacement.weights) then replacement.weights = prior.weights end
            end
        end
    else replacement, failure, migration = Rules.migrate(raw) end
    if not replacement then return nil, failure, migration end

    -- Reuse the existing validators for the unaffected settings sections.
    local preferences = { schema = 2, npc = raw.npc, hunters = raw.hunters, general = raw.general,
        skeleton = raw.skeleton, performance = raw.performance, compatibility = raw.compatibility }
    local result, invalid = Schema.normalize(preferences, remote_settings)
    if not result then return nil, invalid end
    result.schema, result.replacement = Schema.RULE_SCHEMA, replacement
    -- 旧版分类暂停改用仅按指定。指定、排除和共用池仍取各自原有记录。
    for _, category in ipairs({result.npc, result.hunters}) do
        if not category.enabled then category.random_enabled = false end
        category.enabled = nil
    end
    result.face_matching = FaceRules.from_settings(raw)
    result.random, result.npc.assignments, result.npc.disabled_ids, result.hunters.assignments = nil, nil, nil, nil
    local names = {}
    for id, name in pairs(result.hunters.names) do
        local key = Rules.target_id("hunter",id)
        if id == key or names[key] == nil then names[key] = name end
    end
    result.hunters.names = names
    for key, field in pairs(raw) do
        if result[key] == nil and key ~= "random" then result[key] = copy(field) end
    end
    if previous then
        for key, field in pairs(result) do
            if same(previous[key], field) then result[key] = previous[key] end
        end
    end
    return result, nil, migration
end

return Schema
