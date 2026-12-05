local RandomPool = require("WildsMakeoverProject.RandomPool")
local Weighted = require("WildsMakeoverProject.WeightedPicker")
local SharedPool = {}
SharedPool.__index = SharedPool

function SharedPool.new(selection_module, seed)
    -- Seed once per NPC session without touching the hunter or global PRNG.
    if seed == nil then
        seed = (os.time() ~ math.floor(os.clock() * 1000000) ~ 0x574D504E) & 0xFFFFFFFF
    end
    return setmetatable({ picker = RandomPool.new({ seed = seed }), revision = 0,
        selection_module = RandomPool, seed = seed }, SharedPool)
end

function SharedPool:configure(settings)
    if not self.owned_source then
        self.owned_source = RandomPool.new({ seed = self.seed })
    end
    self.owned_source:configure(settings)
    if self.catalog then self:update(self.owned_source, self.catalog) end
end

function SharedPool:configure_replacement(scope, weights)
    if self.rule_scope == scope and self.weights == weights then return end
    if not self.rule_scope or self.rule_scope.category_excluded ~= scope.category_excluded or self.weights ~= weights then
        self.weighted, self.author_weighted = nil, nil
    end
    self.rule_scope, self.weights = scope, weights
end

function SharedPool:excluded(id)
    return self.source and self.source:excluded(id) or false
end

function SharedPool:set_compatibility(provider)
    assert(not self.catalog, "set NPC compatibility before resolving the catalog")
    self.compatibility_provider = provider
    self.wyverian_pickers = {
        wyverian_normal = self.selection_module.new({ seed = (self.seed ~ 0x57595652) & 0xFFFFFFFF }),
        wyverian_small = self.selection_module.new({ seed = (self.seed ~ 0x57595653) & 0xFFFFFFFF }),
    }
end

-- Reuse the resolved catalog and probability buckets. NPC draws have their own
-- PRNG/counters, independent of hunter encounter ownership.
function SharedPool:update(selection, catalog)
    if self.rule_scope then
        if self.catalog == catalog then return false end
        self.catalog, self.weighted, self.author_weighted = catalog, nil, nil
        if self.compatibility_provider then self.compatibility_provider:refresh(catalog) end
        self.revision = self.revision + 1
        return true
    end
    if self.owned_source then
        selection = self.owned_source
        if self.catalog ~= catalog then selection:set_profiles(catalog.profiles) end
    end
    if self.source == selection and self.source_revision == selection.revision and self.catalog == catalog then
        return false
    end
    self.source, self.source_revision, self.catalog = selection, selection.revision, catalog
    self.picker.tier_draws = selection.tier_draws
    if self.compatibility_provider then
        self.compatibility_provider:refresh(catalog)
        local settings = {}
        for _, key in ipairs({ "pool_exclusions_enabled", "rare_pool_enabled", "common_pool_enabled",
            "rare_probability", "common_probability", "pool_probability_error", "outfit_rules" }) do
            settings[key] = selection[key]
        end
        for family, picker in pairs(self.wyverian_pickers) do
            local profiles = {}
            for id, profile in pairs(catalog.by_id) do
                if profile.resources_validated and self.compatibility_provider:random_allowed(id, family) then
                    profiles[#profiles + 1] = profile
                end
            end
            picker:configure(settings)
            picker:set_profiles(profiles)
        end
    end
    self.revision = self.revision + 1
    return true
end

function SharedPool:profile(id)
    local profile = self.catalog and self.catalog.by_id[id]
    if profile and profile.resources_validated == true then return profile end
end

function SharedPool:compatibility(id, family)
    if not self.compatibility_provider then return "ordinary" end
    return self.compatibility_provider:status(id, family)
end

function SharedPool:weighted_catalog(author_assignment)
    if not self.catalog then return nil end
    local native = author_assignment and self.catalog.author_by_id
    -- Only an explicit external NPC group may consult this projection. The
    -- ordinary catalog remains the source for automatic and chest choices.
    local extra = native and next(native) ~= nil
    local key = extra and "author_weighted" or "weighted"
    if not self[key] then
        local profiles = self.catalog.by_id
        if extra then
            profiles = {}
            for id, profile in pairs(native) do profiles[id] = profile end
            for id, profile in pairs(self.catalog.by_id) do profiles[id] = profile end
        end
        self[key] = Weighted.catalog(profiles, self.weights, self.rule_scope.category_excluded,
            function(profile, family)
                local gender, species = family:match("^(%a+):(.+)$")
                if gender then
                    if profile.gender ~= gender then return false end
                    family = species
                end
                return profile.resources_validated == true and self:compatibility(profile.body_id, family) ~= "incompatible"
            end)
    end
    return self[key]
end

function SharedPool:weighted_stream(family)
    return self.wyverian_pickers and self.wyverian_pickers[family] or self.picker
end

function SharedPool:allowed(id, family)
    local picker = self.wyverian_pickers and self.wyverian_pickers[family]
    if picker then return picker.random_allowed[id] == true and self:profile(id) ~= nil end
    return self.source and self.source.random_allowed[id] == true and self:profile(id) ~= nil
end

function SharedPool:draw(gender, family)
    if not self.catalog then return nil end
    local picker = self.wyverian_pickers and self.wyverian_pickers[family] or self.picker
    local id = picker:draw(gender)
    if id and self:allowed(id, family) then return id end
end

return SharedPool
