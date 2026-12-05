local Text = require("WildsMakeoverProject.UI.Text")
local App = require("WildsMakeoverProject.App")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Table = require("WildsMakeoverProject.ReplacementTable")
local Layout = require("WildsMakeoverProject.ReplacementLayout")
local Weighted = require("WildsMakeoverProject.WeightedPicker")
local Panel = {}
Panel.__index = Panel
local empty = {}

local words = {
    zh = { heading="替换规则", nearby="按照距离搜索", reload="刷新套装列表",
        all="本类别全部", all_short="已选整个类别", all_npc="对所有 NPC 进行操作",
        all_hunter="对所有联机猎人进行操作", all_outfits="对全部套装进行操作",
        scope_npc="全部 NPC", scope_hunter="全部联机猎人", scope_both="全部角色",
        hunter="联机猎人", npc="NPC", both="NPC、联机猎人",
        search_hunter_id="搜索猎人 ID", lookup="查询", name="名称", id="ID", distance="距离",
        outfits="套装", armor="胸甲装备", preset="默认预设名", body="套装编号", weight="随机权重",
        apply_weight="应用随机权重", assign="指定", exclude="排除", cross="两类都排除", remove="移除所选",
        rules="替换规则", target="对象", action="规则", members="套装", state="状态", paused="已关闭",
        filters={source="来源",action="动作",kind="对象",external="外置",global="全局",personal="个人",
            assign="指定",exclude="排除",npc="NPC",hunter="联机猎人"}, external="外置", file="来源文件",
        external_states={active="参与匹配",overridden="被外置规则覆盖",invalid="无效",retired="旧 BSFN 迁入规则已停用"},
        read_only="只读", state_conflict="同级冲突", state_winner="优先文件",
        selectors={native_id="原生 ID",visual="外观状态",original_body="原胸槽"},
        search="搜索", select_all="全选", invert="反选", selected="已选", page="页", empty="暂无结果",
        previous="上一页", next_page="下一页", pending="查询中", not_found="未找到猎人",
        akuma="豪鬼", elder="长耳智者", clerk="大集会所无名柜员", songstress="龙人歌姬",
        exception="含个人指定例外", blocked="无可用候选", all_suits="全部套装", skipped="不接管",
        replacement_mode="替换方式",
        assigned_only="仅按指定",
        random_mode="抽选时机", static_timing_note="（对静态方案 NPC 无效）", session="本次启动固定", encounter="每次相遇随机" },
    en = { heading="Replacement Rules", nearby="Search Nearby", reload="Refresh Outfit List",
        all="Entire Category", all_short="Entire category", all_npc="Apply to all NPCs",
        all_hunter="Apply to all remote hunters", all_outfits="Apply to all outfits",
        scope_npc="All NPCs", scope_hunter="All Remote Hunters", scope_both="All Characters",
        hunter="Remote Hunters", npc="NPCs", both="NPCs and remote hunters",
        search_hunter_id="Search Hunter ID", lookup="Find", name="Name", id="ID", distance="Distance",
        outfits="Outfits", armor="Chest Armor", preset="Default Preset", body="Outfit ID", weight="Random Weight",
        apply_weight="Apply Random Weight", assign="Assign", exclude="Exclude", cross="Exclude Both Categories", remove="Remove Selected",
        rules="Replacement Rules", target="Target", action="Rule", members="Outfits", state="Status", paused="Disabled",
        filters={source="Source",action="Action",kind="Target",external="External",global="Global",personal="Personal",
            assign="Assignments",exclude="Exclusions",npc="NPCs",hunter="Remote hunters"}, external="External", file="Source file",
        external_states={active="Eligible",overridden="Overridden by external rule",invalid="Invalid",retired="Legacy BSFN import disabled"},
        read_only="Read only", state_conflict="Same-priority conflict", state_winner="Winning file",
        selectors={native_id="Native ID",visual="Visual state",original_body="Original chest"},
        search="Search", select_all="Select All", invert="Invert", selected="Selected", page="Page", empty="No results",
        previous="Previous page", next_page="Next page", pending="Searching", not_found="Hunter not found",
        akuma="Akuma", elder="Allhearken", clerk="Unnamed Grand Hub clerk", songstress="Wyverian songstress",
        exception="Includes a personal exception", blocked="No eligible candidate", all_suits="All outfits", skipped="Not managed",
        replacement_mode="Category Mode",
        assigned_only="Assignments only",
        random_mode="Draw Timing", static_timing_note="(Does not apply to NPCs in static mode.)", session="Fixed for this session", encounter="Random each encounter" },
}

Panel.labels = words



local common_ids = {"NPC102_00_001", "NPC101_00_004", "NPC102_00_010", "NPC101_00_002",
    "NPC102_00_007", "NPC101_00_006", "NPC102_00_041", "NPC101_00_030", "NPC112_00_021",
    "NPC112_00_014", "NPC111_00_016", "NPC111_00_011", "NPC112_00_024", "NPC101_00_009",
    "NPC112_01_002", "NPC112_00_040", "NPC111_01_003", "NPC112_01_040", "NPC201_00_035",
    "NPC202_01_018", "NPC221_01_008", "NPC101_50_024", "NPC202_14_002"}
local common_names = {NPC112_01_040="clerk", NPC202_01_018="songstress", NPC101_50_024="akuma", NPC202_14_002="elder"}
local limits = { role={12,12,6}, outfit={12,13,11,5}, rules={14,6,16,10} }

local function line(value)
    return type(value) == "string" and value ~= "" and value:gsub("[%c]", " ") or nil
end

local function name_of(main, id, t)
    return t[common_names[id]] or line(App.npc_name(main, id)) or id
end

function Panel.new(display)
    local roles, outfits, rules = Table.new(), Table.new(), Table.new()
    roles.reserved_height = true
    -- 搜索和筛选只改变显示，仍属于表格的勾选项继续参与提交。
    roles.keep_filtered, outfits.keep_filtered, rules.keep_filtered = true, true, true
    return setmetatable({display=display,kind="npc",source="common",hunter_id="",weight="1",filter={source={},action={},kind={}},filter_revision=0,
        roles=roles,outfits=outfits,rules=rules},Panel)
end

function Panel:common_roles(main, t)
    if self.common_language ~= t then
        self.common_language, self.common_rows = t, {}
        for _, raw in ipairs(common_ids) do
            local id = Rules.target_id("npc",raw)
            local name = name_of(main,id,t)
            self.common_rows[#self.common_rows+1] = {id=id,name=name,search=(name .. " " .. id):lower()}
        end
    end
    return self.common_rows
end

function Panel:nearby(main)
    self.roles:clear()
    self.source, self.lookup, self.override = "distance", nil, nil
    if self.kind == "npc" then
        local ok, reason = App.search_npcs(main)
        self.npc_rows = ok and App.npc_rows(main) or empty
        return ok, reason
    end
    self.hunters = empty
    self.hunter_generation = App.hunter_generation(main)
    local ok, rows, reason = pcall(App.nearby_hunters, main)
    if ok and type(rows) == "table" then self.hunters = rows; return true end
    return false, not ok and tostring(rows) or reason or "hunter_search_unavailable"
end

local function reset_roles(panel, kind)
    panel.kind = kind
    panel.roles:clear()
    panel.override, panel.lookup, panel.id_active = nil, nil, false
    panel.source = kind == "hunter" and "distance" or "common"
    panel.hunters, panel.hunter_generation = empty, nil
end

local function follow_category(panel, owner)
    if panel.kind == owner.kind then return end
    reset_roles(panel, owner.kind)
    panel.hunters, panel.hunter_generation = owner.hunters, owner.hunter_generation
end

function Panel:share_category(face_panel)
    if self.category_peer == face_panel then return end
    self.category_peer, face_panel.category_peer = face_panel, self
    follow_category(face_panel, self)
end

function Panel:set_category(main, kind, search_hunters)
    if self.kind == kind then return true, "unchanged" end
    reset_roles(self, kind)
    local ok, reason = true, nil
    if kind == "hunter" and search_hunters ~= false then ok, reason = self:nearby(main) end
    -- 类别切换共用一次猎人搜索。两张表的勾选和筛选各自管理。
    if self.category_peer then follow_category(self.category_peer, self) end
    return ok, reason
end

function Panel:query_hunter(main)
    if self.hunter_id == "" or self.kind ~= "hunter" then return true, "unchanged" end
    self.roles:clear()
    self.lookup, self.override, self.source = nil, nil, "lookup"
    local ok, reason = main:search_hunter(self.hunter_id)
    if ok then self.lookup = {serial=App.hunter_lookup_view(main).serial,id=self.hunter_id} end
    return ok, reason
end

function Panel:role_rows(main, t)
    local source
    if self.source == "common" then source = common_ids
    elseif self.source == "edit" then source = self.override
    elseif self.source == "lookup" then
        local found, ticket = App.hunter_lookup_view(main), self.lookup
        if ticket and found and found.serial == ticket.serial and found.id == ticket.id then source = found.rows end
    elseif self.kind == "npc" then
        source = self.npc_rows
        if source ~= App.npc_rows(main) then source = empty end
    elseif self.hunter_generation == App.hunter_generation(main) then source = self.hunters end
    source = source or empty
    if self.role_source == source and self.role_language == t and self.role_kind == self.kind then return end
    self.role_source, self.role_language, self.role_kind = source, t, self.kind
    local rows, seen = {}, {}
    for _, row in ipairs(source) do
        local raw = type(row) == "string" and row or row.npc_id or row.hunter_id
        local key = self.role_id and self:role_id(raw, type(row) == "table" and row) or Rules.target_id(self.kind, raw)
        if key and not seen[key] then
            local info = type(row) == "table" and row or empty
            local name = line(info.name) or (self.kind == "npc" and name_of(main,key,t)) or key
            local distance = type(info.distance) == "number" and info.distance == info.distance
                and info.distance >= 0 and info.distance < math.huge and info.distance or nil
            rows[#rows+1] = {id=key,name=name,cells={name,key,distance and string.format("%.1f m",distance) or ""},
                sort={[3]=distance or false}, search=(name .. " " .. key .. " " .. (info.identity or "")):lower(),
                gender=info.gender or info.source_gender, identity=info.identity}
            seen[key] = true
        end
    end
    self.roles:rows(rows)
end

function Panel:outfit_rows(main, language)
    local raw = App.catalog_view(main)
    local weights = App.settings_view(main).replacement.weights
    if self.outfit_source == raw and self.outfit_weights == weights and self.outfit_language == language then return end
    self.outfit_source, self.outfit_weights, self.outfit_language = raw, weights, language
    local rows, ids, by_id = {}, {}, {}
    local display = raw and #raw > 0 and self.display:rows(raw, language) or empty
    for _, source in ipairs(display) do
        if source.valid and not source.native_only then
            local id = source.body_id
            local name, chest = line(source.name) or id, line(source.chest_name) or id
            local weight = weights[id] or 1
            local weight_text = string.format("%.8g", weight)
            local row = {id=id,name=name,cells={chest,name,id,weight_text},sort={[4]=weight},
                search=(name .. " " .. chest .. " " .. id .. " " .. weight_text):lower()}
            rows[#rows+1], ids[#ids+1], by_id[id] = row, id, row
        end
    end
    self.catalog_ids, self.outfit_by_id = ids, by_id
    self.outfits:rows(rows)
end

function Panel:rule_status(main, record, t)
    local target, outfits = record.target, record.outfits
    if outfits.scope == "all" then return t.skipped end
    if record.action ~= "assign" then return "" end
    local scope = App.replacement_index(main)[target.kind]
    if Rules.disabled(scope, target.id) then return t.skipped end
    local _, dirty = App.catalog_view(main)
    if dirty then return "" end
    local group, first, second = Rules.for_actor(scope, target.id)
    local weights = App.settings_view(main).replacement.weights
    local has_candidate = false
    for _, id in ipairs(outfits.ids) do
        local category_excluded = Weighted.blocked(id, scope.category_excluded)
        if (group.personal or group.ignore_local_category or not category_excluded) and self.outfit_by_id[id]
            and not Weighted.blocked(id, group.mandatory_exclusions) and not Weighted.blocked(id, first, second)
            and (#outfits.ids == 1 or (weights[id] or 1) > 0) then
            if group.personal and category_excluded then return t.exception end
            has_candidate = true
        end
    end
    return has_candidate and "" or t.blocked
end

function Panel:set_filter(group, key, enabled)
    self.filter[group][key] = enabled or nil
    self.filter_revision = self.filter_revision + 1
    self.rules:reset_page()
end

local function matches_filter(filters, row)
    local source, action, kind = filters.source, filters.action, filters.kind
    if next(source) and not source[row.origin] then return false end
    local record = row.record
    if next(action) and not (record and action[record.action]) then return false end
    if not next(kind) then return true end
    return record and (record.target.kind == "both" or kind[record.target.kind])
end

function Panel:rule_rows(main, t)
    local value = App.settings_view(main)
    local weights = value.replacement.weights
    local source, names = value.replacement.rules, value.hunters.names
    local external = App.external_rule_rows(main)
    if self.rule_external ~= external or self.rule_source ~= source or self.rule_catalog ~= self.outfit_by_id or self.rule_language ~= t
        or self.rule_names ~= names or self.rule_weights ~= weights then
        self.rule_source, self.rule_catalog, self.rule_language = source, self.outfit_by_id, t
        self.rule_names, self.rule_weights, self.rule_external = names, weights, external
        local rows = {}
        local function append(record, key, own, target_label, ids, status, one, entry)
            local action = t[record.action]
            local details = {target_label .. " / " .. action}
            local prefixes, parts = {}, {target_label, action, status}
            if not ids then
                prefixes[1], parts[#parts+1] = t.all_suits, t.all_suits
                details[#details+1] = t.all_suits
            else
                for _, id in ipairs(ids) do
                    local outfit = self.outfit_by_id[id]
                    local label = outfit and outfit.name or id
                    prefixes[#prefixes+1] = label
                    parts[#parts+1], parts[#parts+2] = label, id
                    details[#details+1] = (label ~= id and label .. " | " or "") .. id
                end
            end
            if entry then
                details[#details+1] = t.file .. ": " .. entry.source
                parts[#parts+1] = entry.source
                details[#details+1] = t.read_only
                for _, field in ipairs({"native_id", "visual", "original_body"}) do
                    if own[field] then
                        details[#details+1] = t.selectors[field] .. " " .. own[field]
                        parts[#parts+1] = own[field]
                    end
                end
                if entry.winner then details[#details+1] = t.external_states.overridden .. ": " .. entry.winner end
                for _, clash in ipairs(entry.conflicts or empty) do
                    details[#details+1] = t.state_conflict .. " · " .. clash.source .. " · " .. t.state_winner .. " " .. clash.winner
                    parts[#parts+1] = clash.source
                end
            end
            if status ~= "" then details[#details+1] = status end
            local summary = prefixes[1] .. (#prefixes > 1 and " +" .. (#prefixes-1) or "")
            rows[#rows+1] = {id=key .. (one and ":" .. one or ""),rule_key=key,only=one,record=record,
                global=own.scope == "all", external=entry ~= nil, selectable=entry == nil,
                origin=entry and "external" or (own.scope == "all" and "global" or "personal"),
                cells={target_label,action,summary,status},
                search=table.concat(parts," "):lower(),detail=table.concat(details,"\n")}
        end
        local function add_record(record, entry)
            local own, ids = record.target, record.outfits.ids
            local category = t[own.kind]
            local label = own.scope == "all" and t["scope_"..own.kind] or category
            if own.id then
                local name = own.kind == "npc" and name_of(main,own.id,t) or line(names[own.id]) or own.id
                label = category .. ": " .. name .. (name ~= own.id and " (" .. own.id .. ")" or "")
            end
            local key, status
            if entry then
                key = "external:" .. entry.source
                label = t.external .. " · " .. label
                if own.native_id then label = label .. " · " .. own.native_id end
                if own.visual then label = label .. " · " .. own.visual:match("([^/]+)%.user%.3$") end
                if own.original_body then label = label .. " · " .. own.original_body end
                status = t.external_states[entry.status]
                if entry.status == "active" and record.action == "assign" and Rules.state_rank(own) == 0 then
                    local eligibility = self:rule_status(main,record,t)
                    if eligibility ~= "" then status = eligibility end
                end
                if entry.conflicts then status = status .. " · " .. t.state_conflict end
                status = status .. " · " .. entry.source
            else
                key = Rules.key(record)
                local scope = App.replacement_index(main)[own.kind]
                status = scope and Rules.shadowed(scope, record) and t.external_states.overridden or self:rule_status(main,record,t)
            end
            if record.action == "exclude" and ids then
                for _, id in ipairs(ids) do append(record,key,own,label,{id},status,id,entry) end
            else append(record,key,own,label,ids,status,nil,entry) end
        end
        for _, item in ipairs(external) do
            if item.record then
                add_record(item.record, item)
            else
                -- Inactive source files stay visible in the rule table.
                local reason = tostring(item.error or "")
                local status = t.external_states[item.status] or t.external_states.invalid
                rows[#rows+1] = {id="external:" .. item.source, external=true, selectable=false, origin="external",
                    cells={t.external,"",item.source,status}, search=(t.external .. " " .. item.source .. " " .. status .. " " .. reason):lower(),
                    detail=t.file .. ": " .. item.source .. "\n" .. status .. (reason ~= "" and " " .. reason or "")}
            end
        end
        for _, record in ipairs(source) do add_record(record) end
        self.all_rules, self.cached_filter, self.rules_by_id = rows, nil, {}
        for _, row in ipairs(rows) do self.rules_by_id[row.id] = row end
    end
    if self.cached_filter == self.filter_revision then return end
    self.cached_filter = self.filter_revision
    local rows = self.all_rules
    if next(self.filter.source) or next(self.filter.action) or next(self.filter.kind) then
        rows = {}
        for _, row in ipairs(self.all_rules) do
            if matches_filter(self.filter, row) then rows[#rows+1] = row end
        end
    end
    self.rules.retained_source = self.all_rules
    self.rules:rows(rows,true)
end

function Panel:edit_assignment(main, t, row)
    if row.external then return true, "unchanged" end
    local rule = row.record
    if rule.action ~= "assign" then return true, "unchanged" end
    for _, id in ipairs(rule.outfits.ids) do
        if not self.outfit_by_id[id] then return false, "assigned_outfit_unavailable" end
    end
    local target = rule.target
    self:set_category(main,target.kind,false)
    self.source, self.lookup = "edit", nil
    local id = target.id
    self.override = id and {target.kind == "npc" and {npc_id=id} or {hunter_id=id,name=App.settings_view(main).hunters.names[id]}}
        or empty
    self.roles:clear()
    self.roles:search("")
    self:role_rows(main,t)
    if id then self.roles.selection:click(id) else self.roles:scope() end
    self.outfits:clear()
    self.outfits:search("")
    for _, outfit in ipairs(rule.outfits.ids) do self.outfits.selection:click(outfit,true) end
    return true, "unchanged"
end

function Panel:submit(main, action, both)
    local roles, suits = self.roles, self.outfits
    local names
    if not roles.all and self.kind == "hunter" then
        names = {}
        for _, row in ipairs(roles.source or empty) do
            if roles.selection.selected[row.id] then names[row.id] = row.name end
        end
    end
    return App.edit_replacement(main, action,both and "both" or self.kind,roles.all and "all" or "one",
        not roles.all and roles.selection:ids() or nil,suits.all and "all" or "list",
        not suits.all and suits.selection:ids() or nil,names)
end

function Panel:remove(main)
    local removals = {}
    for _, id in ipairs(self.rules.selection:ids()) do
        local row = self.rules_by_id[id]
        if row and not row.external then
            if row.only then
                local ids = removals[row.rule_key] or {}
                ids[row.only], removals[row.rule_key] = true, ids
            else removals[row.rule_key] = true end
        end
    end
    if not next(removals) then return true, "unchanged" end
    local ok, reason = App.remove_replacement(main, removals)
    if ok and reason ~= "unchanged" then self.rules.selection:clear() end
    return ok, reason
end

local function notify(result, report_success, ok, reason, effect)
    if not ok or (report_success and reason ~= "unchanged") then result(ok,reason,effect) end
end

function Panel:draw_behavior(imgui, main, language, result)
    local t = words[language] or words.zh
    local font = imgui.calc_text_size("Ag").y
    local space = math.max(font * 5, imgui.get_window_size().x - imgui.get_cursor_pos().x - 20)
    imgui.text(t.random_mode)
    imgui.same_line()
    local w = math.max(font * 5, space - imgui.calc_text_size(t.random_mode).x - 12)
    imgui.set_next_item_width(math.min(font * 13, w))
    local changed, value = imgui.combo("##WMPReplacementRandom",
        App.settings_view(main).replacement.random_mode == "session" and 1 or 2,{t.session,t.encounter})
    if changed then notify(result,true,main:configure("replacement",{random_mode=value == 1 and "session" or "load"})) end
    Text.wrap(imgui,t.static_timing_note,nil,true)
end

function Panel:draw(imgui, main, language, result, get_face_panel)
    return Layout.draw(imgui,self,main,language,words[language] or words.zh,Table,Rules,limits,result,get_face_panel)
end

return Panel
