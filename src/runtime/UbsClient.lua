-- The WMP-specific instance repair runs in the REFramework state.
local prefix = "WildsMakeoverProject."
local Storage = require(prefix .. "Config.FileStorage")
local Host = require(prefix .. "SkeletonHost")
local Rules = require(prefix .. "ReplacementRules")
local Paths = require(prefix .. "SkeletonBridge")
local Ubs = require(prefix .. "UbsSkeleton")

local Client = {}
Client.__index = Client
Client.allow_degraded_startup = true
Client.detached_hair = true
Client.handles_lbs = true

function Client.new(env, initial)
    local installed = env.WMPStaticSession and env.WMPStaticSession.skeleton_installed
    if installed and installed("ubs") == false then
        return require("WildsMakeoverProject.OptionalSkeleton").new("ubs")
    end
    return setmetatable({ env = env, initial = initial, ready = false, busy = false }, Client)
end

function Client:start(startup_paths)
    local env = self.env
    local scope = setmetatable({}, { __index = env })
    scope._G = scope
    local storage = Storage.new(env)
    if self.initial then
        local load = storage.load
        storage.load = function(path)
            if path == Host.SETTINGS_PATH then return self.initial end
            return load(path)
        end
    end
    local host = Host.new(scope, storage, nil, Rules.disabled_npcs)
    local started, reason = host.startup()
    if not started then return nil, reason end

    local runtime = host.environment()
    local script, load_error = loadfile("reframework/autorun/WildsMakeoverProject/Skeleton.lua", "t", runtime)
    if not script then return nil, load_error end
    self.scope = scope
    self.api = Ubs.new(scope)
    local scan = {}
    local native = env.WMPStaticSession
    self.api.packed_foot_mesh = native and native.packed_foot_mesh
    Paths.run_skeleton_startup(runtime, function() script(self.api) end,
        scan, startup_paths, native and native.scan_startup_paths)
    if type(scope.WMPSkeleton) ~= "table" then return nil, "wmp_instance_repair_not_started" end
    self.host, self.scan = host, scan
    self.initial = nil
    return host
end

function Client:dependency_issue()
    return self.api and self.api.dependency_issue()
end

function Client:has_scene_references()
    local runtime = self.scope and rawget(self.scope, "WMPSkeleton")
    if not runtime then return self.api ~= nil end
    return runtime.has_scene_references()
end

function Client:retire_loading_scene(window)
    if self.busy then return false end
    local runtime = self.scope and rawget(self.scope, "WMPSkeleton")
    if not runtime then return self.api == nil end
    return runtime.retire_loading_scene(window)
end

function Client:stop_for_uninstall()
    self.closed, self.ready = true, false
    -- 两个入口分别确认。一个失败时仍需停用另一个，重试不重复已成功的操作。
    local function stop(target)
        if not target then return true end
        local ok, result, reason = pcall(target.stop_for_uninstall)
        return ok and result ~= false and (result ~= nil or reason == nil)
    end
    local runtime = self.scope and rawget(self.scope, "WMPSkeleton")
    self.runtime_stopped = self.runtime_stopped or stop(runtime)
    self.api_stopped = self.api_stopped or stop(self.api)
    if not self.runtime_stopped or not self.api_stopped then return false, "ubs_shutdown_failed" end
    return true
end

function Client:request(operation, settings, startup_paths)
    if self.closed then return nil, "uninstall_pending" end
    if self.busy then return nil, "skeleton_busy" end
    self.busy = true
    local called, response = pcall(function()
        local host, reason = self.host, nil
        if not host then host, reason = self:start(startup_paths) end
        if not host then return { ok = false, reason = tostring(reason) } end

        local ok, detail, report, npc_reload = true, "ready", nil, nil
        if operation == "status" then
            if settings ~= nil then ok, detail = host.install_identity(settings) end
        elseif operation == "configure" then
            ok, detail = host.apply(settings)
        elseif operation == "admission" then
            ok, detail = host.admission(settings)
        elseif operation == "performance" then
            ok, detail = host.performance(settings)
        elseif operation == "npc_reload" or operation == "npc_reload_status" or operation == "npc_reload_cancel" then
            ok, detail, npc_reload = host[operation](settings)
        elseif operation == "report" then
            ok, detail, report = host.report()
        else
            ok, detail = false, "unknown_operation"
        end

        local status = host.status()
        status.startup = self.scan
        local backend = self.api.snapshot()
        return { ok = ok, reason = detail or "applied", host = status,
            settings = host.snapshot(), report = report, backend = backend, npc_reload = npc_reload }
    end)
    self.busy = false
    if not called then
        self.last_error = tostring(response)
        return nil, self.last_error
    end
    self.response, self.ready = response, response.host and response.host.started == true
    self.last_error = not response.ok and tostring(response.reason) or nil
    return response, self.last_error
end

return Client
