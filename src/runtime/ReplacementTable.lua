local BatchSelection = require("WildsMakeoverProject.BatchSelection")
local Text = require("WildsMakeoverProject.UI.Text")
local Table = {}
Table.__index = Table
Table.ROWS = 10
local empty = {}

-- 两种规则共用名字列表。大池分成多列，同名或缺失项用编号区分。
function Table.outfit_names(ids, by_id)
    if not ids or #ids == 0 then return nil end
    local names, seen = {}, {}
    local columns = math.ceil(#ids / 18)
    for i, id in ipairs(ids) do
        local row = by_id[id]
        local name = row and row.name or id
        if seen[name] then
            local first = seen[name]
            names[first] = name .. " (" .. ids[first] .. ")"
            names[i] = name .. " (" .. id .. ")"
        else
            names[i], seen[name] = name, i
        end
    end
    if columns == 1 then return table.concat(names, "\n") end
    local lines = {}
    for i = 1, #names, columns do
        lines[#lines+1] = table.concat(names, "    ", i, math.min(i + columns - 1, #names))
    end
    return table.concat(lines, "\n")
end

function Table.new(page_size)
    return setmetatable({view=empty, query="", page=1, pages=1, page_size=page_size or Table.ROWS,
        selection=BatchSelection.new()},Table)
end

local function value(row, column)
    if row.sort and row.sort[column] ~= nil then return row.sort[column] end
    return row.cells[column]
end

local function compare(a, b, column, descending)
    if (a.pinned == true) ~= (b.pinned == true) then return a.pinned == true end
    if (a.external == true) ~= (b.external == true) then return a.external == true end
    if (a.global == true) ~= (b.global == true) then return a.global == true end
    if column then
        local x, y = value(a,column), value(b,column)
        -- A missing numeric value sorts last in both directions.
        if x == false then x = nil end
        if y == false then y = nil end
        if (x == nil) ~= (y == nil) then return y == nil end
        if x ~= y then
            if type(x) ~= "number" or type(y) ~= "number" then x, y = tostring(x):lower(), tostring(y):lower() end
            if x ~= y then return (not descending and x < y) or (descending and x > y) end
        end
    end
    return a.id < b.id
end

function Table:rebuild()
    local source, query = self.source or empty, self.query:lower()
    if #source == 0 then self.view = empty
    else
        local rows = {}
        for _, row in ipairs(source) do
            if row.pinned or query == "" or (row.search and row.search:find(query, 1, true)) then rows[#rows + 1] = row end
        end
        if self.column or self.rule_order then
            local column, descending = self.column, self.descending
            table.sort(rows, function(a, b) return compare(a, b, column, descending) end)
        end
        self.view = rows
    end
    local ids, retain = {}, self.keep_filtered and {} or nil
    for _, row in ipairs(self.view) do
        if not row.toggle and row.selectable ~= false then ids[#ids+1] = row.id end
    end
    if retain then
        for _, row in ipairs(self.retained_source or source) do
            if not row.toggle and row.selectable ~= false then retain[row.id] = true end
        end
    end
    self.selection:reconcile(ids, retain)
    self.pages = math.max(1, math.ceil(#self.view / self.page_size))
    self.page = math.min(self.page, self.pages)
end

function Table:rows(source, rule_order)
    if self.source == source and self.rule_order == rule_order then return end
    self.source, self.rule_order = source, rule_order
    self:rebuild()
end

function Table:clear()
    self.all = false
    self:reset_page()
    self.selection:clear()
end

function Table:scope()
    local all = not self.all
    self.selection:clear()
    self.all = all
end

function Table:search(query)
    self.all = false
    if self.query == query then return end
    self.query = query
    self:reset_page()
    self:rebuild()
end

function Table:sort(column, descending)
    self.all = false
    if self.column == column and self.descending == descending then return end
    self.column, self.descending, self.selection.anchor, self.selection.drag = column, descending, nil, nil
    self:rebuild()
end

function Table.page_after(page, pages, step)
    if pages <= 1 then return 1 end
    return (page - 1 + step) % pages + 1
end

function Table:reset_page()
    self.page, self.selection.drag, self.wheel_scroll = 1, nil, nil
end

function Table:set_page(page)
    if self.page == page then return end
    self.page, self.all, self.selection.drag = page, false, nil
end

function Table:turn_page(step)
    self:set_page(Table.page_after(self.page, self.pages, step))
end

-- REF supplies a wheel key but no signed wheel delta. A child with a neutral
-- scroll position lets only the table under the pointer consume the gesture.
local wheel_neutral = 65536
function Table.begin_wheel(imgui, key, owner, pages, w, height)
    local wheel = imgui.ImGuiKey and imgui.ImGuiKey.Key_MouseWheelY
    if pages <= 1 or not (wheel and imgui.get_scroll_y and imgui.set_scroll_y
            and imgui.get_window_pos and imgui.get_mouse) then
        owner.wheel_scroll = nil
        return nil
    end
    if not imgui.begin_child_window("WMPWheel" .. key, Vector2f.new(w,height), false, 8) then
        owner.wheel_scroll = nil
        return false
    end
    local scroll, previous = imgui.get_scroll_y(), owner.wheel_scroll
    local step
    if previous and previous ~= scroll and imgui.is_key_down(wheel) then
        local mouse, origin = imgui.get_mouse(), imgui.get_window_pos()
        local width = w > 0 and w or imgui.get_window_size().x
        if mouse.x >= origin.x and mouse.x < origin.x + width and mouse.y >= origin.y and mouse.y < origin.y + height then
            step = scroll > previous and 1 or -1
        end
    end
    owner.wheel_scroll = scroll
    local cursor = imgui.get_cursor_pos()
    imgui.set_cursor_pos(Vector2f.new(cursor.x, cursor.y + scroll))
    return true, step, cursor.x
end

function Table.end_wheel(imgui, opened, height, x)
    if opened == nil then return end
    if opened then
        imgui.set_cursor_pos(Vector2f.new(x, height + 2 * wheel_neutral))
        imgui.spacing()
        imgui.set_scroll_y(wheel_neutral)
    end
    imgui.end_child_window()
end

function Table:select_all()
    self.all = false
    self.selection:select_all()
end

function Table:invert()
    self.all = false
    self.selection:invert()
end

function Table.button(imgui, label, width, enabled, tooltip)
    if not enabled then imgui.begin_disabled(true) end
    local pressed
    if width then pressed = imgui.button(label, Vector2f.new(width, 0))
    else pressed = imgui.button(label) end
    if tooltip and imgui.is_item_hovered() then imgui.set_tooltip(tooltip) end
    if not enabled then imgui.end_disabled() end
    return enabled and pressed
end

function Table.draw_pager(imgui, labels, key, page, pages, row, width)
    local enabled = pages > 1
    local previous, following = row and "‹" or "<", row and "›" or ">"
    if row then row(width) end
    if Table.button(imgui, previous .. "##WMPPrev" .. key, width, enabled, labels.previous) then
        page = Table.page_after(page, pages, -1)
    end
    local current = row and ("%d / %d"):format(page, pages) or (labels.page .. " " .. page .. "/" .. pages)
    if row then row(imgui.calc_text_size(current).x) else imgui.same_line() end
    imgui.text(current)
    if row then row(width) else imgui.same_line() end
    if Table.button(imgui, following .. "##WMPNext" .. key, width, enabled, labels.next_page) then
        page = Table.page_after(page, pages, 1)
    end
    return page
end

function Table:toolbar(imgui, labels, key)
    local panel_width = imgui.calc_text_size("Ag").y
    local changed, query = Text.search_input(imgui,"WMPSearch" .. key,self.query,labels.search,panel_width*9)
    if changed then self:search(query:sub(1, 256))
    elseif self.all and imgui.is_item_active() then self:search(self.query) end
    imgui.same_line()
    local actionable = self.all or #self.selection.order > 0
    if Table.button(imgui, labels.select_all .. "##WMPAll" .. key, nil, actionable) then self:select_all() end
    imgui.same_line()
    if Table.button(imgui, labels.invert .. "##WMPInvert" .. key, nil, actionable) then self:invert() end
    imgui.same_line()
    imgui.text(labels.selected .. ": " .. self.selection:count())
end

local function geometry(font, count)
    local pad = math.max(2, math.ceil(font * 0.15))
    local row_height = font + pad * 4
    return pad, row_height, math.ceil(count * row_height + font * 2 + pad * 2 + 2)
end

local function visible_rows(box)
    local offset = (box.page - 1) * box.page_size
    return math.max(1, math.min(box.page_size, #box.view - offset))
end

function Table:render_height(font)
    local _, _, height = geometry(font, self.reserved_height and self.page_size or visible_rows(self))
    return height
end

local function render_scope(imgui, key, label, font, pad, height, width)
    -- Use the same footprint as the scroll table, without any live table widgets.
    imgui.push_style_color(3, -0xCBCBC9) -- Opaque ChildBg (#373434).
    if imgui.begin_child_window("WMPScope" .. key, Vector2f.new(width, height), false, 8 | 16) then
        local bounds = imgui.get_window_size()
        local size = imgui.calc_text_size(label)
        local scalable = type(imgui.push_font_size) == "function" and type(imgui.pop_font_size) == "function"
        if scalable then
            local fit = math.max(1, bounds.x - 2 * pad) / math.max(1, size.x)
            imgui.push_font_size(math.max(1, font * math.min(1.25, fit)))
            size = imgui.calc_text_size(label)
        end
        imgui.set_cursor_pos(Vector2f.new(math.max(0, math.floor((bounds.x - size.x) * 0.5)),
            math.max(0, math.floor((bounds.y - size.y) * 0.5))))
        imgui.text(label)
        if scalable then imgui.pop_font_size() end
    end
    imgui.end_child_window()
    imgui.pop_style_color(1)
end

local function modifiers(imgui)
    return imgui.is_key_down(527) or imgui.is_key_down(531),
        imgui.is_key_down(528) or imgui.is_key_down(532)
end

function Table:render_rows(imgui, labels, key, columns, units, overlay, on_edit, width, on_selection)
    local font = imgui.calc_text_size("Ag").y
    local count = width and visible_rows(self) or self.page_size
    local pad, row_height, height = geometry(font, self.reserved_height and self.page_size or count)
    local selection = self.selection
    if not width then
        self:set_page(Table.draw_pager(imgui, labels, key, self.page, self.pages, nil, font * 1.65))
    end
    if self.all then
        render_scope(imgui, key, overlay or labels.all_short, font, pad, height, width or 0)
        return
    end
    imgui.push_style_var(11, Vector2f.new(pad * 2, pad))
    imgui.push_style_var(17, Vector2f.new(pad * 2, pad))
    imgui.push_style_var(18, font)
    local sortable = type(imgui.table_get_sort_specs) == "function"
    local flags = 1 | 16 | 64 | 512 | 8192 | 16777216 | (sortable and (8 | 134217728) or 0)
    if imgui.begin_table("WMPTable" .. key, #columns, flags, Vector2f.new(width or 0, height)) then
        for i, label in ipairs(columns) do
            local column_width = math.max(font * units[i], imgui.calc_text_size(label).x + font)
            imgui.table_setup_column(label, 16 | 32, column_width)
        end
        imgui.table_headers_row()
        local specs = sortable and imgui.table_get_sort_specs()
        if specs and specs.specs_dirty then
            local columns = specs:get_specs()
            local spec = columns and columns[1]
            if self.sort_seen or spec then self:sort(spec and spec.column_index + 1, spec and spec.sort_direction == 2) end
            specs.specs_dirty, self.sort_seen = false, true
        end
        local rows = self.view
        local visible = #rows > 0
        local click = visible and imgui.is_mouse_clicked(0)
        local double = visible and on_edit and imgui.is_mouse_double_clicked(0)
        local ctrl, shift
        if click then ctrl, shift = modifiers(imgui) end
        local offset = (self.page - 1) * self.page_size
        local edit, edit_column
        for i = 1, count do
            local row = rows[offset+i]
            imgui.table_next_row(0, row_height)
            if row then
                local active = row.selectable ~= false and (not row.enabled or row.enabled())
                local selected = row.checked and row.checked() or selection.selected[row.id] == true
                if active and selected then imgui.table_set_bg_color(1, 0x403FA6D9) end
                local function select(use_ctrl, use_shift)
                    if not active then return end
                    if row.toggle then
                        row.toggle()
                    else
                        -- 个人候选普通点击替换整组，再点唯一选中项则清空。
                        local toggle = not self.replace_on_click
                            or not use_shift and selected and selection:count() == 1
                        selection:click(row.id, use_ctrl, use_shift, toggle)
                    end
                    if on_selection then on_selection() end
                    selected = row.checked and row.checked() or selection.selected[row.id] == true
                end
                for col, cell in ipairs(row.cells) do
                    imgui.table_set_column_index(col-1)
                    if row.enabled and not active then imgui.begin_disabled(true) end
                    if col == 1 and row.selectable ~= false then
                        local changed = imgui.checkbox("##WMPSelect" .. key .. "_" .. row.id, selected)
                        if changed then select(modifiers(imgui)) end
                        imgui.same_line()
                    end
                    imgui.text(cell)
                    if row.enabled and not active then imgui.end_disabled() end
                    if imgui.is_item_hovered() then
                        if active then
                            if double and not ctrl and not shift then edit, edit_column = row, col
                            elseif click then select(ctrl, shift) end
                        end
                        local tip = row.tips and row.tips[col] or row.detail
                        if tip then imgui.set_tooltip(tip)
                        elseif imgui.calc_text_size(cell).x > font * units[col] - pad * 4 - (col == 1 and row_height or 0) then
                            imgui.set_tooltip(cell)
                        end
                    end
                end
            elseif i == 1 then
                imgui.table_set_column_index(0)
                imgui.text(labels.empty)
            end
        end
        imgui.end_table()
        if edit then on_edit(edit, edit_column) end
    end
    imgui.pop_style_var(3)
end

function Table:render_page(imgui, labels, key, columns, units, overlay, on_edit, width, font, on_selection)
    local height = self:render_height(font)
    local wheel, step, x = Table.begin_wheel(imgui,key,self,self.all and 1 or self.pages,width,height)
    if wheel ~= false then
        self:render_rows(imgui,labels,key,columns,units,overlay,on_edit,width,on_selection)
    end
    Table.end_wheel(imgui,wheel,height,x)
    if step then self:turn_page(step) end
end

return Table
