local Schema = require("WildsMakeoverProject.Config.Schema")
local Legacy = require("WildsMakeoverProject.Config.Legacy")
local Values = require("WildsMakeoverProject.Config.Values")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local External = require("WildsMakeoverProject.ExternalRules")

local Store = {}
local object, copy, same = Values.object, Values.copy, Values.same
local random_keys, hunter_keys = Legacy.RANDOM_FIELDS, Legacy.HUNTER_FIELDS

-- Existing schema 2 consumers use this adapter. WMP startup opens schema 3.
function Store.open_legacy(storage, remote_settings)
    local raw, err, create, migrated = Legacy.read(storage)
    if err then return nil, err end
    local value, err = Schema.normalize(raw, remote_settings)
    if not value then return nil, err end
    migrated = migrated or raw.schema ~= Schema.SCHEMA
        or object(raw.npc).exclude_small_except_tetsuzan ~= nil
    local self = { value = value, revision = 0, migrated = migrated }
    function self:commit(candidate)
        local next_value, failure = Schema.normalize(candidate, remote_settings)
        if not next_value then return false, failure end
        local written, result = pcall(storage.save, Schema.PATH, next_value)
        if not written or result == false then return false, "config_write_failed" end
        self.value, self.revision = next_value, self.revision + 1
        return true
    end
    self.hunter_store = {
        load = function() return Schema.remote(self.value, remote_settings) end,
        save = function(hunters)
            local candidate = copy(self.value)
            for _, key in ipairs(hunter_keys) do candidate.hunters[key] = copy(hunters[key]) end
            -- The legacy remote facade receives effective enablement. A disabled
            -- master switch must not overwrite the independent hunter preference.
            if not candidate.general.enabled then candidate.hunters.enabled = self.value.hunters.enabled end
            for _, key in ipairs(random_keys) do candidate.random[key] = copy(hunters[key]) end
            return self:commit(candidate)
        end,
    }
    function self:set_section(section, candidate)
        if self.value[section] == nil or section == "schema" then return false, "unknown_section" end
        local next_value = copy(self.value)
        next_value[section] = copy(candidate)
        return self:commit(next_value)
    end
    function self:set_npc(candidate)
        return self:set_section("npc", candidate)
    end
    function self:set_skeleton(candidate)
        return self:set_section("skeleton", candidate)
    end
    if create or migrated then
        local saved, reason = self:commit(value)
        if not saved then return nil, reason end
    end
    return self
end

local function admission_changed(previous, candidate, previous_scope, scope)
    local old, new = previous.npc, candidate.npc
    local was_enabled, enabled = previous.general.enabled, candidate.general.enabled
    return was_enabled ~= enabled or (enabled and (old.wyverian_enabled ~= new.wyverian_enabled
        or old.small_wyverian_enabled ~= new.small_wyverian_enabled or not same(previous_scope.disabled, scope.disabled)))
end

local function save(storage, value)
    local called, result, reason = pcall(storage.save, Schema.PATH, value)
    return called and result ~= false, called and reason or "config_write_failed"
end

function Store.open(storage, remote_settings, startup_clock, freeze_outfit_source)
    local raw, failure, create, migrated = Legacy.read(storage)
    if failure then return nil, failure end
    local value, invalid, migration = Schema.normalize_rules(raw, remote_settings)
    if not value then return nil, invalid, migration end
    local active_source, banks, source_added
    if freeze_outfit_source then
        local wanted = value.outfit_source
        if wanted ~= "saved" and wanted ~= "avm" then wanted = nil end
        local startup_source = freeze_outfit_source(wanted)
        if startup_source ~= "avm" and startup_source ~= "saved" then return nil, "outfit_source_unavailable" end
        active_source = wanted or startup_source
        value.outfit_source = active_source
        source_added = wanted == nil
        local saved, err = Rules.normalize(value.saved_outfit_replacement or {random_mode="session"})
        if not saved then return nil, err end
        banks = {avm=value.replacement, saved=saved}
        value.replacement, value.saved_outfit_replacement = banks[active_source], nil
    end
    local self
    local function persist(settings, source)
        if banks then
            source = source or self and self.outfit_source or active_source
            local disk = {}
            for key, field in pairs(settings) do disk[key] = field end
            disk.replacement = source == "avm" and settings.replacement or banks.avm
            disk.saved_outfit_replacement = source == "saved" and settings.replacement or banks.saved
            return save(storage, disk)
        end
        return save(storage, settings)
    end
    migrated = migrated or (not create and raw.schema ~= Schema.RULE_SCHEMA)
    if migrated and not create then
        local path = Schema.PATH .. ".schema" .. (raw.schema == 2 and "2" or "1") .. ".bak"
        local called, accepted = pcall(storage.backup, Schema.PATH, path)
        if not called or accepted ~= true then return nil, "config_backup_failed", migration end
        migration.backup = path
    end
    if migrated or create or source_added then
        local written, reason = persist(value)
        if not written then return nil, reason or "config_write_failed", migration end
    end

    local static = value.npc.replacement_mode == "static"
    local timing = startup_clock and static and {rules_start_us=startup_clock()}
    local paths = storage.scan_startup_paths and storage.scan_startup_paths() or nil
    if timing and paths then
        timing.path_scan_end_us, timing.path_scan_source = startup_clock(), paths.source
    end
    local external = External.read(paths and {load=storage.load,list_external_rules=function() return paths.rules end} or storage)
    if timing then timing.rules_compile_us = startup_clock() end
    self = {value = value, revision = 0, external = external, index = External.compile(value.replacement, external),
        outfit_source = active_source, migrated = migrated, migration = migrated and migration or nil}
    if timing then timing.config_end_us = startup_clock() end
    function self:defaults() return assert(Schema.normalize_rules(nil, remote_settings)) end
    function self:commit(candidate, admission, source)
        local next_value, reason = Schema.normalize_rules(candidate, remote_settings, self.value)
        if not next_value then return false, reason end
        if same(next_value, self.value) and (not source or source == self.outfit_source) then return true, "unchanged" end
        local old_value, old_index = self.value, self.index
        local index = old_index
        if next_value.replacement.rules ~= old_value.replacement.rules then
            index = External.compile(next_value.replacement, self.external)
            for _, kind in ipairs({"npc","hunter"}) do
                local scope, prior = index[kind], old_index[kind]
                if same(scope,prior) then index[kind] = prior
                elseif same(scope.category_excluded,prior.category_excluded) then
                    scope.category_excluded = prior.category_excluded
                end
            end
        end
        -- The private host must accept the new admission before publication.
        local wants_admission = admission_changed(old_value, next_value, old_index.npc, index.npc)
        if wants_admission and not admission then return false, "admission_required" end
        local function rollback(reason)
            if wants_admission then
                local called, restored = pcall(admission, old_value.npc, old_value.general, old_index.npc.disabled)
                if not called or restored ~= true then return false, "admission_rollback_failed: " .. tostring(reason) end
            end
            return false, reason
        end
        if wants_admission then
            local called, accepted, failure = pcall(admission, next_value.npc, next_value.general, index.npc.disabled)
            if not called or accepted ~= true then
                return rollback(called and (failure or "admission_failed") or tostring(accepted))
            end
        end
        local written, failure = persist(next_value, source)
        if not written then return rollback(failure or "config_write_failed") end
        if banks then
            banks[self.outfit_source] = old_value.replacement
            self.outfit_source = source or self.outfit_source
            banks[self.outfit_source] = next_value.replacement
        end
        self.value, self.index, self.revision = next_value, index, self.revision + 1
        return true, "next_load"
    end
    function self:set_section(section, next_section, admission)
        if self.value[section] == nil or section == "schema" then return false, "unknown_section" end
        local candidate = {}
        for key, field in pairs(self.value) do candidate[key] = field end
        candidate[section] = next_section
        return self:commit(candidate, admission)
    end
    function self:set_skeleton(settings) return self:set_section("skeleton", settings) end
    function self:switch_outfit_source(source, admission)
        if not banks or not banks[source] then return false, "invalid_outfit_source" end
        local candidate = {}
        for key, field in pairs(self.value) do candidate[key] = field end
        candidate.outfit_source = source
        candidate.replacement = source == self.outfit_source and self.value.replacement or banks[source]
        return self:commit(candidate, admission, source)
    end
    self.hunter_store = {
        load = function() return Schema.remote(self.value, remote_settings, self.index) end,
        save = function() return false, "root_configuration_required" end,
    }
    return self, nil, nil, timing, paths
end

return Store
