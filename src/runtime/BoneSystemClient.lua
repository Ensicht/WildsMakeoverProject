local Client = {}
-- 骨架接口异常时保留原生装配、菜单与报告，错误由 skeleton_startup 单独记录。
Client.allow_degraded_startup = true
Client.__index = Client

function Client.new(env)
    local installed = env.WMPStaticSession and env.WMPStaticSession.skeleton_installed
    if installed and installed("bonesystem") == false then
        return require("WildsMakeoverProject.OptionalSkeleton").new("bonesystem")
    end
    return setmetatable({ env = env, sequence = 0, busy = false, ready = false,
        session = tostring(os.time()) .. ":" .. tostring({}), last_error = nil }, Client)
end

function Client:dependency_issue()
    local reason = self.last_error
    if reason and (reason:match("^bonesystem_") or reason == "skeleton_response_missing"
        or reason == "skeleton_command_write_failed") then return reason end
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
            local session = self.env.WMPStaticSession
            local bindings = session and session.bindings
            self.loader = bindings and bindings.wmp_bonesystem_bootstrap
            if type(self.loader) ~= "function" then
                self.loader = nil
                error(bindings and bindings.bonesystem_bridge_incompatible
                    and "bonesystem_bridge_incompatible" or "bonesystem_bridge_unavailable", 0)
            end
            self.exchange = bindings.wmp_bonesystem_exchange
            self.transport = self.exchange and "memory" or "legacy_files"
        end
        local command = {id=id, operation=operation, settings=settings, startup_skeleton_paths=startup_skeleton_paths}
        local json, response = self.env.json
        if self.exchange then
            -- 只使用本次同步返回值。失败后不能读旧回执或重复执行换装。
            local reply, reason = self.exchange(json.dump_string(command))
            if type(reply) ~= "string" then error(reason or "skeleton_response_missing", 0) end
            response = json.load_string(reply)
        else
            -- 旧桥接接口没有内存通道，保留同一套请求编号校验。
            if json.dump_file("WildsMakeoverProject/Skeleton/Command.json", command) == false then
                error("skeleton_command_write_failed", 0)
            end
            self.loader()
            response = json.load_file("WildsMakeoverProject/Skeleton/Response.json")
        end
        if type(response) ~= "table" or response.id ~= id or type(response.ok) ~= "boolean"
            or type(response.reason) ~= "string" then error("skeleton_response_missing", 0) end
        return response
    end)
    self.busy = false
    if not ok then self.last_error = tostring(result); return nil, self.last_error end
    self.response, self.ready = result, result.host and result.host.started == true
    self.last_error = not result.ok and tostring(result.reason) or nil
    return result, self.last_error
end

return Client
