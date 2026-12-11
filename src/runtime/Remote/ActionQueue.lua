-- Explicit-action queue only. There is no periodic scan or retained native object.
local Queue = {}
Queue.__index = Queue

function Queue.new()
    return setmetatable({ items = {}, head = 1, tail = 0, keys = {}, generation = 0 }, Queue)
end

function Queue:reset(generation)
    self.items, self.keys, self.head, self.tail, self.generation = {}, {}, 1, 0, generation
end

function Queue:add(identity)
    assert(type(identity.slot) == "number" and identity.slot % 1 == 0 and identity.slot >= 0, "invalid player slot")
    assert(type(identity.hunter_id) == "string" and type(identity.control_key) == "string", "missing expected identity")
    local key = identity.control_key .. ":" .. identity.hunter_id .. ":" .. identity.slot
    if self.keys[key] then return false end
    -- Repeated UI requests cannot create unbounded work in a 100-person lobby.
    if self:count() >= 512 then return false end
    self.tail = self.tail + 1
    self.items[self.tail] = { slot = identity.slot, hunter_id = identity.hunter_id,
        control_key = identity.control_key, generation = self.generation, key = key }
    self.keys[key] = true
    return true
end

function Queue:count() return self.tail - self.head + 1 end

function Queue:step(paused, budget, visit)
    if paused or self:count() == 0 then return 0 end
    assert(type(budget) == "number" and budget >= 1 and budget <= 4 and budget % 1 == 0, "invalid per-frame budget")
    local taken = 0
    -- Process only entries present at entry; callbacks may schedule later work.
    local last = math.min(self.tail, self.head + budget - 1)
    while self.head <= last do
        local item = self.items[self.head]
        self.items[self.head] = nil
        self.head = self.head + 1
        self.keys[item.key] = nil
        taken = taken + 1
        local generation = self.generation
        if item.generation == generation then visit(item) end
        if self.generation ~= generation then break end
    end
    if self:count() == 0 then self.items, self.head, self.tail = {}, 1, 0 end
    return taken
end

return Queue
