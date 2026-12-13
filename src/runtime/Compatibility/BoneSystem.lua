local M = {}

local Client = {}
Client.__index = Client

function M.new(env, options)
    options = options or {}
    return setmetatable({ env = env or _G, options = options, enabled = options.enabled ~= false,
        state = { status = "disabled", message = "not_started", active = false }, closed = false }, Client)
end

function Client:_request(op)
    local request = self.options.private_request
    if type(request) ~= "function" and self.options.skeleton then
        request = function(operation)
            local bridge = self.options.skeleton
            local enabled = operation ~= "stop" and self.enabled
            local response, reason = bridge:request("compatibility", {
                operation = operation, enabled = enabled, bonesystem_optimization_enabled = enabled,
            })
            assert(type(response) == "table", reason or "private_bridge_response_missing")
            local compatibility = response.compatibility
                or (type(response.host) == "table" and response.host.compatibility)
            local state = type(compatibility) == "table" and compatibility.bonesystem
            assert(type(state) == "table", "bonesystem_private_snapshot_missing")
            if response.ok ~= true and (state.status == "working" or state.status == "disabled") then
                error("private_bridge_rejected_without_failure_snapshot: " .. tostring(response.reason))
            end
            return state
        end
    end
    if type(request) ~= "function" then
        self.state = { status = "unavailable", message = "private_bridge_required", active = false }
        return false, self.state.message
    end
    -- Supplied fixed bridge must lock/reacquire the actual private state every call.
    local ok, s = pcall(request, op, { enabled = self.enabled })
    if not ok or type(s) ~= "table" or type(s.status) ~= "string"
        or type(s.message) ~= "string" or type(s.active) ~= "boolean" then
        self.state = { status = "outcome_unknown", message = tostring(s), activity_unknown = true,
            active = self.state.active }
        return false, self.state.message
    end
    self.state = s
    local accepted = s.status == "working" or s.status == "disabled" or s.status == "patch_not_installed"
        or s.control == "read_only"
    return accepted, s.message
end

function Client:start(settings)
    if self.closed then return false, "bonesystem_closed" end
    if settings ~= nil then return self:configure(settings) end
    return self:_request(self.enabled and "start" or "stop")
end
function Client:configure(settings)
    if self.closed then return false, "bonesystem_closed" end
    if type(settings) ~= "table" or type(settings.enabled) ~= "boolean" then
        return false, "enabled_boolean_required"
    end
    self.enabled = settings.enabled
    return self:_request(self.enabled and "start" or "stop")
end
function Client:close()
    if self.closed then return true, self.state.message end
    self.enabled = false
    -- 卸载时私有桥已先行收尾。不要再往已停用的状态写入一条停止命令。
    local private = self.options.skeleton
    if private and private.uninstall_retired and not self.options.private_request then
        self.closed = true
        return true, "private_host_retired"
    end
    local ok, reason = self:_request("stop")
    if ok then self.closed = true end
    return ok, reason
end
function Client:snapshot(refresh)
    if not self.closed and refresh == true then self:_request("snapshot") end
    local s = {}
    for key, value in pairs(self.state) do s[key] = value end
    if s.control ~= "read_only" then s.enabled = self.enabled end
    s.closed = self.closed
    if s.control ~= "read_only" and s.status ~= "patch_not_installed" and not s.activity_unknown
        and (s.status == "working" or s.status == "disabled") then s.control = "switch" end
    s.observation = "last_private_receipt"
    return s
end


-- The host observes the standalone patch in its own Lua state. It only runs the
-- optional bundled provider through the fixed bootstrap path below.
local STANDALONE = "reframework/autorun/BoneSystemLookupFix.lua"
local STANDALONE_GUARD = "reframework/autorun/LifetimeGuard.lua"
local PATCH = "reframework/autorun/WMPOptimizationPatches/BoneSystem/Provider.lua"

local function state(status, message)
    return {status = status, message = message, active = false}
end

function M.private_callback(env, api)
    local loader = env.loadfile
    local available, load_error = loader(PATCH)
    local provider
    if available then
        local ok, module = pcall(available)
        if ok and type(module) == "table" and module.schema == "wmp.bonesystem.provider.v1"
            and type(module.open) == "function" then
            local opened, instance = pcall(module.open, env, api)
            if opened and type(instance) == "table" and type(instance.snapshot) == "function"
                and type(instance.set_enabled) == "function" then provider = instance end
        end
        if not provider then load_error = "bonesystem_provider_invalid" end
    end
    -- Installed scripts are fixed for the lifetime of this private VM. A present
    -- standalone entry gets priority even when REF dispatches the WMP entry first.
    local independent_present = loader(STANDALONE) ~= nil
    local standalone_guard_present = loader(STANDALONE_GUARD) ~= nil

    local function dispatch(settings)
        local op = type(settings) == "table" and (settings.operation or "configure")
        local configure = op == "start" or op == "configure"
        if not configure and op ~= "snapshot" and op ~= "stop" and op ~= "close" then
            return false, state("unavailable", "unknown_compatibility_operation")
        end
        if configure and ((settings.enabled ~= nil and type(settings.enabled) ~= "boolean")
            or (settings.bonesystem_optimization_enabled ~= nil and type(settings.bonesystem_optimization_enabled) ~= "boolean")) then
            return false, state("unavailable", "compatibility_settings_required")
        end

        local external = rawget(env, "__BoneSystemLookupFix")
        if independent_present or standalone_guard_present or external then
            if provider and provider:snapshot().active then
                local restored, receipt = provider:set_enabled(false)
                if not restored then return false, receipt end
            end
            local observed, receipt = false, nil
            if type(external) == "table" and type(external.snapshot) == "function" then
                observed, receipt = pcall(external.snapshot)
            end
            -- 查表补丁与主包共用同一安装路径。以这次私有状态中仍持有的
            -- 查表函数为准，单独发现入口文件不能证明已经生效。
            local known = observed and type(receipt) == "table" and type(receipt.installed) == "boolean"
            local active = known and receipt.installed or false
            local status = active and "lookup_working" or known and "lookup_inactive" or "lookup_unverified"
            local result = state(status, status)
            result.active, result.external_active = active, active
            result.activity_unknown, result.control = not known, "read_only"
            result.runtime_source = standalone_guard_present and not independent_present
                and "standalone" or "bundled"
            if result.external_active then
                result.skipped_calls = receipt.skipped_calls
                result.other_cells_unchanged = receipt.other_cells_unchanged
                result.original_cell_connected = receipt.original_cell_connected
                result.restored = receipt.restored
            end
            return true, result
        end
        if not provider then
            if available then return false, state("unavailable", load_error) end
            return true, state("patch_not_installed", "bonesystem_provider_missing")
        end
        if op == "snapshot" then return true, provider:snapshot() end
        return provider:set_enabled(configure and settings.enabled ~= false
            and settings.bonesystem_optimization_enabled ~= false)
    end

    return function(settings)
        local ok, result = dispatch(settings)
        return ok, result.message, {bonesystem = result}
    end
end

return M
