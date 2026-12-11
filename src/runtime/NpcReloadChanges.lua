local Values = require("WildsMakeoverProject.Config.Values")
local Identity = require("WildsMakeoverProject.NpcIdentity")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local Changes = {}
local empty = {}

function Changes.affected(targets, id)
    return targets == true or type(targets) == "table" and targets[Identity.rule_id(id)] == true
end

local function group(value)
    if not value then return nil end
    return {ids=value.ids, direct=value.direct, personal=value.personal, author_native=value.author_native,
        ignore_local_category=value.ignore_local_category, mandatory_exclusions=value.mandatory_exclusions,
        state_key=value.state_key, origin=value.origin}
end

local function outfit_scope(scope, id, kind)
    local assigned, excluded = Rules.for_actor(scope, id)
    return {assigned=group(assigned), excluded=excluded, disabled=Rules.disabled(scope,id),
        states=kind == "npc" and Rules.npc_state(scope,id) or nil}
end

local function outfit_targets(old, current, kind)
    local ids = {}
    local function collect(scope)
        for _, source in ipairs({scope, scope.external or empty}) do
            for _, field in ipairs({"assigned", "excluded", "disabled", "states"}) do
                for id in pairs(source[field] or empty) do ids[Rules.target_id(kind,id)] = true end
            end
        end
    end
    collect(old)
    collect(current)
    local changed = {}
    for id in pairs(ids) do
        if not Values.same(outfit_scope(old,id,kind),outfit_scope(current,id,kind)) then changed[id] = true end
    end
    return next(changed) and changed or nil
end

local function outfits(before, old_index, value, index, kind)
    local old, current = old_index[kind], index[kind]
    if not old or not current then return nil end
    local global = before.general.enabled ~= value.general.enabled
        or before.outfit_source ~= value.outfit_source
        or before.replacement.random_mode ~= value.replacement.random_mode
        or not Values.same(before.replacement.weights,value.replacement.weights)
        or not Values.same(group(old.category_assignment),group(current.category_assignment))
        or not Values.same(old.category_excluded,current.category_excluded)
    local section = kind == "hunter" and "hunters" or "npc"
    local left, right = before[section], value[section]
    global = global or left.random_enabled ~= right.random_enabled or left.male_to_female ~= right.male_to_female
    if kind == "npc" then
        global = global or left.wyverian_enabled ~= right.wyverian_enabled
            or left.small_wyverian_enabled ~= right.small_wyverian_enabled
    end
    if global then return true end
    if old == current then return nil end
    return outfit_targets(old,current,kind)
end

local function pool(value)
    if not value or #value.ids == 0 then return nil end
    local weights = {}
    for _, id in ipairs(value.ids) do weights[id] = value.weights[id] or 1 end
    return {ids=value.ids, weights=weights}
end

local function personal_face(value)
    if not value then return nil end
    local selected = pool(value.pool)
    if value.action == "keep_original" then return {original=true} end
    return selected and {pool=selected} or nil
end

local function faces(before, value, kind)
    if before.face_matching == value.face_matching and (before.face_matching or before.general == value.general) then
        return nil
    end
    local old = FaceRules.compile(FaceRules.from_settings(before))
    local current = FaceRules.compile(FaceRules.from_settings(value))
    local old_default = #old.default.ids > 0 and old.default or old.stock
    local new_default = #current.default.ids > 0 and current.default or current.stock
    if old.keep_original[kind] ~= current.keep_original[kind]
        or not Values.same(pool(old_default),pool(new_default)) then return true end
    local ids = {}
    for _, source in ipairs({old.by_actor,current.by_actor}) do
        for actor in pairs(source) do
            local id = actor:match("^" .. kind .. "/(.+)$")
            if id then ids[id] = true end
        end
    end
    local changed = {}
    for id in pairs(ids) do
        local key = FaceRules.actor(kind,id)
        if not Values.same(personal_face(old.by_actor[key]),personal_face(current.by_actor[key])) then
            if kind == "npc" then
                for _, member in ipairs(Identity.author_members(id)) do changed[Identity.rule_id(member)] = true end
            else
                changed[id] = true
            end
        end
    end
    return next(changed) and changed or nil
end

local function variants(before, value)
    local old = before.outfit_source == "avm" and before.replacement.avm_presets or empty
    local current = value.outfit_source == "avm" and value.replacement.avm_presets or empty
    if old == current then return nil end
    local changed = {}
    local function collect(left, right)
        for id, outfits in pairs(left) do
            for body, choices in pairs(outfits) do
                if not Values.same(choices, (right[id] or empty)[body]) then
                    local row = changed[id] or {}
                    row[body], changed[id] = true, row
                end
            end
        end
    end
    collect(old, current)
    collect(current, old)
    return next(changed) and changed or nil
end

function Changes.compare(before, old_index, value, index)
    return {outfits=outfits(before,old_index,value,index,"npc"), faces=faces(before,value,"npc"),
        variants=variants(before,value)}
end

function Changes.hunters(before, old_index, value, index)
    return {outfits=outfits(before,old_index,value,index,"hunter"), faces=faces(before,value,"hunter")}
end

return Changes
