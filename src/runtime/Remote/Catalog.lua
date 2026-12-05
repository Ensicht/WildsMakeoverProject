-- File reads and native resource validation are supplied by the runtime adapter.
local Catalog = {}
local parts = require("WildsMakeoverProject.ArmorProfile").parts
local model_digits = { "3", "2", "1", "5", "4" }

-- AVM stores material names, not armor slot IDs. Use only an unambiguous
-- same-family, same-slot model token from the selected default preset. Custom
-- labels and conflicting tokens retain the established complete-set fallback.
function Catalog.equipment_hints(body_id, config)
    local preset = type(config.presets) == "table" and config.presets[config.default_preset]
    local hints = {}
    if type(preset) ~= "table" then return hints end
    for slot, part in ipairs(parts) do
        local data = preset[tostring(slot - 1)] or preset[slot - 1]
        local unique, conflict
        for name in pairs(type(data) == "table" and type(data.materials) == "table" and data.materials or {}) do
            if type(name) == "string" then
                for family, id, sub, digit in name:lower():gmatch("(ch0[23])_(%d%d%d)_(%d%d%d)(%d)%f[%D]") do
                    if family == body_id:sub(1, 4) and digit == model_digits[slot] then
                        local token = family .. "_" .. id .. "_" .. sub .. "2"
                        if unique and unique ~= token then conflict = true end
                        unique = token
                    end
                end
            end
        end
        if unique and not conflict and part ~= "Body" then hints[part] = unique end
    end
    return hints
end

-- Startup metadata only. No singleton, static value, native invocation or buffer.
function Catalog.discover_native_only(sdk_api)
    local ids = {}
    local ok, err = pcall(function()
        local enum = assert(sdk_api.find_type_definition("app.ArmorDef.FULL_BODY_ARMOR_TYPE"), "missing full body enum")
        local fields = enum:get_fields()
        -- REFramework returns a sol2 vector userdata, not a Lua table.
        assert(fields and #fields > 0 and #fields <= 128, "invalid full body field count")
        local none = false
        for i = 1, #fields do
            local name = fields[i]:get_name()
            if name == "NONE" then none = true
            elseif name ~= "value__" then
                local id = tonumber(name:match("^ID_(%d+)$"))
                assert(id and id >= 0 and id <= 999, "unknown full body definition " .. tostring(name))
                ids[id] = true
            end
        end
        assert(none and next(ids), "incomplete full body definitions")
    end)
    -- Keep the independently verified current-game exclusion on metadata failure.
    -- Preserve any additional IDs already read; do not retry on player events.
    if not ok then ids[70] = true end
    local result = { prefixes = {}, armor_ids = {}, source = ok and "game_enum" or "verified_fallback",
        warning = not ok and tostring(err):sub(1, 384) or nil }
    for id in pairs(ids) do
        result.armor_ids[#result.armor_ids + 1] = id
        for _, family in ipairs({"ch02", "ch03"}) do
            result.prefixes[string.format("%s_%03d", family, id)] = true
        end
    end
    table.sort(result.armor_ids)
    return result
end

function Catalog.numbered_file(path)
    if type(path) ~= "string" then return nil end
    local normalized = path:gsub("\\", "/")
    local filename = normalized:match("([^/]+)$")
    local parent = normalized:match("^(.*)/[^/]+$")
    if parent and parent:lower() ~= "armorvariantmanager"
        and not parent:lower():match("/armorvariantmanager$") then return nil end
    local id = filename and filename:lower():match("^(ch0[23]_%d%d%d_%d%d%d2)%.json$")
    return id, filename
end

local function presets_present(presets)
    if type(presets) ~= "table" then return false end
    for name, preset in pairs(presets) do
        if type(name) == "string" and type(preset) == "table" then
            for slot = 0, 5 do
                local value = preset[tostring(slot)] or preset[slot]
                if type(value) == "table" and
                    (type(value.mesh_enabled) == "boolean" or type(value.materials) == "table") then
                    return true
                end
            end
        end
    end
    return false
end

function Catalog.has_variants(config)
    if type(config) ~= "table" then return false end
    if presets_present(config.presets) then return true end
    if type(config.groups) == "table" then
        for _, group in pairs(config.groups) do
            if type(group) == "table" and presets_present(group.presets) then return true end
        end
    end
    return false
end

local function id_number(value)
    return type(value) == "number" and value >= 0 and value <= 2147483647 and value % 1 == 0
end

local function checked_profile(body_id, value)
    if type(value) ~= "table" or (value.gender ~= "female" and value.gender ~= "male") then
        return nil, "unknown_model_gender"
    end
    if value.body_id ~= body_id or value.resource_validation_complete ~= true or type(value.parts) ~= "table" then
        return nil, "unvalidated_resources"
    end
    local profile = { body_id = body_id, gender = value.gender, parts = {}, resources_validated = true }
    for _, name in ipairs(parts) do
        local part = value.parts[name]
        if type(part) ~= "table" or part.validated ~= true
            or not id_number(part.id) or not id_number(part.sub_id)
            or type(part.prefab_path) ~= "string" or part.prefab_path == "" then
            return nil, "missing_or_unvalidated_" .. name
        end
        -- Valid empty/hidden meshes are still complete equipment slots.
        profile.parts[name] = { id = part.id, sub_id = part.sub_id, prefab_path = part.prefab_path }
    end
    return profile
end

function Catalog.read_index(paths, read_json, native_only, handles_lbs)
    assert(type(read_json) == "function", "missing config provider")
    if type(paths) ~= "table" then return nil, { scan_error = "invalid_file_list" } end
    local result = { valid = {}, labels = {}, equipment_hints = {}, rejected = {}, ignored = 0 }
    local presets = {}
    local function lbs_helm(body)
        if presets[body] == nil then
            local helm = body:sub(1,-2) .. model_digits[1]
            local ok, record = pcall(read_json,"lua bone system/custom/" .. helm .. ".json")
            presets[body] = ok and type(record) == "table" and next(record) ~= nil
        end
        return presets[body]
    end
    local files = {}
    for _, path in pairs(paths) do
        if type(path) ~= "string" then return nil, { scan_error = "invalid_file_list_entry" } end
        local id, filename = Catalog.numbered_file(path)
        if id then
            files[id] = files[id] or filename
        else
            result.ignored = result.ignored + 1
        end
    end
    local ids = {}
    for id in pairs(files) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        if native_only and native_only[id:sub(1, 8)] then
            result.rejected[id] = "full_body_armor_native_only"
        else
        local ok, config = pcall(read_json, "ArmorVariantManager/" .. files[id])
        if not ok or not Catalog.has_variants(config) then
            result.rejected[id] = ok and "no_saved_variants" or "config_read_failed"
        else
            result.valid[id] = files[id]
            local hints = Catalog.equipment_hints(id, config)
            -- 材质名可能沿用作者原模板。已安装的同套装 LBS 头件预设优先于猜测。
            -- 两边都有预设时，仍允许差分配置表达真正的混搭。
            if handles_lbs and hints.Helm and hints.Helm ~= id and lbs_helm(id) and not lbs_helm(hints.Helm) then
                hints.Helm = nil
            end
            result.equipment_hints[id] = hints
            local label = config.default_preset
            if type(label) == "string" and label:find("%S") and #label <= 512 and utf8.len(label) then
                result.labels[id] = label:gsub("[%c]", " ")
            else
                result.labels[id] = id
            end
        end
        end
    end
    return result
end

local function native_prefab(package, part, hint)
    local prefab = package:call("get_" .. part)
    if not prefab then return nil, "empty_prefab_" .. part end
    local path
    if hint then path = prefab:call("get_ResourcePath") end
    if prefab:call("get_IsEmpty") == true then return path, "empty_prefab_" .. part end
    if prefab:call("get_Exist") ~= true then return path, "prefab_not_existing_" .. part end
    if not hint then path = prefab:call("get_ResourcePath") end
    return path
end

-- Resolve the same five slots from either the live methods or certified scalars.
function Catalog.resolve_prefabs(body_id, hints, package, lookup, prefab, pending_hint)
    local family, id, sub = body_id:match("^(ch0[23])_(%d%d%d)_(%d%d%d)2$")
    if not family then return nil, "invalid_body_id" end
    prefab = prefab or native_prefab
    local result = { body_id = body_id, gender = family == "ch03" and "female" or "male", parts = {},
                     resource_validation_complete = true }
    for slot, part in ipairs(parts) do
        local selected, part_id, part_sub = package, tonumber(id), tonumber(sub)
        local hint = hints and hints[part]
        if hint and part ~= "Body" and hint ~= body_id then
            local hint_family, hint_id, hint_sub = hint:match("^(ch0[23])_(%d%d%d)_(%d%d%d)2$")
            if hint_family == family then
                local candidate = lookup(hint, tonumber(hint_id), tonumber(hint_sub))
                if candidate then
                    local path, issue = prefab(candidate, part, true)
                    if type(path) == "string" and path:gsub("\\", "/"):lower():match("([^/]+)$")
                        == hint:sub(1, -2) .. model_digits[slot] .. ".pfb" then
                        if not issue then selected, part_id, part_sub = candidate, tonumber(hint_id), tonumber(hint_sub)
                        elseif pending_hint and issue == "prefab_not_existing_" .. part then pending_hint(part) end
                    end
                end
            end
        end
        local path, issue = prefab(selected, part)
        if issue then return nil, issue end
        if type(path) ~= "string" or path == "" then return nil, "prefab_path_missing_" .. part end
        local normalized = path:gsub("\\", "/"):lower()
        local expected = string.format("%s_%03d_%03d%s.pfb", family, part_id, part_sub, model_digits[slot])
        if normalized:match("([^/]+)$") ~= expected then return nil, "prefab_path_mismatch_" .. part end
        result.parts[part] = { id = part_id, sub_id = part_sub, prefab_path = path, validated = true }
    end
    return result
end

-- 已保存搭配的每件装备都用其自身款式记录。体型决定查哪一张原生资源表。
function Catalog.resolve_saved(row, lookup, prefab, pending)
    local variants, reason = {}, nil
    prefab = prefab or native_prefab
    for _, gender in ipairs({"female","male"}) do
        local family = gender == "female" and "ch03" or "ch02"
        local chest = row.parts.Body
        local body = string.format("%s_%03d_%03d2", family, chest.id, chest.sub_id)
        local profile = {body_id=body, gender=gender, parts={}, resources_validated=true}
        for i, name in ipairs(parts) do
            local part = row.parts[name]
            local key = string.format("%s_%03d_%03d", family, part.id, part.sub_id)
            local package = lookup(key .. "2", part.id, part.sub_id)
            local path, issue
            if package then path, issue = prefab(package, name) end
            if issue == "prefab_not_existing_" .. name and pending then pending(name) end
            local expected = key .. model_digits[i] .. ".pfb"
            if issue or type(path) ~= "string" or path:gsub("\\","/"):lower():match("([^/]+)$") ~= expected then
                reason = issue or (package and "prefab_path_mismatch_" .. name or "outfit_not_registered")
                profile = nil
                break
            end
            profile.parts[name] = {id=part.id, sub_id=part.sub_id, prefab_path=path}
        end
        variants[gender] = profile
    end
    local visible = variants.female or variants.male
    if not visible then return nil, reason end
    return {body_id=visible.body_id, gender=visible.gender, variants=variants, resources_validated=true}
end

function Catalog.begin_resolution(index)
    assert(type(index) == "table" and type(index.valid) == "table", "invalid config index")
    local result = { profiles = {}, by_id = {}, rejected = {}, ignored = index.ignored, source = index.source }
    for id, reason in pairs(index.rejected) do result.rejected[id] = reason end
    local ids = {}
    for id in pairs(index.valid) do ids[#ids + 1] = id end
    table.sort(ids)
    return { index = index, ids = ids, cursor = 1, result = result }
end

function Catalog.resolve_next(work, resolve_outfit)
    local id = work.ids[work.cursor]
    if not id then return true, true end
    local hints, result = work.index.equipment_hints, work.result
    local saved = work.index.saved and work.index.saved[id]
    local resolved, value, detail = pcall(resolve_outfit, id, saved or hints and hints[id])
    local profile, reason
    if not resolved then
        -- A thrown native call is not a missing outfit. Stop before retrying
        -- the same broken binding for every remaining candidate.
        error("native outfit resolution failed for " .. id .. ": " .. tostring(value):sub(1, 384), 0)
    elseif value == nil then
        reason = detail or "resource_not_found"
    elseif saved then
        profile = value
        profile.outfit_id = id
    else
        profile, reason = checked_profile(id, value)
    end
    if profile then
        result.profiles[#result.profiles + 1] = profile
        result.by_id[id] = profile
    else
        result.rejected[id] = reason
    end
    work.cursor = work.cursor + 1
    return work.cursor > #work.ids, profile ~= nil
end

function Catalog.resolve_index(index, resolve_outfit)
    local work = Catalog.begin_resolution(index)
    assert(type(resolve_outfit) == "function", "missing resource provider")
    while not Catalog.resolve_next(work, resolve_outfit) do end
    -- Keep only equipment metadata. AVM itself applies all saved slot variants.
    return work.result
end

-- Explicit NPC profiles have no AVM presets and stay out of by_id/profiles.
function Catalog.author_candidates(index, ids, native_only)
    local result = {}
    if not ids or not index or not native_only or native_only.source ~= "game_enum" then return result end
    for id, requirement in pairs(ids) do
        if not native_only.prefixes[id:sub(1,8)]
            and (requirement == "hunter_equip" or (not index.valid[id] and not index.rejected[id])) then
            result[#result+1] = id
        end
    end
    table.sort(result)
    return result
end

function Catalog.resolve_author_profiles(result, ids, resolve_outfit)
    if not ids or #ids == 0 or result.author_by_id then return end
    local profiles = {}
    for _, id in ipairs(ids) do
        local ok, value = pcall(resolve_outfit, id)
        if ok and value then profiles[id] = checked_profile(id, value) end
    end
    result.author_by_id = profiles
end

function Catalog.collect(paths, read_json, resolve_outfit)
    local index, err = Catalog.read_index(paths, read_json)
    if not index then return nil, err end
    return Catalog.resolve_index(index, resolve_outfit)
end

return Catalog
