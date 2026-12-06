local App = require("WildsMakeoverProject.App")
local Text = require("WildsMakeoverProject.UI.Text")
local Basic = require("WildsMakeoverProject.BasicRulesMenu")
local Layout = {}

local copy = {
    zh = {
        roles = "角色", rules = "已保存规则",
        rule_hint = "外置规则优先，其次为个人规则，再用全局规则。个人指定可覆盖全局排除。",
        switch_hunter = "切换为联机猎人", switch_npc = "切换为 NPC",
        choose = "选择角色和套装", choose_role = "选择角色", choose_outfit = "选择套装",
        all_only_exclude = "全部套装只支持排除。",
        add_assign = "添加指定规则", add_exclude = "添加排除规则", exclude_all = "停止接管所选角色",
        other_scope = "其他范围", both_assignments_only = "两类都仅按指定",
        count = "已选 %d 项", record_count = "%d 项", role_count = "%s等%d位", outfit_count = "%s等%d套",
        weight = "随机权重",
        remove = "移除所选规则", clear = "退出全部",
        save_assign = "保存指定", save_exclude = "保存排除", cancel_edit = "退出编辑",
        editing = "编辑%s · %s", empty_edit = "空列表",
        summary = "%s · %s", remove_count = "已选 %d 条规则", remove_hint = "未选中规则",
    },
    en = {
        roles = "Characters", rules = "Saved rules",
        rule_hint = "External rules take priority, followed by personal rules, then global rules. A personal assignment can override a global exclusion.",
        switch_hunter = "Switch to Remote Hunters", switch_npc = "Switch to NPCs",
        choose = "Choose characters and outfits", choose_role = "Choose characters", choose_outfit = "Choose outfits",
        all_only_exclude = "All outfits can only be excluded.",
        add_assign = "Add assignment", add_exclude = "Add exclusion", exclude_all = "Leave selected characters unchanged",
        other_scope = "Other scope", both_assignments_only = "Assignments only for both",
        count = "%d selected", record_count = "%d entries", role_count = "%s and %d total", outfit_count = "%s and %d total",
        weight = "Random Weight",
        remove = "Remove selected rules", clear = "Leave entire category",
        save_assign = "Save assignment", save_exclude = "Save exclusion", cancel_edit = "Leave editor",
        editing = "Edit %s · %s", empty_edit = "Empty list",
        summary = "%s · %s", remove_count = "%d rules selected", remove_hint = "No rules selected",
    },
}

local function width(imgui)
    return math.max(50, imgui.get_window_size().x - imgui.get_cursor_pos().x - 22)
end

local function measured(imgui, value)
    return imgui.calc_text_size(value:match("^(.-)##") or value).x
end

local function flow(imgui, available, gap)
    gap = gap or 8
    local used = 0
    local function remaining()
        return available - (used > 0 and used + gap or 0)
    end
    return function(item)
        if used > 0 and item <= remaining() then
            imgui.same_line()
            used = used + gap
        else
            used = 0
        end
        used = used + item
    end, remaining
end

local function toolbar_flow(imgui, available, font)
    local padding = math.max(3, math.floor(font * 0.20))
    local gap = math.max(2, math.floor(font * 0.18))
    imgui.push_style_var(11, Vector2f.new(padding, math.max(2, math.ceil(font * 0.15))))
    imgui.push_style_var(14, Vector2f.new(gap, 4))
    local row, remaining = flow(imgui,available,gap)
    return row, remaining, padding * 2, gap
end

local function clip(imgui, value, max)
    if measured(imgui,value) <= max then return value end
    local lo, hi = 0, utf8.len(value) or 0
    while lo < hi do
        local middle = math.ceil((lo + hi) / 2)
        local edge = utf8.offset(value,middle + 1) or #value + 1
        if measured(imgui,value:sub(1,edge - 1) .. "…") <= max then lo = middle else hi = middle - 1 end
    end
    local edge = utf8.offset(value,lo + 1) or #value + 1
    return value:sub(1,edge - 1) .. "…"
end

local function title(imgui, name, detail, font, available)
    local scalable = font and imgui.push_font_size and imgui.pop_font_size
    if scalable then imgui.push_font_size(font * 1.20) end
    imgui.text(name)
    if scalable then imgui.pop_font_size() end
    if detail then
        if measured(imgui,name .. detail) + 16 < available then imgui.same_line() end
        imgui.text(detail)
    end
end

local function push_button_border(imgui)
    imgui.push_style_var(12,4.0) -- FrameRounding
    imgui.push_style_var(13,1.0) -- FrameBorderSize
end

local function framed_button(imgui, Table, label, w, enabled)
    push_button_border(imgui)
    local clicked = Table.button(imgui,label,w,enabled)
    imgui.pop_style_var(2)
    return clicked
end

local function table_controls(imgui, Table, box, t, key, font, available, row, leave_scope, locked)
    row = row or flow(imgui,available)
    local filter_width = math.min(font * 8, math.max(font * 4, available * 0.32))
    row(filter_width)
    local changed, query = Text.search_input(imgui,"WMPSearch" .. key,box.query,t.search,filter_width)
    if changed then box:search(query:sub(1,256))
    elseif box.all and imgui.is_item_active() then box:search(box.query) end

    local actionable = not locked and (box.all or #box.selection.order > 0)
    row(measured(imgui,t.select_all) + 16)
    if framed_button(imgui,Table,t.select_all .. "##WMPAll" .. key,nil,actionable) then box:select_all() end
    row(measured(imgui,t.invert) + 16)
    if framed_button(imgui,Table,t.invert .. "##WMPInvert" .. key,nil,actionable) then box:invert() end
    if leave_scope then
        local scope = box.all and leave_scope or t.all
        row(measured(imgui,scope)+19)
        if framed_button(imgui,Table,scope .. "##WMPEntire" .. key,nil,true) then box:scope() end
    end
end

local function pager(imgui, box, t, key, font, available)
    if box.pages <= 1 and not box.all then return end
    box:set_page(box.draw_pager(imgui,t,key,box.page,box.pages,flow(imgui,available),font*1.6))
end

local function render_table(imgui, box, t, key, columns, units, overlay, on_edit, w, font)
    box:render_page(imgui,t,key,columns,units,overlay,on_edit,w,font)
end

-- The face-source selector uses the same row gestures and paginator as the rule editor.
function Layout.draw_list(imgui, box, labels, key, columns, units)
    local w, font = width(imgui), imgui.calc_text_size("Ag").y
    render_table(imgui,box,labels,key,columns,units,nil,nil,w,font)
    pager(imgui,box,labels,key,font,w)
end

local function character_toolbar(imgui, Table, p, main, t, u, font, available, result)
    local row, remaining, padding, gap = toolbar_flow(imgui,available,font)
    row(math.ceil(measured(imgui,u.roles)*1.2))
    title(imgui,u.roles,nil,font,available)

    local distance = math.min(available,measured(imgui,t.nearby)+padding)
    row(distance)
    if framed_button(imgui,Table,t.nearby .. "##WMPDistance",distance,true) then result(false,p:nearby(main)) end

    if p.kind == "hunter" then
        local lookup = math.min(available,measured(imgui,t.lookup)+padding)
        local preferred = math.max(font*8,measured(imgui,t.search_hunter_id)+16)
        local input = math.min(available,preferred,math.max(font*5,remaining()-lookup-gap))
        row(input)
        local changed, value = Text.search_input(imgui,"WMPHunterId",p.hunter_id,t.search_hunter_id,input)
        local active = imgui.is_item_active()
        local submitted = (active or p.id_active) and imgui.is_key_pressed(525,false)
        p.id_active = active
        if (changed or active) and p.roles.all then p.roles:search(p.roles.query) end
        if changed then
            local id = value:sub(1,128):gsub("%s",""):upper()
            if id ~= p.hunter_id and p.source == "lookup" then
                p.roles:clear()
                p.source, p.lookup = "distance", nil
            end
            p.hunter_id = id
        end
        local found, ticket = App.hunter_lookup_view(main),p.lookup
        local enabled = p.hunter_id ~= "" and not (found and found.pending)
        row(lookup)
        local clicked = Table.button(imgui,t.lookup .. "##WMPHunterIdSearch",lookup,enabled)
        if enabled and (clicked or submitted) then result(false,p:query_hunter(main)) end
        if p.source == "lookup" and ticket and found and found.serial == ticket.serial then
            local status = found.pending and t.pending or found.status == "not_found" and t.not_found
                or found.status == "error" and (found.reason or t.not_found)
            if status then imgui.text(clip(imgui,status,available)) end
        end
    else
        p.id_active = false
    end

    imgui.pop_style_var(2)
end

local function outfit_toolbar(imgui, Table, Rules, p, main, language, t, u, font, available, result)
    local row, remaining, padding, gap = toolbar_flow(imgui,available,font)
    row(math.ceil(measured(imgui,t.outfits)*1.2))
    title(imgui,t.outfits,nil,font,available)
    local reload = math.min(available,measured(imgui,t.reload)+padding)
    row(reload)
    if framed_button(imgui,Table,t.reload .. "##WMPRefresh",reload,true) then
        if p.face_editor then
            p:refresh(main, true)
        else
            local ok = App.refresh_catalog_index(main)
            if ok then
                p.display:reset()
                App.resolve_catalog(main)
            end
            result("outfits_refreshed",ok,ok and "next_load" or "catalog_read_failed")
        end
    end
    p:outfit_rows(main,language,t)

    local label = measured(imgui,u.weight)
    local apply = math.min(available,measured(imgui,t.apply_weight)+padding)
    local input = math.min(available,font*3.6,math.max(font*2,remaining()-label-apply-2*gap))
    row(label)
    imgui.text(u.weight)
    row(input)
    imgui.set_next_item_width(input)
    local changed, value = imgui.input_text("##WMPWeight",p.weight,0)
    if changed then p.weight = value:sub(1,32) end
    local weight = tonumber(p.weight)
    local _, dirty = App.catalog_view(main)
    local can = Rules.valid_weight(weight) and (p.face_editor or not dirty)
        and (p.outfits.all and #p.catalog_ids > 0 or p.outfits.selection:count() > 0)
    row(apply)
    if framed_button(imgui,Table,t.apply_weight .. "##WMPApplyWeight",apply,can) then
        local ids = p.outfits.all and p.catalog_ids or p.outfits.selection:ids()
        if p.face_editor then result("weights_saved",p:set_weights(main,ids,weight))
        else result("weights_saved",App.set_outfit_weights(main,ids,weight)) end
    end
    imgui.pop_style_var(2)
end

local function summary(box, all, empty, u, outfit)
    if box.all then return all end
    local count = box.selection:count()
    if count == 0 then return empty end
    for _, row in ipairs(box.view) do
        if box.selection.selected[row.id] then
            local first = outfit and row.cells[2] or row.cells[1]
            if count == 1 then return first end
            return (outfit and u.outfit_count or u.role_count):format(first,count)
        end
    end
    return u.count:format(count)
end

local function connector(imgui, id, w, h, center_y, direction, font)
    if imgui.begin_child_window(id,Vector2f.new(w,h),false,8|16) then
        local origin = imgui.get_cursor_screen_pos()
        local list = imgui.get_window_draw_list()
        local x,y = origin.x+math.floor(w/2)+0.5,origin.y+center_y+0.5
        local arm = math.ceil(font*(direction ~= 0 and 0.39 or 0.26))
        local inner = arm+4
        local outer = math.min(w/2-2,direction ~= 0 and w/2-8 or math.ceil(font*2))
        local function stroke(x1,y1,x2,y2)
            list:add_line({x+x1,y+y1},{x+x2,y+y2},0xffdedee2,2.5)
        end
        if outer > inner then
            list:add_line({x-outer,y},{x-inner,y},0xffa0a0a4,2.0)
            list:add_line({x+inner,y},{x+outer,y},0xffa0a0a4,2.0)
        end
        stroke(0,-arm,0,arm)
        if direction == 0 then
            stroke(-arm,0,arm,0)
        else
            local tip = direction*arm
            local head = math.ceil(arm*0.65)
            stroke(-head,tip-direction*head,0,tip)
            stroke(head,tip-direction*head,0,tip)
        end
    end
    imgui.end_child_window()
end

local function next_column(imgui, x)
    imgui.same_line()
    local cursor = imgui.get_cursor_pos()
    imgui.set_cursor_pos(Vector2f.new(x,cursor.y))
end

local function draw_group(imgui, draw)
    imgui.begin_group()
    draw()
    imgui.end_group()
end

local function directional_divider(imgui, id, left, right, height, font)
    local x = imgui.get_cursor_pos().x
    local middle = math.floor(height/2)
    connector(imgui,id .. "Add",left,height,middle,1,font)
    next_column(imgui,x+left+8)
    connector(imgui,id .. "Remove",right,height,middle,-1,font)
end

local function centered_text(imgui, label, x, w, muted)
    local compact = muted and imgui.push_font_size and imgui.pop_font_size
    if compact then imgui.push_font_size(math.max(12,imgui.calc_text_size("Ag").y*0.88)) end
    local visible = clip(imgui,label,w)
    local cursor = imgui.get_cursor_pos()
    local offset = math.max(0,math.floor((w-measured(imgui,visible))/2))
    imgui.set_cursor_pos(Vector2f.new(x+offset,cursor.y))
    if muted then imgui.push_style_var(0,0.72) end -- Alpha
    imgui.text(visible)
    if muted then imgui.pop_style_var(1) end
    if compact then imgui.pop_font_size() end
    if visible ~= label and imgui.is_item_hovered() then imgui.set_tooltip(label) end
end

local function actions(imgui, Table, p, main, t, u, left, right, result)
    local have_role = p.roles.all or p.roles.selection:count() > 0
    local have_outfit = p.outfits.all or p.outfits.selection:count() > 0
    local face = p.face_editor
    local original = face and p.original
    local can_assign = have_role and (p.outfits.selection:count() > 0 or original and p:can_keep_original(main))
    local can_exclude = have_role and have_outfit and not original
    local edit = not face and p:active_edit()
    local owner = face and "both" or edit and edit.target.kind or p.kind
    local role = summary(p.roles,t["scope_" .. owner],u.choose_role,u,false)
    local outfit = original and t.original or summary(p.outfits,t.all_suits,edit and u.empty_edit or u.choose_outfit,u,not face)
    local pending = have_role or have_outfit or original
    local assign = original and t.keep_original or u.add_assign
    local selection = pending and u.summary:format(role,outfit) or u.choose

    local exclude = u.add_exclude
    if p.outfits.all then
        exclude = p.roles.all and t.assigned_only or u.exclude_all
    end
    if edit then
        selection = u.editing:format(t[edit.action],selection)
        can_assign = edit.action == "assign" and not p.outfits.all
        can_exclude = edit.action == "exclude" and not (p.outfits.all and edit.target.scope == "all")
        assign, exclude = u.save_assign,u.save_exclude
    end
    local count = p.rules.selection:count()
    local removal = count > 0 and u.remove_count:format(count) or u.remove_hint

    local function button_width(label)
        return measured(imgui,label)+24
    end
    local other_scope = not face and u.other_scope .. " ▾"
    local group_width = button_width(assign)+button_width(exclude)+8
    if edit then group_width = group_width+button_width(u.cancel_edit)+8
    elseif p.roles.all and not face then group_width = group_width+button_width(other_scope)+8 end

    local left_x = imgui.get_cursor_pos().x
    imgui.push_style_var(11,Vector2f.new(12,6)) -- FramePadding
    push_button_border(imgui)
    imgui.begin_group()
    centered_text(imgui,selection,left_x,left,false)
    local left_inset = math.max(0,math.floor((left-group_width)/2))
    local row = flow(imgui,left)
    local cursor = imgui.get_cursor_pos()
    imgui.set_cursor_pos(Vector2f.new(left_x+left_inset,cursor.y))
    local function rule_button(label, id, enabled, tooltip)
        local w = math.min(left,button_width(label))
        row(w)
        return Table.button(imgui,label .. "##" .. id,w,enabled,tooltip)
    end
    if rule_button(assign,"WMPAssignRules",can_assign) then
        result("rules_saved",p:submit(main, original and "keep_original" or "assign"))
    end
    if rule_button(exclude,"WMPExcludeRules",can_exclude) then
        local feedback = p.roles.all and p.outfits.all and "rule_settings_saved" or "rules_saved"
        result(feedback,p:submit(main,"exclude"))
    end
    if edit then
        if rule_button(u.cancel_edit,"WMPCancelRuleEdit",true) then p:cancel_edit() end
    elseif p.roles.all and not face then
        if rule_button(other_scope,"WMPExcludeScope",can_exclude,t.cross) then
            imgui.open_popup("WMPBothCategories")
        end
        if imgui.begin_popup("WMPBothCategories") then
            local label = p.outfits.all and u.both_assignments_only or t.cross
            if Table.button(imgui,label .. "##WMPExcludeBoth",nil,can_exclude) then
                result(p.outfits.all and "rule_settings_saved" or "rules_saved",p:submit(main,"exclude",true))
                imgui.close_current_popup()
            end
            imgui.end_popup()
        end
    end
    if p.outfits.all and not p.roles.all then centered_text(imgui,u.all_only_exclude,left_x,left,true) end
    imgui.end_group()

    imgui.same_line()
    local right_x = left_x+left+8
    cursor = imgui.get_cursor_pos()
    imgui.set_cursor_pos(Vector2f.new(right_x,cursor.y))
    imgui.begin_group()
    centered_text(imgui,removal,right_x,right,false)
    local remove_width = math.min(right,button_width(u.remove))
    cursor = imgui.get_cursor_pos()
    local remove_x = right_x+math.floor((right-remove_width)/2)
    imgui.set_cursor_pos(Vector2f.new(remove_x,cursor.y))
    if Table.button(imgui,u.remove .. "##WMPRemoveRules",remove_width,count > 0,u.remove_hint) then
        result("rules_removed",p:remove(main))
    end
    imgui.end_group()
    imgui.pop_style_var(3)
end

local rule_filter_groups = {
    {"source", "external", "global", "personal"},
    {"action", "assign", "exclude"},
    {"kind", "npc", "hunter"},
}

local panels = {
    zh = {filter="筛选", editors={"基础规则","进阶规则"},
        assigned_hint="未匹配到指定规则的角色保留原样。"},
    en = {filter="Filters", editors={"Basic Rules","Advanced Rules"},
        assigned_hint="Characters without a matching assignment keep their appearance."},
}

local function category(settings, kind)
    return settings[kind == "npc" and "npc" or "hunters"]
end

local function select_category(imgui, Table, p, main, settings, t, u, available, font, result)
    local row = flow(imgui,available)
    local target = p.kind == "npc" and "hunter" or "npc"
    local label = target == "npc" and u.switch_npc or u.switch_hunter
    local scalable = imgui.push_font_size and imgui.pop_font_size
    if scalable then imgui.push_font_size(font * 1.25) end
    row(measured(imgui,t[p.kind]))
    imgui.text(t[p.kind])
    local button_width = math.min(available,measured(imgui,label)+24)
    row(button_width)
    imgui.push_style_var(11,Vector2f.new(12,5)) -- FramePadding
    local switched = framed_button(imgui,Table,label .. "###WMPPhase",button_width,true)
    imgui.pop_style_var(1)
    if scalable then imgui.pop_font_size() end
    if switched then result(false,p:set_category(main,target,settings.general.enabled)) end
end

local function draw_rule_filters(imgui, Table, p, main, language, t, labels, key, available, font)
    local toolbar = flow(imgui,available)
    table_controls(imgui,Table,p.rules,t,key, font,available,toolbar)
    local count = 0
    for _, group in pairs(p.filter) do
        for _ in pairs(group) do count = count + 1 end
    end
    local caption = (p.filters_open and "▾ " or "▸ ") .. labels.filter
        .. (count > 0 and (" (%d)"):format(count) or "")
    toolbar(measured(imgui,caption)+20)
    if framed_button(imgui,Table,caption .. "##WMPRuleFilters",nil,true) then
        p.filters_open = not p.filters_open
    end
    if not p.filters_open then return end

    local row, updated = flow(imgui,available), false
    for index, group in ipairs(p.filter_groups or rule_filter_groups) do
        local group_name = group[1]
        local label = (index == 1 and "" or " | ") .. t.filters[group_name] .. (language == "en" and ":" or "：")
        local label_width = measured(imgui,label)+1
        row(label_width)
        Text.bold(imgui,label,"##WMPRuleCategory_" .. group_name,label_width,font)
        for i = 2, #group do
            local option, name = group[i], t.filters[group[i]]
            row(measured(imgui,name) + font + 12)
            local changed, enabled = imgui.checkbox(name .. "##WMPRuleFilter_" .. option,p.filter[group_name][option] == true)
            if changed then p:set_filter(group_name,option,enabled); updated = true end
        end
    end
    if updated then p:rule_rows(main,t) end
end

local editors = {"basic","advanced"}

local function select_editor(imgui, main, labels, t, left, available, result)
    local current = App.settings_view(main).general.replacement_editor
    local selected = current == "advanced" and 2 or 1
    local font = imgui.calc_text_size("Ag").y
    local widest = 0
    for _, caption in ipairs(labels.editors) do widest = math.max(widest,measured(imgui,caption)) end
    local combo = math.max(font*4,math.min(widest+font*2.5,available-measured(imgui,t.heading)-font*3))
    imgui.same_line()
    imgui.set_cursor_pos(Vector2f.new(left+available-combo,imgui.get_cursor_pos().y))
    imgui.set_next_item_width(combo)
    local changed, choice = imgui.combo("##WMPReplacementEditor",selected,labels.editors)
    if changed and editors[choice] then
        local ok, reason = main:configure("general",{replacement_editor=editors[choice]})
        if ok then selected=choice else result(ok,reason) end
    end
    return editors[selected]
end

local function assignment_notice(imgui, kind, main, labels, t)
    local options = category(App.settings_view(main),kind)
    if not options.random_enabled then
        Text.wrap(imgui,t[kind] .. " · " .. t.assigned_only .. "   " .. labels.assigned_hint,0xff8bc7f3)
    end
end

function Layout.draw(imgui, p, main, language, t, Table, Rules, limits, result, get_face_panel)
    local u = p.layout_words or copy[language] or copy.zh
    local face = p.face_editor
    local key = face and "Face" or ""
    local labels = panels[language] or panels.zh
    local left, heading_width = imgui.get_cursor_pos().x, width(imgui)
    local opened = imgui.tree_node(t.heading .. (face and "##WMPFaceSources" or "##WMPReplacement"))
    local editor = "advanced"
    if not face then
        local body_x = imgui.get_cursor_pos().x
        editor = select_editor(imgui,main,labels,t,left,heading_width,result)
        imgui.set_cursor_pos(Vector2f.new(body_x,imgui.get_cursor_pos().y))
    end
    if not opened then return false end
    local align_face = face and imgui.indent and imgui.unindent
    if align_face then imgui.unindent(0) end
    if face then imgui.push_id("WMPFace") end
    local function close(open)
        if face then imgui.pop_id() end
        if align_face then imgui.indent(0) end
        imgui.tree_pop()
        return open
    end
    local function notify(message, ok, reason, effect)
        if not ok or (message and reason ~= "unchanged") then result(ok,reason,message,effect) end
    end
    local settings = App.settings_view(main)
    local available, font = width(imgui), imgui.calc_text_size("Ag").y
    local basic = not face and editor == "basic"
    local face_panel = get_face_panel and get_face_panel()
    if basic then
        Basic.draw_modes(imgui,main,language,t,available,notify)
    elseif not face then
        if face_panel then p:share_category(face_panel) end
        select_category(imgui,Table,p,main,settings,t,u,available,font,notify)
        if face_panel then face_panel:draw(imgui,main,language,result) end
    end
    if face then p:refresh(main) end
    local _, dirty, index = App.catalog_view(main)
    local generation = App.hunter_generation(main)
    if settings.general.enabled and not face and dirty and index
        and (p.attempted_index ~= index or p.attempted_generation ~= generation) then
        p.attempted_index, p.attempted_generation = index, generation
        App.resolve_catalog(main)
    end
    if basic then
        assignment_notice(imgui,"npc",main,labels,t)
        assignment_notice(imgui,"hunter",main,labels,t)
        Basic.draw(imgui,p,main,language,t,available,font,notify,face_panel)
        return close(true)
    end
    local connector_height = math.ceil(font*1.65)
    local gutter = math.ceil(font*2.45)
    local paired = available >= font * (language == "en" and 55 or 47)
    local first = paired and math.floor((available-gutter-16)/2) or available
    local second = paired and available-gutter-16-first or available

    p.outfits.reserved_height = paired
    local function role_header()
        character_toolbar(imgui,Table,p,main,t,u,font,first,notify)
        p:role_rows(main,t)
    end
    local function outfits_header()
        outfit_toolbar(imgui,Table,Rules,p,main,language,t,u,font,second,notify)
    end
    local function role_filters()
        table_controls(imgui,Table,p.roles,t,key .. "Roles",font,first,nil,u.clear)
    end
    local function outfit_filters()
        table_controls(imgui,Table,p.outfits,t,key .. "Outfits",font,second,nil,not face and u.clear,p.original)
    end
    local function role_list()
        local edit = not face and p:active_edit()
        local overlay = edit and edit.target.kind == "both" and t.scope_both
            or t["all_" .. (face and "both" or p.kind)]
        render_table(imgui,p.roles,t,key .. "Roles",{t.name,t.id,t.distance},{7,9,4},
            overlay,nil,first,font)
        pager(imgui,p.roles,t,key .. "Roles",font,first)
    end
    local function outfit_list()
        local columns = face and {t.source_name,t.source_id,t.current_status,t.weight}
            or {t.armor,t.preset,t.body,t.weight}
        local units = face and {11,6,4,3} or {6,6,8,3}
        render_table(imgui,p.outfits,t,key .. "Outfits",columns,units,t.all_outfits,nil,second,font)
        pager(imgui,p.outfits,t,key .. "Outfits",font,second)
    end

    if paired then
        local x = imgui.get_cursor_pos().x
        local right_x = x+first+gutter+16
        local function shared_row(left, right)
            draw_group(imgui,left)
            next_column(imgui,right_x)
            draw_group(imgui,right)
        end
        -- Each shared row advances past the taller group, including wrapped controls and feedback.
        shared_row(role_header,outfits_header)
        shared_row(role_filters,outfit_filters)
        draw_group(imgui,role_list)
        next_column(imgui,x+first+8)
        local height = p.roles:render_height(font)
        connector(imgui,"WMPReplacementJoin",gutter,height,math.floor(height/2),0,font)
        next_column(imgui,right_x)
        draw_group(imgui,outfit_list)
    else
        role_header()
        role_filters()
        role_list()
        connector(imgui,"WMPReplacementJoin",available,connector_height,math.floor(connector_height/2),0,font)
        outfits_header()
        outfit_filters()
        outfit_list()
    end

    local left = math.floor((available-8)/2)
    local right = available-left-8
    imgui.spacing()
    directional_divider(imgui,"WMPSelectionDirection",left,right,connector_height,font)
    p:rule_rows(main,t)
    actions(imgui,Table,p,main,t,u,left,right,notify)
    p:rule_rows(main,t)

    imgui.spacing()
    directional_divider(imgui,"WMPRuleDirection",left,right,connector_height,font)
    title(imgui,u.rules,u.record_count:format(#p.all_rules),font,available)
    if not face then assignment_notice(imgui,p.kind,main,labels,t) end
    draw_rule_filters(imgui,Table,p,main,language,t,labels,key .. "Rules",available,font)
    local columns = face and {t.target,t.action,t.members,t.state} or {t.target,t.assign,t.exclude,t.state}
    render_table(imgui,p.rules,t,key .. "Rules",columns,limits.rules,nil,
        function(rule,column) notify(false,p:edit_assignment(main,t,rule,column)) end,available,font)
    pager(imgui,p.rules,t,key .. "Rules",font,available)
    Text.wrap(imgui, u.rule_hint)
    if face then
        if framed_button(imgui,Table,t.restore_face .. "##WMPFaceRestoreDefault",nil,true) then
            notify("rules_saved",p:restore(main))
        end
    end
    return close(true)
end

return Layout
