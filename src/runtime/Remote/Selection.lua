-- Encounter ownership is separate from the shared outfit probability policy.
local RandomPool = require("WildsMakeoverProject.RandomPool")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Weighted = require("WildsMakeoverProject.WeightedPicker")
local Selection = setmetatable({}, { __index = RandomPool })
Selection.__index = Selection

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

function Selection.new(options)
    local self = setmetatable(RandomPool.new(options), Selection)
    self.random_enabled = options == nil or options.random_enabled ~= false
    self.assignments = options and options.assignments or {}
    if options and options.rule_scope then
        self.rule_scope, self.weights = options.rule_scope, options.weights
    end
    return self
end

function Selection:configure(options)
    if options.rule_scope then
        local rebuild = not self.rule_scope or self.rule_scope.category_excluded ~= options.rule_scope.category_excluded
            or self.weights ~= options.weights
        local changed = rebuild or self.rule_scope ~= options.rule_scope
        for _, key in ipairs({"enabled", "random_enabled", "random_mode"}) do
            if options[key] ~= nil and self[key] ~= options[key] then
                self[key], changed = options[key], true
            end
        end
        self.rule_scope, self.weights = options.rule_scope, options.weights
        if rebuild then self:rebuild_pools() end
        if changed then self.revision = self.revision + 1 end
        return
    end
    RandomPool.configure(self, options)
    if options.random_enabled ~= nil and self.random_enabled ~= options.random_enabled then
        self.random_enabled = options.random_enabled
        self.revision = self.revision + 1
    end
    if options.assignments ~= nil then
        local changed = false
        for id, outfit in pairs(options.assignments) do
            if (self.assignments or {})[id] ~= outfit then changed = true; break end
        end
        for id in pairs(self.assignments or {}) do
            if options.assignments[id] == nil then changed = true; break end
        end
        if changed then self.revision = self.revision + 1 end
        self.assignments = options.assignments
    end
end

function Selection:set_profiles(profiles)
    if not self.rule_scope then return RandomPool.set_profiles(self, profiles) end
    local index = {}
    for _, profile in ipairs(profiles) do
        local id = profile.outfit_id or profile.body_id
        assert(Rules.outfit_id(id) and gender(profile.gender) and profile.resources_validated == true,
            "invalid resolved profile")
        assert(not index[id], "duplicate outfit profile")
        index[id] = profile
    end
    self.profiles, self.weighted = index, nil
    self.revision = self.revision + 1
end

function Selection:rebuild_pools()
    if not self.rule_scope then return RandomPool.rebuild_pools(self) end
    self.weighted = nil
end

local function match_gender(profile, key)
    return profile.gender == key
end

function Selection:weighted_catalog()
    if not self.weighted then
        self.weighted = Weighted.catalog(self.profiles, self.weights, self.rule_scope.category_excluded, match_gender)
    end
    return self.weighted
end

function Selection:admit(id, alias)
    if not self.enabled then return false, "disabled" end
    local scope = self.rule_scope
    if not scope then return true end
    if Rules.disabled(scope, id, alias) then return false, "hunter_disabled" end
    if self.random_enabled or Rules.for_actor(scope, id, alias) then return true end
    return false, "random_disabled"
end

function Selection:begin_generation(value)
    assert(integer(value) and value > self.generation, "generation must advance")
    self.generation, self.instances, self.encounters = value, {}, {}
    -- Session assignments intentionally survive scene/lobby changes.
end

function Selection:forget_instance(key, generation)
    if generation == self.generation then self.instances[key] = nil end
end

-- Model recreation and equipment transactions share one scalar encounter.
-- A newer control owns it; a late callback from the old control cannot reclaim it.
function Selection:bind_encounter(hunter_id, instance_key, stage)
    local entry = self.encounters[hunter_id]
    local older = entry and tonumber(instance_key) and tonumber(entry.instance_key)
        and tonumber(instance_key) < tonumber(entry.instance_key)
    if older then return nil end
    if entry and stage ~= nil and entry.stage ~= nil and stage ~= entry.stage then entry = nil end
    if not entry then
        self.encounter_serial = self.encounter_serial + 1
        entry = { hunter_id = hunter_id, serial = self.encounter_serial, stage = stage }
        self.encounters[hunter_id] = entry
    end
    entry.instance_key = instance_key
    entry.stage = stage or entry.stage
    return entry
end

function Selection:end_encounter(hunter_id, instance_key)
    local entry = self.encounters[hunter_id]
    if entry and entry.instance_key == instance_key then self.encounters[hunter_id] = nil end
end

function Selection:choose_replacement(event, entry)
    local sex = event.gender
    local group, first, second = Rules.for_actor(self.rule_scope, event.hunter_id, event.assignment_id)
    local weighted = self:weighted_catalog()
    local session, key = self.random_mode == "session"
    if group then
        local previous = entry.reason == "assigned" and entry.choice or nil
        if session and not group.direct then
            key = sex .. ":" .. event.hunter_id
            self.assigned_session = self.assigned_session or {}
            previous = previous or self.assigned_session[key]
        end
        local choice, drew = weighted:assigned(group, sex, self, previous, first, second)
        if drew then self.stats.draws = self.stats.draws + 1 end
        if key then self.assigned_session[key] = choice end
        return choice, choice and "assigned" or "assigned_outfit_unavailable"
    end
    if not self.random_enabled then return nil, "random_disabled" end
    local cohort = weighted:automatic(sex)
    local choice = entry.random_choice
    if not choice or not Weighted.allowed(cohort, choice, first, second) then
        if session then
            key = sex .. ":" .. event.hunter_id
            choice = self.session_choices[key]
        else choice = nil end
        if not choice or not Weighted.allowed(cohort, choice, first, second) then
            local drew
            choice, drew = Weighted.draw(cohort, self, first, second)
            if drew then self.stats.draws = self.stats.draws + 1 end
        end
    end
    if key then self.session_choices[key] = choice end
    return choice, choice and (session and "random_session" or "random_load") or "empty_gender_pool"
end

function Selection:choose(event)
    self.stats.events = self.stats.events + 1
    if not self.enabled then return nil, "disabled" end
    if type(event) ~= "table" or event.kind ~= "remote_player" then return nil, "not_remote_player" end
    if event.generation ~= self.generation then return nil, "stale_generation" end
    if not gender(event.gender) then return nil, "unknown_gender" end
    if not text(event.hunter_id) then return nil, "identity_not_ready" end
    if self.rule_scope then
        local active, reason = self:admit(event.hunter_id, event.assignment_id)
        if not active then return nil, reason end
    end
    if not text(event.instance_key) or not integer(event.load_sequence) or event.load_sequence < 1
        or not text(event.source_revision) or event.source_ready ~= true then
        return nil, "appearance_not_ready"
    end
    local chest = body_id(event.source_body_id)
    local assigned
    if not self.rule_scope then assigned = self.assignments[event.hunter_id] or self.assignments[event.assignment_id] end
    local last = self.instances[event.instance_key]
    if last and last.hunter_id ~= event.hunter_id then return nil, "instance_identity_conflict" end
    if last and event.load_sequence < last.load_sequence then return nil, "stale_load" end
    local same_load = last and event.load_sequence == last.load_sequence
    local current = self.encounters[event.hunter_id]
    if same_load and last.gender == event.gender and last.source_revision == event.source_revision
        and last.chest == chest and last.revision == self.revision and last.assigned == assigned
        and last.assignment_id == event.assignment_id
        and current and current.serial == last.encounter_serial and current.instance_key == event.instance_key
        and (event.scene_stage == nil or current.stage == event.scene_stage) then
        self.stats.duplicates = self.stats.duplicates + 1
        return last.choice, last.reason, true
    end

    local entry = self:bind_encounter(event.hunter_id, event.instance_key, event.scene_stage)
    if not entry then return nil, "superseded_encounter_owner" end
    if entry.gender and entry.gender ~= event.gender then
        self.encounters[event.hunter_id] = nil
        entry = self:bind_encounter(event.hunter_id, event.instance_key, event.scene_stage)
    end
    local choice, reason
    if self.rule_scope then
        if entry.selected and not entry.choice and entry.revision == self.revision
            and entry.chest == chest and entry.assignment_id == event.assignment_id then
            reason = entry.reason
        else choice, reason = self:choose_replacement(event, entry) end
    else choice, reason = self:choose_legacy(event, entry, assigned) end
    entry.chest, entry.gender, entry.assignment_id = chest, event.gender, event.assignment_id
    entry.selected, entry.choice, entry.reason, entry.revision = true, choice, reason, self.revision
    if choice and (reason == "random_session" or reason == "random_load") then
        entry.random_choice, entry.random_reason = choice, reason
    end
    self.instances[event.instance_key] = {
        hunter_id = event.hunter_id, load_sequence = event.load_sequence, gender = event.gender,
        source_revision = event.source_revision, chest = chest, revision = self.revision,
        choice = choice, reason = reason, assigned = assigned, assignment_id = event.assignment_id,
        encounter_serial = entry.serial,
    }
    return choice, reason, false
end

function Selection:choose_legacy(event, entry, assigned)
    local configured = entry.revision ~= self.revision
    local prior = entry.choice and self.profiles[entry.choice]
    local usable = prior and prior.gender == event.gender and entry.reason ~= "assigned"
        and self.random_enabled and not self:excluded(entry.choice) and self.random_allowed[entry.choice]
    local keep = entry.selected and (usable or (not entry.choice and not configured))
    local choice, reason = entry.choice, entry.reason
    if assigned then
        local fixed = self.profiles[assigned]
        choice = fixed and fixed.gender == event.gender and assigned or nil
        reason = choice and "assigned" or "assigned_outfit_unavailable"
    elseif keep then
        self.stats.duplicates = self.stats.duplicates + 1
    elseif not self.random_enabled then
        choice, reason = nil, "random_disabled"
    elseif entry.random_choice and self.random_allowed[entry.random_choice]
        and self.profiles[entry.random_choice].gender == event.gender then
        choice, reason = entry.random_choice, entry.random_reason
    elseif self.random_mode == "session" then
        local key = event.gender .. ":" .. event.hunter_id
        choice = self.session_choices[key]
        if not choice or not self.random_allowed[choice] or self.profiles[choice].gender ~= event.gender then
            choice = self:draw(event.gender)
            self.session_choices[key] = choice
        end
        reason = choice and "random_session" or "empty_gender_pool"
    else
        choice = self:draw(event.gender)
        reason = choice and "random_load" or "empty_gender_pool"
    end
    return choice, reason
end

return Selection
