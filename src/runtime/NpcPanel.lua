local Panel = {}
Panel.__index = Panel
local labels = {
    zh = { title = "NPC 外观", enabled = "启用 NPC 替换", random = "随机替换", search = "搜索附近 NPC",
        automatic = "自动", apply = "保存", empty = "暂无搜索结果", next_load = "待下次加载",
        assignments = "已指定 NPC", remove = "取消指定", unavailable = "套装不可用",
        unverified = "龙人适配：待验证", incompatible = "龙人适配：不兼容",
        assigned_wyverian_incompatible = "所选外观与此类龙人骨架不兼容。" },
    en = { title = "NPC Appearance", enabled = "Enable NPC replacements", random = "Random outfits",
        search = "Find nearby NPCs", automatic = "Automatic", apply = "Save", empty = "No search results",
        next_load = "Awaiting character load", assignments = "Assigned NPCs", remove = "Clear assignment",
        unavailable = "Outfit unavailable", unverified = "Wyverian compatibility: unverified",
        incompatible = "Wyverian compatibility: incompatible",
        assigned_wyverian_incompatible = "The selected outfit is incompatible with this Wyverian family." },
}

function Panel.new()
    return setmetatable({ picks = {}, search_failures = 0, row_source = nil, choices = {}, names = {} }, Panel)
end

function Panel:update_choices(rows, language)
    if self.row_source == rows and self.language == language then return end
    self.row_source, self.language = rows, language
    self.choices, self.names = { false }, { (labels[language] or labels.zh).automatic }
    for _, row in ipairs(rows or {}) do
        if row.valid then
            self.choices[#self.choices + 1] = row.body_id
            self.names[#self.names + 1] = (row.name or row.label or row.body_id) .. " [" .. row.body_id .. "]"
        end
    end
end

function Panel:draw(imgui, service, language)
    local t = labels[language] or labels.zh
    if not imgui.tree_node(t.title .. "##WildsMakeoverProjectNPC") then return end
    local config = service.store.value.npc
    local changed, value = imgui.checkbox(t.enabled, config.enabled)
    if changed then service:configure({ enabled = value }) end
    changed, value = imgui.checkbox(t.random, config.random_enabled)
    if changed then service:configure({ random_enabled = value }) end
    if imgui.button(t.search) then service:search() end
    if self.search_failures ~= service.search_failures then
        self.picks, self.search_failures = {}, service.search_failures
    end
    self:update_choices(service.hunters.pool_rows, language)
    if #service.rows == 0 then imgui.text(t.empty) end
    for _, row in ipairs(service.rows) do
        local id = row.npc_id
        imgui.text(string.format("%s [%s]  %.1f m", row.name or id, id, row.distance))
        local picked = self.picks[id]
        if picked == nil then picked = config.assignments[id] end
        local index, found = 1, picked == nil or picked == false
        for i, outfit in ipairs(self.choices) do
            if outfit == picked then index, found = i, true; break end
        end
        local names = self.names
        if not found then
            names = {}
            for i, name in ipairs(self.names) do names[i] = name end
            index = #names + 1
            names[index] = t.unavailable .. " [" .. picked .. "]"
        end
        changed, value = imgui.combo("##WildsMakeoverProjectOutfit" .. id, index, names)
        if changed and self.choices[value] ~= nil then
            self.picks[id], index, found = self.choices[value], value, true
        end
        local selected = self.choices[index]
        local suitability = selected and service.pool.compatibility and service.pool:compatibility(selected, row.family)
        if suitability == "unverified" then imgui.text(t.unverified)
        elseif suitability == "incompatible" then imgui.text(t.incompatible) end
        if imgui.button(t.apply .. "##WildsMakeoverProjectApply" .. id) and found then
            service:assign(id, self.choices[index] or nil)
        end
        if service.pending[id] then imgui.text(t.next_load) end
    end
    if imgui.tree_node(t.assignments) then
        for id, outfit in pairs(config.assignments) do
            imgui.text(id .. " : " .. outfit)
            if imgui.button(t.remove .. "##WildsMakeoverProjectRemove" .. id) then
                if service:assign(id, nil) then self.picks[id] = nil end
            end
        end
        imgui.tree_pop()
    end
    if service.last_error then imgui.text_wrapped(t[service.last_error] or service.last_error) end
    imgui.tree_pop()
end

return Panel
