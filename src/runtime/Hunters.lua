local Factory = require("WildsMakeoverProject.Remote.Factory")
local SharedPool = require("WildsMakeoverProject.SharedPool")
local Hunters = {}
Hunters.__index = Hunters
local report_path = "WildsMakeoverProject/HuntersReport.json"
local legacy_report_path = "RemoteHunterOutfits_Report.json"
local required = { "sdk", "re", "fs", "json", "thread", "imgui", "ValueType" }

function Hunters.build_environment(source, store, pool)
    assert(type(source) == "table", "hunter environment source missing")
    assert(type(store) == "table" and type(store.hunter_store) == "table", "hunter settings store missing")
    local env = { settings_store = store.hunter_store, draw_ui = false, shared_pool = pool, session_face = true }
    for _, key in ipairs(required) do
        env[key] = assert(source[key], "hunter environment missing " .. key)
    end
    for _, key in ipairs({ "now", "seed", "log" }) do env[key] = source[key] end
    return env
end

local function diagnostics_modules()
    return {
        Providers = require("GameModDebug_Adapters.Providers"),
        HunterEvidence = require("GameModDebug_Core.HunterEvidence"),
        HunterRender = require("GameModDebug_Core.HunterRenderEvidence"),
    }
end

function Hunters:record_error(stage, message)
    local entry = { stage = stage, message = tostring(message):sub(1, 512) }
    self.last_error = entry
    if #self.errors < 16 then self.errors[#self.errors + 1] = entry end
end

function Hunters.new(env, options)
    options = options or {}
    local self = setmetatable({ errors = {}, attempted = false, installed = false, closed = false,
        diagnostic_options = options.diagnostics }, Hunters)
    self:set_listener(options.on_scene, options.on_reset)
    local private = {}
    for key, value in pairs(env) do private[key] = value end
    assert(type(private.settings_store) == "table", "hunter settings store missing")
    private.draw_ui = false
    local original_re = assert(private.re, "hunter re API missing")
    private.re = setmetatable({}, { __index = original_re })
    private.re.on_pre_application_entry = function(name, callback)
        original_re.on_pre_application_entry(name, function(...)
            callback(...)
            if self.pending_work and not self.closed and self.work then
                local ok, pending = pcall(self.work)
                self.pending_work = ok and pending == true
                if not ok then self:record_error("npc_explicit_work", pending) end
            end
        end)
    end
    if type(original_re.on_script_reset) == "function" then
        private.re.on_script_reset = function(callback)
            assert(self.native_cleanup == nil, "duplicate hunter reset callback")
            self.native_cleanup = callback
            original_re.on_script_reset(function() self:close("script_reset") end)
        end
    end
    local runtime = Factory.new(private, options.native_override)
    self.runtime = runtime
    self.scene_generation = runtime.selection.generation
    self.pool = env.shared_pool or SharedPool.new(runtime.modules.Selection, options.pool_seed or private.seed)

    -- Observe the original handler's committed generation, never another Hook or poll.
    local scene_event = runtime.scene_event
    runtime.scene_event = function(instance, kind, label)
        local before = instance.selection.generation
        local loading = instance.event_loading or instance.wait_fade
        local result = table.pack(scene_event(instance, kind, label))
        local generation = instance.selection.generation
        if generation ~= before and generation > self.scene_generation then
            self.scene_generation = generation
            if not self.closed and self.on_scene then
                local ok, err = pcall(self.on_scene, generation, kind, label)
                if not ok then self:record_error("scene_listener", err) end
            end
        end
        if loading and not instance.event_loading and not instance.wait_fade and not self.closed and self.on_settled then
            local ok, err = pcall(self.on_settled)
            if not ok then self:record_error("scene_settled_listener", err) end
        end
        return table.unpack(result, 1, result.n)
    end

    -- The frozen diagnostic adapter still intercepts the old report name. Alias
    -- only its in-memory capture; ordinary reports keep their generated path.
    local report = runtime.report
    runtime.report = function(instance, ...)
        if not self.capturing then return report(instance, ...) end
        local previous = instance.env.json
        instance.env.json = setmetatable({ dump_file = function(path, value, ...)
            if path == report_path then path = legacy_report_path end
            return previous.dump_file(path, value, ...)
        end }, { __index = previous })
        local result = table.pack(pcall(report, instance, ...))
        instance.env.json = previous
        if not result[1] then error(result[2], 0) end
        return table.unpack(result, 2, result.n)
    end
    return self
end

function Hunters:set_listener(on_scene, on_reset, on_settled)
    assert(not self.closed, "hunters already closed")
    assert(on_scene == nil or type(on_scene) == "function", "on_scene must be a function")
    assert(on_reset == nil or type(on_reset) == "function", "on_reset must be a function")
    assert(on_settled == nil or type(on_settled) == "function", "on_settled must be a function")
    self.on_scene, self.on_reset, self.on_settled = on_scene, on_reset, on_settled
    return self
end

function Hunters:set_work(callback)
    assert(type(callback) == "function", "work callback required")
    self.work = callback
end

function Hunters:wake()
    if not self.closed then self.pending_work = true end
end

function Hunters:snapshot()
    local r = self.runtime
    return {
        available = not self.closed, version = r.VERSION, ready = r.ready and not self.closed,
        generation = r.selection.generation, event_loading = r.event_loading,
        wait_fade = r.wait_fade, faulted = r.driver.faulted,
        catalog_dirty = r.catalog_dirty, natural_events_only = r.natural_events_only,
        stats = r.stats, driver_stats = r.driver.stats,
        selection_stats = r.selection.stats,
        conversion_stats = r.state.appearance and r.state.appearance.stats,
        pending_work = self.pending_work == true, last_error = self.last_error,
    }
end

function Hunters:capture_report(parameters)
    if self.closed then return nil, "hunters_closed" end
    if not self.diagnostics then return nil, "diagnostics_unavailable" end
    if self.capturing then return nil, "rho_report_busy" end
    self.capturing = true
    local env, original = self.runtime.env, self.runtime.env.json
    local result = table.pack(pcall(self.diagnostics.HunterEvidence.capture_runtime,
        self.runtime, self.diagnostics.HunterRender, parameters))
    env.json, self.capturing = original, false
    if self.closed then return nil, "hunters_closed" end
    if not result[1] then
        self:record_error("capture_report", result[2])
        return nil, "rho_report_failed"
    end
    return table.unpack(result, 2, result.n)
end

function Hunters:bind_provider()
    if not self.installed or self.closed then return false, "hunters_not_installed" end
    if self.provider_attempted then return false, "provider_already_attempted" end
    self.provider_attempted = true
    if self.diagnostic_options == false then return false, "disabled" end
    local ok, err = pcall(function()
        local d = self.diagnostic_options or diagnostics_modules()
        assert(type(d.HunterEvidence.capture_runtime) == "function"
            and type(d.Providers.rho) == "function",
            "incomplete hunter diagnostics")
        self.diagnostics = d
        d.Providers.rho(function() return self:snapshot() end, {
            capture_report = function(parameters) return self:capture_report(parameters) end,
        })
    end)
    if not ok then
        self.diagnostics = nil
        self:record_error("provider_binding", err)
        return false, "diagnostics_unavailable"
    end
    return true
end

function Hunters:install()
    assert(not self.attempted and not self.closed, "hunter installation already attempted or closed")
    self.attempted = true
    self.runtime:install()
    self.installed = true
    self:bind_provider()
    return self
end

function Hunters:draw()
    if self.closed then return false, "hunters_closed" end
    return self.runtime:guard("ui", function() self.runtime:draw() end)
end

function Hunters:report()
    if self.closed then return false, "hunters_closed" end
    return self.runtime:report()
end

-- 已关闭的实例只允许显式重试上次失败的卸载回调。
function Hunters:close(reason)
    local uninstall = reason == "uninstall"
    local retry = uninstall and self.uninstall_retries
    if self.closed and not retry then return false, "hunters_closed" end
    if self.attempted and not self.native_cleanup and not uninstall then
        return false, "runtime_reset_callback_unavailable"
    end
    self.closed = true
    self.pending_work, self.work = false, nil
    local cleanup, reset = self.native_cleanup, self.on_reset
    self.native_cleanup, self.on_scene, self.on_reset, self.on_settled = nil, nil, nil, nil
    if uninstall then
        local pending = retry or {runtime_stop=true, runtime_cleanup=cleanup, reset_listener=reset}
        self.uninstall_retries = nil
        local function finish(name, operation, ...)
            if not pending[name] then return end
            local ok, result, failure = pcall(operation, ...)
            if ok and result ~= false and (result ~= nil or failure == nil) then
                pending[name] = nil
            else
                self:record_error(name, ok and (failure or "shutdown_failed") or result)
            end
        end
        finish("runtime_stop", self.runtime.stop_for_uninstall, self.runtime)
        finish("runtime_cleanup", pending.runtime_cleanup)
        finish("reset_listener", pending.reset_listener, reason, self.runtime.selection.generation)
        if next(pending) then
            self.uninstall_retries = pending
            return false, "runtime_cleanup_failed"
        end
        return true
    end
    local ok, err = true, nil
    if cleanup then ok, err = pcall(cleanup) end
    if not ok then self:record_error("runtime_cleanup", err) end
    if reset then
        local called, failure = pcall(reset, reason or "owner_cleanup", self.runtime.selection.generation)
        if not called then self:record_error("reset_listener", failure) end
    end
    if not ok then return false, "runtime_cleanup_failed" end
    return true
end

return Hunters
