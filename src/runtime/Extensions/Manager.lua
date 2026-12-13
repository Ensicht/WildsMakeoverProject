local definitions = require("WildsMakeoverProject.Extensions.Registry")

local Manager = {}
Manager.__index = Manager
local function text(value)
    local ok, value = pcall(tostring, value)
    return ok and value:sub(1, 512) or "unprintable compatibility error"
end

function Manager.new(env, options)
    options = options or {}
    local selected = {}
    for _, definition in ipairs(definitions) do
        if not definition.backend or options.skeleton and options.skeleton.provider == definition.backend then
            selected[#selected + 1] = definition
        end
    end
    return setmetatable({ env = env, options = options, definitions = selected, records = {}, closed = false }, Manager)
end

function Manager:configure(settings, master_enabled)
    if self.closed then return false, "compatibility_closed" end
    settings = settings or {}
    for _, definition in ipairs(self.definitions) do
        local record = self.records[definition.name]
        if not record then
            record = { status = "unavailable", enabled = false }
            self.records[definition.name] = record
            local ok, module = pcall(function()
                return self.options.modules and self.options.modules[definition.name]
                    or require("WildsMakeoverProject.Compatibility." .. definition.module)
            end)
            if ok and type(module) == "table" and type(module.new) == "function" then
                local created, instance = pcall(module.new, self.env, self.options)
                if created and type(instance) == "table" then record.instance = instance
                else record.message = text(instance) end
            else record.message = text(module) end
        end
        local enabled = master_enabled ~= false and (not definition.setting or settings[definition.setting] ~= false)
        record.enabled = enabled
        local instance = record.instance
        if instance then
            local configured, accepted, reason = pcall(function()
                if instance.configure then return instance:configure({ enabled = enabled }) end
                return true
            end)
            if configured and accepted ~= false then
                -- Even disabled adapters may supply the independent NPC expression policy.
                if not record.started and instance.start then
                    local started, ready, failure = pcall(instance.start, instance)
                    record.started = started and ready ~= false
                    record.status = record.started and (enabled and "ready" or "disabled") or "waiting"
                    record.message = not record.started and text(started and failure or ready) or nil
                else
                    record.status, record.message = enabled and "ready" or "disabled", nil
                end
            else
                record.status, record.message = "unavailable", text(configured and reason or accepted)
            end
        end
    end
    return true
end

function Manager:snapshot(refresh, name)
    local result = {}
    for _, definition in ipairs(self.definitions) do
        local record = self.records[definition.name]
        local row = { status = record and record.status or "not_started",
            enabled = record and record.enabled or false, message = record and record.message or nil }
        if record and record.instance and record.instance.snapshot then
            local ok, value = pcall(record.instance.snapshot, record.instance,
                refresh == true and (name == nil or name == definition.name))
            if ok and type(value) == "table" then
                for key, field in pairs(value) do row[key] = field end
            elseif not ok then row.status, row.message = "unavailable", text(value) end
        end
        -- 自动运行的补丁以本次读取的实际状态为准，旧配置只表示过去的意向。
        if row.control == "read_only" then row.enabled, row.requested_enabled = nil, nil end
        result[definition.name] = row
    end
    return result
end

function Manager:close()
    if self.closed then return true end
    self.closed = true
    for index = #self.definitions, 1, -1 do
        local record = self.records[self.definitions[index].name]
        if record and record.instance and record.instance.close then
            local ok, accepted, reason = pcall(record.instance.close, record.instance)
            record.status = ok and accepted ~= false and "closed" or "restore_pending"
            record.message = record.status == "restore_pending" and text(ok and reason or accepted) or nil
        end
    end
    return true
end

return Manager
