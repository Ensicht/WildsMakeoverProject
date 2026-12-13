local Guard = {}
Guard.__index = Guard
local ROOT = "WildsMakeoverProject/Compatibility/"
local serial = 0

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, field in pairs(value) do result[key] = copy(field) end
    return result
end

function Guard.new(env, options)
    env = env or _G
    options = options or {}
    serial = serial + 1
    local self = setmetatable({ env = env, desired = options.enabled ~= false, closed = false, sequence = 0,
        session = tostring(os.time()) .. ":" .. serial .. ":" .. tostring({}), commands = {},
        state = { status = "not_started", message = "native_not_observed", active = false,
            requested_enabled = false, restart_required = false, unloaded = false, activity_unknown = true } }, Guard)
    -- 随包保护器自行启动。WMP 只读取同一进程的运行数据，不重复安装或关闭它。
    local session = env.WMPStaticSession
    if session and type(session.lifetimeguard_status) == "function" then
        self.independent_probe = session.lifetimeguard_status
        self:_snapshot_independent()
        if self.state.runtime_source == "bundled" then return self end
    end
    -- 旧整合版只使用 REF 已经注册的完整命令组。
    local registered = session and session.bindings
    if registered and type(registered.wmp_lifetimeguard_start) == "function"
        and type(registered.wmp_lifetimeguard_close) == "function"
        and type(registered.wmp_lifetimeguard_snapshot) == "function" then
        self.commands = {start = registered.wmp_lifetimeguard_start, close = registered.wmp_lifetimeguard_close,
            snapshot = registered.wmp_lifetimeguard_snapshot}
    else
        self.observe_only = true
        if not self.independent_checked then self:_snapshot_independent() end
    end
    return self
end

function Guard:_request(name)
    if self.busy then return false, "lifetimeguard_busy" end
    if self.observe_only then
        return self.state.runtime_source == "bundled", self.state.message
    end
    self.busy, self.sequence = true, self.sequence + 1
    local id = self.session .. ":" .. self.sequence
    local ok, result = pcall(function()
        -- REF IO is already data-relative.
        local file = assert(self.env.io.open(ROOT .. "LifetimeGuard.request", "wb"))
        local written, err = file:write(id)
        local closed, close_err = file:close()
        assert(written and closed, err or close_err or "request_write_failed")
        self.commands[name]()
        local r = self.env.json.load_file(ROOT .. "LifetimeGuard.response.json")
        assert(type(r) == "table" and r.id == id and r.schema == 1
            and r.provider == "wmp_lifetimeguard" and type(r.status) == "string"
            and type(r.message) == "string" and type(r.active) == "boolean"
            and type(r.restart_required) == "boolean" and type(r.requested_enabled) == "boolean",
            "provider_receipt_invalid")
        assert(r.runtime == nil or type(r.runtime) == "table", "provider_runtime_invalid")
        if name ~= "snapshot" then assert(r.requested_enabled == self.desired, "provider_desired_mismatch") end
        return r
    end)
    self.busy = false
    if not ok then
        -- Dispatch may have succeeded. Never infer disabled or auto-replay it.
        self.state = { status = "outcome_unknown", message = tostring(result), active = self.state.active,
            requested_enabled = self.desired, restart_required = true, unloaded = false, activity_unknown = true }
        return false, self.state.message
    end
    self.state = copy(result)
    return result.status ~= "unavailable" and result.status ~= "blocked"
        and result.status ~= "incompatible" and result.status ~= "failed"
        and result.status ~= "restart_required", result.message
end

function Guard:start(settings)
    if self.closed then return false, "lifetimeguard_closed" end
    if settings ~= nil then return self:configure(settings) end
    return self:_request(self.desired and "start" or "close")
end

function Guard:configure(settings)
    if self.closed then return false, "lifetimeguard_closed" end
    if type(settings) ~= "table" or type(settings.enabled) ~= "boolean" then
        return false, "enabled_boolean_required"
    end
    self.desired = settings.enabled
    return self:_request(self.desired and "start" or "close")
end

function Guard:close()
    if not self.closed then
        self.desired = false
        self:_request("close")
        self.closed = true
    end
    return self.state.status == "disabled" or self.state.runtime_source == "bundled", self.state.message
end

-- 状态由原生回执决定。文件存在、模块已加载和各层确已安装是三件事。
local function protection(r)
    if not r.loaded then return "not_loaded", false end
    if not r.available then return "loaded_unverified", false, true end
    if r.lifecycle_available == false then return "lifecycle_unavailable", false end
    if r.file_state == 0 then return "waiting_for_factory", false end
    if r.file_state == 2 then return "installing", false end
    if type(r.file_state) ~= "number" or r.lifecycle_available ~= true then
        return "loaded_unverified", false, true
    end
    if r.file_state ~= 1 then return "guard_failed", false end
    if r.retry_state == 2 then return "guard_file_and_retry", true end
    if r.retry_state == nil then return "guard_file", true end
    return "guard_retry_pending", true
end

function Guard:_snapshot_independent()
    self.independent_checked = true
    if not self.independent_probe then
        local session = self.env.WMPStaticSession
        local fn = session and session.lifetimeguard_status
        self.independent_probe = type(fn) == "function" and fn or false
    end
    local okay, result = false, nil
    if self.independent_probe then okay, result = pcall(self.independent_probe) end
    if okay and type(result) == "table" and type(result.loaded) == "boolean"
        and type(result.available) == "boolean" then
        self.observe_only = true
        local status, active, unknown = protection(result)
        self.state = {status=status, message=status, active=active,
            runtime_source="bundled", external_present=true, external_loaded=result.loaded,
            activity_unknown=unknown == true, control="read_only", runtime=result}
        return
    end
    -- Keep platform-specific loader strings out of both ImGui and JSON.
    local code = not self.independent_probe and "guard_probe_unavailable"
        or not okay and "guard_probe_failed" or result == nil and "guard_provider_not_detected"
        or "guard_reply_invalid"
    self.state = {status = "unavailable", message = code, active = false,
        requested_enabled = self.desired, restart_required = false, activity_unknown = true}
end

function Guard:snapshot(refresh)
    -- Menu snapshots are pure reads. Explicit refresh is opt-in, never a frame poll.
    if refresh == true and not self.closed then
        if self.observe_only then self:_snapshot_independent()
        else self:_request("snapshot") end
    end
    local result = copy(self.state)
    result.closed = self.closed
    if self.observe_only then
        result.control = "read_only"
        result.requested_enabled = nil
    else
        result.control, result.desired_enabled = "switch", self.desired
    end
    result.observation = self.observe_only
        and "last_native_observation" or "last_native_receipt"
    return result
end

return Guard
