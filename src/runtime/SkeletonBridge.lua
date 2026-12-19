-- require 传入模块名，独立骨骼虚拟机传入路径工具表。
local load_argument = ...
local startup_paths_module = type(load_argument) == "table" and load_argument or nil
local Bridge = {}
Bridge.COMMAND = "WildsMakeoverProject/Skeleton/Command.json"
Bridge.RESPONSE = "WildsMakeoverProject/Skeleton/Response.json"

-- Reuse the public startup snapshot only during the private entry script.
-- Custom expressions and subsequent reloads still query their normal provider.
function Bridge.run_skeleton_startup(environment, script, scan, startup_paths, scan_paths)
    local fs = environment.fs
    if type(fs) ~= "table" or type(fs.glob) ~= "function" then
        scan.status = "glob_unavailable"
        return script()
    end
    local Paths = startup_paths_module
        or assert(loadfile("reframework/autorun/WildsMakeoverProject/StartupPaths.lua"))()
    local original, previous = fs.glob, rawget(environment, "fs")
    local groups, attempted
    scan.status, scan.logical_default_queries, scan.forwarded_queries = "unused", 0, 0
    local proxy = setmetatable({}, {__index=fs})
    function proxy.glob(pattern, ...)
        if Paths.skeleton_prefixes[pattern] and select("#", ...) == 0 then
            scan.logical_default_queries = scan.logical_default_queries + 1
            if not attempted then
                attempted = true
                groups = Paths.partition_skeleton(startup_paths)
                if groups then
                    scan.status = "shared_startup_paths"
                elseif type(scan_paths) == "function" then
                    local scoped = Paths.collect(nil, scan_paths)
                    groups = scoped and Paths.partition_skeleton(scoped.skeleton)
                    if groups then scan.status = "scoped_startup_paths" end
                end
                if not groups then
                    local start = os.clock()
                    local ok, found = pcall(original, Paths.skeleton_pattern)
                    groups = ok and Paths.partition_skeleton(found)
                    scan.combined_clock_us = math.floor((os.clock() - start) * 1000000 + 0.5)
                    scan.status = groups and "combined" or "split_fallback"
                end
            end
            if groups then return groups[pattern] end
        end
        scan.forwarded_queries = scan.forwarded_queries + 1
        return original(pattern, ...)
    end
    rawset(environment, "fs", proxy)
    local ok, result = xpcall(script, debug.traceback)
    rawset(environment, "fs", previous)
    if not ok then error(result, 0) end
    return result
end

local function exists(path)
    local file = io.open(path, "rb")
    if file then file:close(); return true end
    -- The stock private VM also exposes REF's data-relative, single-result IO.
    -- This missing-file fallback is startup-only, never part of frame dispatch.
    local pattern = "^" .. path:gsub("%a", function(letter)
        return "[" .. letter:lower() .. letter:upper() .. "]"
    end):gsub("/", "[\\\\/]"):gsub("%.", "\\.") .. "$"
    local matches = fs.glob(pattern)
    assert(type(matches) == "table", "config_presence_unknown")
    return next(matches) ~= nil
end

-- 桥接只传本次请求的 JSON，旧接口才读写目录。回调不保存在角色或服务对象上。
function Bridge.read_command(private)
    local native = private.WMPStaticSession
    if native and native.skeleton_command then
        local raw = native.skeleton_command()
        if raw ~= nil then
            return assert(private.json.load_string(raw), "skeleton_command_invalid"),
                assert(native.skeleton_response, "skeleton_response_unavailable")
        end
    end
    return private.json.load_file(Bridge.COMMAND), nil
end

local function respond(private, response, reply)
    if reply then return assert(reply(private.json.dump_string(response))) end
    return private.json.dump_file(Bridge.RESPONSE, response)
end

function Bridge.start(private)
    local prefix = "reframework/autorun/WildsMakeoverProject/"
    local settings = assert(loadfile(prefix .. "Config/SkeletonSettings.lua"))()
    local Host = assert(loadfile(prefix .. "SkeletonHost.lua"))(settings)
    local identity = assert(loadfile(prefix .. "NpcIdentity.lua"))()
    local rules = assert(loadfile(prefix .. "ReplacementRules.lua"))(identity)
    local host = Host.new(private, { load = private.json.load_file, exists = exists }, nil, rules.disabled_npcs)
    local ready, reason = host.startup()
    assert(ready, reason)
    local self = { host = host, private = private, last_id = nil, last_response = nil }

    -- The bridge DLL serializes entry into this private VM. Commands are read only
    -- when the main owner explicitly invokes it, never from a frame callback.
    function self:dispatch(command, reply)
        if not command then command, reply = Bridge.read_command(self.private) end
        if type(command) ~= "table" or type(command.id) ~= "string" or #command.id > 128
            or command.id == "" then return false, "invalid_command" end
        if command.id == self.last_id then
            local saved = respond(self.private, self.last_response, reply)
            return saved ~= false and self.last_response.ok, self.last_response.reason
        end
        local response = { id = command.id, ok = false, reason = "unknown_operation" }
        local called, err = pcall(function()
            if command.operation == "status" then
                response.ok, response.reason = true, "ready"
                if command.settings ~= nil then
                    response.ok, response.reason = self.host.install_identity(command.settings)
                end
            elseif command.operation == "configure" then
                response.ok, response.reason = self.host.apply(command.settings)
            elseif command.operation == "admission" then
                response.ok, response.reason = self.host.admission(command.settings)
            elseif command.operation == "performance" then
                response.ok, response.reason = self.host.performance(command.settings)
            elseif command.operation == "npc_reload" or command.operation == "npc_reload_status" or command.operation == "npc_reload_cancel" then
                response.ok, response.reason, response.npc_reload = self.host[command.operation](command.settings)
            elseif command.operation == "compatibility" then
                response.ok, response.reason, response.compatibility = self.host.compatibility(command.settings)
            elseif command.operation == "report" then
                response.ok, response.reason, response.report = self.host.report()
                if response.ok then
                    if type(response.report) ~= "table" then response.ok, response.reason = false, "report_unavailable" end
                end
            end
            response.host = self.host.status()
            if self.startup_timing and not self.startup_timing.open_phase then
                response.host.startup = self.startup_timing
            end
            response.compatibility = response.compatibility or response.host.compatibility
            response.settings = self.host.snapshot()
        end)
        if not called then response.ok, response.reason = false, tostring(err) end
        self.last_id, self.last_response = command.id, response
        local saved = respond(self.private, response, reply)
        return saved ~= false and response.ok, response.reason
    end
    return self
end

return Bridge
