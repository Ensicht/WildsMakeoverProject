-- Normalize the saved face rules and compile them without touching native objects.
local Sources = require("WildsMakeoverProject.Remote.FaceSources")
local OutfitRules = require("WildsMakeoverProject.ReplacementRules")
local Identity = require("WildsMakeoverProject.NpcIdentity")
local Values = require("WildsMakeoverProject.Config.Values")
local Picker = require("WildsMakeoverProject.WeightedPicker")

local Rules = {}
local Match = {}
Match.__index = Match
local object = Values.object

function Rules.actor(kind, id)
    id = OutfitRules.target_id(kind, id)
    if not id then return nil end
    if kind == "npc" then id = Identity.author_id(id) end
    return kind .. "/" .. id, id
end

local function source_set(ids)
    local selected = {}
    for index, id in pairs(object(ids)) do
        if math.type(index) == "integer" and index > 0 and Sources.known(id) then selected[id] = true end
    end
    return selected
end

local function source_list(ids)
    local list = {}
    for id in pairs(ids) do list[#list+1] = id end
    return assert(Sources.normalize(list))
end

local function without(ids, blocked)
    local kept = {}
    for _, id in ipairs(ids) do
        if not blocked[id] then kept[#kept+1] = id end
    end
    return kept
end

local function female_flags(value)
    if type(value) == "table" then return {npc=value.npc == true, hunter=value.hunter == true} end
    -- 旧版的全体女性规则同时用于两类。加载旧设置时沿用原选择。
    return {npc=value == true, hunter=value == true}
end

local function row(target, action, sources)
    return {target=target, action=action, sources=sources}
end

-- REF may decode empty arrays as nil. An empty or malformed pool still has
-- a runtime fallback. Ignore a bad row without throwing away other settings.
function Rules.normalize(raw)
    raw = object(raw)
    local value = {default_pool=source_list(source_set(raw.default_pool)),
        keep_original_for_female=female_flags(raw.keep_original_for_female), weights={}, rules={}}
    for id, weight in pairs(object(raw.weights)) do
        if Sources.known(id) and weight ~= 1 then
            value.weights[id] = OutfitRules.valid_weight(weight) and weight or 0
        end
    end
    local distinct, conflicts = {}, {}
    for index, input in pairs(object(raw.rules)) do
        input = math.type(index) == "integer" and index > 0 and object(input) or {}
        local target = object(input.target)
        local key, id = Rules.actor(target.kind, target.id)
        local action, ids = input.action, source_list(source_set(input.sources))
        if key and ((action == "keep_original" and input.sources == nil)
            or ((action == "assign" or action == "exclude") and #ids > 0)) then
            local entry = row({kind=target.kind, id=id}, action, action ~= "keep_original" and ids or nil)
            if distinct[key] and not Values.same(distinct[key], entry) then conflicts[key] = true end
            distinct[key] = entry
        end
    end
    local keys = {}
    for key in pairs(distinct) do
        if not conflicts[key] then keys[#keys+1] = key end
    end
    table.sort(keys)
    for _, key in ipairs(keys) do value.rules[#value.rules+1] = distinct[key] end
    return value
end

function Rules.from_settings(raw)
    if raw.face_matching ~= nil then return Rules.normalize(raw.face_matching) end
    local old = object(raw.general)
    -- Preserve the archived female opt-out when upgrading a unified config.
    return Rules.normalize({default_pool=old.face_sources_empty ~= true
        and (old.face_sources or Sources.defaults()) or {},
        keep_original_for_female=raw.schema ~= nil and old.female_face_pool ~= true})
end

function Rules.references(value, include_excluded, configured_only)
    local ids = source_set(value.default_pool)
    if not configured_only then
        for _, id in ipairs(Sources.defaults()) do ids[id] = true end
    end
    for _, rule in ipairs(value.rules) do
        if rule.action == "assign" or include_excluded and rule.action == "exclude" then
            for _, id in ipairs(rule.sources) do ids[id] = true end
        end
    end
    if configured_only then
        for id in pairs(ids) do if value.weights[id] == 0 then ids[id] = nil end end
    end
    return source_list(ids)
end

function Rules.compile(value)
    local stock = Picker.build(Sources.defaults(), {})
    local default = Picker.build(value.default_pool, value.weights)
    local by_actor = {}
    local effective = #default.ids == 0 and stock or default
    for _, rule in ipairs(value.rules) do
        local key = Rules.actor(rule.target.kind, rule.target.id)
        local pool
        if rule.action == "assign" then
            pool = Picker.build(rule.sources, value.weights)
        elseif rule.action == "exclude" then
            pool = Picker.build(without(effective.ids, source_set(rule.sources)), effective.weights)
        end
        by_actor[key] = {action=rule.action, pool=pool}
    end
    return setmetatable({by_actor=by_actor, default=default, stock=stock,
        keep_original=female_flags(value.keep_original_for_female)}, Match)
end

function Match:layers(actor, female, alias)
    local kind, id = actor:match("^(%a+)/(.+)$")
    local key = Rules.actor(kind, id)
    local alternate = alias and Rules.actor(kind, alias)
    local personal_key = self.by_actor[key] and key or alternate and self.by_actor[alternate] and alternate
    local personal = personal_key and self.by_actor[personal_key]
    if female and personal and personal.action == "keep_original" then return {}, true, key, personal_key end
    local pools = {}
    if personal and personal.pool and #personal.pool.ids > 0 then pools[#pools+1] = personal.pool end
    if female and self.keep_original[kind] then return pools, true, key, personal_key end
    if #self.default.ids > 0 then pools[#pools+1] = self.default end
    pools[#pools+1] = self.stock
    return pools, false, key, personal_key
end

function Match:customizes_female(kind, id)
    local key = Rules.actor(kind, id)
    local personal = self.by_actor[key]
    if personal and personal.action == "keep_original" then return false end
    return not self.keep_original[kind] or (personal and personal.pool ~= nil and #personal.pool.ids > 0) or false
end

local function restore(value)
    value.default_pool = Sources.defaults()
    for _, id in ipairs(value.default_pool) do value.weights[id] = nil end
end

local function by_actor(value)
    local result = {}
    for _, rule in ipairs(value.rules) do
        result[Rules.actor(rule.target.kind, rule.target.id)] = rule
    end
    return result
end

function Rules.changed_targets(previous, current)
    if previous == current then return false,false end
    if not previous or not current
        or not Values.same(previous.default_pool,current.default_pool) or not Values.same(previous.weights,current.weights) then
        return true,true
    end
    local before, after = female_flags(previous.keep_original_for_female), female_flags(current.keep_original_for_female)
    local changed = {npc=before.npc ~= after.npc, hunter=before.hunter ~= after.hunter}
    local old, new = by_actor(previous), by_actor(current)
    for key, rule in pairs(old) do
        if not Values.same(rule,new[key]) then changed[rule.target.kind] = true end
    end
    for key, rule in pairs(new) do
        if not old[key] then changed[rule.target.kind] = true end
    end
    return changed.npc == true, changed.hunter == true
end

local function publish(value, rows)
    value.rules = {}
    local pool = Rules.compile(value)
    local active = #pool.default.ids > 0 and pool.default.ids or pool.stock.ids
    for _, rule in pairs(rows) do
        if rule.action ~= "exclude" or #without(active, source_set(rule.sources)) > 0 then
            value.rules[#value.rules+1] = rule
        end
    end
    return Rules.normalize(value)
end

function Rules.edit(current, action, all, targets, sources)
    local value, rows = Values.copy(current), by_actor(current)
    local ids = source_list(source_set(sources))
    if action == "keep_original" then
        if type(sources) == "table" and next(sources) ~= nil then return nil, "invalid_face_selection" end
    elseif (action ~= "assign" and action ~= "exclude") or #ids == 0 then
        return nil, "invalid_face_selection"
    end
    if all then
        if targets ~= nil and (type(targets) ~= "table" or next(targets) ~= nil) then
            return nil, "invalid_face_targets"
        end
        if action == "assign" then value.default_pool = ids
        elseif action == "keep_original" then value.keep_original_for_female = female_flags(true)
        else
            value.default_pool = without(value.default_pool, source_set(ids))
            if #Picker.build(value.default_pool, value.weights).ids == 0 then restore(value) end
        end
    else
        if type(targets) ~= "table" or #targets == 0 then return nil, "invalid_face_targets" end
        for _, target in ipairs(targets) do
            target = object(target)
            local key, id = Rules.actor(target.kind, target.id)
            if key and (action ~= "keep_original" or target.female == true) then
                local owner = {kind=target.kind, id=id}
                local prior = rows[key]
                if action == "keep_original" then rows[key] = row(owner, action)
                elseif action == "assign" then rows[key] = row(owner, action, ids)
                elseif prior and prior.action == "assign" then
                    local kept = without(prior.sources, source_set(ids))
                    rows[key] = #Picker.build(kept, value.weights).ids > 0 and row(owner, "assign", kept) or nil
                else
                    local removed = source_set(prior and prior.action == "exclude" and prior.sources)
                    for _, source in ipairs(ids) do removed[source] = true end
                    rows[key] = row(owner, "exclude", source_list(removed))
                end
            end
        end
    end
    return publish(value, rows)
end

function Rules.remove(current, ids)
    local value, rows = Values.copy(current), by_actor(current)
    local original = female_flags(value.keep_original_for_female)
    for key in pairs(ids) do
        if key == "default" then restore(value)
        elseif key == "female_original" then original = female_flags(false)
        elseif key == "female_original/npc" then original.npc = false
        elseif key == "female_original/hunter" then original.hunter = false
        else rows[key] = nil end
    end
    value.keep_original_for_female = original
    return publish(value, rows)
end

function Rules.set_weights(current, ids, weight)
    if not OutfitRules.valid_weight(weight) then return nil, "invalid_weight" end
    local value = Values.copy(current)
    for id in pairs(source_set(ids)) do value.weights[id] = weight ~= 1 and weight or nil end
    return publish(value, by_actor(current))
end

return Rules
