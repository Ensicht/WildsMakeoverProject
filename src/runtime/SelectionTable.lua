local Pager = require("WildsMakeoverProject.ReplacementTable")
local Table = {}

local function modifiers(imgui)
    return imgui.is_key_down(527) or imgui.is_key_down(531),
        imgui.is_key_down(528) or imgui.is_key_down(532)
end

local function reconcile(selection, rows)
    local ids = {}
    for _, row in ipairs(rows) do
        if row.selectable ~= false then ids[#ids + 1] = row.id end
    end
    selection:reconcile(ids)
end

-- Shared by fixed replacements and pool transfers; selection spans every page.
function Table.draw(imgui, t, key, rows, headers, selection, pages, options)
    options = options or {}
    local single, page_size = options.single, options.page_size or 10
    reconcile(selection, rows)
    if #rows == 0 and not options.fixed_rows then
        pages[key], selection.wheel_scroll = 1, nil
        imgui.text(t.empty)
        return selection
    end
    if not single then
        if imgui.button(t.select_all .. "##WMPAll" .. key) then
            selection.drag = nil
            for _, id in ipairs(selection.order) do selection.selected[id] = true end
        end
        imgui.same_line()
        if imgui.button(t.clear_selection .. "##WMPClear" .. key) then
            selection.selected, selection.anchor, selection.drag = {}, nil, nil
        end
        imgui.same_line(); imgui.text(t.selected .. ": " .. #selection:ids())
    end
    local count = math.max(1, math.ceil(#rows / page_size))
    local page = math.min(pages[key] or 1, count)
    if count > 1 or options.fixed_rows then
        page = Pager.draw_pager(imgui, t, key, page, count)
    end
    if pages[key] ~= page then selection.drag = nil end
    pages[key] = page
    local first, last = (page - 1) * page_size + 1, math.min(page * page_size, #rows)
    local measured = imgui.calc_text_size("Ag")
    local font = measured.y
    local pad = math.max(2, math.ceil(font * 0.15))
    local row_height, header_height, scrollbar = font + pad * 4, font + pad * 2, math.ceil(font)
    -- ScrollX owns a child window, so even a single row needs bounded height.
    local size = Vector2f.new(0, math.ceil((options.fixed_rows or (last - first + 1)) * row_height + header_height + scrollbar + 2))
    local signature = table.concat(headers, "\0")
    local layout = selection.layout
    if not layout or layout.rows ~= rows or layout.font ~= font or layout.width ~= measured.x or layout.headers ~= signature then
        layout = {rows = rows, font = font, width = measured.x, headers = signature, widths = {}}
        for column, header in ipairs(headers) do
            local width = imgui.calc_text_size(header).x + pad * 4
            for _, row in ipairs(rows) do
                width = math.max(width, imgui.calc_text_size(tostring(row.cells[column] or "")).x + pad * 4
                    + (column == 1 and row_height or 0))
            end
            layout.widths[column] = width
        end
        selection.layout = layout
    end
    imgui.push_style_var(11, Vector2f.new(pad * 2, pad))
    imgui.push_style_var(17, Vector2f.new(pad * 2, pad))
    imgui.push_style_var(18, scrollbar)
    local ctrl, shift = modifiers(imgui)
    local clicked, released = imgui.is_mouse_clicked(0), imgui.is_mouse_released(0)
    local down, point = imgui.is_mouse_down(0), imgui.get_mouse()
    if clicked then selection.drag = nil end
    local rectangles, hit, checkbox_pressed, checkbox_changed = {}, nil, nil, nil
    local sortable = options.compare and type(imgui.table_get_sort_specs) == "function"
    local flags = 1 | 64 | 512 | 8192 | 16777216 | (sortable and 8 or 0)
    local opened, wheel_step, origin_x = Pager.begin_wheel(imgui, key, selection, count, 0, size.y)
    if opened ~= false and imgui.begin_table("WMPTable" .. key, #headers, flags, size) then
        for column, header in ipairs(headers) do
            -- NoResize lets ImGui refresh explicit widths after an empty first view.
            imgui.table_setup_column(header, 16 | 32 | (sortable and column == 1 and 4 or 0), layout.widths[column])
        end
        imgui.table_headers_row()
        if sortable then
            local specs = imgui.table_get_sort_specs()
            if specs and (specs.specs_dirty or selection.sorted_rows ~= rows) then
                local columns = specs:get_specs()
                local spec = columns and columns[1]
                if spec then
                    table.sort(rows, function(a, b)
                        return options.compare(a, b, spec.column_index, spec.sort_direction == 2)
                    end)
                    reconcile(selection, rows)
                end
                specs.specs_dirty, selection.sorted_rows = false, rows
            end
        end
        for i = first, last do
            local row, rect = rows[i], {id = rows[i].id}
            local selectable = row.selectable ~= false
            imgui.table_next_row(0, row_height)
            if selectable and selection.selected[row.id] then imgui.table_set_bg_color(1, 0x403FA6D9) end
            for column, cell in ipairs(row.cells) do
                imgui.table_set_column_index(column - 1)
                local start = imgui.get_cursor_screen_pos()
                if column == 1 and selectable then
                    local changed = imgui.checkbox("##WMPSelect" .. key .. "_" .. row.id, selection.selected[row.id] == true)
                    if imgui.is_item_hovered() and clicked then checkbox_pressed = row.id end
                    if changed then checkbox_changed = row.id end
                    imgui.same_line()
                end
                local value = tostring(cell)
                local text_start = imgui.get_cursor_screen_pos()
                if options.cell then options.cell(imgui, row, column, value) else imgui.text(value) end
                if selectable and imgui.is_item_hovered() and clicked then hit = row.id end
                rect.x1, rect.y1 = rect.x1 or start.x, rect.y1 or start.y
                rect.x2, rect.y2 = text_start.x + imgui.calc_text_size(value).x, start.y + row_height
            end
            if selectable then rectangles[#rectangles + 1] = rect end
        end
        if not single and (hit or checkbox_pressed) then selection:start_drag(point, ctrl) end
        if hit then selection:click(hit, not single and ctrl, not single and shift) end
        local box
        if not single and selection.drag and (down or released) then
            box = selection:box(point, rectangles)
            if box then
                imgui.get_foreground_draw_list():add_rect({box.x1, box.y1}, {box.x2, box.y2}, 0xFFD9A63F, 0, 0, 1)
            end
        end
        -- ImGui reports a checkbox activation on release (or keyboard).
        -- Let it toggle exactly once unless this gesture selected a drag range.
        if checkbox_changed and not box then
            selection:click(checkbox_changed, not single, not single and shift)
        end
        imgui.end_table()
    end
    Pager.end_wheel(imgui, opened, size.y, origin_x)
    if wheel_step then
        pages[key] = Pager.page_after(page, count, wheel_step)
        selection.drag = nil
    end
    if released or not down then selection.drag = nil end
    imgui.pop_style_var(3)
    return selection
end

return Table
