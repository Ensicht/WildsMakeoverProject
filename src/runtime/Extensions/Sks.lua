-- 场景订阅只使用公开入口。两种加载顺序各登记一次，没有逐帧探测。
local Client = {}
Client.__index = Client

function Client.new(env, options, publish, claim)
    return setmetatable({ env = env, options = options, claim = claim,
        enabled = true, publish = publish }, Client)
end

local function clear(client)
    if client.publish then pcall(client.publish) end
end

local function cancel_wait(client)
    local pending = rawget(client.env, "ShapeKeySystemAPI_pending")
    if type(pending) == "table" and client.pending then
        for i = #pending, 1, -1 do
            if pending[i] == client.pending then table.remove(pending, i) end
        end
    end
    client.pending = nil
end

local function disconnect(client)
    cancel_wait(client)
    local lease = client.lease
    client.lease, client.token = nil, nil
    if lease then pcall(lease.close) end
    clear(client)
end

local function wait(client)
    if client.pending then return end
    local pending = rawget(client.env, "ShapeKeySystemAPI_pending")
    if pending == nil then
        pending = {}
        rawset(client.env, "ShapeKeySystemAPI_pending", pending)
    end
    if type(pending) ~= "table" then return end
    local function ready(api)
        if client.pending ~= ready then return end
        client.pending = nil
        client:attach(api)
    end
    client.pending = ready
    pending[#pending + 1] = ready
end

function Client:attach(api)
    if self.lease or not self.started or not self.enabled then return end
    if not api then return wait(self) end
    if type(api) ~= "table" or type(api.subscribe_scene) ~= "function" then return end
    local token, policy = {}, self.options.expression_policy
    self.token = token
    local function valid() return self.token == token end
    local callbacks = {
        coordinate = self.options.coordinate_sks_loading == true,
        revision = function()
            if valid() then return self.options.sks_face_revision() end
        end,
        faces = function()
            if valid() then return self.options.sks_faces() end
        end,
        context = function(stable, kind)
            if valid() then policy:game_context(stable, kind) end
        end,
        expression = function(face)
            if valid() then return policy:native_sks_mode(face, true) end
        end,
        receivers = self.publish and function(face, meshes)
            if valid() then self.publish(face, meshes) end
        end,
        closed = function()
            if not valid() then return end
            self.lease, self.token = nil, nil
            clear(self)
            if self.enabled and self.started then wait(self) end
        end,
    }
    local ok, lease = pcall(api.subscribe_scene, token, callbacks)
    if ok and valid() and type(lease) == "table" and type(lease.close) == "function"
        and type(lease.status) == "function" then
        self.lease = lease
    else
        self.token = nil
        if ok and type(lease) == "table" then pcall(lease.close) end
        clear(self)
    end
end

function Client:start()
    if self.closed then return false, "sks_closed" end
    if not self.claim(self, true) then return false, "sks_already_owned" end
    self.started = true
    self:attach(rawget(self.env, "ShapeKeySystemAPI"))
    return true
end

function Client:configure(settings)
    if self.closed then return false, "sks_closed" end
    local active = settings.enabled == true
    if self.enabled ~= active then
        self.enabled = active
        if not active then disconnect(self)
        elseif self.started then self:attach(rawget(self.env, "ShapeKeySystemAPI")) end
    end
    return true
end

function Client:close()
    if self.closed then return true end
    self.closed = true
    if self.started then
        self.started = false
        disconnect(self)
        self.claim(self, false)
    end
    return true
end

function Client:snapshot()
    local result = { control = "read_only", runtime_source = "scene_api" }
    if self.closed then result.status = "closed"
    elseif not self.enabled then result.status = "disabled"
    elseif not self.started then result.status = "not_started"
    elseif not rawget(self.env, "ShapeKeySystemAPI") then result.status = "waiting_sks_normal"
    else
        result.status = "sks_not_connected"
        if self.lease then
            local ok, data = pcall(self.lease.status)
            if ok and type(data) == "table" then
                result.actors = data.actors == true
                result.expression = data.expression == true and not (data.failed and data.failed.context)
                result.receivers = data.receivers == true and self.publish ~= nil
                result.lifetime = data.lifetime == true and self.lease.lifetime ~= nil
                result.status = result.actors and result.expression and result.receivers
                    and result.lifetime and "working" or "sks_partial"
            end
        end
    end
    return result
end

return Client
