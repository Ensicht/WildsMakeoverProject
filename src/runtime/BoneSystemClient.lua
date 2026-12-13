local Client = {}
Client.__index = Client

function Client.new(env)
    local installed = env.WMPStaticSession and env.WMPStaticSession.skeleton_installed
    if installed and installed("bonesystem") == false then
        return require("WildsMakeoverProject.OptionalSkeleton").new("bonesystem")
    end
    return setmetatable({ env = env, sequence = 0, busy = false, ready = false,
        session = tostring(os.time()) .. ":" .. tostring({}), last_error = nil }, Client)
end

function Client:stop_for_uninstall()
    if self.uninstall_retired then return true end
    self.closed, self.ready = true, false
    -- 禁止新命令后，仍需允许重试唤醒已有的私有宿主。不再写入命令或回执。
    if self.loader then
        local ok, result, reason = pcall(self.loader)
        if not ok or result == false or (result == nil and reason ~= nil) then
            return false, ok and (reason or "private_shutdown_failed") or result
        end
    end
    self.uninstall_retired = true
    return true
end

function Client:request(operation, settings, startup_skeleton_paths)
    if self.closed then return nil, "uninstall_pending" end
    if self.busy then return nil, "skeleton_busy" end
    self.busy, self.sequence = true, self.sequence + 1
    local id = self.session .. ":" .. self.sequence
    local ok, result = pcall(function()
        if not self.loader then
            local loader, err = self.env.package.loadlib("reframework/plugins/WMPBoneSystemBridge.dll", "wmp_bonesystem_bootstrap")
            self.loader = assert(loader, err)
        end
        assert(self.env.json.dump_file("WildsMakeoverProject/Skeleton/Command.json",
            { id = id, operation = operation, settings = settings, startup_skeleton_paths = startup_skeleton_paths }) ~= false, "skeleton_command_write_failed")
        self.loader()
        local response = self.env.json.load_file("WildsMakeoverProject/Skeleton/Response.json")
        assert(type(response) == "table" and response.id == id and type(response.ok) == "boolean"
            and type(response.reason) == "string", "skeleton_response_missing")
        return response
    end)
    self.busy = false
    if not ok then self.last_error = tostring(result); return nil, self.last_error end
    self.response, self.ready = result, result.host and result.host.started == true
    self.last_error = not result.ok and tostring(result.reason) or nil
    return result, self.last_error
end

return Client
