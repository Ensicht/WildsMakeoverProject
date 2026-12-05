local Identity = require("WildsMakeoverProject.NpcIdentity")
local Service = {}
Service.__index = Service

function Service.new(options)
    local self = setmetatable({ native = options.native, hunters = options.hunters, pool = options.pool,
        policy = options.policy, store = options.store, nearby = options.nearby, config_module = options.config_module,
        admission = options.admission, configure_owner = options.configure, edit_owner = options.edit, rows = {}, search_failures = 0,
        pending = {}, pending_revisions = {}, last_error = nil }, Service)
    self:refresh_configuration()
    return self
end

function Service:refresh_configuration()
    local config = self.config_module and self.config_module.npc
        and self.config_module.npc(self.store.value, self.store.index) or self.store.value.npc
    self.policy:configure(config)
end

function Service:resolve_catalog()
    if self.pool.resolve_catalog then return self.pool.resolve_catalog() end
    if not self.hunters:resolve_catalog() then return false end
    self.pool:update(self.hunters.selection, self.hunters.catalog)
    return true
end

function Service:select(event)
    if not self.policy.eligible(event) or event.source_ready ~= true
        or event.generation ~= self.policy.generation then return nil, "npc_input_not_ready" end
    if self.policy:needs_catalog(event) then
        -- Catalog readiness is not an admission. Retry only on another natural
        -- event. A frozen choice is revisited only when its author selectors change.
        if not self:resolve_catalog() then return nil, "catalog_not_ready" end
    end
    local _, reason, _, profile, revision = self.policy:choose(event)
    if reason == "assigned_wyverian_incompatible" then self.last_error = reason end
    return profile, reason, revision
end

function Service:configured()
    local config = self.policy.config
    if config.rule_scope then return config.enabled and self.policy:participates() end
    return config.enabled and (config.random_enabled or next(config.assignments) ~= nil)
end

function Service:scene(generation)
    self.policy:begin_generation(generation)
    -- A scene change need not rebuild a persistent NPC. Only its matching
    -- natural-load receipt can confirm that a saved rule has taken effect.
    self.rows = {}
end

function Service:retire_life(life_key)
    return self.policy:retire_life(life_key)
end

function Service:search()
    local function failed(reason)
        self.rows, self.last_error = {}, reason
        self.search_failures = self.search_failures + 1
        return false, reason
    end
    local ok, origin, candidates = pcall(self.native.nearby, self.native)
    if not ok then return failed(tostring(origin)) end
    if not origin then return failed(candidates or "npc_search_unavailable") end
    local selected, rows, err = pcall(function()
        local rows, err = self.nearby.select(origin, candidates, self.policy.eligible)
        if not rows then return nil, err end
        self:resolve_catalog()
        return rows
    end)
    if not selected then return failed(tostring(rows)) end
    if not rows then return failed(err) end
    self.rows, self.last_error = rows, nil
    return true
end

function Service:configure(change)
    if self.configure_owner then return self.configure_owner(change) end
    if type(change) ~= "table" then return false, "invalid_npc_config" end
    local previous = self.store.value.npc
    local next_config = {}
    local save_only = change.small_foot_pose ~= nil
    for key, value in pairs(previous) do next_config[key] = value end
    next_config.assignments = {}
    for key, value in pairs(change) do
        if key ~= "small_foot_pose" then save_only = false end
        if key == "enabled" or key == "random_enabled"
            or key == "wyverian_enabled" or key == "small_wyverian_enabled" then
            if type(value) ~= "boolean" then return false, "invalid_npc_config" end
            next_config[key] = value
        elseif key == "small_foot_pose" then
            if value ~= "ankle" and value ~= "toe" then return false, "invalid_npc_config" end
            next_config[key] = value
        elseif key == "disabled_ids" then
            if type(value) ~= "table" then return false, "invalid_npc_config" end
            for id, disabled in pairs(value) do
                if not self.config_module.npc_id(id) or disabled ~= true then return false, "invalid_npc_config" end
            end
            next_config.disabled_ids = self.config_module.disabled_npcs(value)
        elseif key ~= "assignments" then
            return false, "invalid_npc_config"
        end
    end
    local assignments = change.assignments
    if assignments ~= nil and type(assignments) ~= "table" then return false, "invalid_npc_config" end
    for id, outfit in pairs(assignments or previous.assignments) do
        if not self.config_module.npc_id(id) then return false, "invalid_npc_id" end
        if not self.config_module.outfit_id(outfit) then return false, "invalid_outfit_id" end
        next_config.assignments[id] = outfit
    end
    -- Foot pose is fixed at game startup; changing it alone only saves a preference.
    local admission = not save_only and self.admission
    local function rollback(failure)
        self.last_error = failure
        if admission then
            local called, restored = pcall(admission, previous)
            if not called or restored ~= true then self.last_error = "admission_rollback_failed: " .. tostring(failure) end
        end
        return false, self.last_error
    end
    if admission then
        local called, accepted, reason = pcall(admission, next_config)
        if not called or accepted ~= true then
            return rollback(called and (reason or "admission_failed") or tostring(accepted))
        end
    end
    local called, ok, err = pcall(self.store.set_npc, self.store, next_config)
    if not called or ok ~= true then return rollback(called and (err or "config_write_failed") or tostring(ok)) end
    if not save_only then self:refresh_configuration() end
    self.last_error = nil
    return true, change.small_foot_pose ~= nil and "next_game_start" or "next_load"
end

function Service:assign(id, outfit)
    if not self.config_module.npc_id(id) then return false, "invalid_npc_id" end
    return self:assign_many({id}, outfit)
end

function Service:set_disabled(ids, disabled)
    if type(disabled) ~= "boolean" then return false, "invalid_npc_config" end
    return self:edit_rules(ids, nil, disabled)
end

function Service:assign_many(ids, outfit)
    return self:edit_rules(ids, outfit)
end

function Service:edit_rules(ids, outfit, disabled)
    if type(ids) ~= "table" or #ids == 0 then return false, "invalid_npc_ids" end
    if outfit ~= nil and not self.config_module.outfit_id(outfit) then return false, "invalid_outfit_id" end
    local canonical, count = {}, 0
    for index, id in pairs(ids) do
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #ids
            or not self.config_module.npc_id(id) then return false, "invalid_npc_id" end
        canonical[Identity.rule_id(id)] = true
        count = count + 1
    end
    if count ~= #ids then return false, "invalid_npc_ids" end
    -- Validate the entire group before reserving admission or saving anything.
    if outfit and self.pool.compatibility then
        for id in pairs(canonical) do
            local families, matched = {}, false
            for _, row in ipairs(self.rows) do
                if Identity.rule_id(row.npc_id) == id and row.family then
                    families[row.family], matched = true, true
                end
            end
            for _, entry in pairs(self.policy.encounters) do
                if Identity.rule_id(entry.npc_id) == id and entry.family then
                    families[entry.family], matched = true, true
                end
            end
            local incompatible = not matched and self.pool:compatibility(outfit, nil) == "incompatible"
            for family in pairs(families) do
                if self.pool:compatibility(outfit, family) == "incompatible" then incompatible = true end
            end
            if incompatible then
                self.last_error = "assigned_wyverian_incompatible"
                return false, self.last_error
            end
        end
    end
    if self.edit_owner then return self.edit_owner(ids, outfit, disabled) end
    local change
    if disabled ~= nil then
        local blocked = self.config_module.disabled_npcs(self.store.value.npc.disabled_ids)
        for id in pairs(canonical) do blocked[id] = disabled or nil end
        change = { disabled_ids = blocked }
    else
        local assignments = Identity.assignments(self.store.value.npc.assignments)
        for id in pairs(canonical) do assignments[id] = outfit end
        change = { assignments = assignments }
    end
    local ok, err = self:configure(change)
    if not ok then return false, err end
    self:mark_pending(canonical)
    return true, "next_load"
end

function Service:mark_pending(id_set)
    for id in pairs(id_set) do
        for _, member in ipairs(Identity.members(id)) do
            self.pending[member] = true
            self.pending_revisions[member] = self.policy.revision
        end
    end
end

function Service:applied(id, revision)
    local expected = self.pending_revisions[id]
    if revision and expected and revision < expected then return end
    self.pending[id], self.pending_revisions[id] = nil, nil
end

return Service
