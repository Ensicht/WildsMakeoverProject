local Runtime = {}
Runtime.__index = Runtime
Runtime.VERSION = "1.3.0"
local REPORT = "WildsMakeoverProject/HuntersReport.json"
local CATALOG_WARMUP_WINDOW = 5
local CATALOG_WARMUP_RETRY = 0.25
local CATALOG_WARMUP_SLICE = 0.001
local CATALOG_WARMUP_PROFILES_PER_FRAME = 4
local scan_patterns = require("WildsMakeoverProject.StartupPaths").avm_patterns

local function configuration(modules, value)
    if type(value) == "table" and value.rule_scope then return value end
    return modules.Settings.normalize(value)
end

local function identity_options(api, config)
    api.fixed_hunters = config.assignments
    api.needs_assignment_id = config.enabled and config.rule_scope and config.rule_scope.needs_short_id == true
end

function Runtime.new(env, modules, native_override)
    local self = setmetatable({ env = env, modules = modules, now = env.now or os.clock,
        ready = false, event_loading = false, wait_fade = false, catalog_dirty = true,
        natural_events_only = true,
        enumerate_requested = false, next_tick = 0, deadline = 0, errors = {},
        trace_events = {}, trace_seen = {}, session_started = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        stats = { enumerations = 0, manual_requests = 0, skipped_identity = 0, timed_out = 0, scene_starts = 0,
            enumerated_slots = 0, enumeration_skips = {} },
    }, Runtime)
    self:trace("runtime_begin")
    local store = env.settings_store
    local ok, saved = true, nil
    if store ~= nil then
        assert(type(store) == "table" and type(store.load) == "function"
            and type(store.save) == "function", "invalid settings store")
        ok, saved = pcall(store.load)
    end
    self.config = configuration(modules, ok and saved or nil)
    self.selection = modules.Selection.new({ enabled = self.config.enabled, random_enabled = self.config.random_enabled, assignments = self.config.assignments,
        pool_exclusions_enabled = self.config.pool_exclusions_enabled,
        rare_pool_enabled = self.config.rare_pool_enabled, common_pool_enabled = self.config.common_pool_enabled,
        rare_probability = self.config.rare_probability, common_probability = self.config.common_probability,
        pool_probability_error = self.config.pool_probability_error,
        outfit_rules = self.config.outfit_rules,
        random_mode = self.config.random_mode, rule_scope = self.config.rule_scope, weights = self.config.weights,
        seed = env.seed or ((os.time() ~ math.floor(os.clock() * 1000000)) & 0xFFFFFFFF) })
    self.state = modules.State.new(self.selection, modules.Slots)
    self.queue = modules.Queue.new()
    local trace = function(stage, detail) self:trace(stage, detail) end
    self.api = native_override or modules.NativeApi.new(env.sdk, env.ValueType.new, modules.Slots, trace)
    identity_options(self.api, self.config)
    if modules.GenderAppearance then
        self.state.appearance = modules.GenderAppearance.new(env.sdk, self.api)
        if env.session_face then self.state.appearance.session = {} end
        self.state.male_to_female = self.config.male_to_female
    end
    self:trace("native_metadata_ready")
    self.native_only = modules.Catalog.discover_native_only(env.sdk)
    self.state.native_only = self.native_only.prefixes
    self.driver = modules.HookDriver.new(self.api, self.state, {
        scene_guard = true,
        ensure_catalog = function(owner) return self.ready and self:ensure_catalog(owner) end,
        reconcile = function(identity) self:enqueue(identity) end,
        report = function(stage, message, detail)
            local entry = self:record_error(stage, message, detail)
            local first = self.first_native_fault == nil
            if first then self.first_native_fault = entry end
            self:trace("runtime_fault", stage .. ": " .. tostring(message))
            if first and self.config.auto_error_report then
                local written, err = pcall(self.report, self, true)
                if not written then self:record_error("report_write", err) end
            end
        end,
    })
    self.installer = modules.HookInstaller.new(env.sdk, env.thread, self.driver)
    local startup, startup_avm_paths = env.startup_timing, env.startup_avm_paths
    env.startup_avm_paths = nil
    if startup then
        env.startup_timing = nil
        startup:advance(startup_avm_paths and "installed_avm_catalog_read" or "installed_avm_catalog_scan")
    end
    self:refresh_index(startup_avm_paths)
    if startup then startup:advance("hunter_runtime_finalize") end
    self:trace("config_index_ready")
    if store and (not ok or type(saved) ~= "table") then self:save_settings() end
    return self
end

function Runtime:trace(stage, detail)
    -- Reserve one first-fault record after the 24 ordinary phase records.
    if self.trace_seen[stage] or (#self.trace_events >= 24 and stage ~= "runtime_fault") then return end
    self.trace_seen[stage] = true
    local limit = stage == "runtime_fault" and 512 or 160
    self.trace_events[#self.trace_events + 1] = { stage = stage, detail = tostring(detail or ""):sub(1, limit) }
end

function Runtime:record_error(stage, message, detail)
    local entry = { stage = stage, message = tostring(message):sub(1, 512) }
    if detail then
        entry.detail, entry.captured_at = detail, os.date("!%Y-%m-%dT%H:%M:%SZ")
    end
    if #self.errors < 16 then self.errors[#self.errors + 1] = entry end
    return entry
end

function Runtime:guard(stage, operation)
    local ok, result = pcall(operation)
    if not ok then self.driver:failed(stage, result) end
    return ok, result
end

function Runtime:save_settings(candidate)
    -- WMP 注入统一配置。隔离运行的联机猎人模块只更新内存。
    local store = self.env.settings_store
    if store == nil then return true end
    local ok, result = pcall(store.save, candidate or self.config)
    if not ok or result == false then
        self:record_error("settings_write", result)
        return false, "settings_write_failed"
    end
    return true
end

function Runtime:configure_error_report(enabled)
    local updated = {}
    for key, value in pairs(self.config) do updated[key] = value end
    updated.auto_error_report = enabled == true
    local saved, failure = self:save_settings(updated)
    if not saved then return false, failure end
    self.config.auto_error_report = updated.auto_error_report
    return true
end

function Runtime:refresh_index(startup_paths)
    if self.env.saved_outfits then
        local ready, changed = self.env.saved_outfits:refresh()
        if not self.index or changed then
            self:cancel_catalog_warmup("index_refreshed")
            self.index = self.env.saved_outfits:index(self.native_only.prefixes)
            self.catalog_dirty = true
            self:refresh_pool_rows()
        end
        return ready, not ready and self.env.saved_outfits.status or nil
    end
    local index, reason = self:read_avm_index(startup_paths)
    if not index then self:record_error("config_scan",reason); return false, reason end
    self:cancel_catalog_warmup("index_refreshed")
    self.index, self.catalog_dirty = index, true
    self:refresh_pool_rows()
    return true
end

function Runtime:read_avm_index(startup_paths)
    local paths = startup_paths
    if not paths then
        local scans, errors = 0, {}
        paths = {}
        for _, pattern in ipairs(scan_patterns) do
            local ok, found = pcall(self.env.fs.glob, pattern)
            if ok and type(found) == "table" then
                scans = scans + 1
                for _, path in pairs(found) do paths[#paths + 1] = path end
            else
                errors[#errors + 1] = tostring(found)
            end
        end
        if scans == 0 then return nil, table.concat(errors, "; ") end
    end
    if #paths > 8192 then return nil, "too many configuration paths" end
    local index, err = self.modules.Catalog.read_index(paths, self.env.json.load_file, self.native_only.prefixes, true)
    return index, err and err.scan_error
end

function Runtime:refresh_pool_rows()
    local excluded, rare, common = self.modules.Settings.rule_counts(self.config.outfit_rules)
    self.rule_counts = { excluded = excluded, rare = rare, common = common }
    local rows, ids = {}, {}
    local native_only_counts = {female=0, male=0}
    for id in pairs(self.index.valid) do ids[id] = true end
    for id, reason in pairs(self.index.rejected) do
        if reason == "full_body_armor_native_only" then ids[id] = true end
    end
    if self.config.outfit_rules then
        for id in pairs(self.config.outfit_rules) do ids[id] = true end
    end
    for id in pairs(ids) do
        local profile = not self.catalog_dirty and self.catalog and self.catalog.by_id[id]
        local special = self.native_only.prefixes[id:sub(1, 8)] == true
            or self.index.rejected[id] == "full_body_armor_native_only"
        local gender = profile and profile.gender or (id:sub(1, 4) == "ch03" and "female" or "male")
        if special then native_only_counts[gender] = native_only_counts[gender] + 1 end
        rows[#rows + 1] = { body_id = id, name = self.index.labels and self.index.labels[id] or id,
            chest_id = profile and profile.variants and profile.body_id or nil,
            gender = gender, native_only = special,
            valid = profile ~= nil and profile ~= false, pending = self.catalog_dirty }
    end
    table.sort(rows, function(a, b) return a.body_id < b.body_id end)
    self.pool_rows = rows
    self.native_only_counts = native_only_counts
end

function Runtime:ensure_catalog(owner)
    if not owner or owner.kind ~= "remote_player" or type(owner.hunter_id) ~= "string" or owner.hunter_id == "" then return false end
    return self:resolve_catalog()
end

local function publish_catalog(self, catalog)
    self.state:set_catalog(catalog)
    self.catalog, self.catalog_dirty = catalog, false
    if self.env.shared_pool then self.env.shared_pool:update(self.selection, catalog) end
    self:refresh_pool_rows()
    self:trace("catalog_resolve_end")
    if self.ready then self:request_present() end
end

function Runtime:activate_source(index, catalog, saved_outfits)
    self:cancel_catalog_warmup("source_changed")
    self.env.saved_outfits, self.index = saved_outfits, index
    publish_catalog(self, catalog)
end

function Runtime:resolve_catalog()
    if not self.index or self.index.pending then return false end
    if not self.catalog_dirty then return self.catalog ~= nil end
    self:trace("remote_identity_verified")
    if next(self.index.valid) and not self.api:catalog_available() then return false end
    self:cancel_catalog_warmup("requested_before_ready")
    self:trace("catalog_resolve_begin")
    local catalog = self.modules.Catalog.resolve_index(self.index, function(id, saved) return self.api:resolve_outfit(id, saved) end)
    publish_catalog(self, catalog)
    return true
end

function Runtime:cancel_catalog_warmup(reason)
    local work = self.catalog_warmup
    if not work then return end
    self.catalog_warmup = nil
    work.stats.state = reason
end

function Runtime:queue_catalog_warmup()
    if self.catalog_warmup or not self.config.enabled or not self.catalog_dirty or not self.index
        or not next(self.index.valid) or type(self.api.catalog_registration) ~= "function" then return false end
    local stats = { state = "scheduled", slices = 0, profiles = 0 }
    self.stats.catalog_warmup = stats
    self.catalog_warmup = { index = self.index, generation = self.selection.generation,
        deadline = self.now() + CATALOG_WARMUP_WINDOW, due = 0, stats = stats }
    return true
end

local function catalog_registration(api)
    local registered = api:catalog_registration()
    if registered.usable and registered.female_id and registered.female_id ~= 0
        and registered.male_id and registered.male_id ~= 0 then return registered end
end

local function same_registration(first, current)
    return current and first.female_id == current.female_id and first.male_id == current.male_id
        and first.female_count == current.female_count and first.male_count == current.male_count
end

local function catalog_warmup_slice(self, work)
    local now = self.now()
    if not self.catalog_dirty or not self.config.enabled or self.driver.faulted
        or self.index ~= work.index or self.selection.generation ~= work.generation then
        return nil, "superseded"
    end
    if now >= work.deadline then return nil, "timed_out" end
    if now < work.due then return nil, "pending" end
    local registered
    if not self.event_loading and not self.wait_fade and not self.api:loading() then
        registered = catalog_registration(self.api)
    end
    if self.catalog_warmup ~= work then return nil, "superseded" end
    if not registered then
        if work.resolution then return nil, "registration_changed" end
        work.due = now + CATALOG_WARMUP_RETRY
        return nil, "pending"
    end
    if not work.resolution then
        work.registration = registered
        work.resolution = self.modules.Catalog.begin_resolution(work.index)
        local function pending_hint() work.hint_pending = true end
        work.resolve_outfit = function(id, saved) return self.api:resolve_outfit(id, saved, pending_hint) end
    elseif not same_registration(work.registration, registered) then
        return nil, "registration_changed"
    end

    local stats = work.stats
    stats.state, stats.slices = "resolving", stats.slices + 1
    for _ = 1, CATALOG_WARMUP_PROFILES_PER_FRAME do
        local finished, valid = self.modules.Catalog.resolve_next(work.resolution, work.resolve_outfit)
        if self.catalog_warmup ~= work then return nil, "superseded" end
        -- Leave late/missing resources to the normal request path. In-memory
        -- partial results never replace the shared pool or its current selection.
        if not valid or work.hint_pending then return nil, "resources_pending" end
        stats.profiles = stats.profiles + 1
        if finished then
            if self.event_loading or self.wait_fade or self.api:loading()
                or not same_registration(registered, catalog_registration(self.api)) then
                return nil, "registration_changed"
            end
            return work.resolution.result
        end
        if self.now() - now >= CATALOG_WARMUP_SLICE then break end
    end
    return nil, "pending"
end

function Runtime:work_catalog_warmup()
    local work = self.catalog_warmup
    if not work then return false end
    local ok, catalog, status = pcall(catalog_warmup_slice, self, work)
    -- A native request can reenter during an SDK getter and publish its own
    -- full catalog. A cancelled work item must not replace that result.
    if self.catalog_warmup ~= work then return self.catalog_warmup ~= nil end
    if not ok then
        self:cancel_catalog_warmup("native_error")
    elseif catalog then
        self:cancel_catalog_warmup("prepared")
        publish_catalog(self, catalog)
        self:trace("catalog_warmup_ready")
    elseif status == "pending" then
        return true
    else
        self:cancel_catalog_warmup(status)
    end
    return false
end

function Runtime:enqueue(identity)
    if self.natural_events_only then return false end
    self.queue:add(identity)
    self.deadline = math.max(self.deadline, self.now() + 15)
end

function Runtime:request_present()
    if self.natural_events_only then return false end
    self.enumerate_requested = true
    self.deadline = self.now() + 15
    self.next_tick = 0
end

function Runtime:validate_probability(change)
    local merged = {}
    for key, value in pairs(self.config) do merged[key] = value end
    for key, value in pairs(change) do merged[key] = value end
    for _, key in ipairs({"rare_probability", "common_probability"}) do
        if not self.modules.Settings.valid_probability(merged[key]) then return false, "range" end
    end
    local profiles = self.selection.profiles
    if self.catalog_dirty then
        profiles = {}
        for id in pairs(self.index and self.index.valid or {}) do
            profiles[id] = {gender=id:sub(1,4)=="ch03" and "female" or "male"}
        end
    end
    local totals = self.modules.Selection.rate_totals
    local before, after = totals(self.config, profiles), totals(merged, profiles)
    for _, sex in ipairs({"female", "male"}) do
        if after[sex] > 1000000 and after[sex] >= before[sex] then return false, "total" end
    end
    return true
end

function Runtime:configure(change)
    local merged = {}
    for k, v in pairs(self.config) do merged[k] = v end
    for k, v in pairs(change) do merged[k] = v end
    if change.rare_probability ~= nil or change.common_probability ~= nil then
        local valid, reason = self:validate_probability(change)
        if not valid then return false, reason end
        merged.pool_probability_error = false
    end
    local updated = self.modules.Settings.normalize(merged)
    local saved, failure = self:save_settings(updated)
    if not saved then return false, failure end
    local appearance_changed = updated.enabled ~= self.config.enabled or updated.random_enabled ~= self.config.random_enabled
        or updated.random_mode ~= self.config.random_mode
    local gender_changed = updated.male_to_female ~= self.config.male_to_female
    self.config = updated
    self.api.fixed_hunters = updated.assignments
    self.selection:configure(updated)
    if self.state.appearance then
        self.state.male_to_female = updated.male_to_female
        if gender_changed then self.selection.revision = self.selection.revision + 1 end
    end
    self:refresh_pool_rows()
    if appearance_changed then self:request_present() end
    return true
end

-- Root configuration owns persistence. Applying its effective projection does
-- not write a second settings file or force a native equipment reload.
function Runtime:apply_configuration(value)
    local updated = configuration(self.modules, value)
    local gender_changed = updated.male_to_female ~= self.config.male_to_female
    self.config = updated
    self.selection:configure(updated)
    identity_options(self.api, updated)
    if self.state.appearance then
        self.state.male_to_female = updated.male_to_female
        if gender_changed then self.selection.revision = self.selection.revision + 1 end
    end
    if not updated.rule_scope then self:refresh_pool_rows() end
end

function Runtime:configure_rule(id, change)
    if not self.index or (not self.index.valid[id] and not self.config.outfit_rules[id]) or type(change) ~= "table" then return false end
    if change.destination ~= "default" and change.destination ~= "excluded"
        and change.destination ~= "rare" and change.destination ~= "common" then return false end
    local rules = {}
    for key, value in pairs(self.config.outfit_rules) do rules[key] = value end
    if change.destination == "default" then rules[id] = nil
    elseif change.destination == "excluded" then rules[id] = { disabled = true }
    else rules[id] = { tier = change.destination } end
    local before_excluded, before_rare, before_common = self.modules.Settings.rule_counts(self.config.outfit_rules)
    local after_excluded, after_rare, after_common = self.modules.Settings.rule_counts(rules)
    local update = { outfit_rules = rules }
    if before_excluded == 0 and after_excluded > 0 then update.pool_exclusions_enabled = true end
    if before_rare == 0 and after_rare > 0 then update.rare_pool_enabled = true end
    if before_common == 0 and after_common > 0 then update.common_pool_enabled = true end
    return self:configure(update)
end

function Runtime:scene_event(kind, label)
    if not self.ready then return end
    if kind == "start" or kind == "black_start" then
        if not self.event_loading then
            local pending = self.enumerate_requested or self.queue:count() > 0
            self:cancel_catalog_warmup("scene_changed")
            self.state:reset_generation()
            self.queue:reset(self.selection.generation)
            self.enumerate_requested = pending
            self.stats.scene_starts = self.stats.scene_starts + 1
        end
        self.event_loading = true
        self.wait_fade = self.wait_fade or kind == "black_start"
    elseif (kind == "end" and not self.wait_fade) or (kind == "fade_end" and self.wait_fade) then
        self.event_loading, self.wait_fade = false, false
        if self.state.appearance then self.state.appearance:capture_session() end
        if self.enumerate_requested then self.deadline = self.now() + 15 end
        self.next_tick = 0
    end
    self.last_scene_event = label
end

function Runtime:enumerate()
    self.enumerate_requested = false
    self.stats.enumerations = self.stats.enumerations + 1
    for _, slot in ipairs(self.api:loaded_slots()) do
        self.stats.enumerated_slots = self.stats.enumerated_slots + 1
        local control = self.api:control_at(slot)
        local identity, reason
        if control then identity, reason = self.api:identify(control) else reason = "control_missing" end
        if identity then
            self.queue:add({ slot = slot, hunter_id = identity.hunter_id, control_key = identity.control_key })
        else
            local label = type(reason) == "string" and reason:sub(1, 80) or "unspecified"
            self.stats.enumeration_skips[label] = (self.stats.enumeration_skips[label] or 0) + 1
        end
    end
    self:trace("first_enumeration_end", "verified_targets=" .. self.queue:count())
end

function Runtime:visit(item)
    if self.natural_events_only then return end
    local control = self.api:control_at(item.slot)
    if not control or tostring(control:get_address()) ~= item.control_key then self.stats.skipped_identity = self.stats.skipped_identity + 1; return end
    local owner = self.api:identify(control)
    if not owner or owner.hunter_id ~= item.hunter_id then self.stats.skipped_identity = self.stats.skipped_identity + 1; return end
    if not self.api:manual_ready(control) then self.queue:add(item); return end
    if self.config.enabled and not self:ensure_catalog(owner) then self.queue:add(item); return end
    local original = self.api:context_info(owner)
    local current = self.api:source(original)
    if not current then return end
    local plan, restoring
    if self.config.enabled then plan = self.state:reload(owner, current) end
    if not plan then plan = self.state:restore_plan(owner, current); restoring = true end
    if not plan then return end
    if plan.record.source.gender ~= current.gender then return end
    if not restoring and plan.record.applied and self.modules.Slots.same(plan.record.applied, plan.wanted) then return end
    local clone = self.api:clone_with_slots(original, plan.wanted)
    local called = self.driver:with_bypass(control, self.env.thread.get_id(), function() self.api:request_reload(control, clone) end)
    if not called then self.queue:add(item); return end
    self.stats.manual_requests = self.stats.manual_requests + 1
    if restoring then self.state:restored(plan)
    else
        local _, changed = self.state:completed(plan)
        if changed then self:enqueue(item) end
    end
end

function Runtime:tick()
    if self.natural_events_only then return end
    if not self.ready or self.driver.faulted or self.event_loading then return end
    if not self.enumerate_requested and self.queue:count() == 0 then return end
    local now = self.now()
    if now < self.next_tick then return end
    self.next_tick = now + 0.05
    if self.api:loading() then return end
    if now > self.deadline then
        self.stats.timed_out = self.stats.timed_out + self.queue:count() + (self.enumerate_requested and 1 or 0)
        self.queue:reset(self.selection.generation); self.enumerate_requested = false
        return
    end
    if self.enumerate_requested then self:enumerate() end
    self.queue:step(false, 2, function(item) self:visit(item) end)
end

function Runtime:visibility_report(automatic_fault_report)
    local snapshot = { captured_at = os.date("!%Y-%m-%dT%H:%M:%SZ"), manual_only = true,
        atomic = false, rows = {}, limit = 128 }
    -- An automatic report may run inside the failed native hook. Only
    -- an explicit report with the typed physique reader can sample actors
    -- while substitution is disabled.
    local physique_only = self.driver.faulted
    if automatic_fault_report or (physique_only and type(self.api.read_rendered_physique) ~= "function") then
        snapshot.skipped = "runtime_fault"
        return snapshot
    end
    if self.event_loading then snapshot.skipped = "scene_transition"; return snapshot end
    if type(self.api.visibility_record) ~= "function" then snapshot.skipped = "adapter_unavailable"; return snapshot end
    local ok, loading = pcall(self.api.loading, self.api)
    if not ok or loading ~= false then snapshot.skipped = "loading_or_unknown"; return snapshot end
    local records = {}
    if type(self.api.report_subjects) == "function" then
        local success, subjects, summary = pcall(self.api.report_subjects, self.api, self.state.records)
        if not success then snapshot.skipped="roster_read_failed"; snapshot.read_error=tostring(subjects):sub(1,256); return snapshot end
        records, snapshot.roster = subjects, summary
    else
        for _, record in pairs(self.state.records) do records[#records + 1] = record end
    end
    table.sort(records, function(a, b) return a.slot < b.slot end)
    snapshot.candidates = #records
    snapshot.truncated = #records > snapshot.limit
    if physique_only then snapshot.physique_only = true end
    local appearance = not physique_only and self.state.appearance
    if appearance and appearance.count > 0 and type(appearance.voice_reference) == "function" then
        local success, reference = pcall(appearance.voice_reference, appearance)
        snapshot.voice_reference = success and reference or {status="unconfirmed", manual_only=true,
            read_error=tostring(reference):sub(1,256)}
    end
    for index = 1, math.min(#records, snapshot.limit) do
        local record = records[index]
        local success, row = pcall(self.api.visibility_record, self.api, record, physique_only)
        if success and type(row) == "table" then
            if appearance and type(appearance.voice_record) == "function" then
                local sampled, voice = pcall(appearance.voice_record, appearance, row, snapshot.voice_reference, self.state)
                if sampled then row.voice_diagnostics = voice
                else row.voice_diagnostics = {status="unconfirmed", manual_only=true,
                    read_error=tostring(voice):sub(1,256)} end
            end
            snapshot.rows[#snapshot.rows + 1] = row
        else
            snapshot.rows[#snapshot.rows + 1] = { slot = record.slot, control_key = record.key,
                read_error = tostring(row):sub(1, 256) }
        end
    end
    -- 仅手动写报告时采样本机；普通更新与替换入口不读取这些数据。
    if not physique_only and type(self.api.local_visibility_record) == "function" then
        local success, row = pcall(self.api.local_visibility_record,self.api)
        snapshot.local_player = success and row or {is_local=true,manual_only=true,
            sample_consistency="incomplete_sample",read_error=tostring(row):sub(1,256)}
    end
    return snapshot
end

function Runtime:report(automatic_fault_report)
    local data = { version = self.VERSION, session_started = self.session_started, settings = self.config, stats = self.stats,
        natural_events_only = self.natural_events_only, submission_is_render_completion = false,
        per_frame_callback_registered = not self.natural_events_only,
        driver_stats = self.driver.stats, selection_stats = self.selection.stats, errors = self.errors,
        native_transactions = self.driver.transactions, native_passthroughs = self.driver.passthroughs,
        first_fault = self.first_native_fault,
        generation = self.selection.generation, event_loading = self.event_loading, wait_fade = self.wait_fade,
        last_scene_event = self.last_scene_event, faulted = self.driver.faulted, hooks = self.installer.installed,
        lifecycle_hooks = self.lifecycle_hooks, catalog = self.catalog, catalog_dirty = self.catalog_dirty,
        queue = self.queue.items, records = self.state.records, history = self.state.history }
    data.encounters = self.selection.encounters
    data.selection_lifetime = "same_scene_hunter_encounter"
    data.startup_trace = self.trace_events
    data.special_set_filter = self.native_only
    data.random_pool = { female_count = #self.selection.pools.female, male_count = #self.selection.pools.male,
        probabilities = self.selection.probabilities, budgets = self.selection.budgets,
        detected = self.selection.detected, effective_tiers = self.selection.effective_tiers,
        native_only_counts = self.native_only_counts }
    data.appearance_lifecycle = "native_events_encounter_bound"
    if self.state.appearance then data.gender_conversion = self.state.appearance:report() end
    data.identity_diagnostics = self.api.identity_diagnostics
    -- Diagnostics failure must not disable outfit processing.
    local captured, visibility = pcall(self.visibility_report, self, automatic_fault_report)
    if captured then data.visibility_snapshot = visibility
    else data.visibility_snapshot = { read_error = tostring(visibility):sub(1, 256), manual_only = true } end
    local ok, result = pcall(self.env.json.dump_file, REPORT, data)
    if not ok or result == false then
        self:record_error("report_write", result)
        return false, "report_write_failed"
    end
    return true
end

function Runtime:draw()
    local status = self.driver.faulted and "fault" or (self.event_loading and "loading" or (self.catalog and "ready" or "initializing"))
    self.modules.UI.draw(self.env.imgui, self.config, { version = self.VERSION, status = status,
        outfits = self.pool_rows, rule_counts = self.rule_counts, catalog_ready = self.catalog ~= nil and not self.catalog_dirty,
        detected = self.selection.detected, probabilities = self.selection.probabilities, budgets = self.selection.budgets,
        effective_tiers = self.selection.effective_tiers, native_only_counts = self.native_only_counts,
        female = #self.selection.pools.female, male = #self.selection.pools.male,
        male_to_female = self.state.male_to_female == true,
        pending = not self.natural_events_only and self.queue:count() or nil }, {
        configure = function(change) return self:configure(change) end,
        configure_error_report = function(enabled) self:configure_error_report(enabled) end,
        validate_probability = function(change) return self:validate_probability(change) end,
        configure_rule = function(id, change) return self:configure_rule(id, change) end,
        refresh = function() if self:refresh_index() then self:request_present() end end,
        apply = not self.natural_events_only and function() self:request_present() end or nil,
        report = function() self:report() end,
    })
end

function Runtime:install()
    self:trace("scene_hooks_begin")
    self.lifecycle_hooks = self.modules.SceneHooks.install(self.env.sdk, function(kind, label)
        self:guard("scene_event", function() self:scene_event(kind, label) end)
    end)
    self:trace("scene_hooks_end")
    self:trace("player_hooks_begin")
    self.installer:install()
    self:trace("player_hooks_end")
    local run_tick = function() self:tick() end
    -- Hunters also uses this existing entry for explicitly scheduled NPC work.
    self.env.re.on_pre_application_entry("UpdateBehavior", function()
        if not self.natural_events_only then
            if not self.ready or self.driver.faulted or self.event_loading then return end
            if not self.enumerate_requested and self.queue:count() == 0 then return end
            self:guard("action_queue", run_tick)
        end
    end)
    if self.env.re.on_script_reset then
        self.env.re.on_script_reset(function()
            if self.state.appearance then self.state.appearance:close() end
        end)
    end
    if self.env.draw_ui ~= false then
        self.env.re.on_draw_ui(function() self:guard("ui", function() self:draw() end) end)
    end
    self.ready = true
    if self.state.appearance then self.state.appearance:capture_session() end
    self:request_present()
    self:trace("runtime_installed")
end

return Runtime
