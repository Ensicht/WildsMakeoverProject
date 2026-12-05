local Selection = {}
Selection.__index = Selection

local function copy(source)
    local result = {}; for key, value in pairs(source) do result[key] = value end; return result
end

function Selection.new()
    return setmetatable({selected = {}, order = {}, index = {}}, Selection)
end

function Selection:reconcile(ids, retain)
    local present, order = {}, {}
    for _, id in ipairs(ids) do
        if not present[id] then present[id], order[#order + 1] = #order + 1, id end
    end
    local changed = #order ~= #self.order
    for i, id in ipairs(order) do if self.order[i] ~= id then changed = true end end
    for id in pairs(self.selected) do
        if not present[id] and not (retain and retain[id]) then self.selected[id], self.cached_count = nil, nil end
    end
    if not present[self.anchor] then self.anchor = nil end
    if changed then self.drag = nil end
    self.order, self.index, self.retain = order, present, retain
end

function Selection:click(id, ctrl, shift, toggle_plain)
    local first, last = self.index[self.anchor], self.index[id]
    if not last then return end
    self.cached_count = nil
    if shift and (first or toggle_plain) then
        first = first or last
        if not ctrl then self.selected = {} end
        for index = math.min(first, last), math.max(first, last) do self.selected[self.order[index]] = true end
        self.anchor = self.anchor or id
    else
        -- The three replacement tables treat row clicks like checkbox clicks.
        if ctrl or toggle_plain then
            self.selected[id] = not self.selected[id] or nil
        else
            self.selected = { [id] = true }
        end
        self.anchor = id
    end
end

function Selection:clear()
    if next(self.selected) then self.selected = {} end
    self.anchor, self.drag, self.cached_count = nil, nil, 0
end

function Selection:select_all()
    if #self.order == 0 then return end
    for _, id in ipairs(self.order) do self.selected[id] = true end
    self.anchor, self.drag, self.cached_count = nil, nil, nil
end

function Selection:invert()
    if #self.order == 0 then return end
    local selected = {}
    if self.retain then
        for id in pairs(self.selected) do if not self.index[id] then selected[id] = true end end
    end
    for _, id in ipairs(self.order) do
        if not self.selected[id] then selected[id] = true end
    end
    self.selected, self.anchor, self.drag, self.cached_count = selected, nil, nil, count
end

function Selection:count()
    if self.cached_count == nil then
        local count = 0
        for _ in pairs(self.selected) do count = count + 1 end
        self.cached_count = count
    end
    return self.cached_count
end

function Selection:ids()
    local result = {}
    if not next(self.selected) then return result end
    for _, id in ipairs(self.order) do if self.selected[id] then result[#result + 1] = id end end
    if self.retain then
        local hidden = {}
        for id in pairs(self.selected) do if not self.index[id] then hidden[#hidden+1] = id end end
        table.sort(hidden)
        for _, id in ipairs(hidden) do result[#result+1] = id end
    end
    return result
end

function Selection:start_drag(point, additive)
    self.drag = {x = point.x, y = point.y, base = additive and copy(self.selected) or {}}
end

function Selection:box(point, rectangles)
    local drag = self.drag
    if not drag then return nil end
    if not drag.active and (point.x - drag.x)^2 + (point.y - drag.y)^2 < 16 then return nil end
    drag.active = true
    self.cached_count = nil
    local box = {x1 = math.min(drag.x, point.x), y1 = math.min(drag.y, point.y),
        x2 = math.max(drag.x, point.x), y2 = math.max(drag.y, point.y)}
    self.selected = copy(drag.base)
    for _, rect in ipairs(rectangles) do
        if rect.x1 <= box.x2 and rect.x2 >= box.x1 and rect.y1 <= box.y2 and rect.y2 >= box.y1 then
            self.selected[rect.id] = true
        end
    end
    return box
end

return Selection
