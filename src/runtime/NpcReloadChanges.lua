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

local function outfit_scope(scope, id)
    local assigned, excluded = Rules.for_actor(scope, id)
    return {assigned=group(assigned), excluded=excluded, disabled=Rules.disabled(scope,id),
        states=Rules.npc_state(scope,id)}
end

local function outfit_targets(old, current)
    local ids = {}
    local function collect(scope)
        for _, source in ipairs({scope, scope.external or empty}) do
            for _, field in ipairs({"assigned", "excluded", "disabled", "states"}) do
                for id in pairs(source[field] or empty) do ids[Identity.rule_id(id)] = true end
            end
        end
    end
    collect(old)
    collect(current)
    local changed = {}
    for id in pairs(ids) do
        if not Values.same(outfit_scope(old,id),outfit_scope(current,id)) then changed[id] = true end
    end
    return next(changed) and changed or nil
end

local function outfits(before, old_index, value, index)
    local old, current = old_index.npc, index.npc
    local global = before.general.enabled ~= value.general.enabled
        or before.outfit_source ~= value.outfit_source
        or before.replacement.random_mode ~= value.replacement.random_mode
        or not Values.same(before.replacement.weights,value.replacement.weights)
        or not Values.same(group(old.category_assignment),group(current.category_assignment))
        or not Values.same(old.category_excluded,current.category_excluded)
    for _, field in ipairs({"random_enabled", "male_to_female", "wyverian_enabled", "small_wyverian_enabled"}) do
        global = global or before.npc[field] ~= value.npc[field]
    end
    if global then return true end
    if old == current then return nil end
    return outfit_targets(old,current)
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

local function faces(before, value)
    local old = FaceRules.compile(FaceRules.from_settings(before))
    local current = FaceRules.compile(FaceRules.from_settings(value))
    local old_default = #old.default.ids > 0 and old.default or old.stock
    local new_default = #current.default.ids > 0 and current.default or current.stock
    if old.keep_original.npc ~= current.keep_original.npc
        or not Values.same(pool(old_default),pool(new_default)) then return true end
    local ids = {}
    for _, source in ipairs({old.by_actor,current.by_actor}) do
        for actor in pairs(source) do
            local id = actor:match("^npc/(.+)$")
            if id then ids[id] = true end
        end
    end
    local changed = {}
    for id in pairs(ids) do
        local key = FaceRules.actor("npc",id)
        if not Values.same(personal_face(old.by_actor[key]),personal_face(current.by_actor[key])) then
            for _, member in ipairs(Identity.author_members(id)) do changed[Identity.rule_id(member)] = true end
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
    return {outfits=outfits(before,old_index,value,index), faces=faces(before,value), variants=variants(before,value)}
end

return Changes
