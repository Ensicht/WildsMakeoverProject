-- Catalog/rule changes compile cohorts; draws use only detached outfit IDs.
local Picker = {}
local resolve_variant = require("WildsMakeoverProject.ArmorProfile").resolve

function Picker.build(source, weights, eligible)
    local ids, allowed, maximum, first_weight, uniform = {}, {}, 0, nil, true
    for _, id in ipairs(source) do
        local weight = weights[id] or 1
        if weight > 0 and (not eligible or eligible(id)) then
            ids[#ids + 1], allowed[id] = id, true
            maximum = math.max(maximum, weight)
            if not first_weight then first_weight = weight
            elseif first_weight ~= weight then uniform = false end
        end
    end
    local cumulative, total
    if not uniform then
        cumulative, total = {}, 0
        for i, id in ipairs(ids) do
            -- Scale first so a batch of finite but very large weights cannot overflow.
            total = total + (weights[id] or 1) / maximum
            cumulative[i] = total
        end
    end
    return { ids = ids, allowed = allowed, weights = weights, cumulative = cumulative, total = total }
end

function Picker.blocked(id, first, second)
    return (first and first[id] == true) or (second and second[id] == true)
end

function Picker.allowed(pool, id, first, second)
    return pool and pool.allowed[id] == true and not Picker.blocked(id, first, second)
end

local function unit(stream)
    local value = stream.random_unit and stream.random_unit()
    if value == nil then
        value = ((stream.random_index(0x200000) - 1) * 0x100000000
            + stream.random_index(0x100000000) - 1) / 9007199254740992
    end
    assert(type(value) == "number" and value >= 0 and value < 1, "invalid random fraction")
    return value
end

local function overlaps(pool, excluded)
    if not excluded then return false end
    for id in pairs(excluded) do if pool.allowed[id] then return true end end
    return false
end

-- Personal exclusions are sparse and only examined when this actor actually
-- needs a new choice. No filtered tables are allocated for empty or warm paths.
local function filtered(pool, stream, first, second)
    local ids, weights = pool.ids, pool.weights
    local count, only, maximum, total = 0, nil, 0, 0
    for _, id in ipairs(ids) do
        if not Picker.blocked(id, first, second) then
            count, only = count + 1, id
            local weight = weights[id] or 1
            if weight > maximum then
                maximum, total = weight, total * (maximum / weight) + 1
            else
                total = total + weight / maximum
            end
        end
    end
    if count < 2 then return only end
    local threshold = unit(stream) * total
    local sum = 0
    for _, id in ipairs(ids) do
        if not Picker.blocked(id, first, second) then
            sum = sum + (weights[id] or 1) / maximum
            if threshold < sum then return id, true end
        end
    end
    return only, true
end

function Picker.draw(pool, stream, first, second)
    if not pool then return nil end
    local ids = pool.ids
    if #ids < 2 then
        local id = ids[1]
        if id and not Picker.blocked(id, first, second) then return id end
        return nil
    end
    if overlaps(pool, first) or overlaps(pool, second) then return filtered(pool, stream, first, second) end
    local cdf = pool.cumulative
    if not cdf then return ids[stream.random_index(#ids)], true end
    local threshold, low, high = unit(stream) * pool.total, 1, #ids
    while low < high do
        local middle = (low + high) // 2
        if threshold < cdf[middle] then high = middle else low = middle + 1 end
    end
    return ids[low], true
end

local Catalog = {}
Catalog.__index = Catalog

function Picker.catalog(profiles, weights, excluded, eligible)
    return setmetatable({ profiles = profiles, weights = weights, excluded = excluded,
        eligible = eligible, cohorts = {}, groups = setmetatable({}, {__mode="k"}) }, Catalog)
end

function Catalog:resolved(id, key)
    return resolve_variant(self.profiles[id], key)
end

function Catalog:profile(id, key, first, second, allow_category_excluded)
    local category_excluded = not allow_category_excluded and self.excluded
    if Picker.blocked(id, category_excluded, first) or Picker.blocked(id, second) then return nil end
    local profile = self:resolved(id, key)
    if profile and self.eligible(profile, key) then return profile end
end

function Catalog:build(ids, key, allow_category_excluded, mandatory_exclusions)
    return Picker.build(ids, self.weights, function(id)
        return self:profile(id, key, mandatory_exclusions, nil, allow_category_excluded) ~= nil
    end)
end

function Catalog:automatic(key)
    local cohort = self.cohorts[key]
    if not cohort then
        if not self.ids then
            local ids = {}
            for id in pairs(self.profiles) do ids[#ids + 1] = id end
            table.sort(ids)
            self.ids = ids
        end
        cohort = self:build(self.ids, key)
        self.cohorts[key] = cohort
    end
    return cohort
end

function Catalog:group(group, key)
    local by_key = self.groups[group]
    if not by_key then by_key = {}; self.groups[group] = by_key end
    local cohort = by_key[key]
    if not cohort then
        -- A personal assignment admits category-excluded outfits for this group only.
        cohort = self:build(group.ids, key, group.personal or group.ignore_local_category, group.mandatory_exclusions)
        by_key[key] = cohort
    end
    return cohort
end

function Catalog:assigned(group, key, stream, previous, first, second)
    if group.direct then
        if not Picker.blocked(group.direct, group.mandatory_exclusions)
            and self:profile(group.direct, key, first, second, group.personal or group.ignore_local_category) then
            return group.direct
        end
        return nil
    end
    local cohort = self:group(group, key)
    if previous and Picker.allowed(cohort, previous, first, second) then return previous end
    return Picker.draw(cohort, stream, first, second)
end

return Picker
