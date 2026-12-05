-- This validator is loaded independently in the main and BoneSystem Lua states.
local Settings = {
    PATH = "WildsMakeoverProject/Settings.json",
    LEGACY_PATH = "BoneSystemForNPC/Config.json",
    SCHEMA = 3,
}

function Settings.small_wyverian_enabled(npc)
    if npc.small_wyverian_enabled ~= nil then return npc.small_wyverian_enabled ~= false end
    return npc.exclude_small_except_tetsuzan ~= true
end

function Settings.small_foot_pose(value)
    return value == "toe" and "toe" or "ankle"
end

local booleans = {
    enabled = true, ui_enabled = true, enable_native_fix = true, debug_log = true,
    write_report = true, scene_generation_enabled = true, apply_once = true,
    auto_apply_bone = true, auto_apply_face_mapping = true, default_private_face_mode = true,
    auto_sync_armor_variant = true, use_armor_variant_manager_api = true,
    use_builtin_armor_variant_sync = true, edit_region_trace = true, use_bone_system_index = true,
    manual_targets_enabled = true, auto_discover_bonesystem_outfits = true,
}
local numbers = {
    report_interval = true, inspect_interval = true, apply_delay = true,
    readiness_recent_seen_window = true, readiness_retry_interval = true,
    armor_variant_reapply_interval = true, registered_entry_ttl = true,
    armor_variant_recent_seen_window = true,
}
local integers = {
    readiness_stable_frames = true, readiness_max_burst_checks = true,
    max_recursive_children = true, armor_variant_trace_limit = true, edit_region_trace_candidates = true,
}
local strings = { mode = true, armor_variant_mode = true, bone_system_index_path = true }
local lists = {
    armor_variant_trace_materials = true, bone_system_scan_patterns = true, auto_target_npc_blocklist = true,
}
local protected_paths = {
    ["wildsmakeoverproject/settings.json"] = true,
    ["wildsmakeoverproject/skeleton/config.json"] = true,
    ["bonesystemfornpc/config.json"] = true,
    ["wildsmakeoverproject/skeleton/command.json"] = true,
    ["wildsmakeoverproject/skeleton/response.json"] = true,
    ["wildsmakeoverproject/skeleton/fornpc_report.json"] = true,
    ["wildsmakeoverproject/skeleton/targetindex.json"] = true,
}

local function valid_index_path(value)
    local path = value:gsub("\\", "/"):lower()
    path = path:gsub("^reframework/data/", "")
    if path:sub(1, 1) == "/" or path:find("[:%c]") or not path:match("%.json$") then return false end
    for segment in path:gmatch("[^/]+") do
        if segment == "." or segment == ".." or segment:match("[. ]$") then return false end
    end
    if path:find("//", 1, true) or protected_paths[path]
        or path:match("^wildsmakeoverproject/skeleton/targets/") then return false end
    return true
end

local function charge_string(value, budget)
    if budget.bytes then
        budget.bytes = budget.bytes + #value
        if budget.bytes > budget.max_bytes then error("report_too_large", 0) end
    end
end

local function clone(value, stack, budget, depth)
    local kind = type(value)
    budget.count = budget.count + 1
    if budget.count > (budget.max_nodes or 65536) or depth > 32 then
        error(budget.bytes and "report_too_large" or "config_too_large", 0)
    end
    if kind == "string" then charge_string(value, budget); return value end
    if kind == "boolean" then return value end
    if kind == "number" and value == value and value ~= math.huge and value ~= -math.huge then return value end
    if kind ~= "table" or getmetatable(value) ~= nil then error("config_not_plain_json", 0) end
    if stack[value] then error("config_cycle", 0) end
    stack[value] = true
    local result, count, highest, object = {}, 0, 0, false
    for key, field in next, value do
        if type(key) == "string" then
            object = true
            charge_string(key, budget)
        elseif type(key) == "number" and key >= 1 and key % 1 == 0 then
            count, highest = count + 1, math.max(highest, key)
        else
            error("config_invalid_key", 0)
        end
        result[key] = clone(field, stack, budget, depth + 1)
    end
    stack[value] = nil
    if count > 0 and (object or highest ~= count) then error("config_invalid_array", 0) end
    return result
end

function Settings.copy(value)
    return clone(value, {}, { count = 0 }, 0)
end

local function object(value)
    if type(value) ~= "table" then error("config_not_object", 0) end
    local result = Settings.copy(value)
    for key in next, result do
        if type(key) ~= "string" then error("config_not_object", 0) end
    end
    return result
end

-- Explicit reports may contain many actors; configuration limits stay unchanged.
function Settings.report_object(value)
    if type(value) ~= "table" then error("report_not_object", 0) end
    local result = clone(value, {}, {count = 0, max_nodes = 524288, bytes = 0,
        max_bytes = 8 * 1024 * 1024}, 0)
    for key in next, result do
        if type(key) ~= "string" then error("report_not_object", 0) end
    end
    return result
end

local function normalize(settings)
    local result = object(settings)
    for key, value in next, result do
        if key == "schema" or key == "hunters" or key == "npc" or key == "skeleton" then
            error("skeleton_subtable_required", 0)
        end
        if booleans[key] and type(value) ~= "boolean" then error("invalid_boolean:" .. key, 0) end
        if numbers[key] or integers[key] then
            if type(value) ~= "number" or value < 0 or (integers[key] and value % 1 ~= 0) then
                error("invalid_number:" .. key, 0)
            end
        end
        if strings[key] and (type(value) ~= "string" or value == "") then error("invalid_string:" .. key, 0) end
        if key == "bone_system_index_path" and not valid_index_path(value) then error("unsafe_index_path", 0) end
        if key == "language" and value ~= "zh" and value ~= "en" then error("invalid_language", 0) end
        if lists[key] then
            if type(value) ~= "table" then error("invalid_list:" .. key, 0) end
            for index, field in next, value do
                if type(index) ~= "number" or type(field) ~= "string" or field == "" then
                    error("invalid_list:" .. key, 0)
                end
            end
        end
    end
    return result
end

function Settings.normalize(settings)
    local ok, result = pcall(normalize, settings)
    if not ok then return nil, result end
    return result
end

function Settings.migrate_legacy(settings)
    local result, err = Settings.normalize(settings)
    if not result then return nil, err end
    local path = result.bone_system_index_path
    if path and path:gsub("\\", "/"):lower():gsub("^reframework/data/", "")
        == "bonesystemfornpc/bonesystemindex.json" then
        result.bone_system_index_path = "WildsMakeoverProject/Skeleton/BoneSystemIndex.json"
    end
    return result
end

function Settings.document(value)
    local result = object(value)
    if result.schema ~= nil and result.schema ~= 1 and result.schema ~= 2 and result.schema ~= Settings.SCHEMA then
        error("unsupported_schema", 0)
    end
    if result.skeleton ~= nil then result.skeleton = normalize(result.skeleton) end
    return result
end

-- Nil alone is not evidence that a file is absent; match Config.open's precedence.
return Settings
