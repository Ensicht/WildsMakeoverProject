-- Shared probability policy. Contains no character, hook, file or UI access.
local RandomPool = {}
RandomPool.__index = RandomPool

local function text(value)
    return type(value) == "string" and #value > 0 and #value <= 512
end

local function integer(value)
    return type(value) == "number" and value >= 0 and value % 1 == 0
end

local function gender(value)
    return value == "female" or value == "male"
end

local function body_id(value)
    return text(value) and value:lower():match("^ch0[23]_%d%d%d_%d%d%d2$")
end

local function rng(seed)
    assert(integer(seed), "seed must be an unsigned integer")
    local state = seed & 0xFFFFFFFF
    if state == 0 then state = 0x6D2B79F5 end
    return function(count)
        -- Private PRNG: do not reseed Lua's shared math.random state.
        state = (state ~ (state << 13)) & 0xFFFFFFFF
        state = (state ~ (state >> 17)) & 0xFFFFFFFF
        state = (state ~ (state << 5)) & 0xFFFFFFFF
        return (state % count) + 1
    end
end

local function clean_rules(raw)
    assert(type(raw) == "table", "outfit rules must be a table")
    local rules, count = {}, 0
    for id, rule in pairs(raw) do
        assert(type(id) == "string" and body_id(id) == id and type(rule) == "table", "invalid outfit rule")
        assert(rule.disabled == nil or type(rule.disabled) == "boolean", "invalid exclusion")
        assert(rule.tier == nil or rule.tier == "rare" or rule.tier == "common", "invalid tier")
        if rule.disabled == true or rule.tier ~= nil then
            rules[id] = rule.disabled == true and { disabled = true } or { tier = rule.tier }
            count = count + 1
            assert(count <= 8192, "too many outfit rules")
        end
    end
    return rules
end

local function same_rules(a, b)
    for id, rule in pairs(a) do
        local other = b[id]
        if not other or rule.disabled ~= other.disabled or rule.tier ~= other.tier then return false end
    end
    for id in pairs(b) do if not a[id] then return false end end
    return true
end

function RandomPool.new(options)
    options = options or {}
    local self = setmetatable({
        enabled = true, random_mode = "session",
        pool_exclusions_enabled = false, rare_pool_enabled = false, common_pool_enabled = false,
        rare_probability = 1, common_probability = 50, pool_probability_error = false, outfit_rules = {},
        generation = 0, revision = 0, instances = {}, encounters = {}, encounter_serial = 0, session_choices = {},
        profiles = {}, pools = { female = {}, male = {} },
        detected = { female = 0, male = 0 }, random_allowed = {},
        probabilities = {}, budgets = {}, tier_draws = {}, effective_tiers = {},
        random_index = options.random_index or rng(options.seed or 1),
        random_unit = options.random_unit,
        stats = { events = 0, duplicates = 0, draws = 0, pool_rebuilds = 0 },
    }, RandomPool)
    self:configure(options)
    return self
end

function RandomPool:configure(options)
    for _, key in ipairs({ "enabled", "pool_exclusions_enabled", "rare_pool_enabled", "common_pool_enabled", "pool_probability_error" }) do
        if options[key] ~= nil then
            assert(type(options[key]) == "boolean", key .. " must be boolean")
        end
    end
    if options.random_mode ~= nil then
        assert(options.random_mode == "session" or options.random_mode == "load", "invalid random mode")
    end
    for _, key in ipairs({ "rare_probability", "common_probability" }) do
        local value = options[key]
        assert(value == nil or (type(value) == "number" and value >= 0 and value <= 100
            and math.abs(value * 10000 - math.floor(value * 10000 + 0.5)) < 0.0000001), "invalid pool probability")
    end
    local rules = options.outfit_rules and clean_rules(options.outfit_rules)
    local rebuild = false
    for _, key in ipairs({ "enabled", "random_mode", "pool_exclusions_enabled",
        "rare_pool_enabled", "common_pool_enabled", "rare_probability", "common_probability", "pool_probability_error" }) do
        if options[key] ~= nil and self[key] ~= options[key] then
            self[key] = options[key]
            self.revision = self.revision + 1
            if key ~= "enabled" and key ~= "random_mode" then rebuild = true end
        end
    end
    if rules and not same_rules(self.outfit_rules, rules) then
        self.outfit_rules = rules
        self.revision = self.revision + 1
        rebuild = true
    end
    if rebuild then self:rebuild_pools() end
end

function RandomPool:excluded(id)
    local rule = self.outfit_rules[id]
    return self.pool_exclusions_enabled and rule ~= nil and rule.disabled == true
end

function RandomPool:tier(id)
    local rule = self.outfit_rules[id]
    if rule and rule.tier and self[rule.tier .. "_pool_enabled"] then return rule.tier end
    return "default"
end

-- Configuration/catalog work only. Disabled, empty and other-gender pools do
-- not consume this gender's probability budget.
function RandomPool.rate_totals(options, profiles)
    local counts = { female = {rare=0,common=0}, male = {rare=0,common=0} }
    for id, profile in pairs(profiles or {}) do
        local rule = (options.outfit_rules or {})[id]
        if rule and not (options.pool_exclusions_enabled and rule.disabled)
            and (rule.tier == "rare" or rule.tier == "common") then
            counts[profile.gender][rule.tier] = counts[profile.gender][rule.tier] + 1
        end
    end
    local totals = {}
    for _, sex in ipairs({"female", "male"}) do
        local total = 0
        for _, tier in ipairs({"rare", "common"}) do
            if options[tier.."_pool_enabled"] and counts[sex][tier] > 0 then
                total = total + math.floor(options[tier.."_probability"] * 10000 + 0.5)
            end
        end
        totals[sex] = total
    end
    return totals
end

function RandomPool:rebuild_pools()
    local pools, detected, allowed = { female = {}, male = {} }, { female = 0, male = 0 }, {}
    local eligible, budgets, probabilities, draws, tiers = { female = {}, male = {} }, {}, {}, {}, {}
    local rare_units = math.floor(self.rare_probability * 10000 + 0.5)
    local common_units = math.floor(self.common_probability * 10000 + 0.5)
    local totals = RandomPool.rate_totals(self, self.profiles)
    for id, profile in pairs(self.profiles) do
        local sex = profile.gender
        detected[sex] = detected[sex] + 1
        if not self:excluded(id) then eligible[sex][#eligible[sex] + 1] = id end
    end
    for _, sex in ipairs({ "female", "male" }) do
        local invalid_rates = self.pool_probability_error or totals[sex] > 1000000
        table.sort(eligible[sex])
        local buckets = { default = {}, rare = {}, common = {} }
        for _, id in ipairs(eligible[sex]) do
            local tier = invalid_rates and "default" or self:tier(id)
            buckets[tier][#buckets[tier] + 1] = id
            tiers[id] = tier
        end
        local shares = { rare = #buckets.rare > 0 and rare_units or 0,
            common = #buckets.common > 0 and common_units or 0 }
        shares.default = #buckets.default > 0 and (1000000 - shares.rare - shares.common) or 0
        local total = shares.default + shares.rare + shares.common
        local status = detected[sex] == 0 and "no_profiles" or (#eligible[sex] == 0 and "all_excluded"
            or (invalid_rates and "invalid_rates" or (total == 0 and "zero_probability"
            or (total < 1000000 and "renormalized" or "ready"))))
        budgets[sex] = { status = status, eligible_count = #eligible[sex], rates = {}, counts = {} }
        draws[sex] = {}
        local cumulative = 0
        for _, tier in ipairs({ "default", "rare", "common" }) do
            local ids, share = buckets[tier], shares[tier]
            budgets[sex].counts[tier] = #ids
            budgets[sex].rates[tier] = total > 0 and share * 100 / total or 0
            for _, id in ipairs(ids) do probabilities[id] = share > 0 and share * 100 / total / #ids or 0 end
            if share > 0 then
                cumulative = cumulative + share / total
                draws[sex][#draws[sex] + 1] = { tier = tier, ids = ids, cumulative = cumulative }
                for _, id in ipairs(ids) do
                    pools[sex][#pools[sex] + 1], allowed[id] = id, true
                end
            end
        end
        if #draws[sex] > 0 then draws[sex][#draws[sex]].cumulative = 1 end
        table.sort(pools[sex])
    end
    self.pools, self.tier_draws = pools, draws
    self.detected, self.random_allowed = detected, allowed
    self.probabilities, self.budgets, self.effective_tiers = probabilities, budgets, tiers
    self.stats.pool_rebuilds = self.stats.pool_rebuilds + 1
end

function RandomPool:set_profiles(profiles)
    assert(type(profiles) == "table", "profiles must be a validated list")
    local index = {}
    for _, profile in ipairs(profiles) do
        local id = body_id(profile.body_id)
        assert(id and gender(profile.gender), "invalid profile ID or gender")
        assert(profile.resources_validated == true, "unvalidated resource profile")
        assert(not index[id], "duplicate body profile")
        -- Store only scalars. Never retain loader, character, material or other managed objects.
        index[id] = { body_id = id, gender = profile.gender }
    end
    self.profiles = index
    self:rebuild_pools()
    self.revision = self.revision + 1
end

function RandomPool:draw(sex)
    local groups = self.tier_draws[sex]
    if not groups or #groups == 0 then return nil end
    local group = groups[1]
    if #groups > 1 then
        local unit = self.random_unit and self.random_unit()
        if unit == nil then
            unit = ((self.random_index(0x200000) - 1) * 0x100000000
                + self.random_index(0x100000000) - 1) / 9007199254740992
        end
        assert(type(unit) == "number" and unit >= 0 and unit < 1, "invalid random fraction")
        for _, candidate in ipairs(groups) do
            if unit < candidate.cumulative then group = candidate; break end
        end
    end
    local pool = group.ids
    local index = self.random_index(#pool)
    assert(integer(index) and index >= 1 and index <= #pool, "invalid random result")
    self.stats.draws = self.stats.draws + 1
    return pool[index]
end

return RandomPool
