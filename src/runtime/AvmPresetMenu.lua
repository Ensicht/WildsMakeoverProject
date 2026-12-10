local App = require("WildsMakeoverProject.App")
local Avm = require("WildsMakeoverProject.AvmPresets")
local Identity = require("WildsMakeoverProject.NpcIdentity")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Select = require("WildsMakeoverProject.UI.SearchSelect")
local Text = require("WildsMakeoverProject.UI.Text")

local Menu = {}
local empty = {}
local words = {
    zh={heading="NPC 套装差分", choose="选择 NPC", outfit="套装", main="主预设", follow="跟随默认", missing="预设不可用",
        backend="应用 NPC 差分需要 BoneSystem 或 UBS。", failed="差分应用失败", deferred="差分等待模型就绪", close="关闭"},
    en={heading="NPC Armor Variants", choose="Select NPC", outfit="Outfit", main="Main preset", follow="Use default", missing="Preset unavailable",
        backend="NPC variants require BoneSystem or UBS.", failed="Variant could not be applied", deferred="Waiting for the NPC model", close="Close"},
}

function Menu.groups(main)
    if main.store.outfit_source ~= "avm" then return end
    local _, dirty, index = App.catalog_view(main)
    local groups = not dirty and index and index.avm_presets
    if groups and next(groups) then return groups end
end

local function has_presets(groups, body)
    return groups[body] and #groups[body] > 0
end

local function worn_outfit(main, id, groups, cache)
    local driver, runtime = main.driver, main.hunters.runtime
    if not driver or not driver.native or runtime.event_loading or runtime.wait_fade then return end
    local now = runtime.now()
    local current = cache[id]
    if current and current.generation == driver.generation and current.groups == groups and now < current.due then
        return current.outfit
    end
    local outfit
    for _, member in ipairs(Identity.members(id)) do
        local ok, found, token = pcall(driver.native.variant_target, driver.native, member, groups)
        if ok and found then outfit = token.outfit; break end
    end
    cache[id] = {generation=driver.generation, groups=groups, due=now+1, outfit=outfit}
    return outfit
end

function Menu.row_outfits(main, id, groups, by_outfit, cache)
    local scope = App.replacement_index(main).npc
    if Rules.disabled(scope,id) then return empty end
    local rows, seen = {}, {}
    local function add(body)
        local row = by_outfit[body]
        if row and has_presets(groups,body) and not seen[body] then
            rows[#rows+1], seen[body] = row, true
        end
    end
    add(worn_outfit(main,id,groups,cache))
    local assigned = Rules.for_actor(scope,id)
    for _, body in ipairs(assigned and assigned.ids or empty) do add(body) end
    return rows
end

local function roles(state, panel, main, labels)
    if state.role_labels == labels then return end
    state.role_labels, state.roles, state.names = labels, {}, {}
    local common = {}
    for _, row in ipairs(panel:common_roles(main,labels)) do common[row.id] = row.name end
    for _, native_id in ipairs(main.reader.ordered_ids) do
        local id = Identity.rule_id(native_id)
        if not state.names[id] then
            local name = common[id] or App.npc_name(main,id) or id
            state.names[id] = name
            state.roles[#state.roles + 1] = {id=id,name=name,search=(name .. " " .. id):lower()}
        end
    end
end

local function draw_config(imgui, main, t, state, outfits, groups, width, notify, preferred)
    local bodies, titles, positions = {}, {}, {}
    for _, row in ipairs(outfits) do
        bodies[#bodies+1], titles[#titles+1] = row.id, row.name .. " · " .. row.id
        positions[row.id] = #bodies
    end
    local active = positions[state.outfit] or positions[preferred] or 1
    if #bodies > 1 then
        imgui.set_next_item_width(width)
        local changed, choice = imgui.combo(t.outfit .. "##WMPAvmOutfit", active, titles)
        if changed and bodies[choice] then active = choice end
    else
        imgui.text(titles[active])
    end
    local body = bodies[active]
    state.outfit = body
    local group_rows = groups[body]
    local labels, group_width = {}, 0
    for i, group in ipairs(group_rows) do
        local label = group.name ~= "" and group.name or t.main
        local label_width = imgui.calc_text_size(label).x
        labels[i] = {text=label,width=label_width}
        group_width = math.max(group_width,label_width)
    end
    for i, group in ipairs(group_rows) do
        local choices = Avm.choices(App.settings_view(main), state.npc, body) or empty
        local follow = group.default and group.default ~= "" and t.follow .. " · " .. group.default or t.follow
        local presets, selected = {follow}, 1
        for j, name in ipairs(group.presets) do
            presets[j+1] = name
            if choices[group.name] == name then selected = j+1 end
        end
        if selected == 1 and choices[group.name] then
            selected = #presets + 1
            presets[selected] = choices[group.name] .. " · " .. t.missing
        end
        local label = labels[i]
        imgui.text(label.text)
        imgui.same_line()
        local cursor = imgui.get_cursor_pos()
        imgui.set_cursor_pos(Vector2f.new(cursor.x + group_width - label.width,cursor.y))
        imgui.set_next_item_width(width)
        local edited, preset = imgui.combo("##WMPAvmGroup" .. i, selected, presets)
        if edited and preset and preset >= 1 and preset <= #group.presets + 1 then
            notify("avm_presets_saved",main.replacement:set_avm_preset(state.npc,body,group.name,group.presets[preset - 1]))
        end
    end
    local receipts = main.live_reload and main.live_reload.variant_rows
    for _, id in ipairs(Identity.members(state.npc)) do
        local receipt = receipts and receipts[id]
        if receipt and receipt.outfit == body and (receipt.status == "failed" or receipt.status == "deferred") then
            Text.feedback(imgui, t[receipt.status], "##WMPAvmFeedback_" .. id)
        end
    end
end

function Menu.draw_popup(imgui, state, main, language, available, notify, row, groups, by_outfit)
    local popup = "WMPSimpleAvmConfig"
    if row then
        state.avm_popup = {npc=row.id, name=row.name}
        imgui.open_popup(popup)
    end
    local selected = state.avm_popup
    if not selected then return end
    if not imgui.begin_popup(popup) then state.avm_popup = nil; return end
    local outfits = groups and Menu.row_outfits(main,selected.npc,groups,by_outfit,state.avm_worn) or empty
    local t = words[language] or words.zh
    if #outfits == 0 then
        imgui.close_current_popup()
    else
        imgui.text(selected.name)
        if main.skeleton and main.skeleton.missing then
            imgui.text(t.backend)
        else
            draw_config(imgui,main,t,selected,outfits,groups,math.min(available,420),notify)
        end
        if imgui.button(t.close .. "##WMPAvmClose") then imgui.close_current_popup() end
    end
    imgui.end_popup()
end

function Menu.draw(imgui, panel, main, language, labels, available, notify)
    local groups = Menu.groups(main)
    if not groups or not main.reader then return end
    local t = words[language] or words.zh
    if not imgui.tree_node(t.heading .. "##WMPAvmPresets") then return end
    if main.skeleton and main.skeleton.missing then
        imgui.text(t.backend)
        imgui.tree_pop()
        return
    end
    local state = panel.avm_menu or {picker={}}
    panel.avm_menu = state
    roles(state,panel,main,labels)
    local width = math.min(available, 420)
    Select.draw(imgui,state.picker,{
        id="WMPAvmNpc", value=state.names[state.npc] or t.choose, width=width, available=available,
        rows=state.roles, personal=true, labels=labels, columns={labels.name,labels.id}, units={3,2},
        cells=function(row) return {row.name,row.id} end, unavailable=t.missing,
        initial=function() return state.npc and {[state.npc]=true} or {} end,
        choose=function(_, ids)
            state.npc, state.outfit = ids[1], nil
            return true, state.npc and {[state.npc]=true} or {}
        end,
    })
    if state.npc then
        panel:outfit_rows(main,language,labels)
        local outfits = {}
        for _, row in ipairs(panel.outfits.source or empty) do
            if has_presets(groups,row.id) then outfits[#outfits+1] = row end
        end
        if #outfits > 0 then
            local assignment = App.replacement_index(main).npc.assigned[state.npc]
            draw_config(imgui,main,t,state,outfits,groups,width,notify,assignment and assignment.direct)
        end
    end
    imgui.tree_pop()
end

return Menu
