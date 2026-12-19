local Values = require("WildsMakeoverProject.Config.Values")
local StartupPaths = require("WildsMakeoverProject.StartupPaths")
local FileStorage = {}

-- REF resolves these paths inside its data directory.
function FileStorage.new(env)
    local function bytes(path)
        local file = env.io.open(path, "rb")
        if not file then return nil end
        local raw = file:read("*a")
        file:close()
        return raw
    end
    local function write_bytes(path, data)
        local file = env.io.open(path, "wb")
        if not file then return false end
        local wrote = file:write(data)
        local closed = file:close()
        return wrote ~= nil and closed ~= nil and bytes(path) == data
    end
    local native = env.WMPStaticSession
    return {
        load = env.json.load_file,
        -- 存档外观缓存首次运行时可以不存在。直接读一次，避免 REF 把缺失当作 JSON 解析错误。
        load_cache = function(path)
            if not (env.io and env.io.open and env.json.load_string) then return env.json.load_file(path) end
            local raw = bytes(path)
            if raw and #raw > 0 then return env.json.load_string(raw) end
        end,
        list_external_rules = function()
            return env.fs.glob(StartupPaths.rule_pattern)
        end,
        scan_startup_paths = function() return StartupPaths.collect(env.fs.glob, native and native.scan_startup_paths) end,
        save = function(path, value)
            local original = bytes(path)
            local called, written = pcall(env.json.dump_file, path, value)
            if called and written ~= false then
                local readable, actual = pcall(env.json.load_file, path)
                if readable and Values.matches(value, actual, false) then return true end
            end
            if original and bytes(path) ~= original and not write_bytes(path,original) then
                return false, "config_file_rollback_failed"
            end
            return false, "config_write_failed"
        end,
        backup = function(path, target)
            local raw = bytes(path)
            if not raw then return false end
            local existing = bytes(target)
            if existing then return existing == raw end
            return write_bytes(target,raw)
        end,
        exists = function(path)
            local file = env.io.open(path, "rb")
            if file then file:close(); return true end
            local pattern = "^" .. path:gsub("%a", function(letter)
                return "[" .. letter:lower() .. letter:upper() .. "]"
            end):gsub("/", "[\\\\/]"):gsub("%.", "\\.") .. "$"
            local entries = env.fs.glob(pattern)
            assert(type(entries) == "table", "config_presence_unknown")
            return next(entries) ~= nil
        end,
    }
end

return FileStorage
