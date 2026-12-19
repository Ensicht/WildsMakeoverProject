local Sks = {}

-- Bind the optional optimization client to the existing policy bridge.
function Sks.factory(bridge)
    local Client = {}
    Client.__index = Client
    local active_client

    -- One main-state SKS mechanism can have one owner. Construction is inert.
    local function new(env, options)
        if options == nil then options = env or {} end
        options = options or {}
        assert(type(options) == "table", "SKS options must be a table")
        assert(options.expression_policy == nil or type(options.expression_policy) == "table"
            and type(options.expression_policy.allow_sks) == "function", "invalid expression_policy")
        local optimization = options.optimization or {}
        return setmetatable({ desired = optimization.enabled ~= false,
            policy = options.expression_policy, face_revision = options.sks_face_revision,
            faces = options.sks_faces, started = false, closed = false }, Client)
    end

    function Client:start()
        if self.closed then return false, "sks_closed" end
        if active_client and active_client ~= self then return false, "sks_already_owned" end
        if self.started then return true end
        local ok, why = bridge.install()
        if not ok then return false, why end
        active_client, self.started = self, true
        bridge.set_npc_policy(self.policy)
        if self.face_revision then bridge.bind_faces(self.face_revision, self.faces) end
        bridge.set_enabled(self.desired)
        return true
    end
    Client.install = Client.start

    function Client:configure(settings)
        if self.closed then return false, "sks_closed" end
        if type(settings) ~= "table" or type(settings.enabled) ~= "boolean" then
            return false, "enabled_boolean_required"
        end
        self.desired = settings.enabled
        if active_client == self then bridge.set_enabled(self.desired) end
        return true
    end

    function Client:set_optimization_enabled(on)
        return self:configure({enabled = on})
    end
    Client.set_enabled = Client.set_optimization_enabled

    function Client:set_npc_policy(provider)
        if self.closed then return false, "sks_closed" end
        assert(provider == nil or type(provider) == "table" and type(provider.allow_sks) == "function",
            "NPC policy needs allow_sks(self, subject)")
        self.policy = provider
        if active_client == self then bridge.set_npc_policy(provider) end
        return true
    end

    function Client:uninstall()
        if active_client == self then bridge.uninstall(); active_client = nil end
        self.started = false
        return true
    end

    function Client:close()
        self:uninstall()
        self.closed = true
        return true
    end

    function Client:snapshot()
        local result = bridge.status()
        result.runtime_source, result.control = "bundled", "switch"
        result.started, result.closed, result.owned = self.started, self.closed, active_client == self
        result.enabled = self.desired
        result.status = self.closed and "closed" or not self.started and "not_started"
            or not self.desired and "optimization_disabled_policy_active"
            or result.sks == "companion_loaded" and (result.policy_active and "working" or "companion_loaded")
            or result.sks == "loaded_without_companion" and "sks_companion_missing" or "waiting_sks_normal"
        return result
    end
    Client.status = Client.snapshot

    return new
end

return Sks
