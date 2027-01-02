local App = require("WildsMakeoverProject.App")
local AvmPresets = require("WildsMakeoverProject.AvmPresetMenu")
local Face = require("WildsMakeoverProject.FaceRules")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local List = require("WildsMakeoverProject.UI.BasicRoleList")
local Select = require("WildsMakeoverProject.UI.SearchSelect")
local Table = require("WildsMakeoverProject.ReplacementTable")
local Text = require("WildsMakeoverProject.UI.Text")

local Basic = {}
local empty = {}
local labels = {
    zh = {
        random = "未指定套装的角色随机抽选",
        original = "女性角色外观露原脸时用本身的脸",
        chest = "胸甲", outfit_id = "套装编号", preset = "预设名",
        outfit_global = "套装跟随全局", face_global = "捏脸跟随全局",
        multi_outfit = "从%d个套装抽选", multi_face = "从%d个捏脸抽选",
        male = "男性角色使用女性外观", option = "选项",
        defaults = "默认随机池", outfits = "默认套装池", faces = "默认捏脸池",
        hunters = "附近联机猎人", to_hunters = "切换为联机猎人", to_npcs = "切换为常见 NPC",
        near = "附近 · ", skip_hunter = "对此联机猎人排除全部套装",
        roles = "常见 NPC", outfit = "套装", face = "捏脸", face_id = "ID / 名称",
        action = "操作", variants = "配置差分", pool = "规则", status = "状态", edit = "编辑候选", selected = "%d / %d 项候选",
        restore = "恢复默认", clear = "清空选择",
        default = "跟随全局", skip = "禁用", keep = "保留原脸", advanced = "按进阶规则",
        external = "外置规则优先", unavailable = "当前不可用", skip_hint = "对此 NPC 排除全部套装",
    },
    en = {
        random = "Randomize outfits for characters without an outfit assignment",
        original = "Keep female characters’ own faces in outfits that show the original face",
        chest = "Chest armor", outfit_id = "Outfit ID", preset = "Preset name",
        outfit_global = "Follow global outfits", face_global = "Follow global faces",
        multi_outfit = "Pick from %d outfits", multi_face = "Pick from %d faces",
        male = "Use female outfits for male characters", option = "Option",
        defaults = "Default Random Pools", outfits = "Default outfit pool", faces = "Default face pool",
        hunters = "Nearby Hunters", to_hunters = "Switch to Hunters", to_npcs = "Switch to NPCs",
        near = "Near · ", skip_hunter = "Exclude all outfits for this hunter",
        roles = "Common NPCs", outfit = "Outfit", face = "Face", face_id = "ID / Name",
        action = "Actions", variants = "Configure variants", pool = "Rule", status = "Status", edit = "Edit candidates",
        selected = "%d of %d candidates", restore = "Restore defaults", clear = "Clear selection",
        default = "Follow global rules", skip = "Disable", keep = "Keep original face", advanced = "Advanced rule",
        external = "External rules take priority", unavailable = "Unavailable",
        skip_hint = "Exclude all outfits for this NPC",
    },
}

local function selected(list)
    local result = {}
    for _, id in ipairs(list or empty) do result[id] = true end
    return result
end

local function report(notify, ok, reason, effect)
    notify("rules_saved", ok, reason, effect)
    return ok
end

local function draw_table(imgui, key, columns, weights, available, draw, inner, height)
    local flags = 1 | 16 | 64 | 512
    if inner and inner > available then flags = flags | 16777216 end
    if not imgui.begin_table(key, #columns, flags, Vector2f.new(available, height or 0), inner) then return end
    local span = math.max(40, (inner or available) - #columns * 10)
    local widths = {}
    for index, label in ipairs(columns) do
        widths[index] = math.floor(span * weights[index])
        imgui.table_setup_column(label, 16 | 32, widths[index])
    end
    imgui.table_headers_row()
    draw(widths)
    imgui.end_table()
end

local function text_cell(imgui, col, value, caption)
    imgui.table_set_column_index(col)
    imgui.text(caption or value)
    if imgui.is_item_hovered() then imgui.set_tooltip(value) end
end

local function face_options(state, panel, main, language)
    if not panel then return empty end
    local sources, by_id, status = panel:picker_view(main, language)
    if by_id ~= state.face_index then
        state.face_index, state.faces, state.face_labels = by_id, {}, {}
        for _, row in ipairs(sources) do
            if row.id ~= "original" then
                local detail = row.cells[2]
                local label = detail ~= "" and row.name .. " · " .. detail or row.name
                state.faces[#state.faces + 1] = row
                state.face_labels[row.id] = not row.ready and label .. " · " .. row.cells[3] or label
            end
        end
    end
    return state.faces, status
end

local function face_preview(rule, state, t)
    if not rule then return t.face_global end
    if rule.action == "keep_original" then return t.keep end
    if rule.action ~= "assign" then return t.advanced end
    if #rule.sources > 1 then return t.multi_face:format(#rule.sources) end
    local id = rule.sources[1]
    return state.face_labels[id] or id .. " · " .. t.unavailable
end

local function set_face(main, kind, role, choices)
    local settings = App.settings_view(main)
    local value = settings.face_matching
    -- 与进阶规则一致，猎人捏脸优先存原生身份，显示名称和短 ID。
    local id = role.identity or role.id
    local keys = {[Face.actor(kind, role.id)] = true}
    if #choices == 0 then
        keys[Face.actor(kind, id)] = true
        value = Face.remove(value, keys)
    else
        if id ~= role.id then value = Face.remove(value, keys) end
        local next_value, reason = Face.edit(value, "assign", false, {{kind=kind, id=id}}, choices)
        if not next_value then return false, reason end
        value = next_value
        if kind == "hunter" and role.known_name then
            return main.replacement:save_rules(settings.replacement, kind, {id}, {[id]=role.known_name}, value)
        end
    end
    return main:configure("face_matching", value)
end

local function edit_outfit_pool(main, options, excluded, locked, chosen)
    local changes = {}
    for _, row in ipairs(options) do
        local id = row.id
        local enabled = chosen == nil or chosen[id] == true
        if not locked[id] and (excluded[id] == true) == enabled then changes[id] = enabled end
    end
    return main.replacement:set_pool_members(changes)
end

local function outfit_cells(row)
    return {row.cells and row.cells[1] or row.name, row.id, row.cells and row.cells[2] or row.name}
end

local function face_cells(row)
    return {row.name, row.cells[2], row.cells[3]}
end

local function picker_spec(value, menu, t, available)
    value.labels, value.available = menu, available
    value.clear, value.unavailable = t.clear, t.unavailable
    return value
end

local function draw_pools(imgui, p, main, state, t, menu, available, notify, face_panel, faces, face_status)
    local settings = App.settings_view(main)
    local index = App.replacement_index(main)
    local npc = index.npc.external and index.npc.external.category_excluded or empty
    local hunter = index.hunter.external and index.hunter.external.category_excluded or empty
    local outfits = p.outfits.source or empty
    local rules = settings.replacement.rules
    if state.pool_catalog ~= outfits or state.pool_rules ~= rules or state.pool_unavailable ~= t.unavailable then
        state.pool_catalog, state.pool_rules, state.pool_unavailable = outfits, rules, t.unavailable
        state.pool_excluded = selected(Rules.shared_pool_exclusions(settings.replacement))
        state.pool_outfits = {}
        for _, row in ipairs(outfits) do state.pool_outfits[#state.pool_outfits + 1] = row end
        -- 卸装后保留原排除条目，仍可重新纳入候选。
        local missing = {}
        for id in pairs(state.pool_excluded) do
            if not p.outfit_by_id[id] then missing[#missing + 1] = id end
        end
        table.sort(missing)
        for _, id in ipairs(missing) do
            state.pool_outfits[#state.pool_outfits + 1] = {
                id = id, name = t.unavailable, search = (id .. " " .. t.unavailable):lower(),
            }
        end
    end
    if state.npc_external ~= npc or state.hunter_external ~= hunter then
        state.npc_external, state.hunter_external, state.pool_locked = npc, hunter, {}
        for id in pairs(npc) do
            if hunter[id] then state.pool_locked[id] = true end
        end
    end
    local pool_outfits, excluded, locked = state.pool_outfits, state.pool_excluded, state.pool_locked
    -- 只在候选改变时整理一次，不在悬停期间重复拼接。
    local weights = settings.replacement.weights
    if state.tip_rows ~= pool_outfits or state.tip_locked ~= locked or state.tip_weights ~= weights then
        state.tip_rows, state.tip_locked, state.tip_weights = pool_outfits, locked, weights
        local ids = {}
        for _, row in ipairs(outfits) do
            if not excluded[row.id] and not locked[row.id] and (weights[row.id] or 1) > 0 then ids[#ids+1] = row.id end
        end
        state.pool_count, state.pool_tip = #ids, #ids > 1 and Table.outfit_names(ids, p.outfit_by_id) or nil
    end
    local count = state.pool_count

    imgui.text(t.defaults)
    draw_table(imgui, "WMPSimplePools", {t.pool, t.status, t.action}, {.25, .35, .40}, available, function(widths)
        local function row(title, status, tracker, spec, restore, can_restore)
            imgui.table_next_row(0, 0)
            text_cell(imgui, 0, title)
            text_cell(imgui, 1, spec.tooltip or status, status)
            imgui.table_set_column_index(2)
            local width = math.max(42, widths[3] - 6)
            local reset_width = imgui.calc_text_size(t.restore).x + 18
            local shared = width >= reset_width + 95
            spec.width, spec.value, spec.enabled = shared and width - reset_width - 8 or width, t.edit, #spec.rows > 0
            Select.draw(imgui, tracker, picker_spec(spec, menu, t, available))
            if shared then imgui.same_line() end
            if Table.button(imgui, t.restore .. "##Restore" .. spec.id, shared and reset_width or width, can_restore) then
                restore()
            end
        end

        local can_restore = false
        for _, option in ipairs(pool_outfits) do
            if excluded[option.id] and not locked[option.id] then can_restore = true; break end
        end
        row(t.outfits, t.selected:format(count, #outfits), state.outfit_pool, {
            id = "WMPSimpleOutfitPool", rows = pool_outfits, locked = locked, tooltip = state.pool_tip,
            columns = {t.chest, t.outfit_id, t.preset}, units = {11, 11, 12}, cells = outfit_cells,
            initial = function()
                local checked = {}
                for _, option in ipairs(pool_outfits) do
                    if not excluded[option.id] and not locked[option.id] then checked[option.id] = true end
                end
                return checked
            end,
            choose = function(chosen)
                return report(notify, edit_outfit_pool(main, pool_outfits, excluded, locked, chosen))
            end,
        }, function() report(notify, edit_outfit_pool(main, pool_outfits, excluded, locked, nil)) end, can_restore)

        if not face_panel then return end
        local function restore() return report(notify, face_panel:restore(main)) end
        local pool = settings.face_matching.default_pool
        row(t.faces, face_status, state.face_pool, {
            id = "WMPSimpleFacePool", rows = faces,
            columns = {t.face, t.face_id, t.status}, units = {11, 13, 10}, cells = face_cells,
            initial = function() return selected(pool) end,
            choose = function(_, choices)
                if #choices == 0 then
                    local ok = restore()
                    return ok, ok and selected(App.settings_view(main).face_matching.default_pool)
                end
                local next_value, reason = Face.edit(App.settings_view(main).face_matching, "assign", true, nil, choices)
                if not next_value then return report(notify, false, reason) end
                return report(notify, main:configure("face_matching", next_value))
            end,
        }, restore, true)
    end)
end

local function outfit_preview(group, disabled, excluded, by_id, t)
    if disabled then return t.skip end
    if group then
        if not group.direct then return t.multi_outfit:format(#group.ids) end
        local row = by_id[group.direct]
        return row and table.concat(outfit_cells(row), " · ") or group.direct .. " · " .. t.unavailable
    end
    return excluded and t.advanced or t.outfit_global
end

-- 沿用加入附近角色前整张常见 NPC 表的列宽。翻页、筛选和附近名单都不参与测量。
local function common_name_width(imgui, state, menu, font)
    local common = state.roles.source or empty
    if state.width_source ~= common or state.width_font ~= font then
        local width = imgui.calc_text_size(menu.name).x
        for _, role in ipairs(common) do width = math.max(width, imgui.calc_text_size(role.name).x) end
        state.width_source, state.width_font, state.name_width = common, font, width
    end
    return state.name_width
end

local function name_cell(imgui, role, width, font)
    -- 省略只影响单元格文字，悬停、搜索和规则始终使用完整名称。
    if role.label_width ~= width or role.label_font ~= font then
        role.caption = Text.ellipsize(imgui, role.name, width)
        role.label_width, role.label_font = width, font
    end
    text_cell(imgui, 0, role.name, role.caption)
end

local function draw_roles(imgui, p, main, language, state, t, menu, available, font, notify, face_panel, faces)
    local outfits, by_outfit = p.outfits.source or empty, p.outfit_by_id or empty
    local roles, kind = List.draw_header(imgui, state, main, p, t, menu, available, font)
    local scope = App.replacement_index(main)[kind]
    if state.tip_scope ~= scope or state.tip_catalog ~= by_outfit then
        state.tip_scope, state.tip_catalog, state.outfit_tips = scope, by_outfit, {}
    end
    local value = App.settings_view(main).face_matching
    if state.face_rules ~= value then
        state.face_rules, state.personal_faces = value, {}
        for _, rule in ipairs(value and value.rules or empty) do
            state.personal_faces[Face.actor(rule.target.kind, rule.target.id)] = rule
        end
    end
    local function changed(...)
        if kind == "npc" then state.refresh = true end
        notify(...)
    end

    local variants, open_avm = {}
    local avm_groups = AvmPresets.groups(main)
    local groups = kind == "npc" and avm_groups
    if groups then
        for i = 1, Table.ROWS do
            local role = List.row(state, roles, i)
            if role and variants[role.id] == nil then
                local choices = AvmPresets.row_outfits(main,role.id,groups,by_outfit,state.avm_worn)
                variants[role.id] = #choices > 0
            end
        end
    end

    local columns = {menu.name, menu.id, t.outfit, t.face, t.action}
    local name_w = common_name_width(imgui, state, menu, font)
    local id_w = imgui.calc_text_size("NPC102_00_001").x + 8
    local actions = imgui.calc_text_size(t.default .. t.skip).x + 42
    local variant_width = avm_groups and imgui.calc_text_size(t.variants).x + 22 or 0
    local inline = available >= name_w + id_w + actions + variant_width + font * 13 + 60
    if inline then actions = actions + variant_width end
    local space = math.max(available, name_w + id_w + actions + font * 13 + 60) - 50
    local remaining_columns = space - id_w - name_w - actions - 10
    local fractions = {(name_w + 10) / space, id_w / space, remaining_columns * .54 / space,
        remaining_columns * .46 / space, actions / space}
    local inner = space + 50

    -- 窄表的差分按钮另占一行。实有角色与空行使用相同高度，翻页时不改变表格尺寸。
    local frame_pad, cell_pad, line_gap = Text.input_pad_y, 2, 4
    local frame_height = font + 2 * frame_pad
    local stacked = groups and not inline
    local row_height = math.ceil(frame_height + 2 * cell_pad + (stacked and frame_height + line_gap or 0))
    local scrollbar = math.ceil(font)
    local table_height = math.ceil(font + 2 * cell_pad) + Table.ROWS * row_height
    local scroll_height = inner > available and table_height + scrollbar or nil
    local height = (scroll_height or table_height) + line_gap
    local wheel, step, x = Table.begin_wheel(imgui, "SimpleRoles", roles, roles.pages, available, height)
    if wheel ~= false then
        imgui.push_style_var(11, Vector2f.new(4, frame_pad))
        imgui.push_style_var(14, Vector2f.new(8, line_gap))
        imgui.push_style_var(17, Vector2f.new(4, cell_pad))
        imgui.push_style_var(18, scrollbar)
        draw_table(imgui, "WMPSimpleRoles", columns, fractions, available, function(widths)
            local function draw_role(role)
                local id, alias = role.id, role.identity
                -- 快捷行和常见列表可能命中同一人。控件 ID 独立，操作仍指向同一条规则。
                local key = role.nearby and "Near" .. id or kind == "hunter" and "Hunter" .. id or id
                local assigned = scope.assigned[alias] or scope.assigned[id]
                local disabled = scope.disabled[id] or scope.disabled[alias]
                if assigned and not assigned.direct and not state.outfit_tips[assigned] then
                    state.outfit_tips[assigned] = Table.outfit_names(assigned.ids, by_outfit)
                end
                local excluded = scope.excluded[id] or scope.excluded[alias]
                local face = state.personal_faces[Face.actor(kind, alias or id)] or state.personal_faces[Face.actor(kind, id)]
                local author = scope.external
                local external = author and (author.assigned[id] or author.disabled[id] or author.category_assignment
                    or (author.states and author.states[id]) or author.excluded[id]
                    or author.assigned[alias] or author.disabled[alias] or author.excluded[alias])
                name_cell(imgui, role, widths[1] - 8, font)
                text_cell(imgui, 1, role.display_id or id)
                imgui.table_set_column_index(2)
                Select.draw(imgui, state.outfit_picker, picker_spec({
                    id = "WMPSimpleOutfit" .. key, value = outfit_preview(assigned, disabled, excluded, by_outfit, t),
                    tooltip = not disabled and state.outfit_tips[assigned],
                    width = math.max(46, widths[3] - 8), rows = outfits, personal = true,
                    columns = {t.chest, t.outfit_id, t.preset}, units = {11, 11, 12},
                    cells = outfit_cells, initial = function() return selected(not disabled and assigned and assigned.ids) end,
                    choose = function(_, choices)
                        local choice = #choices == 0 and "default" or choices
                        return report(changed, main.replacement:set_personal_outfit(kind, id, choice, role.known_name, alias))
                    end,
                }, menu, t, available))

                imgui.table_set_column_index(3)
                if face_panel then
                    Select.draw(imgui, state.face_picker, picker_spec({
                        id = "WMPSimpleFace" .. key, value = disabled and t.skip or face_preview(face, state, t),
                        width = math.max(46, widths[4] - 8), rows = faces, personal = true, enabled = not disabled,
                        columns = {t.face, t.face_id, t.status}, units = {11, 13, 10},
                        cells = face_cells, initial = function()
                            return selected(face and face.action == "assign" and face.sources or nil)
                        end,
                        choose = function(_, choices) return report(changed, set_face(main, kind, role, choices)) end,
                    }, menu, t, available))
                end

                imgui.table_set_column_index(4)
                local personal = assigned or disabled or excluded or face
                if Table.button(imgui, t.default .. "##WMPSimpleFollow" .. key, nil, personal, external and t.external) then
                    report(changed, main.replacement:follow_global(kind, id, alias))
                end
                imgui.same_line()
                local hint = kind == "hunter" and t.skip_hunter or t.skip_hint
                if Table.button(imgui, t.skip .. "##WMPSimpleSkip" .. key, nil, not disabled, external and t.external or hint) then
                    report(changed, main.replacement:set_personal_outfit(kind, id, "skip", role.known_name, alias))
                end
                if variants[id] then
                    if inline then imgui.same_line() end
                    if Table.button(imgui,t.variants .. "##WMPSimpleAvm" .. key,nil,true) then open_avm = role end
                end
            end
            for i = 1, Table.ROWS do
                imgui.table_next_row(0, row_height)
                local role = List.row(state, roles, i)
                if role then draw_role(role)
                elseif i == 1 then text_cell(imgui, 0, menu.empty) end
            end
        end, inner, scroll_height)
        imgui.pop_style_var(4)
    end
    Table.end_wheel(imgui, wheel, height, x)
    if step then roles:turn_page(step) end
    if roles.pages > 1 then
        roles:set_page(Table.draw_pager(imgui, menu, "SimpleRoles", roles.page, roles.pages, nil, font * 1.6))
    end
    AvmPresets.draw_popup(imgui,state,main,language,available,changed,open_avm,groups,by_outfit)
end

local columns = {{kind="npc", section="npc", suffix="Npc"}, {kind="hunter", section="hunters", suffix="Hunter"}}
local modes = {
    {caption="random", id="Random", field="random_enabled"},
    {caption="male", id="Male", field="male_to_female"},
    {caption="original", id="KeepFemale", field="keep_original_for_female"},
}

function Basic.draw_modes(imgui, main, language, menu, available, notify)
    local t = labels[language] or labels.zh
    local font = imgui.calc_text_size("Ag").y
    local content = math.max(40, available - 30)
    local npc = math.ceil(math.max(content * .18, imgui.calc_text_size(menu.npc).x + 6, font + 12))
    local hunter = math.ceil(math.max(content * .20, imgui.calc_text_size(menu.hunter).x + 6, font + 12))
    local caption = math.max(font * 7, imgui.calc_text_size(t.option).x + 6, content - npc - hunter)
    local span = caption + npc + hunter
    local inner = span + 30
    draw_table(imgui, "WMPRuleModes", {t.option, menu.npc, menu.hunter},
        {caption / span, npc / span, hunter / span}, available, function(widths)
        for _, mode in ipairs(modes) do
            imgui.table_next_row(0, 0)
            imgui.table_set_column_index(0)
            Text.wrap(imgui, t[mode.caption], nil, false, widths[1] - 4)
            for column, target in ipairs(columns) do
                local settings = App.settings_view(main)
                local category = settings[target.section]
                local original = mode.caption == "original"
                local preferences = settings.face_matching and settings.face_matching.keep_original_for_female
                local enabled = not original or preferences ~= nil
                local value = category[mode.field]
                if original then value = preferences and preferences[target.kind] end
                imgui.table_set_column_index(column)
                local cursor = imgui.get_cursor_pos()
                imgui.set_cursor_pos(Vector2f.new(cursor.x + math.max(0,(widths[column + 1] - font - 8) / 2), cursor.y))
                if not enabled then imgui.begin_disabled(true) end
                local changed, flag = imgui.checkbox("##WMPRule" .. mode.id .. target.suffix, value == true)
                if not enabled then imgui.end_disabled() end
                if changed and enabled then
                    local section, change = target.section, {[mode.field]=flag}
                    if original then
                        section = "face_matching"
                        local flags = {npc=preferences.npc, hunter=preferences.hunter}
                        flags[target.kind] = flag
                        change[mode.field] = flags
                    end
                    report(notify, main:configure(section, change))
                end
            end
        end
    end, inner, inner > available and math.ceil(font * 12) or nil)
end

function Basic.draw(imgui, p, main, language, menu, available, font, notify, face_panel)
    local state = p.basic
    if not state then
        state = List.new()
        state.outfit_picker, state.face_picker, state.outfit_pool, state.face_pool = {}, {}, {}, {}
        state.face_labels, state.avm_worn = {}, {}
        p.basic = state
    end
    local t = labels[language] or labels.zh
    p:outfit_rows(main, language)
    local faces, face_status = face_options(state, face_panel, main, language)
    Text.divider(imgui)
    draw_pools(imgui, p, main, state, t, menu, available, notify, face_panel, faces, face_status)
    Text.divider(imgui)
    draw_roles(imgui, p, main, language, state, t, menu, available, font, notify, face_panel, faces)
end

return Basic
