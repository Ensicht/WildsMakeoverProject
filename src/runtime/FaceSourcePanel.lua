-- The face editor shares the replacement layout, including its native
-- search controls, rule gestures and pagination. Only rule data differs.
local App = require("WildsMakeoverProject.App")
local Values = require("WildsMakeoverProject.Config.Values")
local Base = require("WildsMakeoverProject.ReplacementMenu")
local Table = require("WildsMakeoverProject.ReplacementTable")
local Layout = require("WildsMakeoverProject.ReplacementLayout")
local OutfitRules = require("WildsMakeoverProject.ReplacementRules")
local Rules = require("WildsMakeoverProject.FaceRules")
local Sources = require("WildsMakeoverProject.Remote.FaceSources")

local Panel = setmetatable({}, {__index=Base})
Panel.__index = Panel
local empty = {}
local module_directory = assert(debug.getinfo(1,"S").source:match("^@(.+[\\/])"))
local labels = {
    zh = {
        heading="捏脸数据来源", outfits="捏脸", reload="刷新捏脸列表", all="全部角色",
        all_both="对 NPC 和联机猎人进行操作", source_name="捏脸来源", source_id="ID / 名称", current_status="当前状态",
        members="捏脸来源", keep_original="保留原脸", original="女性角色使用原脸", restore_face="恢复默认捏脸池",
        default="默认捏脸池", local_face="本机捏脸", local_id="本机", saved="保存的外观方案 %d", preset="捏脸预设 %d",
        ready="可用", male="男性捏脸，跳过", pending="等待读取", unsupported="当前接口不支持", empty="暂无结果",
        empty_slot="空槽，跳过", disabled_weight="权重为 0", unavailable="当前无可用候选",
        fallback="回退内置池", pool_ready="可用 %d/%d", cache_wait="待缓存",
        static_pool="本轮用所选池", static_fallback="本轮回退内置池",
        static_partial="本轮部分回退", static_previous="本轮沿用旧池", inapplicable="不适用于所选角色",
        rule_hint="先应用个人规则，再应用女性原脸规则，最后从默认捏脸池抽选。",
        NPC112_01_002="洛塔", NPC112_00_040="菲丽齐塔", NPC112_01_040="无名柜员", NPC102_00_041="娜迪亚",
        NPC102_00_007="奥利维娅", NPC112_00_021="艾丽莎", NPC112_00_014="米娜", NPC112_00_024="夜雾",
    },
    en = {
        heading="Face Data Sources", outfits="Faces", reload="Refresh Face List", all="All Characters",
        all_both="Apply to NPCs and remote hunters", source_name="Face Source", source_id="ID / Name", current_status="Status",
        members="Face Sources", keep_original="Keep Original Face", original="Female characters keep their original faces",
        restore_face="Restore Default Face Pool", default="Default Face Pool", local_face="Local hunter", local_id="Local",
        saved="Saved appearance %d", preset="Face preset %d", ready="Available", male="Male face, skipped",
        pending="Waiting for data", unsupported="Unsupported source", empty="No results",
        empty_slot="Empty slot, skipped", disabled_weight="Weight is 0", unavailable="No available source",
        fallback="Built-in fallback", pool_ready="Available %d/%d", cache_wait="Cache pending",
        static_pool="Static uses selected pool", static_fallback="Static used built-in pool",
        static_partial="Static used some defaults", static_previous="Static uses startup pool", inapplicable="Unavailable for these targets",
        rule_hint="Personal rules apply first, then the female original-face rule, then the default face pool.",
        NPC112_01_002="Lotta", NPC112_00_040="Felicita", NPC112_01_040="Unnamed clerk", NPC102_00_041="Nadia",
        NPC102_00_007="Olivia", NPC112_00_021="Alessa", NPC112_00_014="Mina", NPC112_00_024="Nightmist",
    },
}
local layout = {}
for lang, t in pairs(labels) do
    local words = Values.copy(Base.labels[lang])
    for key, value in pairs(t) do words[key] = value end
    words.filters.keep_original = t.keep_original
    labels[lang] = words
    local en = lang == "en"
    layout[lang] = {
        roles=en and "Characters" or "角色", rules=en and "Saved Rules" or "已保存规则",
        rule_hint=t.rule_hint, choose=en and "Choose characters and faces" or "选择角色和捏脸",
        choose_role=en and "Choose characters" or "选择角色", choose_outfit=en and "Choose faces" or "选择捏脸",
        add_assign=en and "Add Assignment" or "添加指定规则", add_exclude=en and "Add Exclusion" or "添加排除规则",
        count=en and "%d selected" or "已选 %d 项", record_count=en and "%d entries" or "%d 项",
        role_count=en and "%s and %d total" or "%s等%d项", weight=words.weight, remove=en and "Remove Selected Rules" or "移除所选规则",
        clear=en and "Leave All Characters" or "退出全部", summary="%s · %s",
        remove_count=en and "%d rules selected" or "已选 %d 条规则",
        remove_hint=en and "No rules selected" or "未选中规则",
    }
end

local npc_gender
local function genders()
    if npc_gender then return npc_gender end
    npc_gender = {}
    -- REF removes its autorun search path after installing the scripts.
    local inventory = assert(loadfile(module_directory .. "StaticInventory.lua"))()
    for _, state in ipairs(inventory) do
        local _, id = Rules.actor("npc",state.npc)
        if state.gender ~= nil and npc_gender[id] ~= "mixed" then
            npc_gender[id] = npc_gender[id] == nil and state.gender
                or npc_gender[id] == state.gender and state.gender or "mixed"
        end
    end
    return npc_gender
end

function Panel.new()
    local self = Base.new(nil)
    self.face_editor = true
    self.roles.keep_filtered, self.outfits.keep_filtered, self.rules.keep_filtered = true, true, true
    self.filter_groups = {{"source","global","personal"},{"action","assign","exclude","keep_original"},{"kind","npc","hunter"}}
    return setmetatable(self, Panel)
end

function Panel:role_id(raw, info)
    local _, id = Rules.actor(self.kind, self.kind == "hunter" and info and info.identity or raw)
    return id
end

function Panel:npc_is_female(id)
    return genders()[id] == 1
end

function Panel:genders_for(main, id, identity, sex)
    if self.kind == "npc" then return sex == 1 or (sex == nil and self:npc_is_female(id)) end
    if sex ~= nil then return sex == 1 or sex == "female" end
    local runtime = main.hunters and main.hunters.runtime
    for _, record in pairs(runtime and runtime.state and runtime.state.records or empty) do
        if record.hunter_id == (identity or id) or record.assignment_id == id then
            return record.source and record.source.gender == "female"
        end
    end
    return false
end

function Panel:targets(main)
    local result = {}
    local selected = self.roles.selection.selected
    for _, role in ipairs(self.roles.source or empty) do
        if selected[role.id] then
            result[#result+1] = {kind=self.kind, id=role.id, name=role.known_name,
                female=self:genders_for(main, role.id, role.identity, role.gender)}
        end
    end
    return result
end

function Panel:can_keep_original(main)
    if self.roles.all then return true end
    for _, target in ipairs(self:targets(main)) do if target.female then return true end end
    return false
end

function Panel:refresh(main, forced)
    local service = main.face_sources
    if self.open and self.service == service and not forced then return end
    local value = App.settings_view(main).face_matching
    if forced and main.configure_face_sources then
        main:configure_face_sources(Rules.references(value),value)
        service = main.face_sources
    elseif forced and main.refresh_personal_faces then
        main:refresh_personal_faces(Rules.references(value),true)
    end
    self.open, self.service = true, service
    local ok, catalog
    if service then ok, catalog = pcall(service.catalog, service, true) end
    self.catalog = ok and catalog or {}
end

local function source_name(t, source)
    if source.kind == "local" then return t.local_face end
    if source.kind == "npc" then return t[source.npc_id] or source.npc_id end
    return t[source.kind]:format(source.slot)
end

function Panel:outfit_rows(main, language, t)
    local value = App.settings_view(main).face_matching
    if self.row_catalog == self.catalog and self.row_value == value and self.row_language == language then return end
    self.row_catalog, self.row_value, self.row_language = self.catalog, value, language
    local rows, by_id = {}, {}
    rows[1] = {id="original",pinned=true,cells={t.original,"—","","—"}, checked=function() return self.original end,
        enabled=function() return self.outfits.selection:count() == 0 end, toggle=function() self.original = not self.original end}
    local function add(source)
        local id = source.id
        local name = source_name(t, source)
        local detail = source.kind == "local" and t.local_id or (source.npc_id or source.name or tostring(source.slot))
        local weight = value.weights[id] or 1
        local status = weight == 0 and t.disabled_weight or t[source.status] or t.pending
        local row = {id=id,name=name,cells={name,detail,status,("%.8g"):format(weight)},
            search=(name .. " " .. detail .. " " .. id .. " " .. status):lower(),
            sort={[4]=weight}, ready=source.status == "ready", enabled=function() return not self.original end}
        rows[#rows+1], by_id[id] = row, row
    end
    for _, source in ipairs(self.catalog or empty) do add(source) end
    -- A cleared or temporarily unloaded slot stays removable from saved rules.
    for _, id in ipairs(Rules.references(value,true)) do
        local slot = id:match("^saved:(%d+)$")
        if slot and not by_id[id] then add({id=id,kind="saved",slot=tonumber(slot),status="empty_slot"}) end
    end
    self.face_by_id = by_id
    self.outfits:rows(rows)
end

local function face_label(row)
    local detail = row.cells[2]
    local label = detail ~= "" and row.name .. " · " .. detail or row.name
    return not row.ready and label .. " · " .. row.cells[3] or label
end

local function summarize(ids, by_id)
    local names = {}
    for _, id in ipairs(ids) do names[#names+1] = by_id[id] and by_id[id].name or id end
    return table.concat(names, "、")
end

local function any_ready(pool, rows)
    if not pool then return false end
    for _, id in ipairs(pool.ids) do if rows[id] and rows[id].ready then return true end end
    return false
end

local function static_pool_status(assembly, current, t)
    local frozen = assembly and assembly.mode == "static" and assembly.plan and assembly.plan.face_matching
    if not frozen or not assembly.publication then return end
    frozen = Rules.normalize(frozen)
    if not Values.same(frozen.default_pool, current.default_pool) or not Values.same(frozen.weights, current.weights) then
        return t.static_previous
    end
    local match = Rules.compile(frozen)
    local selected = {}
    for _, id in ipairs(match.default.ids) do selected[id] = true end
    local chosen, fallback = false, false
    for _, entry in ipairs(assembly.face_states or empty) do
        local actor = entry.npc and Rules.actor("npc", entry.npc)
        if entry.source and actor and not match.by_actor[actor] then
            if selected[entry.source] then chosen = true else fallback = true end
        end
    end
    if fallback then return chosen and t.static_partial or t.static_fallback end
    if chosen then return t.static_pool end
end

function Panel:rule_rows(main, t)
    local settings = App.settings_view(main)
    local value, by_id = settings.face_matching, self.face_by_id or empty
    local assembly = main.assembly
    local publication = assembly and assembly.publication
    local cached = main.personal_faces and main.personal_faces.cached_states
    local identity_revision = self:hunter_display_revision()
    if self.rules_value ~= value or self.rules_faces ~= by_id or self.rules_language ~= t
        or self.rule_names ~= settings.hunters.names or self.rules_publication ~= publication or self.rules_cache ~= cached
        or self.rule_identity_revision ~= identity_revision then
        self.rules_value, self.rules_faces, self.rules_language, self.rule_names = value, by_id, t, settings.hunters.names
        self.rules_publication, self.rules_cache, self.rule_identity_revision = publication, cached, identity_revision
        self.all_rules, self.rules_by_id, self.rules_filter = {}, {}, nil
        local matching = Rules.compile(value)
        local function add(id, title, action, members, status, rule, kind)
            local ids = id == "default" and value.default_pool or rule and rule.sources
            local row = {id=id,cells={title,t[action],members,status}, pinned=id == "default", global=rule == nil,
                tips={[3]=Table.choice_tip(ids, by_id, face_label, t.unavailable)},
                record=rule, kind=rule and rule.target.kind or kind, action=action,
                search=(title .. " " .. (rule and rule.target.id or "") .. " " .. t[action] .. " " .. members .. " " .. status):lower()}
            self.all_rules[#self.all_rules+1], self.rules_by_id[id] = row, row
        end
        local ready, waiting = 0, false
        for _, id in ipairs(matching.default.ids) do
            if by_id[id] and by_id[id].ready then
                ready = ready + 1
                if assembly and assembly.mode == "static" and Sources.is_personal(id) then
                    local previous = assembly.previous_personal_faces and assembly.previous_personal_faces[id]
                    local state = cached and cached[id] or not cached and previous and previous.state
                    waiting = waiting or state ~= "female"
                end
            end
        end
        local status = #matching.default.ids == 0 and t.fallback or t.pool_ready:format(ready, #matching.default.ids)
        local actual = static_pool_status(assembly, value, t)
        if actual then status = status .. " · " .. actual end
        if waiting then status = status .. " · " .. t.cache_wait end
        local members = summarize(value.default_pool, by_id)
        add("default",t.default,"assign",members ~= "" and members or t.empty,status)
        local keep = value.keep_original_for_female
        if keep.npc and keep.hunter then add("female_original",t.scope_both,"keep_original",t.original,"")
        elseif keep.npc then add("female_original/npc",t.scope_npc,"keep_original",t.original,"",nil,"npc")
        elseif keep.hunter then add("female_original/hunter",t.scope_hunter,"keep_original",t.original,"",nil,"hunter") end
        for _, rule in ipairs(value.rules) do
            local target = rule.target
            local key = Rules.actor(target.kind,target.id)
            local title = self:target_label(main,t,target)
            local status = rule.action ~= "keep_original"
                and not any_ready(matching.by_actor[key].pool,by_id) and t.unavailable or ""
            add(key,title,rule.action,rule.sources and summarize(rule.sources,by_id) or t.original,status,rule)
        end
    end
    if self.rules_filter == self.filter_revision then return end
    self.rules_filter = self.filter_revision
    local rows = {}
    local filters = self.filter
    for _, row in ipairs(self.all_rules) do
        if row.pinned or ((not next(filters.source) or filters.source[row.global and "global" or "personal"])
            and (not next(filters.action) or filters.action[row.action])
            and (not next(filters.kind) or not row.kind or filters.kind[row.kind])) then
            rows[#rows+1] = row
        end
    end
    self.rules.retained_source = self.all_rules
    self.rules:rows(rows, true)
end

local function save(main, next_value, reason)
    if not next_value then return false, reason end
    return main:configure("face_matching",next_value)
end

function Panel:submit(main, action)
    if action == "keep_original" and not self:can_keep_original(main) then return true, "unchanged" end
    local settings = App.settings_view(main)
    local targets = not self.roles.all and self:targets(main) or nil
    local value, reason = Rules.edit(settings.face_matching,action,self.roles.all,targets,self.outfits.selection:ids())
    if value and self.kind == "hunter" and targets then
        local selected, names, ids = {}, {}, {}
        for _, target in ipairs(targets) do selected[target.id] = target.name end
        for _, rule in ipairs(value.rules) do
            local target = rule.target
            local name = target.kind == "hunter" and selected[target.id]
            if name then
                names[target.id] = name
                ids[#ids+1] = target.id
            end
        end
        if #ids > 0 then return main.replacement:save_rules(settings.replacement,"hunter",ids,names,value) end
    end
    return save(main,value,reason)
end

function Panel:remove(main)
    return save(main,Rules.remove(App.settings_view(main).face_matching,self.rules.selection.selected))
end

function Panel:set_weights(main, ids, weight)
    return save(main,Rules.set_weights(App.settings_view(main).face_matching,ids,weight))
end

-- 简版复用同一份来源名称、可用性与本轮静态生效状态。
function Panel:picker_view(main, language)
    local words = labels[language] or labels.zh
    self:refresh(main)
    self:outfit_rows(main,language,words)
    self:rule_rows(main,words)
    return self.outfits.source,self.face_by_id,self.rules_by_id.default.cells[4]
end

function Panel:restore(main)
    return save(main,Rules.remove(App.settings_view(main).face_matching,{default=true}))
end

function Panel:edit_assignment(main, t, row)
    if row.global and row.kind then return true, "unchanged" end
    local rule = row.record
    local target = rule and rule.target
    self.roles:clear()
    self.roles:search("")
    if target then
        self:set_category(main,target.kind,false)
        self.source, self.lookup = "edit", nil
        self.override = {target.kind == "npc" and {npc_id=target.id} or {hunter_id=target.id}}
        self:role_rows(main,t)
        self.roles.selection:click(target.id)
    else
        self.roles:scope()
    end
    self.outfits:clear()
    self.outfits:search("")
    self.original = row.action == "keep_original"
    local ids = rule and rule.sources or (row.id == "default" and App.settings_view(main).face_matching.default_pool) or empty
    for _, id in ipairs(ids) do self.outfits.selection:click(id,true) end
    return true, "unchanged"
end

function Panel:close()
    self.open = false
end

function Panel:draw(imgui, main, language, result)
    self.layout_words = layout[language] or layout.zh
    if not Layout.draw(imgui,self,main,language,labels[language] or labels.zh,Table,OutfitRules,{rules={13,6,14,13}},result) then
        self:close()
    end
end

return Panel
