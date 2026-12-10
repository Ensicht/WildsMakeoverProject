local Text = require("WildsMakeoverProject.UI.Text")
local BatchSelection = require("WildsMakeoverProject.BatchSelection")
local SelectionTable = require("WildsMakeoverProject.SelectionTable")
local UI = {}
local labels = {
    zh = {
        title="联机猎人外观", enabled="启用", language="语言 / Language", rules="替换规则",
        random="随机模式", session="本次启动固定", load="每次相遇随机", refresh="重新读取套装", apply="应用到在场猎人",
        debug="状态与诊断", report="写出报告", version="版本", status="状态", ready="就绪", loading="场景加载中",
        auto_report="发生异常时自动写出报告",
        conversion="男猎人使用女性外观", converted_pool="普通男女猎人均使用女性套装；特殊整套保持原生",
        conversion_empty="未检测到可用女性套装，男猎人转换不运行",
        fault="已停止：接口检查失败", initializing="等待装备目录", pending="待处理", female="女性套装", male="男性套装",
        pool="套装选择池", default="默认随机池", excluded="禁用池", rare="稀有池", common="常见池",
        move_default="默认池", move_excluded="禁用池", move_rare="稀有池", move_common="常见池",
        exclude_switch="启用套装禁用", rare_switch="启用稀有池", common_switch="启用常见池",
        search="搜索套装", chest_name="胸甲装备", outfit_id="套装编号", preset="默认预设名", controls="状态",
        select_all="全选", clear_selection="清空选择", selected="已选", page_label="页",
        move_to="移动到：", available="可用", batch_saved="已保存，等待下次新的随机抽取",
        batch_failed="移动未保存",
        chance="随机概率", pool_chance="设定概率", save="保存", actual="本池实际概率", empty="没有匹配的套装",
        empty_switch="已关闭（列表为空）", invalid="资源验证未通过", awaiting="待验证",
        help="先抽池子，再在池内等概率抽套装。空池不占概率，默认池获得余量；默认池为空时按剩余有效概率归一。0% 的池不抽。",
        chance_hint="仅指新的随机抽取。已分配的套装复用原结果。",
        bad_chance="输入无效：只能填 0～100，最多四位小数。",
        bad_total="不能保存：对同一性别启用且有候选的池子，概率合计超过 100%。关闭或空池不占概率。",
        not_saved="尚未保存；已保存设定：%.4f%%。",
        saved="已保存 %.4f%%，下次新的随机选择使用；不立即刷新在场猎人。",
        save_failed="未保存，仍保留之前的设定。",
        paused="本池已暂停；名单保留，成员按默认候选处理。",
        no_candidate="本池当前无可用的同性别候选时，实际概率为 0。",
        normalized="默认池无候选，剩余非空且正概率的池按比例分配到 100%。",
        invalid_rates="概率配置无效：受影响性别暂按未禁用套装普通等概率随机。请修正并保存概率。",
        zero_probability="当前没有正概率候选，不进行随机替换。",
        all_excluded="当前可用套装全部禁用，不进行替换。",
        legacy="旧版逐套数值已停用并保留供参考；请用按钮重新选择稀有池或常见池。",
        all_pending="等待首次联机猎人加载，验证套装目录", only_female="未检测到男猎人套装，仅修改联机女猎人外观",
        only_male="未检测到女猎人套装，仅修改联机男猎人外观", both="已检测到男女套装，实际替换仍按猎人性别匹配",
        none="未检测到可用套装，保留原生外观", stopped="联机猎人外观已停用",
        native_only="特殊整套：由原生处理，不参与替换",
        native_only_action="原生处理",
        special_male="男性配置只有特殊整套，不启用男猎人外观替换",
        special_female="女性配置只有特殊整套，不启用女猎人外观替换",
        special_both="只有特殊整套配置，所有猎人保持原生处理",
        page="第 %d / %d 页 · %d 套", pool_count="可随机候选：女 %d 套 / 男 %d 套",
    },
    en = {
        title="Remote Hunter Outfits", enabled="Enabled", language="Language / 语言", rules="Replacement",
        random="Random mode", session="Keep per hunter", load="Randomize per encounter", refresh="Reload outfits", apply="Apply to present hunters",
        debug="Status and diagnostics", report="Write report", version="Version", status="Status", ready="Ready", loading="Scene loading",
        auto_report="Automatically write report on error",
        conversion="Female appearance for male hunters", converted_pool="Ordinary hunters use female outfits; special full sets remain native",
        conversion_empty="No valid female outfits; male conversion inactive",
        fault="Stopped: interface check failed", initializing="Waiting for armor catalog", pending="Pending", female="Female outfits", male="Male outfits",
        pool="Outfit pools", default="Default pool", excluded="Excluded pool", rare="Rare pool", common="Common pool",
        move_default="Default pool", move_excluded="Excluded pool", move_rare="Rare pool", move_common="Common pool",
        exclude_switch="Enable exclusions", rare_switch="Enable rare pool", common_switch="Enable common pool",
        search="Search outfits", chest_name="Chest armor", outfit_id="Outfit ID", preset="Default preset", controls="Status",
        select_all="Select all", clear_selection="Clear selection", selected="Selected", page_label="Page",
        move_to="Move to:", available="Ready", batch_saved="Saved for future random selections",
        batch_failed="Move not saved",
        chance="Random chance", pool_chance="Configured chance", save="Save", actual="Effective pool chance", empty="No matching outfits",
        empty_switch="Off (empty list)", invalid="Resource validation failed", awaiting="Not yet validated",
        help="Draw a pool, then an equally likely outfit within it. Empty pools receive no probability; defaults receive the remainder. Without defaults, normalize remaining positive pool probabilities. A 0% pool is not drawn.",
        chance_hint="Applies to new random draws. Existing assignments retain their result.",
        bad_chance="Invalid input: enter 0-100 with at most four decimal places.",
        bad_total="Not saved: enabled pools with eligible outfits for the same gender exceed 100% in total. Off or empty pools consume no probability.",
        not_saved="Unsaved edit; saved setting: %.4f%%.",
        saved="Saved %.4f%% for future random selections; present hunters are not reloaded.",
        save_failed="Not saved; the previous setting remains unchanged.",
        paused="Pool paused; membership is retained, but outfits behave as default candidates.",
        no_candidate="A pool with no eligible same-gender candidates has 0% effective chance.",
        normalized="No default candidates: nonempty positive pools are proportionally normalized to 100%.",
        invalid_rates="Invalid probability settings: affected genders temporarily use uniform non-excluded outfits. Correct and save the probabilities.",
        zero_probability="No positive-probability candidates; random replacement is inactive.",
        all_excluded="All valid outfits are excluded; replacement is inactive.",
        legacy="Old per-outfit numbers are inactive and retained for reference. Move outfits into Rare or Common with the buttons.",
        all_pending="Waiting for a remote hunter to validate the outfit catalog", only_female="No male outfits detected; only female remote hunters are changed",
        only_male="No female outfits detected; only male remote hunters are changed", both="Male and female outfits detected; replacement remains same-gender",
        none="No valid outfits; original appearance retained", stopped="Remote hunter outfits disabled",
        native_only="Special full set: native handling only; excluded from replacement",
        native_only_action="Native only",
        special_male="Only special full sets found for males; male hunter replacement is inactive",
        special_female="Only special full sets found for females; female hunter replacement is inactive",
        special_both="Only special full sets found; all hunters retain native handling",
        page="Page %d / %d · %d outfits", pool_count="Random candidates: %d female / %d male",
    },
}
local groups = { "default", "excluded", "rare", "common" }
local switches = {
    excluded={key="pool_exclusions_enabled",label="exclude_switch"},
    rare={key="rare_pool_enabled",label="rare_switch"}, common={key="common_pool_enabled",label="common_switch"},
}
local menu = { search="", pages={}, drafts={}, invalid={}, draft_configs={}, draft_rows={}, saved={},
    selections={}, transfers={} }
local page_size = 12

function UI.tier_color(tier)
    if tier=="rare" then return 0xFF4099FF end
    if tier=="common" then return 0xFFEEAA55 end
    return 0xFFFFFFFF
end

local function chance_value(raw, key, actions)
    local number = tonumber(raw)
    if not number or number ~= number or number < 0 or number > 100
        or math.abs(number*10000-math.floor(number*10000+0.5))>=0.0000001 then return nil, "range" end
    if actions.validate_probability then
        local valid, reason = actions.validate_probability({[key]=number})
        if not valid then return nil, reason or "total" end
    end
    return number
end

local wrap, colored_text = Text.wrap, Text.colored
UI.wrap_text = wrap

local function tooltip(imgui,value)
    if imgui.is_item_hovered and imgui.is_item_hovered() and imgui.begin_tooltip and imgui.end_tooltip then
        -- User names are unformatted text, never printf-style set_tooltip/text_colored.
        imgui.begin_tooltip();wrap(imgui,value);imgui.end_tooltip()
    end
end

function UI.pool_status(config,view)
    if not config.enabled then return "stopped" end
    if not view.catalog_ready then return "all_pending" end
    local counts=view.detected or {}
    local f,m=counts.female or 0,counts.male or 0
    if view.male_to_female then return f>0 and "converted_pool" or "conversion_empty" end
    local special=view.native_only_counts or {}
    if f==0 and m==0 and ((special.female or 0)>0 or (special.male or 0)>0) then return "special_both" end
    if m==0 and (special.male or 0)>0 then return "special_male" end
    if f==0 and (special.female or 0)>0 then return "special_female" end
    if f>0 and m>0 then return "both" end
    if f>0 then return "only_female" end
    if m>0 then return "only_male" end
    return "none"
end

local function draw_table(imgui,config,view,actions,t,group,rows)
    local key = "Pool_" .. group
    local selection = menu.selections[group]
    if not selection then selection = BatchSelection.new(); menu.selections[group] = selection end
    local table_labels = {select_all=t.select_all, clear_selection=t.clear_selection, selected=t.selected,
        page=t.page_label, empty=t.empty}
    SelectionTable.draw(imgui, table_labels, key, rows, {t.chest_name,t.preset,t.outfit_id,t.controls},
        selection, menu.pages, {page_size=page_size,
        compare=function(a,b,column,descending)
            local av,bv
            if column==1 then av,bv=a.source.name,b.source.name
            elseif column==2 then av,bv=a.id,b.id
            elseif column==3 then av,bv=a.cells[4],b.cells[4]
            else av,bv=a.source.craft_order or math.huge,b.source.craft_order or math.huge end
            if av==bv then return a.id<b.id end
            if descending then return av>bv end
            return av<bv
        end,
        cell=function(ui,item,column,value)
            local row=item.source
            if column==2 then
                colored_text(ui,value,UI.tier_color(view.effective_tiers and view.effective_tiers[item.id]))
                local detail=value
                if row.valid and not row.pending and not row.native_only then
                    detail=detail.."\n"..string.format("%s: %.4f%%",t.chance,
                        view.probabilities and view.probabilities[item.id] or 0).."\n"..t.chance_hint
                end
                tooltip(ui,detail)
            else
                ui.text(value)
                if column==1 or column==4 then
                    tooltip(ui,row.native_only and t.native_only or row.pending and t.awaiting
                        or row.valid and (t[row.gender] or t.available) or t.invalid)
                end
            end
        end})
    if #rows==0 then return end
    local ids=selection:ids()
    local can_move=#ids>0 and type(actions.configure_rules)=="function"
    local width=imgui.get_window_size and imgui.get_cursor_pos
        and math.max(100,imgui.get_window_size().x-imgui.get_cursor_pos().x-32) or math.huge
    local used=imgui.calc_text_size(t.move_to).x
    local attempted=false
    imgui.text(t.move_to)
    if imgui.begin_disabled then imgui.begin_disabled(not can_move) end
    for _,destination in ipairs(groups) do
        if destination~=group then
            local title=t["move_"..destination]
            local button_width=imgui.calc_text_size(title).x+20
            if used+button_width+8<=width then imgui.same_line();used=used+button_width+8
            else used=button_width end
            if imgui.button(title.."##WMPPoolMove_"..group.."_"..destination) and can_move and not attempted then
                attempted=true
                local ok,reason=actions.configure_rules(ids,{destination=destination})
                menu.transfers[group]={ok=ok==true,reason=reason}
                if ok then selection.selected,selection.anchor,selection.drag={},nil,nil end
            end
        end
    end
    if imgui.end_disabled then imgui.end_disabled() end
    local transfer=menu.transfers[group]
    if transfer then
        Text.feedback(imgui, transfer.ok and t.batch_saved or t.batch_failed .. ": " .. tostring(transfer.reason or "unknown"),
            "##WMPPoolMoveFeedback_" .. group)
    end
end

local function draw_group(imgui,config,view,actions,t,group)
    local rows,option=menu.filtered[group],switches[group]
    if imgui.set_next_item_open then imgui.set_next_item_open(true,4) end
    local open=imgui.tree_node(t[group].." ("..#rows..")##RHOPoolGroup_"..group)
    if option then
        local empty=not view.rule_counts or (view.rule_counts[group] or 0)==0
        if empty and not (imgui.begin_disabled and imgui.end_disabled) then imgui.text(t.empty_switch)
        else
            if empty then imgui.begin_disabled(true) end
            local changed,value=imgui.checkbox(t[option.label].."##RHOSwitch_"..group,config[option.key])
            if empty then imgui.end_disabled() end
            if changed and not empty then actions.configure({[option.key]=value}) end
        end
    end
    if not open then return end
    if group=="rare" or group=="common" then
        local key=group.."_probability"
        if menu.saved[group]~=config[key] then menu.saved[group]=nil end
        if imgui.set_next_item_width then imgui.set_next_item_width(90) end
        local changed,value=imgui.input_text(t.pool_chance.." (%)##RHOPoolChance_"..group,menu.drafts[group] or tostring(config[key]))
        if changed then menu.drafts[group],menu.saved[group]=value:sub(1,64),nil end
        if menu.drafts[group] and (changed or menu.draft_configs[group] ~= config or menu.draft_rows[group] ~= view.outfits) then
            local _, reason = chance_value(menu.drafts[group], key, actions)
            menu.invalid[group],menu.draft_configs[group]=reason,config
            menu.draft_rows[group]=view.outfits
        end
        imgui.same_line()
        if imgui.button(t.save.."##RHOSavePool_"..group) then
            local number,reason=chance_value(menu.drafts[group] or tostring(config[key]), key, actions)
            if number then
                local accepted, why = actions.configure({[key]=number})
                if accepted ~= false then
                    menu.drafts[group],menu.invalid[group],menu.saved[group]=nil,nil,number
                else menu.invalid[group],menu.saved[group]=why or "save",nil end
            else menu.invalid[group],menu.saved[group]=reason,nil end
        end
        if menu.invalid[group] then
            local error_text = menu.invalid[group]=="total" and t.bad_total
                or (menu.invalid[group]=="save" and t.save_failed or t.bad_chance)
            Text.feedback(imgui, error_text, "##WMPPoolChanceError_" .. group)
        end
        if menu.drafts[group] or menu.invalid[group] then
            Text.feedback(imgui, string.format(t.not_saved,config[key]), "##WMPPoolChanceFeedback_" .. group)
        elseif menu.saved[group] then
            Text.feedback(imgui, string.format(t.saved,menu.saved[group]), "##WMPPoolChanceFeedback_" .. group)
        end
        if not config[option.key] and (view.rule_counts[group] or 0)>0 then wrap(imgui,t.paused) end
    end
    if group~="excluded" and view.catalog_ready then
        local values={}
        for _,sex in ipairs({"female","male"}) do
            if view.detected and (view.detected[sex] or 0)>0 then
                local budget=view.budgets and view.budgets[sex]
                values[#values+1]=string.format("%s %.4f%%",t[sex],budget and budget.rates[group] or 0)
            end
        end
        if #values>0 then wrap(imgui,t.actual..": "..table.concat(values," / ")) end
    end
    draw_table(imgui,config,view,actions,t,group,rows)
    imgui.tree_pop()
end

local function draw_pool(imgui,config,view,actions,t,shared)
    if not view.outfits then return end
    if not shared then
        wrap(imgui,t[UI.pool_status(config,view)])
        if not imgui.tree_node(t.pool.."##RHOPool") then return end
        wrap(imgui,t.help)
    end
    local changed,value=Text.search_input(imgui,"RHOSearch",menu.search,t.search)
    if changed then menu.search,menu.pages=value:sub(1,256),{} end
    if menu.rows~=view.outfits or menu.filter~=menu.search or menu.rules~=config.outfit_rules or menu.language~=t then
        menu.filtered={default={},excluded={},rare={},common={}}
        menu.rows,menu.filter,menu.rules,menu.legacy=view.outfits,menu.search,config.outfit_rules,false
        Text.reset_wrap()
        menu.language=t
        local needle=menu.search:lower()
        for _,row in ipairs(view.outfits) do
            local rule=(config.outfit_rules or {})[row.body_id] or {}
            local group=rule.disabled==true and "excluded" or rule.tier or "default"
            if rule.previous_probability~=nil or rule.previous_weight~=nil then menu.legacy=true end
            if ((row.chest_name or "").." "..row.name.." "..row.body_id):lower():find(needle,1,true) then
                menu.filtered[group][#menu.filtered[group]+1]={id=row.body_id,source=row,selectable=not row.native_only,
                    cells={row.chest_name or row.body_id,row.name,row.body_id,
                        row.native_only and t.native_only_action or row.pending and t.awaiting or row.valid and t.available or t.invalid}}
            end
        end
    end
    if menu.legacy then wrap(imgui,t.legacy) end
    local warnings={}
    if config.pool_probability_error then wrap(imgui,t.invalid_rates,0xFF4099FF);warnings.invalid_rates=true end
    for _,sex in ipairs({"female","male"}) do
        local status=view.budgets and view.budgets[sex] and view.budgets[sex].status
        if status=="renormalized" then status="normalized" end
        if t[status] and status~="ready" and not warnings[status] then wrap(imgui,t[status],0xFF4099FF);warnings[status]=true end
    end
    imgui.text(string.format(t.pool_count,view.female or 0,view.male or 0))
    for _,group in ipairs(groups) do draw_group(imgui,config,view,actions,t,group) end
    if not shared then imgui.tree_pop() end
end

function UI.draw_shared(imgui, config, view, actions, language)
    draw_pool(imgui, config, view, actions, labels[language] or labels.zh, true)
end

function UI.draw(imgui,config,view,actions)
    local t=labels[config.language] or labels.zh
    if not imgui.tree_node(t.title.."##RemoteHunterOutfits") then return end
    local changed,value=imgui.checkbox(t.enabled.."##RHOEnabled",config.enabled)
    if changed then actions.configure({enabled=value}) end
    changed,value=imgui.combo(t.language.."##RHOLanguage",config.language=="en" and 2 or 1,{"中文","English"})
    if changed then actions.configure({language=value==2 and "en" or "zh"}) end
    draw_pool(imgui,config,view,actions,t)
    if imgui.tree_node(t.rules.."##RHORules") then
        changed,value=imgui.checkbox(t.conversion.."##RHOGender",config.male_to_female)
        if changed then actions.configure({male_to_female=value}) end
        changed,value=imgui.combo(t.random.."##RHORandom",config.random_mode=="load" and 2 or 1,{t.session,t.load})
        if changed then actions.configure({random_mode=value==2 and "load" or "session"}) end
        if imgui.button(t.refresh.."##RHORefresh") then actions.refresh() end
        if actions.apply and imgui.button(t.apply.."##RHOApply") then actions.apply() end
        imgui.tree_pop()
    end
    if imgui.tree_node(t.debug.."##RHODebug") then
        imgui.text(t.version..": "..view.version);imgui.text(t.status..": "..(t[view.status] or t.initializing))
        imgui.text(t.female..": "..tostring(view.female or 0));imgui.text(t.male..": "..tostring(view.male or 0))
        if view.pending~=nil then imgui.text(t.pending..": "..tostring(view.pending)) end
        changed,value=imgui.checkbox(t.auto_report.."##RHOAutoErrorReport",config.auto_error_report)
        if changed then actions.configure_error_report(value) end
        if imgui.button(t.report.."##RHOReport") then actions.report() end
        imgui.tree_pop()
    end
    imgui.tree_pop()
end

return UI
