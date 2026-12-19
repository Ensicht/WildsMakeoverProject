-- 基础规则的两个列表互不改变进阶规则的搜索、选择或分页。
local App = require("WildsMakeoverProject.App")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Table = require("WildsMakeoverProject.ReplacementTable")
local Text = require("WildsMakeoverProject.UI.Text")

local List = {}
local empty = {}
local slots = 2

function List.new()
    return {roles=Table.new(Table.ROWS - slots), hunters=Table.new(), nearby=empty, refresh=true}
end

local function remote_rows(main, panel, menu)
    local found = App.nearby_hunters(main)
    if not found then return empty end
    panel:remember_hunter_rows(found)
    local rows, seen = {}, {}
    for _, item in ipairs(found) do
        local id = Rules.target_id("hunter", item.hunter_id)
        local identity = Rules.target_id("hunter", item.identity)
        if id and not seen[identity or id] then
            local name, display, known = panel:role_display(main, menu, "hunter", id, item)
            rows[#rows + 1] = {id=id, identity=identity, name=name, display_id=display, known_name=known,
                search=(name .. " " .. display .. " " .. (identity or "")):lower()}
            seen[identity or id] = true
            if #rows == Table.ROWS then break end
        end
    end
    return rows
end

local function npc_rows(main, panel, menu, t)
    local found = App.closest_npcs(main, slots, 20)
    if not found then return empty end
    local rows = {}
    for _, item in ipairs(found) do
        local id = Rules.target_id("npc", item.npc_id)
        local name = panel:role_display(main, menu, "npc", id, item)
        rows[#rows + 1] = {id=id, name=t.near .. name, nearby=true}
    end
    return rows
end

local function header(imgui, state, t, menu, available, font)
    local hunters = state.show_hunters
    local roles = hunters and state.hunters or state.roles
    local heading = math.ceil(math.max(imgui.calc_text_size(t.roles).x, imgui.calc_text_size(t.hunters).x))
    local button = math.ceil(math.max(imgui.calc_text_size(t.to_hunters).x, imgui.calc_text_size(t.to_npcs).x)) + 20
    local width = math.max(font * 4, math.min(font * 11, available - heading - button - 20))
    local left = imgui.get_cursor_pos().x
    if imgui.align_text_to_frame_padding then imgui.align_text_to_frame_padding() end
    imgui.text(hunters and t.hunters or t.roles)
    imgui.same_line()
    imgui.set_cursor_pos(Vector2f.new(left + heading + 8, imgui.get_cursor_pos().y))
    local key = hunters and "WMPSimpleHunterSearch" or "WMPSimpleRoleSearch"
    local changed, query = Text.search_input(imgui, key, roles.query, menu.search, width)
    if changed then roles:search(query:sub(1, 256)) end
    if available >= heading + width + button + 16 then imgui.same_line() end
    local switch = hunters and t.to_npcs or t.to_hunters
    if Table.button(imgui, switch .. "##WMPSimpleSwitchRoles", button, true) then
        state.show_hunters, state.refresh = not hunters, true
        state.outfit_picker, state.face_picker = {}, {}
        state.avm_popup = nil
    end
end

function List.draw_header(imgui, state, main, panel, t, menu, available, font)
    local common = state.roles
    common:rows(panel:common_roles(main, menu))
    header(imgui, state, t, menu, available, font)
    local hunters = state.show_hunters
    local rows = hunters and state.hunters or common
    local runtime = main.hunters.runtime
    local generation = runtime.selection and runtime.selection.generation
    -- 仅在打开、切换、翻页或操作后更新快照。切场时清空旧名字，待场景就绪再查一次。
    if runtime.event_loading or runtime.wait_fade then
        state.nearby, state.refresh = empty, true
        state.hunters:rows(empty)
    elseif state.refresh or state.generation ~= generation or state.language ~= t
        or (not hunters and state.page ~= common.page) then
        -- 读取、排序、名字和 ID 转换都在同一保护范围内。失败时覆盖旧结果，等下次操作再查。
        local ok, found = pcall(hunters and remote_rows or npc_rows, main, panel, menu, t)
        local snapshot = ok and found or empty
        if hunters then rows:rows(snapshot) else state.nearby = snapshot end
        state.refresh, state.generation, state.language, state.page = false, generation, t, common.page
    end
    return rows, hunters and "hunter" or "npc"
end

function List.row(state, rows, slot)
    if slot > rows.page_size then return state.nearby[slot - rows.page_size] end
    return rows.view[(rows.page - 1) * rows.page_size + slot]
end

return List
