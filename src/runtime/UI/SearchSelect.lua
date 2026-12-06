local Table = require("WildsMakeoverProject.ReplacementTable")
local Text = require("WildsMakeoverProject.UI.Text")

local Select = {}

local function copy(set)
    local result = {}
    for id in pairs(set) do result[id] = true end
    return result
end

local function same(a, b)
    for id in pairs(a) do if not b[id] then return false end end
    for id in pairs(b) do if not a[id] then return false end end
    return true
end

local function caption(imgui, text, width)
    if imgui.calc_text_size(text).x <= width then return text end
    local lo, hi = 0, utf8.len(text) or 0
    while lo < hi do
        local mid = math.ceil((lo + hi) / 2)
        local edge = utf8.offset(text, mid + 1) or #text + 1
        if imgui.calc_text_size(text:sub(1, edge - 1) .. "…").x <= width then
            lo = mid
        else
            hi = mid - 1
        end
    end
    return text:sub(1, (utf8.offset(text, lo + 1) or #text + 1) - 1) .. "…"
end

local function selectable_false() return false end

local function rows(state, spec)
    if state.source == spec.rows and state.locked == spec.locked and state.unavailable == spec.unavailable then return end
    state.source, state.locked, state.unavailable = spec.rows, spec.locked, spec.unavailable
    local projected, found = {}, {}
    for _, item in ipairs(spec.rows) do
        local locked = spec.locked and spec.locked[item.id]
        projected[#projected + 1] = {
            id = item.id, cells = spec.cells(item), search = item.search,
            selectable = not locked, enabled = locked and selectable_false or nil,
        }
        found[item.id] = true
    end
    -- 已保存但当前不在目录中的选项仍显示在候选表内。
    for id in pairs(state.saved) do
        if not found[id] then
            projected[#projected + 1] = {id = id, cells = {id, "—", spec.unavailable}, search = id:lower()}
        end
    end
    state.table:rows(projected)
end

local function set_selection(box, chosen)
    box.selection.selected = copy(chosen)
    box.selection.cached_count = nil
end

local frame_pad_x, frame_pad_y, popup_pad = Text.input_pad_x, Text.input_pad_y, 8
local no_focus_on_appearing, child_window = 1 << 12, 1 << 24

local function draw_preview(imgui, spec, anchor, opened, query, enabled)
    if opened then
        if query == "" then Text.search_hint(imgui,spec.labels.search,anchor.x,anchor.y,anchor.w,anchor.h) end
        return
    end
    local list = imgui.get_window_draw_list()
    local arrow = "▾"
    local caret_width = imgui.calc_text_size(arrow).x
    local preview = caption(imgui, spec.value, math.max(1, anchor.w - caret_width - frame_pad_x * 3))
    local color = enabled and 0xffeeeeee or 0xff88888c
    list:push_clip_rect({anchor.x, anchor.y},{anchor.x + anchor.w, anchor.y + anchor.h},true)
    list:add_text({anchor.x + frame_pad_x, anchor.y + frame_pad_y},color,preview)
    list:add_text({anchor.x + anchor.w - caret_width - frame_pad_x, anchor.y + frame_pad_y},color,arrow)
    list:pop_clip_rect()
    if preview ~= spec.value and imgui.is_item_hovered() then imgui.set_tooltip(spec.value) end
end

local function position_dropdown(imgui, spec, box, anchor, font)
    local labels = spec.labels
    local buttons = 0
    if not spec.personal then
        buttons = imgui.calc_text_size(labels.select_all).x + imgui.calc_text_size(labels.invert).x
            + imgui.calc_text_size(spec.clear).x + 48
    end
    local screen = imgui.get_display_size()
    local width = math.min(screen.x - popup_pad * 2, math.max(anchor.w, font * 36, buttons) + popup_pad * 2)
    local x = math.max(popup_pad, math.min(anchor.x, screen.x - width - popup_pad))
    local below = anchor.y + anchor.h
    local height = box:render_height(font) + font * (spec.personal and 1 or 2) + popup_pad * 5
    local space_below = screen.y - below - popup_pad
    local space_above = anchor.y - popup_pad
    local above = space_below < height and space_above > space_below
    local space = above and space_above or space_below
    -- 上下都放不下完整表格时，外层留出滚动条，分页仍使用原十行尺寸。
    local limited = space < height
    imgui.set_next_window_pos(Vector2f.new(x, above and anchor.y or below), 1, Vector2f.new(0, above and 1 or 0))
    imgui.set_next_window_size(Vector2f.new(width, limited and math.max(1,math.floor(space)) or 0), 1)
    return math.max(1, width - popup_pad * 2 - (limited and math.ceil(font) or 0))
end

local function toolbar(imgui, box, spec)
    local labels = spec.labels
    local enabled = #box.selection.order > 0
    local selected_all = Table.button(imgui, labels.select_all .. "##PickAll", nil, enabled)
    if selected_all then box:select_all() end
    imgui.same_line()
    local inverted = Table.button(imgui, labels.invert .. "##PickInvert", nil, enabled)
    if inverted then box:invert() end
    imgui.same_line()
    local cleared = Table.button(imgui, spec.clear .. "##ClearSelection", nil,
        box.selection:count() ~= 0)
    if cleared then box.selection:clear() end
    return selected_all or inverted or cleared
end

local function contains(rect, point)
    return point.x >= rect.x and point.x < rect.x + rect.w
        and point.y >= rect.y and point.y < rect.y + rect.h
end

local function dismiss(imgui, anchor)
    if imgui.is_key_pressed(imgui.ImGuiKey.Key_Escape) then return true end
    if not imgui.is_mouse_clicked(0) then return false end
    local mouse = imgui.get_mouse()
    local origin, size = imgui.get_window_pos(), imgui.get_window_size()
    return not (contains(anchor, mouse) or contains({x=origin.x, y=origin.y, w=size.x, h=size.y}, mouse))
end

local function open_picker(imgui, state, spec)
    local box = state.table or Table.new()
    state.table, state.opened, state.source = box, spec.id, nil
    box.keep_filtered, box.reserved_height, box.replace_on_click = true, true, spec.personal
    box:clear()
    box:search("")
    state.saved = spec.initial()
    set_selection(box, state.saved)
    if spec.personal then
        local first = next(state.saved)
        if first and not next(state.saved, first) then box.selection.anchor = first end
    end
    imgui.open_popup(spec.id)
end

function Select.draw(imgui, state, spec)
    local id, enabled = spec.id, spec.enabled ~= false
    local font = imgui.calc_text_size("Ag").y
    local cursor = imgui.get_cursor_screen_pos()
    local anchor = {x=cursor.x, y=cursor.y, w=spec.width, h=font + frame_pad_y * 2}
    local opened = enabled and state.opened == id and imgui.is_popup_open(id)
    local query = opened and state.table.query or ""
    if not enabled then imgui.begin_disabled(true) end
    imgui.push_style_var(11, Vector2f.new(frame_pad_x, frame_pad_y))
    imgui.set_next_item_width(spec.width)
    local changed, value = imgui.input_text("##" .. id, query, 0)
    local active = enabled and imgui.is_item_active()
    imgui.pop_style_var(1)
    if not enabled then imgui.end_disabled() end
    if active then
        if not opened and (state.input_id ~= id or imgui.is_mouse_clicked(0)) then
            open_picker(imgui, state, spec)
            opened = true
        end
        state.input_id = id
    elseif state.input_id == id then state.input_id = nil end
    if opened and changed then
        state.table:search(value:sub(1, 256))
        query = state.table.query
    end
    draw_preview(imgui, spec, anchor, opened, query, enabled)
    if not opened then return end

    local box = state.table
    rows(state, spec)
    local width = position_dropdown(imgui, spec, box, anchor, font)
    imgui.push_style_var(2, Vector2f.new(popup_pad, popup_pad))
    -- 弹层与输入框同属一个根窗口。打开时保留光标，勾选后可再点同一输入框继续输入。
    if imgui.begin_popup(id, no_focus_on_appearing | child_window) then
        if dismiss(imgui, anchor) then
            imgui.close_current_popup()
        else
            imgui.push_id(id)
            local touched = not spec.personal and toolbar(imgui, box, spec)
            box:render_page(imgui, spec.labels, "Pick", spec.columns, spec.units, nil, nil, width, font,
                function() touched = true end)
            if box.pages > 1 then
                box:set_page(Table.draw_pager(imgui, spec.labels, "Pick", box.page, box.pages, nil, font * 1.6))
            end
            local picked = box.selection.selected
            if touched and not same(picked, state.saved) then
                local ok, normalized
                -- 个人列表至少保留一项。清除个人规则统一使用角色行的「跟随全局」。
                if not spec.personal or next(picked) then
                    ok, normalized = spec.choose(picked, box.selection:ids())
                end
                if ok then state.saved = copy(normalized or picked) end
                if not ok or normalized then set_selection(box, state.saved) end
            end
            imgui.pop_id()
        end
        imgui.end_popup()
    end
    imgui.pop_style_var(1)
end

return Select
