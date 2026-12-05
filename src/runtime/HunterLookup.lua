-- Explicit ID lookup only. Names are detached display data, never identity proof.
local Lookup = {}
Lookup.__index = Lookup

local function canonical(id)
    if type(id) ~= "string" or #id == 0 or #id > 128 or id:find("[%c%s]") then return nil end
    return id:upper()
end

local function detached(rows, id)
    if type(rows) ~= "table" or getmetatable(rows) ~= nil then return nil end
    local result, count = {}, 0
    for index, row in pairs(rows) do
        count = count + 1
        if index ~= 1 or count > 1 or type(row) ~= "table" or getmetatable(row) ~= nil
            or canonical(row.hunter_id) ~= id then return nil end
        result[1] = { hunter_id = id,
            name = type(row.name) == "string" and row.name or nil, display_only = true }
    end
    return result
end

local function failure_reason(reason)
    return type(reason) == "string" and #reason <= 128 and reason or "lookup_failed"
end

function Lookup.new(options)
    assert(type(options.query) == "function", "hunter lookup query missing")
    return setmetatable({ rows = {}, status = "idle", pending = false, serial = 0,
        scope = options.scope or "native_hunter_id", query = options.query,
        valid_id = options.valid_id or canonical, wake = options.wake or function() end }, Lookup)
end

function Lookup:fail(reason)
    reason = failure_reason(reason)
    self.rows, self.status, self.pending, self.reason = {}, "error", false, reason
    self.active, self.queued, self.completion = nil, nil, nil
    return false, reason
end

function Lookup:search(id)
    if self.closed then return false, "closed" end
    local key = canonical(id)
    if not key or not self.valid_id(key) then
        if self.pending then return false, "invalid_hunter_id" end
        self.id = nil
        return self:fail("invalid_hunter_id")
    end
    if self.pending then
        return self.id == key, self.id == key and "already_pending" or "lookup_busy"
    end
    self.serial = self.serial + 1
    self.id, self.rows, self.reason = key, {}, nil
    self.status, self.pending, self.queued = "queued", true, true
    self.active = self.serial
    self.wake()
    return true, "queued"
end

function Lookup:has_work()
    return not self.closed and (self.queued == true or self.completion ~= nil)
end

function Lookup:accept(rows, reason)
    if rows == nil then return self:fail(reason) end
    local result = detached(rows, self.id)
    if not result then return self:fail("invalid_lookup_result") end
    self.rows, self.pending, self.active = result, false, nil
    self.status = result[1] and "found" or "not_found"
    self.reason = self.status
    return true, self.reason
end

-- query(id, complete) returns rows/reason, or nil/"pending" and calls complete
-- once with detached rows/reason. Only this scheduled entry publishes the result.
function Lookup:update()
    if self.closed then return false end
    if self.queued then
        self.queued, self.status = nil, "searching"
        local ticket = self.active
        local function complete(rows, reason)
            if self.closed or self.active ~= ticket or self.completion then return false end
            local result = rows ~= nil and detached(rows, self.id) or nil
            self.completion = { rows = result,
                reason = rows ~= nil and not result and "invalid_lookup_result" or failure_reason(reason) }
            self.wake()
            return true
        end
        local ok, rows, reason = pcall(self.query, self.id, complete)
        if not ok then return self:fail("lookup_failed") end
        if rows ~= nil or reason ~= "pending" then
            if not self.completion then self.completion = { rows = rows, reason = reason } end
        end
    end
    local completion = self.completion
    if completion then
        self.completion = nil
        self:accept(completion.rows, completion.reason)
    end
    return self:has_work()
end

function Lookup:snapshot()
    return { id = self.id, status = self.status, pending = self.pending, reason = self.reason,
        scope = self.scope, serial = self.serial, rows = detached(self.rows, self.id) or {} }
end

function Lookup:close()
    self.closed = true
    self.rows, self.pending, self.status, self.reason = {}, false, "closed", "closed"
    self.active, self.queued, self.completion = nil, nil, nil
end

return Lookup
