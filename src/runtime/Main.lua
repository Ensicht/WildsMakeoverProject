-- Test build; not a promoted release.
local App = require("WildsMakeoverProject.App")
local FileStorage = require("WildsMakeoverProject.Config.FileStorage")
local ActorEvidence = require("WildsMakeoverProject.NpcActorEvidence")
local PersonalCache = require("WildsMakeoverProject.PersonalFaceCache")
local copy = require("WildsMakeoverProject.Config.Values").copy

local Main = setmetatable({}, { __index = App })
local FaceRules = require("WildsMakeoverProject.FaceRules")
local NpcSkinTint = require("WildsMakeoverProject.NpcSkinTint")
local NpcHeadAppearance = require("WildsMakeoverProject.NpcHeadAppearance")
local LiveReload = require("WildsMakeoverProject.NpcLiveReload")
local ReloadChanges = require("WildsMakeoverProject.NpcReloadChanges")
local OutfitSource = require("WildsMakeoverProject.OutfitSource")
local AvmPresets = require("WildsMakeoverProject.AvmPresets")
local ManagedAccess = require("WildsMakeoverProject.ManagedAccess")
local SceneReclamation = require("WildsMakeoverProject.NpcSceneReclamation")
local SksCompatibility = require("WildsMakeoverProject.Compatibility.Sks")
Main.__index = Main
Main.VERSION = "1.3.5-test111"
local module_names = { "Config", "Hunters", "NpcSdk", "NpcTypes", "NpcProjection", "NpcBinding",
    "NpcReader", "NpcHumanSize", "NpcNative", "NpcDriver", "NpcHooks", "NpcPolicy", "NpcService", "NpcPanel", "Nearby", "SkeletonClient",
    "NpcVisibility", "NpcVisibilityNative", "NpcVisibilityRuntime", "NpcCompatibility", "SharedPool", "Menu",
    "Compatibility", "ExpressionPolicy", "ExpressionNative", "ExpressionView", "HunterLookup" }

function Main.new(env, options)
    options = options or {}
    local modules = options.modules or {}
    for _, name in ipairs(module_names) do
        if not modules[name] then modules[name] = require("WildsMakeoverProject." .. name) end
    end
    modules.Settings = modules.Settings or require("WildsMakeoverProject.Remote.Settings")
    local self = setmetatable({ env = env, modules = modules, options = options, errors = {},
        ready = false, closed = false, attempted = false, status = "not_started" }, Main)
    self.hunter_lookup = modules.HunterLookup.new({ valid_id = modules.Config.hunter_id,
        scope = "native_hunter_id", query = function(id, complete)
            local api = self.hunters and self.hunters.runtime.api
            if not api or type(api.lookup_hunter) ~= "function" then return nil, "hunter_lookup_unavailable" end
            return api:lookup_hunter(id, complete, { thread = env.thread,
                wake = function() self.hunters:wake() end })
        end, wake = function() if self.hunters then self.hunters:wake() end end })
    return self
end

function Main:error(stage, failure)
    local entry = { stage = stage, message = App.failure_text(failure) }
    -- 不让后续写报告失败盖住真正阻止菜单启动的错误。
    if stage == "startup" then self.startup_failure = entry end
    if stage == "startup_receipt" then self.receipt_failure = entry end
    if self.startup_failure or stage ~= "startup_receipt" or not self.ready then
        self.last_error = self.startup_failure or entry
    end
    if #self.errors < 16 then self.errors[#self.errors + 1] = entry end
    if self.env.log then pcall(self.env.log.error, "[WildsMakeoverProject] " .. stage .. ": " .. entry.message) end
end

function Main:variant_outfits(id)
    local settings = self.store.value
    if settings.general.enabled then return AvmPresets.active_choices(settings,id) end
end

function Main:refresh_personal_faces(ids, force)
    if self.uninstall_pending then return false, "uninstall_pending" end
    local runtime = self.hunters and self.hunters.runtime
    if self.personal_faces and runtime and self.personal_faces:arm(ids, runtime.state.appearance, runtime.now(), force) then
        self.hunters:wake()
    end
end

function Main:configure_face_sources(ids, matching, saved)
    if self.uninstall_pending then return false, "uninstall_pending" end
    local runtime = self.hunters and self.hunters.runtime
    local appearance = runtime and runtime.state.appearance
    if appearance and appearance.bind_fixed_faces and not appearance.fixed_faces then
        appearance:bind_fixed_faces(self.assembly and self.assembly.api, self.env.json)
    end
    App.configure_face_sources(self, ids, matching)
    if saved and self.personal_faces and appearance then
        -- Persist readable configured sources before returning the settings-save result.
        local configured = FaceRules.references(matching, false, true)
        local ok = pcall(self.personal_faces.save_selection, self.personal_faces, configured, appearance)
        if not ok then self.personal_faces.write_reason = "cache_commit_failed" end
    end
    self:refresh_personal_faces(ids, not saved)
end

function Main:watch_saved_outfits()
    if self.closed or not self.saved_outfits then return end
    self.saved_outfits:watch(function()
        if self.closed then return end
        if self.outfit_sources and self.outfit_sources:requested() == "saved" then
            self.outfit_sources:refresh()
        end
    end)
end

local report_text = App.report_text

local function report_copy(source, seen)
    if seen[source] then return seen[source] end
    seen[source] = source
    local out
    for k, v in next, source do
        local key = type(k) == "string" and report_text(k) or k
        local value = v
        if type(v) == "string" then value = report_text(v)
        elseif type(v) == "table" then value = report_copy(v, seen) end
        if key ~= k or value ~= v then
            if not out then
                out = {}
                for field, item in next, source do out[field] = item end
                seen[source] = out
            end
            if key ~= k then
                -- A valid literal escape may already be a key in the receipt.
                local stem, n = key, 1
                while out[key] ~= nil do
                    n = n + 1
                    key = stem .. "#" .. n
                end
                out[k] = nil
            end
            out[key] = value
        end
    end
    return out or source
end

local function write_report(dump, path, value)
    local ok, result = pcall(dump, path, value)
    if not ok or result == false then
        -- The normal path performs no second walk of the publication or actor list.
        local repaired = report_copy(value, {})
        if repaired ~= value then return pcall(dump, path, repaired) end
    end
    return ok, result
end

function Main:install(entry_us)
    assert(not self.attempted, "WildsMakeoverProject already attempted")
    self.attempted = true
    local m, env = self.modules, self.env
    local native_session = env.WMPStaticSession
    local clock_us = type(entry_us) == "number" and native_session and native_session.startup_clock_us
    local timing, pending_static
    local ok, err = pcall(function()
        local config_start = clock_us and clock_us()
        local files = self.options.storage or FileStorage.new(env)
        -- A retained settings or saved-outfit callback must not recreate files after confirmation.
        local storage = setmetatable({save = function(...)
            if self.uninstall_pending then return false, "uninstall_pending" end
            return files.save(...)
        end}, {__index=files})
        local store, reason, migration, config_timing, startup_paths = (m.Config.open_rules or m.Config.open)(
            storage, m.Settings, clock_us, native_session and native_session.outfit_source)
        self.migration = migration or store and store.migration
        self.store = assert(store,reason)
        if store.outfit_source then
            self.saved_outfits = require("WildsMakeoverProject.SavedOutfits").new(env.sdk, storage)
        end
        self.assembly = require("WildsMakeoverProject.NpcAssembly").open(env, self.store, self.saved_outfits)
        self.personal_faces = PersonalCache.new(self.assembly.api, env.json, self.assembly)
        self.active_npc_mode = self.assembly.mode
        if self.active_npc_mode == "static" and config_timing then
            timing = require("WildsMakeoverProject.StartupTiming").new(native_session, env.json, entry_us, config_start, config_timing)
            self.startup_timing = timing
        end
        if timing then timing:advance("npc_identity_metadata") end
        if self.store.index then self:bind_replacement() end
        self.skeleton = m.SkeletonClient.new(env, self.store.value)
        local reader = m.NpcReader.new(env.sdk)
        self.reader = reader
        -- JSON object keys must be strings; these are signed, sparse native IDs.
        local function identity_map(values)
            local result = {}
            for id, name in pairs(values) do result[tostring(id)] = name end
            return result
        end
        if timing then timing:advance("skeleton_host_status") end
        local response, reason = self.skeleton:request("status", reader.fixed_names and {
            fixed = identity_map(reader.fixed_names), runtime = identity_map(reader.native_names),
        }, startup_paths and startup_paths.skeleton)
        if type(response) ~= "table" or response.ok ~= true then
            local failure = reason or response and response.reason or "skeleton_not_ready"
            if not self.skeleton.allow_degraded_startup then error(failure) end
            self:error("skeleton_startup", failure)
        end
        -- The repair service initially knows only the saved settings. Publish
        -- the same effective admission used by the two selectors before hooks
        -- go live, including after an external package is removed on reload.
        if timing then timing:advance("skeleton_admission") end
        if self.assembly.mode == "static" or self.store.external and self.store.external.scanned then
            local value = self.store.value
            local admitted, failure = self:configure_admission(value.npc, value.general, self.store.index.npc.disabled)
            if not admitted then
                local detail = failure or "external_admission_failed"
                if not self.skeleton.allow_degraded_startup then error(detail) end
                self:error("skeleton_admission", detail)
            end
        end
        local state = self:skeleton_state()
        if App.skeleton_confirmed(response, state.desired) then
            state.confirmed, state.pending = copy(response.settings), false
        end
        self.pool = m.SharedPool.new(nil, env.seed)
        if self.store.index then
            self.pool:configure_replacement(self.store.index.npc,self.store.value.replacement.weights)
        else self.pool:configure(self.store.value.random) end
        if timing then timing:advance("hunter_modules_and_metadata") end
        local hunter_env = m.Hunters.build_environment(env, self.store, self.pool)
        hunter_env.write_report = write_report
        hunter_env.wmp_version = Main.VERSION
        if timing then hunter_env.startup_timing = timing end
        if startup_paths then hunter_env.startup_avm_paths = startup_paths.avm end
        hunter_env.handles_lbs = self.skeleton.handles_lbs == true
        if self.store.outfit_source == "saved" then hunter_env.saved_outfits = self.saved_outfits end
        self.hunters = m.Hunters.new(hunter_env, self.options.hunters)
        if timing then timing:advance("npc_compatibility_prepare") end
        local compatibility = m.NpcCompatibility.new(m.NpcCompatibility.environment(env, startup_paths and startup_paths.bones))
        compatibility:prepare()
        self.hunters.pool:set_compatibility(compatibility)
        local runtime = self.hunters.runtime
        local catalog_tools = runtime.modules and runtime.modules.Catalog
        local function author_candidates(index)
            local author = index and index.npc.external
            return catalog_tools and author and catalog_tools.author_candidates(runtime.index, author.author_native_ids, runtime.native_only)
        end
        local function native_author_profiles(catalog, ids)
            catalog_tools.resolve_author_profiles(catalog, ids, function(id) return runtime.api:resolve_outfit(id) end)
        end
        local dynamic_index, dynamic_authors
        self.pool.resolve_catalog = function()
            -- Remote publishes the resolved catalog to both actor routes.
            if not runtime:resolve_catalog() then return false end
            if (self.assembly.mode ~= "static" or self.live_reload and next(self.live_reload.overrides))
                and dynamic_index ~= runtime.index then
                dynamic_index, dynamic_authors = runtime.index, author_candidates(self.store.index)
            end
            if dynamic_authors and #dynamic_authors > 0 and not runtime.catalog.author_by_id
                and (next(runtime.index.valid) or runtime.api:catalog_available()) then
                native_author_profiles(runtime.catalog, dynamic_authors)
            end
            return true
        end
        local skeleton_lifetime = self.skeleton.retire_loading_scene and self.skeleton or nil
        local reclamation = SceneReclamation.new(env.sdk, env.collectgarbage, SksCompatibility.scene_lifetime,
            skeleton_lifetime)
        self.scene_reclamation = reclamation
        if SksCompatibility.observe_setup then SksCompatibility.observe_setup(reclamation) end
        local function retire_scene(generation)
            if self.live_reload then self.live_reload:scene() end
            if not self.closed and self.driver then self.driver:scene(generation) end
            if self.expression_policy then self.expression_policy:scene() end
            if self.personal_faces then self.personal_faces.job = nil end
        end
        self.hunters:set_listener(function(generation, kind, label)
            local task = reclamation and self.ready and reclamation:prepare(self.driver, generation, kind, label)
            if not task then return retire_scene(generation) end
            local ok, failure = pcall(retire_scene, generation)
            if not ok then
                reclamation:cancel("npc_scene_cleanup_failed", task)
                error(failure, 0)
            end
            if reclamation:arm(task) then self.hunters:wake() end
        end, function()
            self.closed, self.ready = true, false
            local function retire(target, operation, ...)
                if not target then return end
                if not self.uninstall_pending then return target[operation](target, ...) end
                self:stop_uninstall_item(target, operation, ...)
            end
            retire(reclamation, "cancel", "runtime_closed")
            retire(self.hunter_lookup, "close")
            local api = self.hunters.runtime.api
            if api and api.close_hunter_lookup then retire(api, "close_hunter_lookup") end
            if self.hooks then self.hooks.active = false end
            retire(self.visibility, "close")
            retire(self.compatibility, "close")
            retire(self.expression_policy, "close")
            retire(self.live_reload, "scene")
            if self.driver then retire(self.driver, "scene", self.driver.generation + 1) end
        end, function()
            local value = self.store.value
            self:refresh_personal_faces(value.face_matching and FaceRules.references(value.face_matching)
                or value.general.face_sources)
            if self.outfit_sources and self.outfit_sources:requested() == "saved" then
                self.outfit_sources:refresh()
            end
            local opts = self.expression_policy and self.expression_policy.options
            local face = SksCompatibility.scene_face_hold
            local pending = reclamation and face and reclamation:setup_ready(self.driver, runtime,
                face(), opts and opts.context, face)
            if runtime:queue_catalog_warmup() or pending then self.hunters:wake() end
        end)
        local value = self.store.value
        local matching = value.face_matching
        self:configure_face_sources(matching and FaceRules.references(matching) or value.general.face_sources, matching)
        App.configure_female_faces(self, matching ~= nil or value.general.female_face_pool)
        if timing then timing:advance("hunter_hook_install_and_face_capture") end
        self.hunters:install()
        local assembly = self.assembly
        local static_authors = author_candidates(assembly.index)
        -- REFramework adds the autorun directory to Lua's search path only while
        -- entering the script. Later catalog callbacks must use modules already loaded.
        local inventory, early_catalog
        if timing then timing:advance("static_tables_and_adapters") end
        if assembly.mode == "static" and assembly.stage ~= "unavailable" and not assembly.saved_outfits_deferred then
            inventory = m.StaticInventory or require("WildsMakeoverProject.StaticInventory")
            early_catalog = m.EarlyArmorCatalog or require("WildsMakeoverProject.EarlyArmorCatalog")
        end
        local early_block, late_catalog_attempt, prepared_index = nil, {}, nil
        local function prepare_static(late)
            if self.outfit_sources and self.outfit_sources.overridden then return false end
            if not early_catalog or assembly.prepared or assembly.stage == "failed" then return false end
            if not assembly.plan and runtime.index and runtime.index.pending then
                assembly.reason = "waiting_for_saved_outfits"
                return true
            end
            if prepared_index ~= runtime.index then
                early_block, late_catalog_attempt, prepared_index = nil, {}, runtime.index
                static_authors = author_candidates(assembly.index)
            end
            if timing and not late then timing:advance("resolve_catalog") end
            assembly:prepare(function()
                local reason = early_block
                if not reason then
                    local ok, early, detail, proof = pcall(early_catalog.resolve, runtime.index, env, assembly.api.early_catalog,
                        static_authors)
                    if ok and early then
                        assembly.early_catalog = {source=detail, proof=proof}
                        return early
                    end
                    reason = ok and detail or "early_catalog_read_failed:" .. tostring(early):sub(1, 180)
                    early_block = reason
                end
                local settled = not (runtime.event_loading or runtime.wait_fade) and runtime.selection
                    and runtime.selection.generation or nil
                local late, waiting, registration = early_catalog.resolve_late(runtime.index, runtime.api, late_catalog_attempt,
                    runtime.now(), settled)
                if late and static_authors and #static_authors > 0 then
                    if not next(runtime.index.valid) and not runtime.api:catalog_available() then
                        return nil, "waiting_for_outfit_catalog"
                    end
                    native_author_profiles(late, static_authors)
                end
                assembly.early_catalog = {source=late and "late_native_after_early_block" or "not_ready",
                    early_reason=reason, late_reason=waiting, registration=registration, profiles=late and #late.profiles or nil}
                return late, waiting or reason
            end, function() return inventory end, compatibility, self.options.static_publisher, runtime.state.appearance, timing, not late)
            assembly:warm_setup_inputs()
            return not assembly.prepared and assembly.stage == "selected"
        end
        pending_static = prepare_static(false)
        local next_static_check = 0
        if timing then timing:advance("npc_metadata_and_hook_install") end
        -- Resolve metadata once, before activating the creation-input hooks.
        local api, failure = m.NpcSdk.new(env.sdk, m.NpcTypes, ManagedAccess)
        assert(api, failure)
        local expression = m.ExpressionNative.new(env.sdk, function() return reader:origin() end)
        expression.now, expression.settings = self.hunters.runtime.now, self.store.value.performance
        expression.view = m.ExpressionView.new(expression.view_projection, expression.head_position)
        self.expression_policy = m.ExpressionPolicy.new(expression)
        self.expression_policy:configure(self.store.value.performance,
            self.store.value.general.enabled)
        self.compatibility = m.Compatibility.new(env, { skeleton = self.skeleton,
            expression_policy = self.expression_policy,
            sks_face_revision = function() return self.visibility and self.visibility:sks_face_revision() end,
            sks_faces = function() return self.visibility and self.visibility:sks_faces() end })
        self.compatibility:configure(self.store.value.compatibility, self.store.value.general.enabled)
        local native = m.NpcNative.new(env.sdk, api, reader, m.NpcBinding.new(env.sdk), m.NpcHumanSize.new(env.sdk),
            self.hunters.runtime.state.appearance, assembly.api and assembly.api.with_global_frame)
        local visibility, visibility_error = m.NpcVisibilityRuntime.new({ sdk = env.sdk, api = api, native = native,
            policy = m.NpcVisibility, adapter = m.NpcVisibilityNative, generation = 0, restore = false,
            detached_hair = self.skeleton.detached_hair == true,
            head = NpcHeadAppearance.new(env.sdk, native, api.identity),
            skin = NpcSkinTint.new(env.sdk, api.identity, Vector4f and Vector4f.new) })
        self.visibility = visibility
        if not visibility then self:error("npc_visibility", visibility_error) end
        if visibility then visibility:configure_work_limit(8) end
        self.service = m.NpcService.new({ native = native, hunters = self.hunters.runtime,
            pool = self.hunters.pool, policy = m.NpcPolicy.new(self.hunters.pool), store = self.store,
            nearby = m.Nearby, config_module = m.Config,
            admission = function(npc) return self:configure_admission(npc, self.store.value.general) end,
            configure = self.replacement and function(change) return self:configure("npc",change) end,
            edit = self.replacement and function(ids,outfit,disabled)
                return self.replacement:legacy_assign("npc",ids,outfit,nil,disabled)
            end })
        local clock = assert(self.hunters.runtime.now, "NPC work clock unavailable")
        if visibility then visibility.clock = clock end
        -- NpcDriver owns the input ticket and source reference until natural retirement.
        self.driver = m.NpcDriver.new({ api = api, native = native, projection = m.NpcProjection, assembly = self.assembly,
            types = m.NpcTypes, service = self.service, visibility = visibility, outfit_policy = compatibility,
            owned_wyverian = env.WMPStaticSession and env.WMPStaticSession.bindings
                and env.WMPStaticSession.bindings.wmp_owned_wyverian })
        self.service.native = self.driver
        self.driver.wake = function() self.hunters:wake() end
        self.live_reload = LiveReload.new({driver=self.driver, reader=reader, now=clock,
            variant_outfits=function(id) return self:variant_outfits(id) end,
            ready=function()
                if runtime.driver.faulted then return false, "driver_faulted" end
                return not (self.outfit_sources and self.outfit_sources.job)
                    and not runtime.event_loading and not runtime.wait_fade and not native:loading()
            end,
            complete=function(id,token,revision,submitted)
                return self:complete_npc_reload(id,token,revision,submitted)
            end,
            cancel=function(id,token,revision)
                return self:cancel_npc_reload(id,token,revision)
            end,
            wake=self.driver.wake})
        self.driver.live_reload = self.live_reload
        if self.store.outfit_source then
            self.outfit_sources = OutfitSource.new(self)
            local frozen = assembly.frozen_settings
            if self.store.outfit_source == "saved" or frozen and frozen.outfit_source ~= self.store.outfit_source then
                self.outfit_sources:refresh()
            end
        end
        if visibility then visibility.wake = self.driver.wake end
        self.hunters:set_work(function()
            if self.closed then return false end
            local api = self.hunters.runtime.api
            if api and api.update_hunter_lookup then api:update_hunter_lookup() end
            self.hunter_lookup:update()
            local lookup_work = self.hunter_lookup:has_work()
                or (api and api.hunter_lookup_has_work and api:hunter_lookup_has_work()) == true
            local source_work = self.outfit_sources and self.outfit_sources:work()
            if pending_static then
                local now = clock()
                if now >= next_static_check then
                    pending_static = prepare_static(true)
                    next_static_check = now + 0.25
                    if not pending_static then
                        self.live_reload:queue_publication(assembly.closed_setup_ids)
                        if timing then self:write_startup_receipt(timing, false, true) end
                    end
                end
            end
            local visibility_work = visibility and visibility:has_work()
            local personal_job = self.personal_faces and self.personal_faces.job
            local catalog_work = runtime.catalog_warmup ~= nil
            local prepare_catalog = catalog_work and not lookup_work and not pending_static
            local personal_work
            if personal_job or visibility_work then
                local paused = runtime.event_loading or runtime.wait_fade or runtime.driver and runtime.driver.faulted
                if personal_job then
                    local now = clock()
                    if now < personal_job.due then
                        personal_work = true
                    else
                        prepare_catalog = false
                        personal_work = self.personal_faces:work(now, not paused and not native:loading())
                    end
                end
                if visibility_work then
                    visibility:begin_work_frame()
                    if visibility:waiting_for_parts() and not (runtime.driver and runtime.driver.faulted) then
                        -- 仅接续加载中已登记的通知，普通重试与换装队列保持原来的暂停规则。
                        prepare_catalog = false
                        local drained, failure = visibility:drain(true, clock(), visibility.loading_parts)
                        if not drained then self:error("npc_visibility_parts", failure) end
                    elseif not paused then
                        local now = clock()
                        if visibility:due(now) and not native:loading() then
                            prepare_catalog = false
                            local drained, failure = visibility:drain(true, now)
                            if not drained then self:error("npc_visibility_work", failure) end
                        end
                    end
                    visibility_work = visibility:has_work()
                end
            end
            -- Waiting for a face or visibility retry leaves room for a catalog slice.
            if prepare_catalog then catalog_work = runtime:work_catalog_warmup() end
            local reload_work = self.live_reload:work()
            local reclaim_work = reclamation and reclamation:work(self.driver, runtime)
            return lookup_work or pending_static or personal_work or visibility_work or catalog_work or source_work or reload_work or reclaim_work
        end)
        self:watch_saved_outfits()
        if pending_static then self.hunters:wake() end
        local generation = self.hunters.scene_generation
        if generation > self.driver.generation then self.driver:scene(generation) end
        self.hooks = m.NpcHooks.new(env.sdk, env.thread, self.driver)
        self.hooks:install()
        if assembly.frozen_settings then
            self.live_reload:configure(ReloadChanges.compare(assembly.frozen_settings,assembly.frozen_index,
                self.store.value,self.store.index))
        end
        if not pending_static then self.live_reload:queue_publication(assembly.closed_setup_ids) end
        if timing then timing:advance("menu_setup") end
        self.menu = m.Menu.new(env.sdk)
        self.ready, self.status = true, "ready"
    end)
    if not ok then
        self.status = "initialization_failed"
        self.hunter_lookup:close()
        self:error("startup", err)
        if self.hunters and self.hunters.close then pcall(self.hunters.close, self.hunters, "startup_failed") end
        if self.compatibility then pcall(self.compatibility.close, self.compatibility) end
        if self.expression_policy then pcall(self.expression_policy.close, self.expression_policy) end
        if timing then timing:advance(nil, nil, "installation_failed") end
    end
    self:write_startup_receipt(timing, ok and pending_static)
    env.re.on_draw_ui(function()
        local drawn, failure = pcall(self.draw, self)
        if not drawn then self:error("ui", failure) end
    end)
    return self.ready, self.last_error
end

local function write_startup_receipt(self, timing, waiting, late)
    if self.uninstall_pending then return false, "uninstall_pending" end
    local native = self.env.WMPStaticSession
    local keep_initial = self.active_npc_mode == "static" and native and type(native.startup_timing) == "function"
        and type(native.startup_clock_us) ~= "function"
    local next_stage = waiting and "waiting_for_late_catalog" or nil
    if self.options.startup_receipt ~= false and not keep_initial then
        if timing then timing:advance(late and "late_startup_receipt_snapshot" or "startup_receipt_snapshot") end
        local value = self:snapshot(false, true)
        if timing then timing:advance(late and "late_startup_receipt_dump" or "startup_receipt_dump") end
        local ok, failure = write_report(self.env.json.dump_file, "WildsMakeoverProject/Startup.json", value)
        if not ok or failure == false then
            self:error("startup_receipt", ok and "write_failed" or failure)
        else
            self.receipt_failure = nil
        end
        if timing then timing:advance(next_stage, nil, (not ok or failure == false) and "write_failed" or "written") end
    elseif timing then timing:advance(next_stage) end
    if timing then timing:save() end
end

-- 启动快照只用于诊断。即使组件只初始化了一半也要注册排障菜单。
function Main:write_startup_receipt(timing, waiting, late)
    local ok, result, detail = pcall(write_startup_receipt, self, timing, waiting, late)
    if not ok then
        self:error("startup_receipt", result)
        return false, self.receipt_failure.message
    end
    return result, detail
end

function Main:startup_timing_report()
    if self.startup_timing then return self.startup_timing.data end
    local native = self.active_npc_mode == "static" and self.env.WMPStaticSession
    if not native or type(native.startup_timing) ~= "function" then return nil end
    local ok, bytes = pcall(native.startup_timing)
    if ok and type(bytes) == "string" then
        local decoded, value = pcall(self.env.json.load_string, bytes)
        if decoded and type(value) == "table" and value.schema == "wmp.startup-timing.v1" then return value end
    end
end

local function visibility_predicate_report(full)
    if not full then return nil end
    local native = rawget(_G, "wmp_visibility_predicate_v1")
    if type(native) ~= "table" or native.schema ~= "wmp.visibility_predicate.v1"
        or type(native.snapshot) ~= "function" then return { available = false } end
    local ok, value = pcall(native.snapshot)
    if ok and type(value) == "table" then return value end
    return { available = false, reason = "native_report_unavailable" }
end

function Main:snapshot(full, startup)
    local state = self.store and self:skeleton_state()
    return { version = Main.VERSION, ready = self.ready, closed = self.closed, status = self.status,
        uninstall_pending = self.uninstall_pending,
        npc = self.driver and self.driver:report() or nil,
        npc_live_reload = self.live_reload and self.live_reload:report() or nil,
        hunter_live_reload = self.hunters and self.hunters.runtime:live_report() or nil,
        npc_assembly = self.assembly and self.assembly:report(full or startup) or nil,
        outfit_source = self.saved_outfits and {active=self.store.outfit_source,
            selected=self.outfit_sources and self.outfit_sources:requested() or self.store.value.outfit_source,
            switch=self.outfit_sources and self.outfit_sources:report(), saved_status=self.saved_outfits.status,
            cached_at_start=self.saved_outfits.cached_at_start,
            saved_role=self.saved_outfits.snapshot and self.saved_outfits.snapshot.role,
            saved_count=self.saved_outfits.snapshot and #self.saved_outfits.snapshot.rows} or nil,
        personal_face_cache = self.personal_faces and self.personal_faces:report(self.assembly.personal_face_initial)
            or self.assembly and self.assembly.personal_face_initial,
        npc_configuration = full and self.service and { application = "immediate_when_ready",
            saved = copy(self.store.value.npc), pending = copy(self.service.pending),
            pending_revisions = copy(self.service.pending_revisions), revision = self.service.policy.revision } or nil,
        visibility = self.visibility and self.visibility:snapshot(full) or { available = false },
        visibility_predicate = visibility_predicate_report(full),
        hunters = self.hunters and self.hunters:snapshot() or nil,
        npc_skeleton = { available = false, reason = "simple_load" },
        npc_compatibility = self.hunters and self.hunters.pool.compatibility_provider
            and self.hunters.pool.compatibility_provider:snapshot() or nil,
        model_lifetime = { available = false, reason = "simple_load" },
        scene_reclamation = full and self.scene_reclamation and self.scene_reclamation:report() or nil,
        skeleton = self.skeleton and self.skeleton.response or nil, errors = self.errors,
        skeleton_transport = self.skeleton and self.skeleton.transport or nil,
        compatibility = self.compatibility and self.compatibility:snapshot(full == true) or nil,
        expression_policy = self.expression_policy and self.expression_policy:snapshot() or nil,
        performance_configuration = self.performance_configuration,
        startup_timing = (full or startup) and self:startup_timing_report() or nil,
        replacement_migration = self.migration,
        skeleton_configuration = state and { desired = copy(state.desired), confirmed = copy(state.confirmed),
            pending = state.pending, confirmed_current = not state.pending, applying = state.applying,
            last_error = state.last_error, application = "next_natural_load" } or nil }
end

function Main:report()
    if self.closed then return false, "closed" end
    local value = self:snapshot(true)
    local skeleton_ok, skeleton_reason = true, nil
    if self.skeleton then
        local called, response, reason = pcall(self.skeleton.request, self.skeleton, "report")
        skeleton_ok = called and type(response) == "table" and response.ok == true
        skeleton_reason = not called and App.failure_text(response) or reason
            or type(response) == "table" and response.reason or "skeleton_report_failed"
        value.skeleton = called and type(response) == "table" and response or { ok = false, reason = skeleton_reason }
    end
    local hunters_ok, hunters_reason = true, nil
    if self.hunters then
        local called, result, reason = pcall(self.hunters.report, self.hunters)
        hunters_ok = called and result == true
        hunters_reason = reason
        if not called then hunters_reason = App.failure_text(result) end
    end
    local ok, result = write_report(self.env.json.dump_file, "WildsMakeoverProject/Report.json", value)
    if not ok or result == false then return false, "aggregate_report_write_failed" end
    if not hunters_ok then return false, hunters_reason or "hunters_report_write_failed" end
    if not skeleton_ok then return false, skeleton_reason end
    return true
end

function Main:inspect_actor(spec)
    return ActorEvidence.read(self, spec)
end

-- 单个失败不影响其他组件收尾。保留失败操作及参数，避免重放已成功的回调。
function Main:stop_uninstall_item(target, operation, ...)
    local ok, result, reason = pcall(target[operation], target, ...)
    if ok and result ~= false and (result ~= nil or reason == nil) then return end
    self.uninstall_incomplete = true
    local retries = self.uninstall_retries
    retries[#retries+1] = table.pack(target, operation, ...)
    self:error("uninstall_" .. operation, ok and (reason or "shutdown_failed") or result)
end

function Main:stop_for_uninstall()
    if not self.uninstall_pending or self.uninstall_stopping then return false end
    local retries = self.uninstall_retries
    self.uninstall_stopping, self.uninstall_incomplete, self.uninstall_retries = true, false, {}
    if retries then
        for _, item in ipairs(retries) do
            self:stop_uninstall_item(table.unpack(item, 1, item.n))
        end
    else
        -- 先停私有骨骼服务，再由共享监听器撤销尚未完成的重载。
        if self.skeleton and self.skeleton.stop_for_uninstall then
            self:stop_uninstall_item(self.skeleton, "stop_for_uninstall", "uninstall")
        end
        self:stop_uninstall_item(self.hunters, "close", "uninstall")
    end
    self.uninstall_stopping = nil
    if self.uninstall_incomplete then return false end
    return self:begin_uninstall()
end

-- 原生端先锁住本进程，脚本全部收尾后才允许删除文件。
function Main:begin_uninstall()
    if not self.uninstall_pending then return false, "not_pending" end
    if self.uninstall_incomplete or self.uninstall_stopping then return false, "shutdown_incomplete" end
    local native = self.env.WMPStaticSession
    local called, started, reason = pcall(native and native.begin_uninstall)
    if not called or started ~= true then
        self.uninstall_begin_error = App.failure_text(called and (reason or "uninstall_start_failed") or started)
        return false, self.uninstall_begin_error
    end
    self.uninstall_begin_error = nil
    return true
end

local function valid_count(value)
    return type(value) == "number" and math.tointeger(value) and value >= 0
end

-- 仅展开停用后的菜单时读一次快照。百分比本身不能证明清理成功。
function Main:uninstall_progress()
    local native = self.env.WMPStaticSession
    if not native or type(native.uninstall_progress) ~= "function" or type(native.begin_uninstall) ~= "function" then
        return nil, "uninstall_unavailable"
    end
    local called, progress, reason = pcall(native.uninstall_progress)
    if not called or type(progress) ~= "table" then
        return nil, App.failure_text(called and (reason or "uninstall_progress_unavailable") or progress)
    end
    local state, percent = progress.state, progress.percent
    if (state ~= "stopping" and state ~= "cleaning" and state ~= "done" and state ~= "failed")
        or type(percent) ~= "number" or not (percent >= 0 and percent <= 100)
        or not valid_count(progress.files) or not valid_count(progress.folders) or not valid_count(progress.failed)
        or (state == "done" and (percent ~= 100 or progress.failed ~= 0)) then
        return nil, "uninstall_progress_invalid"
    end
    -- 只显示本次失败快照中原生端确认写出的报告，不推算文件名或沿用旧路径。
    local report = progress.report
    if state ~= "failed" or type(report) ~= "string" or not report:match("^[!-~][ -~]*$") then
        report = nil
    end
    return progress, self.uninstall_begin_error, report
end

function Main:request_uninstall()
    if self.uninstall_pending then return true, "uninstall_pending" end
    if self.closed or not self.ready or self.requesting_uninstall then return false, "not_ready" end
    local native = self.env.WMPStaticSession
    if not native or type(native.request_uninstall) ~= "function" or type(native.uninstall_pending) ~= "function"
        or type(native.begin_uninstall) ~= "function" or type(native.uninstall_progress) ~= "function" then
        return false, "uninstall_unavailable"
    end
    self.requesting_uninstall = true
    local called, accepted, reason = pcall(native.request_uninstall)
    self.requesting_uninstall = nil
    if not called or accepted ~= true then
        return false, App.failure_text(called and (reason or "uninstall_request_failed") or accepted)
    end

    -- 接受后本轮不能再启用 WMP，也不能写回设置。
    self.uninstall_pending, self.closed, self.ready, self.status = true, true, false, "uninstall_pending"
    self.store.value.general.enabled = false
    if self.hooks then self.hooks.active = false end
    if self.personal_faces then self.personal_faces.job = nil end
    if self.outfit_sources then self.outfit_sources.job = nil end
    self:stop_for_uninstall()
    return true, self.status
end

function Main:draw()
    if self.closed and not self.uninstall_pending and self.status ~= "initialization_failed" then return end
    if not self.menu then self.menu = self.modules.Menu.new(self.env.sdk) end
    self.menu:draw(self.env.imgui, self)
end

function Main.start(env, options, entry_us)
    env = env or _G
    local native = env.WMPStaticSession
    if native and type(native.uninstall_pending) == "function" and native.uninstall_pending() then
        -- 重载脚本后只恢复进度与重试入口。设置文件可能已删除，不打开配置库或重新挂钩。
        local menu = require("WildsMakeoverProject.Menu").new(env.sdk)
        if env.json and env.json.load_file then
            local path = require("WildsMakeoverProject.Config.SkeletonSettings").PATH
            local ok, value = pcall(env.json.load_file, path)
            if ok and type(value) == "table" and type(value.general) == "table" then
                menu.uninstall_language = value.general.language
            end
        end
        local stopped = setmetatable({env=env, ready=false, closed=true, status="uninstall_pending",
            uninstall_pending=true, uninstall_reloaded=rawget(env,"WildsMakeoverProject") == nil}, Main)
        env.re.on_draw_ui(function() menu:draw(env.imgui, stopped) end)
        return stopped
    end
    assert(rawget(env, "WildsMakeoverProject") == nil, "WildsMakeoverProject already loaded")
    local self = Main.new(env, options)
    env.WildsMakeoverProject = {
        version = Main.VERSION,
        snapshot = function() return self:snapshot() end,
        report = function() return self:report() end,
        inspect_actor = function(spec) return self:inspect_actor(spec) end,
        result_variant_source = function(root, body_id)
            if self.closed or not self.driver then return nil end
            return self.driver:result_variant_source(root, body_id)
        end,
        owns_npc_outfit = function(root, body_id)
            return not self.closed and self.driver and self.driver:owns_outfit(root, body_id)
        end,
        search = function()
            if not self.ready or self.closed then return nil, "not_ready" end
            local ok, err = self.service:search()
            return ok and self.service.rows or nil, err
        end,
        assign = function(id, outfit)
            if not self.ready or self.closed then return false, "not_ready" end
            return self.service:assign(id, outfit)
        end,
        assign_many = function(ids, outfit)
            if not self.ready or self.closed then return false, "not_ready" end
            return self.service:assign_many(ids, outfit)
        end,
        configure = function(section, settings) return self:configure(section, settings) end,
        hunter_lookup = self.hunter_lookup,
        search_hunter = function(id) return self:search_hunter(id) end,
        hunter_search_status = function() return self:hunter_search_status() end,
        assign_hunter = function(id, outfit, name) return self:assign_hunter(id, outfit, name) end,
        assign_hunters = function(ids, outfit, names) return self:assign_hunters(ids, outfit, names) end,
        configure_npc = function(settings)
            if not self.ready or self.closed then return false, "not_ready" end
            return self:configure("npc", settings)
        end,
        configure_skeleton = function(settings)
            if not self.ready or self.closed then return false, "not_ready" end
            return self:configure_skeleton(settings)
        end,
        retry_skeleton = function()
            if not self.ready or self.closed then return false, "not_ready" end
            return self:retry_skeleton()
        end,
    }
    self:install(entry_us)
    return self
end

return Main
