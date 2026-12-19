local Text = {feedback_color = 0xff46a2ff}
local cache = { values = {} }

-- Keep user-provided names as unformatted text.
function Text.colored(imgui,value,color)
    if color and imgui.push_style_color and imgui.pop_style_color then
        imgui.push_style_color(0,color);imgui.text(value);imgui.pop_style_color(1)
    else imgui.text(value) end
end

function Text.bold(imgui, value, color, frame_padding)
    color = color or 0xffeeeeee
    local origin = imgui.get_cursor_pos and imgui.set_cursor_pos and imgui.same_line and imgui.get_cursor_pos()
    if origin and frame_padding and imgui.item_size then
        -- 行首的标签先登记同排复选框的边框内距，建立 ImGui 的基线。
        imgui.item_size(origin, origin, frame_padding)
        imgui.same_line()
        imgui.set_cursor_pos(origin)
    end
    Text.colored(imgui, value, color)
    if origin then
        -- ImGui 沿用当前行的文字基线，两次绘制只在水平方向错开一像素。
        imgui.same_line()
        imgui.set_cursor_pos(Vector2f.new(origin.x + 1, origin.y))
        Text.colored(imgui, value, (color & 0x00ffffff) | 0xc0000000)
    end
end

function Text.heading(imgui, value)
    local scalable = imgui.push_font_size and imgui.pop_font_size
    if scalable then imgui.push_font_size(imgui.calc_text_size("Ag").y * 1.35) end
    Text.bold(imgui, value)
    if scalable then imgui.pop_font_size() end
end

function Text.ellipsize(imgui, text, width)
    if imgui.calc_text_size(text).x <= width then return text end
    local length = utf8 and utf8.len(text)
    if not length then return "…" end
    local lo, hi = 0, length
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

local function available_width(imgui)
    return imgui.get_window_size and imgui.get_cursor_pos
        and imgui.get_window_size().x - imgui.get_cursor_pos().x - 32 or 400
end

function Text.wrap(imgui,value,color,inline,limit,bold)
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
    if bold then Text.bold(imgui, display, color)
    else Text.colored(imgui, display, color) end
end

function Text.feedback(imgui, value, inline)
    if inline then
        imgui.same_line()
        Text.bold(imgui, value, Text.feedback_color)
    else
        Text.wrap(imgui, value, Text.feedback_color, false, nil, true)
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
