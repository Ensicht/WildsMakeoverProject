-- Owns only NPC expression bindings; native bones, hides and variants stay stock.
local Expressions = {}
Expressions.__index = Expressions

local function stock_route(self, address, scope, attempted)
    local route = {stock=true,life=scope.life,attempted=attempted}
    self.routes[address] = route
    local ok, unsubscribe = pcall(scope.subscribe_retirement, function()
        if self.routes[address] == route then self.routes[address] = nil end
    end)
    if ok and type(unsubscribe) == 'function' then route.unsubscribe = unsubscribe
    else self.routes[address] = 'stock' end
end

function Expressions.new(options)
    local self = setmetatable({ options = options, scopes = {}, routes = {}, sequence = 0,
        fallback = setmetatable({}, { __mode = 'k' }), current = nil,
        stats = { independent = 0, stock = 0, fallback = 0, retired = 0 }, enabled = true }, Expressions)
    self.native = options.controller(function(token, sample, validating)
        local scope = self.scopes[token]
        if not scope then return end
        return scope.resolve(sample, validating)
    end, function(token)
        local scope = self.scopes[token]
        return scope and (not scope.fallback or self.disable_sks and options.global_face_enabled() == true
            and (not scope.allow_fallback or scope.allow_fallback() == true))
    end, function(token) self:retire(token) end, function(token)
        local scope = self.scopes[token]
        return scope and scope.fallback == true
    end, function(token)
        local scope = self.scopes[token]
        return scope and scope.subscribed == true
    end, function(token, life, receiver)
        local scope = self.scopes[token]
        if scope and scope.review then return scope.review(life, receiver) end
    end)
    local ok, capability = pcall(self.native.snapshot, self.native)
    self.fallback_supported = ok and type(capability) == 'table' and capability.available ~= false
    self:configure(options.settings or {})
    return self
end

function Expressions:configure(settings)
    self.enabled = settings.enabled ~= false
    self.disable_sks = settings.disable_npc_sks == true
    return self.native:configure(settings)
end

function Expressions:prepare(root, data)
    if not self.enabled or not self.disable_sks or not self.fallback_supported
        or type(data) ~= 'table' or data.Enable == false
        or data.BindFace ~= false or self.options.global_face_enabled() ~= true then return data end
    if self.options.allow_fallback then
        local ok, allowed = pcall(self.options.allow_fallback, root)
        if not ok or allowed ~= true then return data end
    end
    local ok, selected = pcall(self.options.select_receiver, root, data)
    if not ok or not selected then return data end
    local output = {}
    for key, value in pairs(data) do output[key] = value end
    output.BindFace, output.BindPart = true, selected
    self.fallback[output] = true
    self.stats.fallback = self.stats.fallback + 1
    return output
end

function Expressions:bind(address)
    local context = self.current
    if not self.enabled or not context then self.stats.stock = self.stats.stock + 1; return 'stock' end
    -- A receiver already handed to stock cannot also acquire an independent writer.
    local route = self.routes[address]
    if route == 'stock' then return 'stock' end
    -- This adapter may reject BEFORE binding. No animated write has occurred.
    local ok, scope = pcall(self.options.create_scope, context.root, context.data, address, context.scope)
    if not ok or not scope or type(scope.subscribe_retirement) ~= 'function' then
        if type(route) == 'table' and route.unsubscribe then pcall(route.unsubscribe)
        elseif route then self.native:close(route); self:retire(route) end
        self.routes[address] = 'stock'
        self.stats.stock = self.stats.stock + 1
        if not ok then self.last_error = tostring(scope):sub(1,240) end
        return 'stock'
    end
    if route then
        if type(route) == 'table' and route.stock then
            if route.life == scope.life then return route.attempted and true or 'stock' end
            if route.unsubscribe then pcall(route.unsubscribe) end
        else
            local previous = self.scopes[route]
            if previous and previous.life == scope.life then return true end
            self.native:close(route); self:retire(route)
        end
    end
    self.sequence = self.sequence + 1
    local token = self.sequence
    scope.fallback, scope.address = self.fallback[context.data] == true, address
    self.scopes[token] = scope
    context.token = token
    local subscribed, unsubscribe = pcall(scope.subscribe_retirement, function()
        scope.expired = true
        self.native:close(token)
        self:retire(token)
    end)
    if not subscribed or type(unsubscribe) ~= 'function' or scope.expired then
        self.scopes[token] = nil
        if subscribed and type(unsubscribe) == 'function' then pcall(unsubscribe) end
        self.stats.stock = self.stats.stock + 1
        return 'stock'
    end
    scope.subscribed, scope.unsubscribe = true, unsubscribe
    local accepted, reason, stock_attempted = self.native:bind(address, token)
    if not accepted then
        if self.native.close then self.native:close(token) end
        self:retire(token)
        stock_route(self, address, scope, stock_attempted == true)
        self.stats.stock = self.stats.stock + 1
        self.last_error = reason
        -- An attempted original native bind, including an exception, must not replay.
        return stock_attempted and true or 'stock'
    end
    self.stats.independent = self.stats.independent + 1
    self.routes[address] = token
    context.bound, context.token = true, token
    return true
end

function Expressions:call(original, root, data, scope, ...)
    local previous = self.current
    local context = { root = root, data = data, scope = scope }
    self.current = context
    local result = table.pack(pcall(original, root, data, ...))
    self.current = previous
    self.last_bound = context.bound == true
    if not result[1] then
        if context.token then self.native:close(context.token); self:retire(context.token) end
        error(result[2], 0)
    end
    return table.unpack(result, 2, result.n)
end

function Expressions:update()
    self.native:update() -- Also drains explicit failed-restoration work while disabled.
end

function Expressions:retire(token)
    local scope = self.scopes[token]
    if scope then
        if self.routes[scope.address] == token then self.routes[scope.address] = nil end
        self.scopes[token] = nil
        if scope.unsubscribe then
            local unsubscribe = scope.unsubscribe
            scope.unsubscribe = nil
            pcall(unsubscribe)
        end
        self.stats.retired = self.stats.retired + 1
    end
end

function Expressions:snapshot()
    local result = self.native:snapshot()
    for key, value in pairs(self.stats) do result[key] = value end
    result.enabled, result.disable_npc_sks = self.enabled, self.disable_sks
    result.last_error = self.last_error or result.last_error
    if self.options.context_status then
        local ok, context = pcall(self.options.context_status)
        if ok then result.context = context end
    end
    return result
end

function Expressions:close()
    self.enabled, self.current = false, nil
    local result = self.native:close()
    for token in pairs(self.scopes) do self:retire(token) end
    for _, route in pairs(self.routes) do
        if type(route) == 'table' and route.unsubscribe then pcall(route.unsubscribe) end
    end
    self.routes = {}
    return result
end

return Expressions
