local Identity = require("WildsMakeoverProject.NpcIdentity")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Weighted = require("WildsMakeoverProject.WeightedPicker")
local Policy = {}
Policy.__index = Policy
local families = { human = true, wyverian_normal = true, wyverian_small = true }
local parts = require("WildsMakeoverProject.ArmorProfile").parts

local function life_key(event)
    local key = event.life_key
    -- Old offline fixtures have no actor identity. Keep those choices for the
    -- entire generation rather than treating each native callback as a new life.
    if key == nil then return "legacy:" .. event.npc_id end
    if type(key) == "string" and key ~= "" then return "string:" .. key end
    if type(key) == "number" and key == key and key > -math.huge and key < math.huge then
        return key
    end
end

local function snapshot(profile, declared_slots)
    if not profile then return nil end
    local result = { body_id = profile.body_id, gender = profile.gender,
        resources_validated = profile.resources_validated }
    if profile.parts then
        result.parts = {}
        for i, name in ipairs(parts) do
            local pair = profile.parts[name]
            if pair then
                -- The native package can resolve a stock slot to another prefab.
                -- Preserve that validated path alongside the author's requested IDs.
                local declared = declared_slots and declared_slots[i]
                result.parts[name] = {id=declared and declared[1] or pair.id,
                    sub_id=declared and declared[2] or pair.sub_id, prefab_path=pair.prefab_path}
            end
        end
    end
    return result
end

function Policy.eligible(event)
    return type(event) == "table" and event.kind == "npc" and families[event.family] == true
        and type(event.npc_id) == "string" and event.npc_id:match("^NPC%d%d%d_%d%d_%d%d%d$") ~= nil
end

function Policy.new(pool, options)
    local limit = options and options.max_lives or 1024
    assert(type(limit) == "number" and limit % 1 == 0 and limit > 0 and limit < math.huge,
        "max_lives must be a positive integer")
    return setmetatable({ pool = pool, generation = 0, revision = 0, encounters = {}, life_count = 0, max_lives = limit,
        capacity_closed = false, session_choices = {},
        config = { enabled = true, random_enabled = false, assignments = {} },
        stats = { events = 0, draws = 0, reused = 0 } }, Policy)
end

function Policy:configure(config)
    self.config = config
    self.revision = self.revision + 1
end

function Policy:invalidate_npcs(targets)
    local canonical, count = {}, 0
    for id in pairs(targets) do canonical[Identity.rule_id(id)] = true end
    for _, entry in pairs(self.encounters) do
        if canonical[Identity.rule_id(entry.npc_id)] and not entry.invalidated then
            -- Keep the admission while its replacement is selected, including
            -- when untracked overflow actors have already closed capacity.
            entry.invalidated = true
            count = count + 1
        end
    end
    return count
end

function Policy:begin_generation(generation)
    assert(type(generation) == "number" and generation % 1 == 0 and generation > self.generation,
        "generation must advance")
    self.generation, self.encounters, self.life_count, self.capacity_closed = generation, {}, 0, false
end

local function author_state_changed(entry, event)
    if not entry.author_selectors then return false end
    local fields = Rules.npc_state_inputs(entry.author_selectors, event)
    for key, value in pairs(fields) do
        local previous = entry.author_state[key]
        if previous ~= value then
            if previous ~= nil or entry.reason == "npc_state_unverified" then return true end
            entry.author_state[key] = value
        end
    end
    return false
end

function Policy:lookup(event)
    if not Policy.eligible(event) then return nil, "unsupported_npc" end
    if event.generation ~= self.generation then return nil, "stale_generation" end
    if event.source_ready ~= true then return nil, "source_not_ready" end
    local key = life_key(event)
    if not key then return nil, "invalid_life_key" end
    local entry = self.encounters[key]
    if entry then
        if entry.npc_id ~= event.npc_id or entry.family ~= event.family then return nil, "lifetime_identity_changed" end
        -- A native recreate may supply another form to the same controller.
        -- Missing selector reads alone do not invalidate an existing choice.
        if entry.invalidated or author_state_changed(entry, event) then return nil, nil, entry end
        return entry
    end
    -- Never evict an admitted actor, including a no-selection actor. Once full,
    -- keep new admissions closed until the next generation: overflow lives are
    -- deliberately not tracked and cannot safely be distinguished on a retry.
    if self.capacity_closed or self.life_count >= self.max_lives then
        self.capacity_closed = true
        return nil, "lifetime_cache_full"
    end
end

function Policy:needs_catalog(event)
    local entry, failure = self:lookup(event)
    if entry or failure or self:disabled_reason(event) then return false end
    local scope = self.config.rule_scope
    if scope then
        local group, _, reason = Rules.for_npc(scope, event)
        return not reason and (group ~= nil or self.config.random_enabled)
    end
    return self:participates(event)
end

function Policy:participates(event)
    local config, scope = self.config, self.config.rule_scope
    if config.random_enabled then return true end
    if scope then
        if event then return Rules.for_npc(scope, event) ~= nil end
        for _, actor in pairs(scope.external and scope.external.states or {}) do
            if actor.assigned then return true end
        end
        return scope.category_assignment ~= nil or next(scope.assigned) ~= nil
    end
    return event and config.assignments[Identity.rule_id(event.npc_id)] ~= nil
        or not event and next(config.assignments) ~= nil
end

function Policy:disabled_reason(event)
    if not self.config.enabled then return "disabled" end
    local id, scope = Identity.rule_id(event.npc_id), self.config.rule_scope
    if scope then
        if not Rules.npc_state(scope, id) and Rules.disabled(scope, id) then return "npc_disabled" end
    elseif self.config.disabled_ids and self.config.disabled_ids[id] then return "npc_disabled" end
    if event.family == "wyverian_normal" or event.family == "wyverian_small" then
        if self.config.wyverian_enabled == false then return "wyverian_disabled" end
        if event.family == "wyverian_small" and self.config.small_wyverian_enabled == false
            and event.npc_id ~= Identity.TETSUZAN then
            return "small_wyverian_disabled"
        end
    end
end

function Policy:choose_replacement(event)
    local config, scope = self.config, self.config.rule_scope
    local id, family = Identity.rule_id(event.npc_id), event.family
    local male_only = config.male_to_female == false and event.source_gender == 0
    local eligibility = male_only and ("male:" .. family) or family
    local group, excluded, blocked = Rules.for_npc(scope, event)
    if blocked then return nil, nil, blocked end
    if not group and not config.random_enabled then
        return nil, nil, "random_disabled"
    end
    local key
    local session = config.random_mode == "session"
    if session and ((group and not group.direct) or (not group and config.random_enabled)) then
        key = family .. ":" .. id
        if group and group.state_key then
            key = key .. ":" .. group.state_key
        end
    end
    local pools = self.pool:weighted_catalog(group and group.author_native)
    if not pools then return nil, nil, group and "assigned_outfit_unavailable" or "empty_pool" end
    if group then
        local choice, drew = pools:assigned(group, eligibility, self.pool:weighted_stream(family),
            key and self.assigned_session and self.assigned_session[key], excluded)
        local profile = choice and pools:resolved(choice, eligibility)
        local reason = choice and "assigned" or "assigned_outfit_unavailable"
        if key then
            self.assigned_session = self.assigned_session or {}
            self.assigned_session[key] = choice
        end
        if drew then self.stats.draws = self.stats.draws + 1 end
        local suitability = profile and self.pool:compatibility(profile.body_id, family)
        if suitability == "unverified" then reason = "assigned_wyverian_unverified" end
        if not choice and group.direct and pools.profiles[group.direct]
            and self.pool:compatibility((pools:resolved(group.direct, eligibility) or {}).body_id or group.direct, family)
                == "incompatible" then
            reason = "assigned_wyverian_incompatible"
        end
        if choice and type(group.origin) == "table" and group.origin.kind == "hunter_equip" then
            local catalog = self.pool.catalog
            local native = catalog and catalog.author_by_id and catalog.author_by_id[choice]
            if not native then return nil, nil, "assigned_outfit_unavailable" end
            return choice, native, reason, group.origin.slots
        end
        return choice, profile, reason
    end
    -- Legacy automatic NPC outfits are female; explicit groups may use either sex.
    local selection_key = male_only and eligibility or ("female:" .. family)
    local cohort = pools:automatic(selection_key)
    local choice = key and self.session_choices[key]
    if not choice or not Weighted.allowed(cohort, choice, excluded) then
        local drew
        choice, drew = Weighted.draw(cohort, self.pool:weighted_stream(family), excluded)
        if drew then self.stats.draws = self.stats.draws + 1 end
        if key then self.session_choices[key] = choice end
    end
    return choice, choice and pools:resolved(choice, selection_key), choice and "random" or "empty_pool"
end

function Policy:choose_legacy(event)
    local choice, profile, reason
    local rule_id = Identity.rule_id(event.npc_id)
    local assigned = self.config.assignments[rule_id]
    local male_only = self.config.male_to_female == false and event.source_gender == 0
    if not self.config.enabled then
        reason = "disabled"
    elseif assigned then
        profile = (not male_only or assigned:match("^ch02")) and self.pool:profile(assigned)
        choice, reason = profile and assigned or nil, profile and "assigned" or "assigned_outfit_unavailable"
        local suitability = self.pool.compatibility and self.pool:compatibility(assigned, event.family)
        if profile and suitability == "incompatible" then
            choice, profile, reason = nil, nil, "assigned_wyverian_incompatible"
        elseif profile and suitability == "unverified" then
            reason = "assigned_wyverian_unverified"
        end
    elseif not self.config.random_enabled then
        reason = "random_disabled"
    else
        local key = event.family .. ":" .. rule_id
        local session = self.config.random_mode == "session"
        choice = session and self.session_choices[key] or nil
        if choice and male_only and not choice:match("^ch02") then choice = nil end
        if choice and self.pool.allowed and not self.pool:allowed(choice, event.family) then choice = nil end
        if choice and not self.pool:profile(choice) then choice = nil end
        if not choice then
            choice = self.pool:draw(male_only and "male" or "female", event.family)
            if choice then self.stats.draws = self.stats.draws + 1 end
            if session then self.session_choices[key] = choice end
        end
        profile = choice and self.pool:profile(choice) or nil
        if not profile then choice = nil end
        reason = choice and "random" or "empty_pool"
    end
    return choice, profile, reason
end

function Policy:choose(event)
    self.stats.events = self.stats.events + 1
    local entry, failure, changed = self:lookup(event)
    if failure then return nil, failure end
    if entry then
        self.stats.reused = self.stats.reused + 1
        return entry.choice, entry.reason, true, entry.profile, entry.revision
    end
    local choice, profile, reason, declared_slots
    local disabled = self:disabled_reason(event)
    -- Freeze no-selection lifetimes too; do not retake a half-constructed actor.
    if disabled then reason = disabled
    elseif not self.config.rule_scope then choice, profile, reason = self:choose_legacy(event)
    else choice, profile, reason, declared_slots = self:choose_replacement(event) end
    profile = snapshot(profile, declared_slots)
    local author_selectors = Rules.npc_state(self.config.rule_scope, event.npc_id)
    self.encounters[life_key(event)] = { npc_id = event.npc_id, family = event.family,
        choice = choice, reason = reason, profile = profile, revision = self.revision,
        author_selectors = author_selectors,
        author_state = author_selectors and Rules.npc_state_inputs(author_selectors, event) }
    if not changed then self.life_count = self.life_count + 1 end
    return choice, reason, false, profile, self.revision
end

function Policy:retire_life(key)
    -- Destruction only supplies a scalar native life key, never a scene object.
    local cache_key = life_key({ life_key = key, npc_id = "" })
    if key == nil or not cache_key or not self.encounters[cache_key] then return false end
    self.encounters[cache_key] = nil
    self.life_count = self.life_count - 1
    return true
end

return Policy
