-- Retain the schema 2 command surface for legacy providers and fixtures.
local copy = require("WildsMakeoverProject.Config.Values").copy
local Legacy = {}

function Legacy.configure(self, section, change)
    if type(change) ~= "table" then return false, "invalid_config" end
    if section == "npc" then
        local saved, reason = self.service:configure(change)
        if saved and change.enabled ~= nil then self:apply_performance() end
        return saved, reason
    end
    local previous = self.store.value[section]
    if type(previous) ~= "table" or section == "skeleton" then return false, "unknown_section" end
    local next_value = copy(previous)
    for key, value in pairs(change) do
        if previous[key] == nil then return false, "unknown_setting" end
        next_value[key] = copy(value)
    end
    if section == "random" and (change.rare_probability ~= nil or change.common_probability ~= nil) then
        local valid, reason = self.hunters.runtime:validate_probability(change)
        if not valid then return false, reason end
        next_value.pool_probability_error = false
    end
    if section == "general" and next_value.enabled ~= previous.enabled then
        local ok, reason = self:configure_admission(self.store.value.npc, next_value)
        if not ok then return false, reason end
    end
    local saved, reason = self.store:set_section(section, next_value)
    if not saved and section == "general" then self:configure_admission(self.store.value.npc, previous) end
    if not saved then return false, reason end
    if section == "performance" then
        return self:apply_performance()
    end
    if section == "compatibility" then
        self.compatibility:configure(self.store.value.compatibility, self.store.value.general.enabled)
        return true, "immediate"
    end
    if section == "general" then
        self.compatibility:configure(self.store.value.compatibility, self.store.value.general.enabled)
        self:apply_performance()
    end
    self.pool:configure(self.store.value.random)
    self.hunters.runtime:apply_configuration(self.modules.Config.remote(self.store.value, self.modules.Settings))
    self.service:refresh_configuration()
    return true, "next_load"
end

function Legacy.configure_rules(self, ids, change)
    local runtime = self.hunters.runtime
    if not runtime.index or type(ids) ~= "table" or type(change) ~= "table" then return false, "unknown_outfit" end
    local destination = change.destination
    if destination ~= "default" and destination ~= "excluded" and destination ~= "rare" and destination ~= "common" then
        return false, "invalid_pool"
    end
    local count = 0
    for index, id in pairs(ids) do
        if type(index) ~= "number" or index < 1 or index % 1 ~= 0 or index > #ids
            or type(id) ~= "string" or not (runtime.index.valid[id] or self.store.value.random.outfit_rules[id]) then
            return false, "unknown_outfit"
        end
        count = count + 1
    end
    if count ~= #ids then return false, "unknown_outfit" end
    if count == 0 then return true, "unchanged" end
    local rules = copy(self.store.value.random.outfit_rules)
    for _, id in ipairs(ids) do
        rules[id] = destination == "excluded" and {disabled = true}
            or destination ~= "default" and {tier = destination} or nil
    end
    local update = {outfit_rules = rules}
    if destination == "excluded" then update.pool_exclusions_enabled = true
    elseif destination == "rare" then update.rare_pool_enabled = true
    elseif destination == "common" then update.common_pool_enabled = true end
    return self:configure("random", update)
end

function Legacy.assign_hunters(self, ids, outfit, supplied_names)
    if type(ids) ~= "table" then return false, "invalid_hunter_ids" end
    if supplied_names ~= nil and type(supplied_names) ~= "table" then return false, "invalid_hunter_names" end
    if outfit ~= nil and not self.modules.Config.outfit_id(outfit) then return false, "invalid_outfit_id" end
    local assignments, names = copy(self.store.value.hunters.assignments), copy(self.store.value.hunters.names)
    local count = 0
    for index, id in pairs(ids) do
        if type(index) ~= "number" or index < 1 or index % 1 ~= 0 or index > #ids
            or not self.modules.Config.hunter_id(id) then return false, "invalid_hunter_id" end
        local canonical = id:upper()
        assignments[canonical] = outfit
        if outfit == nil then names[canonical] = nil
        elseif supplied_names and supplied_names[id] then names[canonical] = supplied_names[id] end
        count = count + 1
    end
    if count ~= #ids then return false, "invalid_hunter_ids" end
    if count == 0 then return true, "unchanged" end
    return self:configure("hunters", {assignments = assignments, names = names})
end

return Legacy
