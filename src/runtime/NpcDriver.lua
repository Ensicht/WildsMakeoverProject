local Identity = require("WildsMakeoverProject.NpcIdentity")
local Driver = {}
Driver.__index = Driver
local Armor = require("WildsMakeoverProject.ArmorProfile")
local part_names = Armor.parts

local function signature(profile, core)
    local fields = { tostring(profile.gender), tostring(core) }
    for _, part in ipairs(part_names) do
        local pair = assert(profile.parts[part], "missing NPC armor part")
        fields[#fields + 1] = tostring(pair.id)
        fields[#fields + 1] = tostring(pair.sub_id)
    end
    return table.concat(fields, ":")
end

function Driver.new(options)
    return setmetatable({ api = options.api, native = options.native, projection = options.projection,
        types = options.types, service = options.service, visibility = options.visibility, skeleton = options.skeleton,
        model_lifetime = options.model_lifetime,
        outfit_policy = options.outfit_policy, assembly = options.assembly,
        owned_wyverian = options.owned_wyverian,
        recipes = setmetatable({}, { __mode = "k" }),
        recipe_outfits = {}, recipe_outfit_count = 0,
        entries = {}, roots = {}, lives = {}, actors = {}, life_actors = {}, equipped_actors = {}, modified_lives = {},
        static_inflight = {}, cleanup = {},
        generation = 0, revision = 0, count = 0, max_entries = 1024,
        stats = { events = 0, built = 0, reused = 0, accepted = 0, rejected = 0, retired = 0,
            dynamic_bind_calls = 0, dynamic_input_rewrites = 0,
            recipe_builds = 0, recipe_hits = 0, recipe_shared_hits = 0,
            signature_builds = 0, signature_hits = 0 },
        last_error = nil }, Driver)
end

-- Recipes contain only detached outfit scalars. Actor/source graphs remain per
-- lifetime; even a warm recipe still goes through the normal native input proof.
function Driver:recipe(profile)
    local gender = Armor.gender(profile.gender)
    local recipe = self.recipes[profile]
    local previous_profile = recipe ~= nil
    local outfit = type(profile.body_id) == "string" and profile.body_id or nil
    if not recipe and outfit then recipe = self.recipe_outfits[outfit] end
    local unchanged = recipe and recipe.input.gender == gender
    if unchanged then
        for _, name in ipairs(part_names) do
            local pair, cached = profile.parts[name], recipe.input.parts[name]
            if not pair or pair.id ~= cached.id or pair.sub_id ~= cached.sub_id then
                unchanged = false
                break
            end
        end
    end
    if unchanged then
        self.recipes[profile] = recipe
        self.stats.recipe_hits = self.stats.recipe_hits + 1
        if not previous_profile then self.stats.recipe_shared_hits = self.stats.recipe_shared_hits + 1 end
        return recipe
    end
    local input = { gender = gender, parts = {} }
    local cacheable = type(gender) == "number"
    for _, name in ipairs(part_names) do
        local pair = assert(profile.parts[name], "missing NPC armor part")
        input.parts[name] = { id = pair.id, sub_id = pair.sub_id }
        cacheable = cacheable and type(pair.id) == "number" and type(pair.sub_id) == "number"
    end
    recipe = { input = input, signatures = {} }
    if cacheable then self.recipes[profile] = recipe end
    if cacheable and outfit then
        if not self.recipe_outfits[outfit] then
            -- Evict only optional scalar recipes, never admitted actors or tickets.
            if self.recipe_outfit_count >= 512 then self.recipe_outfits, self.recipe_outfit_count = {}, 0 end
            self.recipe_outfit_count = self.recipe_outfit_count + 1
        end
        self.recipe_outfits[outfit] = recipe
    end
    self.stats.recipe_builds = self.stats.recipe_builds + 1
    return recipe
end

function Driver:recipe_signature(recipe, core)
    -- Valid native categories are scalars. Never retain an unexpected object.
    local cacheable = core == nil or type(core) == "number" and core == core or type(core) == "string"
    local slot = core
    if slot == nil then slot = false end
    local key = cacheable and recipe.signatures[slot]
    if key then
        self.stats.signature_hits = self.stats.signature_hits + 1
        return key
    end
    key = signature(recipe.input, core)
    if cacheable then recipe.signatures[slot] = key end
    self.stats.signature_builds = self.stats.signature_builds + 1
    return key
end

function Driver:error(event, err)
    self.last_error = { event = event, message = tostring(err) }
end

function Driver:defer_size(reason)
    self.stats.size_deferred = (self.stats.size_deferred or 0) + 1
    self.last_size_deferred = reason
    return nil, reason
end

function Driver:visibility_event(event, ...)
    if not self.visibility then return true end
    local called, ok, err = pcall(self.visibility[event], self.visibility, ...)
    if not called or not ok then
        self:error("visibility_" .. event, called and err or ok)
        return false
    end
    return true
end

-- Hook paths queue existing scalar identities only. Native proof and mailbox IO
-- belong to Main's already scheduled work phase, not these lifecycle callbacks.
function Driver:skeleton_event(kind, entry)
    local info = entry and entry.info
    if self.owned_wyverian and info and info.input_event and info.accept_field == "_VisualSetting"
        and info.context and (info.family == "wyverian_normal" or info.family == "wyverian_small") then
        if kind == "accepted" and not entry.owned_wyverian and not entry.disposed and not entry.hide_native_face then
            local route, set, slot = (entry.outfit or ""):match("^ch0([23])_(%d%d%d)_(%d%d%d2)$")
            local root = type(info.actor_key) == "string" and tonumber(info.actor_key, 16)
            local visual = type(entry.root_key) == "string" and tonumber(entry.root_key, 16)
            if route and root and visual then
                local outfit = tonumber(route) * 10000000 + tonumber(set) * 10000 + tonumber(slot)
                local ok, result = pcall(self.owned_wyverian, 0x42534638, 1, root, visual, outfit, 0, 0)
                if ok and result == 1 then
                    entry.owned_wyverian = { root, visual }
                else
                    self:error("wyverian_owner", ok and "registration refused" or result)
                end
            end
        elseif kind == "retire" and entry.owned_wyverian then
            local ok, result = pcall(self.owned_wyverian, 0x42534638, 2,
                entry.owned_wyverian[1], entry.owned_wyverian[2], 0, 0, 0)
            if not ok then self:error("wyverian_owner_retire", result) end
            entry.owned_wyverian = nil
        end
    end
    if not self.skeleton or not entry or not entry.info or not entry.info.input_event
        or entry.info.accept_field ~= "_VisualSetting" or not (entry.info.context or entry.info.route == "event")
        or entry.info.generation ~= self.generation or not entry.root_key then return end
    if kind == "retire" and not entry.skeleton_notified then return end
    local ok, accepted, reason = pcall(self.skeleton.notify, self.skeleton, kind,
        entry.key, entry.life_key, entry.root_key, self.generation)
    if not ok or not accepted then self:error("skeleton_" .. kind, ok and reason or accepted) end
    if ok and accepted then
        entry.skeleton_notified = kind ~= "retire"
        if self.wake then self.wake() end
    end
end

function Driver:needs_inputs()
    if self.live_reload and (next(self.live_reload.overrides) ~= nil
        or self.live_reload.has_variants and self.live_reload:has_variants()) then return true end
    if self.assembly and self.assembly.mode ~= "dynamic" then
        -- Published faces need an input callback before they count as verified.
        return self.count > 0 or #self.cleanup > 0 or next(self.assembly.accepted) ~= nil
            or self.assembly.encounter_inputs ~= nil
    end
    -- Configuring the next load must not release a currently accepted input.
    return self.count > 0 or next(self.roots) ~= nil or #self.cleanup > 0
        or self.skeleton and self.skeleton.has_lifetimes and self.skeleton:has_lifetimes()
        or self.service.pending and next(self.service.pending) ~= nil
        or not self.service.configured or self.service:configured()
end

function Driver:dispose(entry)
    if not entry or entry.disposed then return end
    if self.live_reload then self.live_reload:retire(entry) end
    local actor = entry.info and entry.info.actor_key
    if actor and self.equipped_actors[actor] == entry then self.equipped_actors[actor] = nil end
    self:skeleton_event("retire", entry)
    if not self:visibility_event("retire", entry) then self:quarantine(entry); return end
    if entry.terminal_input_pending then self:quarantine(entry); return end
    if entry.ticket then
        local ok, result = pcall(entry.ticket.release, entry.ticket)
        if not ok or not result then
            self:quarantine(entry)
            self:error("release", ok and "projection release failed" or result)
            return
        end
        entry.ticket = nil
    end
    if entry.source_held then
        local ok, result = pcall(self.api.release, entry.source)
        if not ok or result == false then
            self:quarantine(entry)
            self:error("release_source", ok and "source release failed" or result)
            return
        end
        entry.source_held = false
    end
    entry.disposed = true
    entry.source, entry.replacement, entry.info, entry.gender_write = nil, nil, nil, nil
    if self.owners_changed then self.owners_changed() end
end

function Driver:quarantine(entry)
    if entry.queued then return end
    entry.queued = true
    self.cleanup[#self.cleanup + 1] = entry
end

function Driver:retire(entry)
    if not entry or entry.disposed then return end
    if self.entries[entry.key] == entry then
        self.entries[entry.key] = nil
        self.count = self.count - 1
    end
    if entry.root_key and self.roots[entry.root_key] == entry then self.roots[entry.root_key] = nil end
    local life = self.lives[entry.life_key]
    if life then
        life[entry.key] = nil
        if next(life) == nil then self.lives[entry.life_key] = nil end
    end
    self.stats.retired = self.stats.retired + 1
    self:dispose(entry)
end

function Driver:restore_controller_input(entry)
    if not entry or entry.static_input or entry.disposed or not self.native.restore_controller_input then return true end
    local called, restored, reason = pcall(self.native.restore_controller_input, self.native, entry, self.generation)
    if called and restored == true then
        entry.terminal_input_pending = nil
        if reason == "restored_after_setter_error" then self:error("controller_restore", reason) end
        return true
    end
    entry.terminal_input_pending = true
    self:quarantine(entry)
    self:error("controller_restore", called and (reason or "restore_failed") or restored)
    return false
end

function Driver:scene(generation)
    assert(type(generation) == "number" and generation > self.generation, "NPC generation must advance")
    local restored = {}
    for _, entry in pairs(self.entries) do
        self:restore_controller_input(entry)
        restored[entry] = true
    end
    for _, entry in ipairs(self.cleanup) do
        if not restored[entry] then self:restore_controller_input(entry) end
    end
    self.generation, self.revision = generation, self.revision + 1
    if self.skeleton then
        self.skeleton:scene(generation)
        if self.wake then self.wake() end
    end
    if self.model_lifetime then self.model_lifetime:scene(generation) end
    self:visibility_event("scene", generation)
    local entries = self.entries
    self.entries, self.roots, self.lives, self.actors, self.life_actors, self.count = {}, {}, {}, {}, {}, 0
    self.equipped_actors, self.modified_lives, self.static_inflight = {}, {}, {}
    local cleanup = self.cleanup
    self.cleanup = {}
    for _, entry in pairs(entries) do self:dispose(entry) end
    for _, entry in ipairs(cleanup) do entry.queued = false; self:dispose(entry) end
    if self.native.scene then self.native:scene(generation) end
    self.service:scene(generation)
    if self.owners_changed then self.owners_changed() end
end

function Driver:actor_life(info)
    local actor = info.assembly_key and "package:" .. tostring(info.assembly_key) or info.actor_key
    if actor == nil then return end
    local prior = self.actors[actor]
    if info.context_key ~= nil then
        if prior and prior.life ~= info.life_key then
            local old = self.life_actors[prior.life]
            if old then old[actor] = nil; if next(old) == nil then self.life_actors[prior.life] = nil end end
        end
        self.actors[actor] = { life = info.life_key, npc = info.npc_id, family = info.family }
        self.life_actors[info.life_key] = self.life_actors[info.life_key] or {}
        self.life_actors[info.life_key][actor] = true
    elseif prior and prior.npc == info.npc_id and prior.family == info.family then
        -- Context creation and setExternalParam share this exact per-instance
        -- PackageHolder even when its prefab and the character have different roots.
        info.life_key = prior.life
        self.stats.actor_aliases = (self.stats.actor_aliases or 0) + 1
    end
end

-- A visual controller can keep its address while the native actor is rebuilt.
local function same_input_receiver(entry, info)
    return not (entry.info.input_event and info.input_event) or entry.info.actor_key == info.actor_key
end

-- 已在场的实时覆盖可能先于原始外观表、脸部预制体或捏脸来源到达。
-- 复用当前实例的已有队列。任务里仅保留身份，不持有半成品或重复提交。
local function defer_live_input(self, info, reason, generation)
    if info.live_reload and info.input_event and generation == self.generation
        and type(reason) == "string" and reason:find("pending", 1, true)
        and not reason:find("mismatch", 1, true) then
        self.live_reload:queue_prepared(info, self.api.identity(info.source), true, reason)
    end
    return nil, reason
end

function Driver:prepare(event, owner, incoming, accessor, publication)
    if not self:needs_inputs() then return nil end
    self.stats.events = self.stats.events + 1
    local generation = self.generation
    local policy = self.service.policy
    local disabled = policy and policy.config and policy.config.disabled_ids
    local rules = policy and policy.config and policy.config.rule_scope
    local author_states = rules and rules.external and rules.external.states
    local strict_identity = self.assembly and self.assembly.mode == "static"
        or author_states ~= nil or disabled ~= nil and next(disabled) ~= nil
    local info = self.native:inspect(event, owner, incoming, accessor, strict_identity)
    if not info and incoming and generation == self.generation then
        local origin = self.roots[self.api.identity(incoming)]
        if origin and origin.info and origin.info.generation == generation then
            info = self.native:restore_info(event, owner, incoming, accessor, origin)
        end
    end
    if not info or generation ~= self.generation then return nil end
    info.generation, info.source_ready = generation, true
    local explicit = self.explicit_reload
    if explicit and not explicit.consumed and event == "reselect" and info.life_key == explicit.info.life_key then return nil end
    if explicit and not explicit.consumed and event == "recreate" and info.key == explicit.info.key
        and info.life_key == explicit.info.life_key and info.actor_key == explicit.info.actor_key then
        if explicit.generation ~= generation or explicit.is_current and not explicit.is_current() then return nil end
        if explicit.rebound and not self.native:same(info.source, explicit.info.source)
            and not self.native:same(info.source, explicit.replacement) then return nil end
        info.source_uri, info.source_gender = explicit.info.source_uri, explicit.info.source_gender
        explicit.info = info
        if explicit.entry and not explicit.reused then explicit.entry.info = info end
        explicit.consumed = true
        return explicit
    end
    if explicit and explicit.consumed and event == "setup" and info.key == explicit.info.key
        and info.life_key == explicit.info.life_key and info.actor_key == explicit.info.actor_key
        and self.native:same(info.source,explicit.replacement) then
        -- The native recreate forwards the submitted input to setup. Its outer
        -- post hook alone accepts this transaction and retires the prior owner.
        return nil
    end
    local pending = self.static_inflight[info.key]
    if pending and event == "setup" and pending.info.life_key == info.life_key
        and pending.info.actor_key == info.actor_key and self.native:same(info.source, pending.replacement) then
        return nil
    end
    -- An uncertain terminal write retains its existing credits, not a reusable
    -- source receipt. Defer only that controller still presenting its own output.
    if info.route == "package" or info.route == "context" then
        for _, entry in ipairs(self.cleanup) do
            if entry.terminal_input_pending and entry.key == info.key
                and self.native:same(info.source, entry.replacement) then
                return nil, "controller_restore_uncertain_no_replay"
            end
        end
    end
    local source = info.source
    if not source then return nil end
    if publication then
        -- 此次只补交已经封存的静态外观，不能进入实时抽选或克隆路径。
        if info.npc_id ~= publication.id or info.key ~= publication.owner
            or info.actor_key ~= publication.actor or self.api.identity(source) ~= publication.input
            or not info.context or not info.input_event or self.entries[info.key]
            or self.live_reload:owns(info.npc_id)
            or not self.assembly:closed_setup(info.npc_id,info.source_uri)
            or policy and policy.disabled_reason and policy:disabled_reason(info)
            or not self.native:owns_input(info,source) or generation ~= self.generation then
            return nil, "static_revisit_not_current"
        end
        self:actor_life(info)
        return self.assembly:observe(self,info)
    end
    self:actor_life(info)
    if self.live_reload and self.live_reload.observe_variant then
        self.live_reload:observe_variant(info,self.api.identity(source))
    end
    local origin = self.roots[self.api.identity(source)]
    local previous = self.entries[info.key]
    local live = self.live_reload and self.live_reload:owns(info.npc_id)
    local assembly = self.assembly
    local encounter = assembly and assembly.encounter_inputs
        and assembly:encounter_input(info.npc_id, origin and origin.info.source_uri or info.source_uri)
    info.live_reload = live or nil
    if not live and not encounter and assembly and assembly.mode ~= "dynamic" then
        local tx, reason = assembly:observe(self, info)
        if reason == "static_userdata_pending" and self.live_reload then
            self.live_reload:queue_prepared(info, self.api.identity(source))
        end
        return tx, reason
    end
    -- A later native stage may receive our earlier stage's private input.
    -- Start a new owner graph from its original resource, never clone a clone.
    if origin then
        source = origin.source
        info.source_gender = origin.info.source_gender or info.source_gender
    end
    if live and assembly and assembly.mode == "static" then
        -- 读档补齐清单后，原生重建可能再次送回同一份原版输入。
        -- 旧回执不代表它是 WMP 的派生表。现役克隆仍由 origin 还原。
        local retained = not origin and (not previous or previous.source_held
            and not previous.static_input and self.native:same(previous.source, source))
            and assembly:retained_original(info.npc_id,info.source_uri)
        if origin and origin.source_held and not origin.static_input then
            -- Previous live inputs already retain their original source.
            info.source_uri = origin.info.source_uri
        elseif not retained then
            local asset = origin and origin.info.source_uri or previous and previous.visual_asset or info.source_uri
            if not origin and not previous and (asset == nil or asset == "") then
                local reason
                asset, reason = self.native:reload_source_uri(info)
                if not asset then return defer_live_input(self, info, reason, generation) end
            end
            local original, uri = assembly:live_source(asset, info.family, self.native.reader)
            if not original then
                return defer_live_input(self, info, uri, generation)
            end
            source, info.source_uri = original, uri
            info.source_gender = source:get_field("_Gender")
        end
        encounter = encounter or assembly:encounter_input(info.npc_id, info.source_uri)
    end
    local state = author_states and author_states[Identity.rule_id(info.npc_id)]
    if state and state.visual and origin then info.source_uri = origin.info.source_uri end
    if self.native.source_body_id and state and state.original_body
        and not (policy.disabled_reason and policy:disabled_reason(info)) then
        info.source_body_id, info.original_body = self.native:source_body_id(source, true)
    end
    local profile, reason, selection_revision
    if live and not encounter and assembly and assembly.mode == "static" and not self.live_reload:outfit_changed(info.npc_id) then
        profile, reason = assembly:live_profile(info.npc_id, info.source_uri)
    else
        profile, reason, selection_revision = self.service:select(info)
    end
    if generation ~= self.generation then return nil end
    if profile and info.restore_only then return nil end
    if previous and previous.life_key ~= info.life_key then self:retire(previous); previous = nil end
    if not profile then
        local acknowledged = reason == "disabled" or reason == "random_disabled" or reason == "empty_pool"
            or reason == "wyverian_disabled" or reason == "small_wyverian_disabled" or reason == "npc_disabled"
        if not origin and not (live and not self.native:same(source,info.source)) then
            -- A cleared rule still needs its existing native post receipt. No
            -- clone, bind, retention or extra hook is needed for passthrough.
            if acknowledged and selection_revision and event ~= "package"
                and self.service.pending and self.service.pending[info.npc_id] and self.native:valid(info) then
                return { info = info, replacement = source, passthrough = true,
                    generation = generation, reason = reason, selection_revision = selection_revision }
            end
            if live and acknowledged and not previous and self.native:valid(info) then
                return nil, "native_unmodified", info
            end
            return nil
        end
        if not self.native:valid(info) then return nil end
        return { info = info, replacement = source, previous = previous, restore = true,
            generation = generation, reason = reason, selection_revision = selection_revision,
            acknowledges_rule = acknowledged, gender_owner = previous or origin }
    end
    local recipe = self:recipe(profile)
    local input = recipe.input
    local core = live and info.input_event and info.source:get_field("_ParamPackOwCategory")
        or self.native:core_category(info, source, input.gender)
    local size_plan, size_reason
    if self.native.human_size_plan then size_plan, size_reason = self.native:human_size_plan(info, source, origin) end
    if size_reason then return self:defer_size(size_reason) end
    if generation ~= self.generation or size_plan and not self.native:valid(info) then return nil end
    local key = self:recipe_signature(recipe, core)
    if size_plan then key = key .. ":size:" .. size_plan.key end
    local face_revision = input.gender == 1 and self.native.appearance_source
        and self.native.appearance_source.face_source_revision or nil
    local borrowing = origin and origin.inflight and origin.key == info.key and origin.life_key == info.life_key
        and origin.signature == key and origin.face_revision == face_revision and same_input_receiver(origin, info)
    local reusing = previous and previous.signature == key and previous.face_revision == face_revision
        and same_input_receiver(previous, info) and self.api.identity(previous.source) == self.api.identity(source)
    if size_plan then
        local current = borrowing and origin or reusing and previous
        if current then
            local valid, why = self.native.size:verify(current.replacement, size_plan, self.api)
            if valid ~= true then return self:defer_size(why or "human_size_not_ready: reused size verification") end
        end
    end
    if borrowing and self.native:valid(info) then
        if size_plan and origin.ticket:check_unchanged() ~= true then return nil end
        return { info = info, replacement = origin.replacement, entry = origin,
            borrowed = true, reused = true, generation = generation }
    end
    local retry_face = false
    if reusing then
        -- The early load may precede the local hunter. Retry once on a real
        -- visual input event, not while borrowing an in-flight projection.
        retry_face = info.input_event == true and previous.ticket.face_template_error ~= nil
            and not previous.face_retry_attempted
        if retry_face then
            if not self.native:valid(info) then return nil end
            previous.face_retry_attempted = true
        else
            local ok, unchanged = pcall(previous.ticket.check_unchanged, previous.ticket)
            if ok and unchanged and self.native:valid(info) then
                self.stats.reused = self.stats.reused + 1
                return { info = info, replacement = previous.replacement, entry = previous,
                    reused = true, generation = generation }
            end
        end
    end
    if not previous and self.count + #self.cleanup >= self.max_entries then self:error(event, "NPC owner capacity reached"); return nil end
    local held = self.api.retain(source)
    if held ~= true then error("NPC source retain failed") end
    local entry = { source = source, source_held = true, key = info.key, life_key = info.life_key,
        signature = key, info = info, outfit = profile.body_id, reason = reason, selection_revision = selection_revision,
        size_plan = size_plan, core_category = core, face_retry_attempted = retry_face or nil,
        face_revision = face_revision }
    entry.live_override = live or nil
    if self.outfit_policy then
        entry.hide_native_face, entry.hide_native_hair = self.outfit_policy:visibility(entry.outfit)
    end
    local built, replacement, ticket, cleanup = pcall(self.projection.build, source, input,
        { api = self.api, types = self.types, core_category = core,
            size_plan = size_plan, human_size = self.native.size,
            face_native = self.native.appearance_source and self.native or nil,
            face_target_id = Identity.rule_id(info.npc_id),
            native_head_hidden = entry.hide_native_face and entry.hide_native_hair,
            live_reload = live or nil,
            small_wyverian = info.family == "wyverian_small" })
    if not built then
        self:dispose(entry)
        self:error(event, replacement)
        return nil
    end
    if not replacement then
        entry.ticket = cleanup
        self:dispose(entry)
        if type(ticket) == "string" and ticket:find("human_size_not_ready:", 1, true) then
            return self:defer_size(ticket)
        end
        if not cleanup and type(ticket) == "string" and ticket:find("npc_face_unavailable: ", 1, true) == 1 then
            self.last_face_deferred = {npc_id=info.npc_id, visual=info.source_uri, reason=ticket:sub(#"npc_face_unavailable: " + 1)}
            self.stats.face_deferred = (self.stats.face_deferred or 0) + 1
            if origin and not live and generation == self.generation and self.native:valid(info) then
                return { info = info, replacement = source, previous = previous, restore = true,
                    generation = generation, reason = ticket, acknowledges_rule = false,
                    gender_owner = previous or origin }
            end
            return defer_live_input(self, info, ticket, generation)
        end
        self:error(event, ticket)
        return nil
    end
    entry.replacement, entry.ticket = replacement, ticket
    if live and ticket.face_template_error then
        self.last_face_deferred = {npc_id=info.npc_id, visual=info.source_uri,
            reason=ticket.face_template_error, detail=ticket.face_template_detail}
        local reason = "face_pending:" .. ticket.face_template_error
        if type(ticket.face_template_detail) == "string" then
            if ticket.face_template_detail:find("mismatch",1,true) then
                reason = "face_unavailable:" .. ticket.face_template_error
            end
            reason = reason .. ":" .. ticket.face_template_detail
        end
        self:dispose(entry)
        return defer_live_input(self, info, reason, generation)
    end
    self.stats.built = self.stats.built + 1
    local checked, valid = pcall(function()
        entry.root_key = self.api.identity(replacement)
        return generation == self.generation and self.native:valid(info)
            and (not face_revision or self.native.appearance_source.face_source_revision == face_revision)
    end)
    if not checked or not valid then
        self:dispose(entry)
        if not checked then self:error(event .. "_validate", valid) end
        return nil
    end
    return { info = info, replacement = replacement, entry = entry, previous = previous,
        generation = generation }
end

function Driver:publish(entry, previous)
    if previous and previous ~= entry then self:retire(previous) end
    local current = self.entries[entry.key]
    if current and current ~= entry then self:retire(current) end
    if self.entries[entry.key] ~= entry then
        self.count = self.count + 1
        if entry.static_input and self.assembly and self.assembly.instance_verified then
            self.assembly:instance_verified(entry)
        end
    end
    entry.inflight, entry.nested_info = false, nil
    self.entries[entry.key] = entry
    local actor = entry.info.actor_key
    if actor then self.equipped_actors[actor] = entry end
    self.modified_lives[entry.life_key] = true
    -- Only dynamic outputs are private clones. A static resource may be shared by several actors.
    if not entry.static_input then self.roots[entry.root_key] = entry end
    local life = self.lives[entry.life_key] or {}
    self.lives[entry.life_key], life[entry.key] = life, true
    self:skeleton_event("accepted", entry)
    self:visibility_event("accepted", entry)
    if self.live_reload then self.live_reload:observe(entry) end
end

function Driver:finish(tx, accepted)
    if tx.finished then return end
    tx.finished = true
    if self.static_inflight[tx.info.key] == tx then self.static_inflight[tx.info.key] = nil end
    local ok = accepted and tx.generation == self.generation
    if ok then
        local checked, valid = pcall(self.native.accepted, self.native, tx.info, tx.replacement)
        ok = checked and valid == true
    end
    if ok and tx.entry and tx.entry.static_input and (tx.entry.size_plan or tx.entry.retained_native_age) and not tx.reused then
        local checked, valid = pcall(self.assembly.size_received, self.assembly, tx.entry, tx.info, self)
        ok = checked and valid == true
    end
    if ok and tx.entry and tx.entry.small_wyverian and not tx.reused then
        local checked, valid = pcall(self.assembly.small_wyverian_received, self.assembly, tx.entry, tx.info, self)
        ok = checked and valid == true
    end
    if ok and tx.entry and tx.entry.face_generation then
        local checked, valid = pcall(self.assembly.face_received, self.assembly, tx.entry, tx.info, self)
        ok = checked and valid == true
        if not ok and tx.reused then self:retire(tx.entry) end
    end
    tx.accepted = ok
    if not ok then
        self.stats.rejected = self.stats.rejected + 1
        local restored, failure = true, nil
        if tx.undo then restored, failure = pcall(tx.undo) end
        if tx.entry and not tx.reused then
            tx.entry.inflight = false
            if not restored then
                tx.entry.recovery = tx.undo
                self:quarantine(tx.entry)
                self:error("rollback", failure)
            else
                -- An inner setup can accept the input even if its outer request
                -- returns false. Re-read that owner after undo before dropping it.
                local nested = tx.entry.nested_info
                if nested and not tx.entry.face_generation and tx.generation == self.generation then
                    local checked, retained = pcall(self.native.owns_input, self.native, nested, tx.replacement)
                    if checked and retained == true and tx.generation == self.generation then
                        tx.entry.info = nested
                        self:publish(tx.entry, tx.previous)
                        return
                    elseif not checked and tx.generation == self.generation then
                        self:quarantine(tx.entry)
                        self:error("nested_acceptance", retained)
                        return
                    end
                end
                if self.roots[tx.entry.root_key] == tx.entry then self.roots[tx.entry.root_key] = nil end
                self:dispose(tx.entry)
            end
        end
        return
    end
    if tx.borrowed then
        tx.entry.nested_info = tx.info
    elseif tx.entry and not tx.reused then
        if tx.rebound then
            -- From this point the static owner is certified against the actual
            -- native graph. The stale incoming root has no WMP lifetime.
            local info = {}
            for key, value in pairs(tx.info) do info[key] = value end
            info.source, info.source_uri = tx.replacement, tx.entry.visual_asset
            tx.entry.info = info
        end
        self:publish(tx.entry, tx.previous)
    elseif tx.previous and not tx.reused then
        self:retire(tx.previous)
    elseif tx.entry and tx.reused then
        self:skeleton_event("accepted", tx.entry)
        self:visibility_event("accepted", tx.entry)
        if self.live_reload then self.live_reload:observe(tx.entry) end
    end
    self.stats.accepted = self.stats.accepted + 1
    if tx.acknowledges_rule ~= false then
        self.service:applied(tx.info.npc_id, tx.entry and tx.entry.selection_revision or tx.selection_revision)
    end
end

function Driver:attach(tx)
    assert(tx.generation == self.generation, "NPC scene changed before binding")
    if tx.passthrough then return end
    if tx.entry and not tx.reused then
        tx.entry.inflight = true
        if not tx.entry.static_input then self.roots[tx.entry.root_key] = tx.entry end
    end
    if tx.rebound then self.static_inflight[tx.info.key] = tx end
    local failure, gender_write
    local gender_owner = tx.gender_owner or tx.previous or tx.entry
    if not tx.rebound then self.stats.dynamic_bind_calls = self.stats.dynamic_bind_calls + 1 end
    tx.undo, failure, gender_write = self.native:bind(tx.info, tx.replacement,
        { restore = tx.restore == true, gender_write = gender_owner and gender_owner.gender_write })
    if tx.entry then tx.entry.gender_write = gender_write end
    if failure then error(failure, 0) end
end

function Driver:selected(event, owner, argument)
    local tx, reason = self:prepare(event, owner, argument)
    if not tx then return nil, reason end
    local ok, err = pcall(self.attach, self, tx)
    if not ok then self:error(event .. "_bind", err) end
    self:finish(tx, ok)
end

function Driver:destroy(event, owner)
    local keys, life_key = self.native:destroy_keys(event, owner)
    if event == "context_destroy" then
        local restored = {}
        for _, key in ipairs(keys or {}) do
            local entry = self.entries[key]
            if entry then life_key = entry.life_key end
            self:restore_controller_input(entry)
            if entry then restored[entry] = true end
        end
        for key in pairs(self.lives[life_key] or {}) do
            local entry = self.entries[key]
            if entry and not restored[entry] then self:restore_controller_input(entry) end
        end
    end
    for _, key in ipairs(keys or {}) do
        local entry = self.entries[key]
        if event == "context_destroy" and entry then life_key = entry.life_key end
        self:retire(entry)
    end
    if event == "context_destroy" and life_key then
        local life = self.lives[life_key]
        if life then
            local entries = {}
            for key in pairs(life) do entries[#entries + 1] = self.entries[key] end
            for _, entry in ipairs(entries) do self:retire(entry) end
        end
        if self.native.retire_life then self.native:retire_life(life_key) end
        if self.service.retire_life then self.service:retire_life(life_key) end
        for actor in pairs(self.life_actors[life_key] or {}) do
            if self.actors[actor] and self.actors[actor].life == life_key then self.actors[actor] = nil end
        end
        self.life_actors[life_key] = nil
    end
end

-- 静态与动态共用接受回执，骨骼后端只需核对实例与胸甲。
function Driver:owns_outfit(root, body_id)
    local entry = self.equipped_actors[self.api.identity(root)]
    return entry ~= nil and self.entries[entry.key] == entry and entry.outfit == body_id
        and entry.info.generation == self.generation
end

-- 只读取同一现役根、实际胸甲和当前代次的接管回执。
function Driver:result_variant_source(root, body_id)
    if not self:owns_outfit(root, body_id) then return nil end
    local entry = self.equipped_actors[self.api.identity(root)]
    local source = entry.outfit_rule
    if type(source) == "string" and source:match("^ch0[23]_%d%d%d_%d%d%d%d$") then return source end
    return entry.outfit
end

function Driver:nearby()
    return self.native:nearby()
end

-- Construct before asking the game to destroy any model. The normal input hook
-- consumes this transaction when the entity schedules its visual controller.
function Driver:reload(id, prepared, still_queued, edit_face)
    if self.explicit_reload then return false, nil, "npc_busy" end
    local generation = self.generation
    local function is_current()
        return self.generation == generation and (not still_queued or still_queued())
    end
    local target, reason = self.native:reload_target(id)
    if not target then return false, nil, reason end
    if not is_current() then return false, nil, "reload_owner_changed" end
    local publication = prepared and prepared.late_publication and prepared
    if prepared then
        local owner, input = self.native:key(target.owner), self.api.identity(target.source)
        if publication and not prepared.owner then
            prepared.id, prepared.owner, prepared.actor, prepared.input = id, owner, target.actor, input
        end
        if owner ~= prepared.owner or target.actor ~= prepared.actor or input ~= prepared.input
            or self.live_reload:owns(id) ~= (prepared.live == true) then
            return false, nil, "reload_owner_changed"
        end
    end
    local frame = self.native.with_global_frame
    if type(frame) ~= "function" then return false, nil, "native_global_frame_unavailable" end
    -- Appearance factories return native temporaries before Lua can retain
    -- them. Keep deferred releases suspended through the complete prebuild.
    local tx, why, unchanged = frame(function() return self:prepare("recreate",target.owner,target.source,nil,publication) end)
    if not is_current() then
        if tx then self:finish(tx, false) end
        return false, nil, "reload_owner_changed"
    end
    if publication and (not tx or not tx.rebound or not tx.entry) then
        if tx then self:finish(tx, false) end
        return false, nil, why or "static_revisit_not_current"
    end
    if not tx and why == "native_unmodified" then
        return true, {owner=unchanged.key, actor=unchanged.actor_key,
            input=self.api.identity(unchanged.source), unchanged=true,
            needs_restore=self.modified_lives[unchanged.life_key] == true}
    end
    if not tx then return false, nil, why or "reload_input_unavailable" end
    if prepared and not prepared.live and not tx.rebound then
        if not tx.entry then
            self:finish(tx, false)
            return false, nil, "reload_owner_changed"
        end
        self:finish(tx, true)
        if not tx.accepted then return false, nil, "reload_owner_changed" end
        return true, {owner=tx.info.key, actor=tx.info.actor_key, input=self.api.identity(tx.replacement),
            outfit=tx.entry.outfit, passive=true}
    end
    tx.is_current = is_current
    self.explicit_reload = tx
    local called, failure = pcall(self.native.request_reload,self.native,target,tx.replacement,
        tx.previous and tx.previous.replacement,function() return tx.accepted == true end,is_current,edit_face)
    if self.explicit_reload == tx then self.explicit_reload = nil end
    tx.is_current = nil
    if not tx.finished then self:finish(tx,false) end
    if not called or tx.accepted ~= true then
        return false, nil, not called and tostring(failure) or "reload_not_accepted"
    end
    local token = {owner=tx.info.key, actor=tx.info.actor_key, input=self.api.identity(tx.replacement),
        outfit=tx.entry and tx.entry.outfit, edit_face=edit_face,
        selected_face=edit_face and tx.entry and tx.entry.ticket and tx.entry.ticket.face_template ~= nil}
    return true, token
end

function Driver:report()
    local rows = {}
    for _, entry in pairs(self.entries) do
        local plan = entry.size_plan
        rows[#rows + 1] = { npc_id = entry.info.npc_id, owner = entry.key, life = entry.life_key,
            route = entry.info.route, outfit = entry.outfit_rule or entry.outfit, selection = entry.reason,
            equipped_body = entry.outfit_rule and entry.outfit or nil,
            source_uri = entry.info.source_uri, family = entry.info.family,
            actor = entry.info.actor_key, assembly = entry.info.assembly_key,
            face_template = entry.face_template or entry.ticket and entry.ticket.face_template,
            face_template_error = entry.ticket and entry.ticket.face_template_error,
            face_template_detail = entry.ticket and entry.ticket.face_template_detail,
            face_prefab = entry.ticket and entry.ticket.face_path, static_input = entry.static_input,
            static_rebound = entry.static_rebound,
            live_override = entry.live_override,
            hide_native_face = entry.hide_native_face == true, hide_native_hair = entry.hide_native_hair == true,
            owned_wyverian = entry.owned_wyverian ~= nil,
            human_size = plan and { native_height = plan.height, adult_baseline = plan.adult_baseline,
                scale = plan.scale, override = plan.override, core = entry.core_category } or nil }
    end
    table.sort(rows, function(a, b) return a.owner < b.owner end)
    local stats = {}
    for key, value in pairs(self.stats) do stats[key] = value end
    return { generation = self.generation, owners = rows, stats = stats,
        application = self.live_reload and "immediate_when_ready" or self.assembly and self.assembly.mode == "static" and "next_game_process" or "next_natural_load", cleanup_pending = #self.cleanup,
        last_error = self.last_error, last_face_deferred = self.last_face_deferred }
end

return Driver
