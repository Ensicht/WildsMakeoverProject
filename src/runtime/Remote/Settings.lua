local Rules = require("WildsMakeoverProject.ReplacementRules")
local default_language = require("WildsMakeoverProject.Config.DefaultLanguage")
local Settings = {}
local defaults = { enabled = true, random_enabled = true, language = default_language, random_mode = "session",
    pool_exclusions_enabled = false, rare_pool_enabled = false, common_pool_enabled = false,
    rare_probability = 1, common_probability = 50, auto_error_report = false,
    male_to_female = true }

function Settings.valid_probability(value)
    return type(value) == "number" and value == value and value >= 0 and value <= 100
        and math.abs(value * 10000 - math.floor(value * 10000 + 0.5)) < 0.0000001
end

function Settings.rule_counts(rules)
    local excluded, rare, common = 0, 0, 0
    for _, rule in pairs(rules or {}) do
        if rule.disabled == true then excluded = excluded + 1
        elseif rule.tier == "rare" then rare = rare + 1
        elseif rule.tier == "common" then common = common + 1 end
    end
    return excluded, rare, common
end

function Settings.normalize(raw)
    local result = { outfit_rules = {}, assignments = {}, names = {}, pool_schema = 3, pool_probability_error = false }
    for key, value in pairs(defaults) do result[key] = value end
    if type(raw) ~= "table" then return result end
    for _, key in ipairs({ "enabled", "random_enabled", "auto_error_report", "male_to_female" }) do
        if type(raw[key]) == "boolean" then result[key] = raw[key] end
    end
    if raw.language == "zh" or raw.language == "en" then result.language = raw.language end
    if raw.random_mode == "session" or raw.random_mode == "load" then result.random_mode = raw.random_mode end
    for id, outfit in pairs(type(raw.assignments) == "table" and raw.assignments or {}) do
        if Rules.hunter_id(id) and Rules.outfit_id(outfit) then
            result.assignments[id] = outfit
            local name = type(raw.names) == "table" and raw.names[id]
            if type(name) == "string" and #name <= 512 then result.names[id] = name end
        end
    end
    result.pool_probability_error = raw.pool_probability_error == true
    for _, key in ipairs({ "rare_probability", "common_probability" }) do
        if Settings.valid_probability(raw[key]) then result[key] = math.floor(raw[key] * 10000 + 0.5) / 10000
        elseif raw[key] ~= nil then result.pool_probability_error = true end
    end
    if type(raw.outfit_rules) == "table" then
        local count = 0
        for id, rule in pairs(raw.outfit_rules) do
            if Rules.outfit_id(id) and type(rule) == "table" then
                local clean = {}
                if rule.disabled == true then clean.disabled = true
                elseif rule.tier == "rare" or rule.tier == "common" then clean.tier = rule.tier
                else
                    -- Preserve former numeric settings as inactive reference, never guess a tier.
                    local old = rule.previous_probability or rule.probability
                    if Settings.valid_probability(old) then clean.previous_probability = old end
                    old = rule.previous_weight or rule.legacy_weight or rule.weight
                    if type(old) == "number" and old >= 0 and old <= 1000000 then clean.previous_weight = old end
                end
                if next(clean) then
                    result.outfit_rules[id] = clean
                    count = count + 1
                    if count >= 8192 then break end
                end
            end
        end
    end
    local excluded, rare, common = Settings.rule_counts(result.outfit_rules)
    result.pool_exclusions_enabled = excluded > 0 and raw.pool_exclusions_enabled ~= false
    result.rare_pool_enabled = rare > 0 and raw.rare_pool_enabled ~= false
    result.common_pool_enabled = common > 0 and raw.common_pool_enabled ~= false
    return result
end

return Settings
