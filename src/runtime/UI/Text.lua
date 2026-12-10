local Text = {feedback_color = 0xff46a2ff}
local cache = { values = {} }

-- Keep user-provided names as unformatted text.
function Text.colored(imgui,value,color)
    if color and imgui.push_style_color and imgui.pop_style_color then
        imgui.push_style_color(0,color);imgui.text(value);imgui.pop_style_color(1)
    else imgui.text(value) end
end

function Text.bold(imgui, value, id, width, height, color)
    color = color or 0xffeeeeee
    local list = imgui.get_window_draw_list and imgui.get_window_draw_list()
    if list and list.add_text and imgui.invisible_button and imgui.get_cursor_screen_pos then
        local position = imgui.get_cursor_screen_pos()
        -- Only one item contributes to layout, so the next control stays on this row.
        imgui.invisible_button(id, Vector2f.new(width, height))
        list:add_text(position, color, value)
        list:add_text(Vector2f.new(position.x + 1, position.y), (color & 0x00ffffff) | 0xc0000000, value)
    else
        Text.colored(imgui, value, color)
    end
end

local function emphasized(imgui, value, id, color)
    if imgui.calc_text_size then
        local size = imgui.calc_text_size(value)
        Text.bold(imgui, value, id, size.x + 1, size.y, color)
    else
        Text.colored(imgui, value, color)
    end
end

function Text.heading(imgui, value, id)
    local scalable = imgui.push_font_size and imgui.pop_font_size
    if scalable then imgui.push_font_size(imgui.calc_text_size("Ag").y * 1.35) end
    local size = imgui.calc_text_size(value)
    Text.bold(imgui, value, id, size.x + 1, size.y)
    if scalable then imgui.pop_font_size() end
end

local function available_width(imgui)
    return imgui.get_window_size and imgui.get_cursor_pos
        and imgui.get_window_size().x - imgui.get_cursor_pos().x - 32 or 400
end

function Text.wrap(imgui,value,color,inline,limit,bold_id)
    if inline then
        imgui.same_line()
        if available_width(imgui) < 100 then imgui.new_line() end
    end
    local width = limit and math.max(28,limit) or math.max(100, available_width(imgui))
    if cache.width~=width then cache.values,cache.width={},width end
    local display=cache.values[value]
    if not display then
        display=value
        if imgui.calc_text_size and imgui.calc_text_size(value).x > width and utf8.len(value) then
            local lines,current={},""
            for _,code in utf8.codes(value) do
                local ch=utf8.char(code)
                if current~="" and imgui.calc_text_size(current..ch).x>width then lines[#lines+1],current=current,"" end
                current=current..ch
            end
            lines[#lines+1]=current;display=table.concat(lines,"\n")
        end
        cache.values[value]=display
    end
    if bold_id then emphasized(imgui, display, bold_id, color)
    else Text.colored(imgui, display, color) end
end

function Text.feedback(imgui, value, id, inline)
    if inline then
        imgui.same_line()
        emphasized(imgui, value, id, Text.feedback_color)
    else
        Text.wrap(imgui, value, Text.feedback_color, false, nil, id)
    end
end


Text.input_pad_x, Text.input_pad_y = 6, 3

function Text.search_hint(imgui, hint, x, y, width, height)
    local list = imgui.get_window_draw_list and imgui.get_window_draw_list()
    if not (list and list.add_text) or (imgui.is_item_visible and not imgui.is_item_visible()) then return end
    local clip = list.push_clip_rect and list.pop_clip_rect
    if clip then list:push_clip_rect({x,y},{x+width,y+height},true) end
    list:add_text({x+Text.input_pad_x,y+Text.input_pad_y},0xff9a9a9e,hint)
    if clip then list:pop_clip_rect() end
end

function Text.search_input(imgui, id, value, hint, width)
    width = width or math.max(48,math.min(imgui.calc_text_size("Ag").y*11,available_width(imgui)))
    local origin = imgui.get_cursor_screen_pos and imgui.get_cursor_screen_pos()
    local style = imgui.push_style_var and imgui.pop_style_var
    if style then imgui.push_style_var(11,Vector2f.new(Text.input_pad_x,Text.input_pad_y)) end
    imgui.set_next_item_width(width)
    local changed, query = imgui.input_text("##" .. id,value,0)
    if style then imgui.pop_style_var(1) end
    -- 提示只画在输入框内，输入值、选中项和焦点都由原控件管理。
    if origin and (changed and query or value) == "" then
        Text.search_hint(imgui,hint,origin.x,origin.y,width,imgui.calc_text_size("Ag").y+Text.input_pad_y*2)
    end
    return changed, query
end

function Text.divider(imgui)
    imgui.new_line()
    imgui.separator()
    imgui.new_line()
end

function Text.reset_wrap()
    cache.values = {}
end

return Text
