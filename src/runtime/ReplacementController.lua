local Rules = require("WildsMakeoverProject.ReplacementRules")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local Avm = require("WildsMakeoverProject.AvmPresets")
local Controller = {}
Controller.__index = Controller

local function shallow(value)
    local result = {}
    for key, field in pairs(value) do result[key] = field end
    return result
end

local function with_assignments_only(category)
    local result = shallow(category)
    result.random_enabled = false
    return result
end

function Controller.new(store, options)
    return setmetatable({store=store, options=options}, Controller)
end

local function affects_appearance(previous, old_index, current, index)
    local face_npc, face_hunter = FaceRules.changed_targets(previous.face_matching,current.face_matching)
    local shared = previous.general.enabled ~= current.general.enabled
        or previous.general.face_sources ~= current.general.face_sources
        or previous.general.female_face_pool ~= current.general.female_face_pool
        or previous.replacement.random_mode ~= current.replacement.random_mode
        or previous.replacement.weights ~= current.replacement.weights
    local old, new = previous.npc, current.npc
    return {
        npc = shared or face_npc or old ~= new or old_index.npc ~= index.npc,
        hunter = shared or face_hunter or previous.hunters ~= current.hunters or old_index.hunter ~= index.hunter,
        restart = old.replacement_mode ~= new.replacement_mode or old.small_foot_pose ~= new.small_foot_pose,
    }
end

function Controller:commit(candidate)
    local previous, index = self.store.value, self.store.index
    local ok, reason = self.store:commit(candidate, self.options.admission)
    if not ok or reason == "unchanged" then return ok, reason end
    local current, current_index = self.store.value, self.store.index
    if self.options.changed then
        ok, reason = self.options.changed(previous, index, current, current_index)
        if not ok then return ok, reason end
    end
    return true, reason or "next_load", affects_appearance(previous, index, current, current_index)
end

function Controller:save_rules(replacement, kind, ids, names, faces)
    if replacement == self.store.value.replacement and (not faces or faces==self.store.value.face_matching) then
        return true, "unchanged"
    end
    local candidate = shallow(self.store.value)
    candidate.replacement = replacement
    if faces then candidate.face_matching=faces end
    if kind == "hunter" and names then
        if type(names) ~= "table" then return false, "invalid_hunter_names" end
        local hunters, next_names = shallow(candidate.hunters), shallow(candidate.hunters.names)
        for _, id in ipairs(ids or {}) do
            local name = names[id]
            if type(name) == "string" then next_names[Rules.target_id(kind,id)] = name end
        end
        hunters.names, candidate.hunters = next_names, hunters
    end
    local ok, why, effect = self:commit(candidate)
    if ok and why ~= "unchanged" and kind == "npc" and ids and self.options.pending then
        local targets = {}
        for _, id in ipairs(ids) do targets[Rules.target_id(kind,id)] = true end
        self.options.pending(targets)
    end
    return ok, why, effect
end

function Controller:edit(action, kind, role_scope, role_ids, outfit_scope, outfit_ids, names)
    local value, reason = Rules.edit(self.store.value.replacement, action, kind, role_scope, role_ids,
        outfit_scope, outfit_ids)
    if not value then return false, reason end
    if reason == "assignments_only" then
        -- 跨类别操作使用一次配置提交，保留各自的规则和其他选项。
        local candidate = shallow(self.store.value)
        if kind ~= "hunter" then candidate.npc = with_assignments_only(candidate.npc) end
        if kind ~= "npc" then candidate.hunters = with_assignments_only(candidate.hunters) end
        return self:commit(candidate)
    end
    return self:save_rules(value, kind, role_scope == "one" and role_ids or nil, names)
end

function Controller:remove(removals)
    local value, reason = Rules.remove(self.store.value.replacement, removals)
    if not value then return false, reason end
    return self:save_rules(value)
end

function Controller:set_personal_outfit(kind, id, choice, name, alias)
    local value, reason = Rules.set_personal_outfit(self.store.value.replacement,kind,id,choice,alias)
    if not value then return false, reason end
    return self:save_rules(value,kind,{id},name and {[id]=name})
end

function Controller:set_avm_preset(id, body, group, preset)
    id = Rules.target_id("npc", id)
    if self.store.outfit_source ~= "avm" then return false, "avm_source_required" end
    if not id or not Avm.body_id(body) or type(group) ~= "string" then return false, "invalid_avm_choice" end
    local rows = self.options.avm_presets(body)
    local current = self.store.value
    local existing = Avm.choices(current, id, body)
    if (existing and existing[group] or nil) == preset then return true, "unchanged" end
    if preset ~= nil then
        local found
        for _, row in ipairs(rows or {}) do
            if row.name == group then
                for _, choice in ipairs(row.presets) do if choice == preset then found = true; break end end
                break
            end
        end
        if not found then return false, "avm_preset_unavailable" end
    end
    local replacement = shallow(current.replacement)
    local settings = shallow(replacement.avm_presets or {})
    local outfits = shallow(settings[id] or {})
    local selected = shallow(existing or {})
    selected[group] = preset
    outfits[body] = next(selected) and selected or nil
    settings[id] = next(outfits) and outfits or nil
    replacement.avm_presets = next(settings) and settings or nil
    return self:save_rules(replacement)
end

-- 合并按钮只做一次配置提交。禁用角色后外观和脸都不装配，原个人捏脸可供以后恢复。
function Controller:follow_global(kind, id, alias)
    local current = self.store.value
    local replacement, reason = Rules.set_personal_outfit(current.replacement,kind,id,"default",alias)
    if not replacement then return false, reason end
    local keys = {[FaceRules.actor(kind,id)] = true}
    if alias then keys[FaceRules.actor(kind,alias)] = true end
    local faces, why = FaceRules.remove(current.face_matching,keys)
    if not faces then return false, why end
    return self:save_rules(replacement,kind,{id},nil,faces)
end

function Controller:set_pool_members(changes)
    local value, reason = Rules.set_pool_members(self.store.value.replacement,changes)
    if not value then return false, reason end
    return self:save_rules(value)
end

function Controller:set_weights(ids, weight)
    local value, reason = Rules.set_weights(self.store.value.replacement, ids, weight)
    if not value then return false, reason end
    if reason == "unchanged" then return true, reason end
    local catalog = self.options.catalog and self.options.catalog()
    if not catalog then return false, "catalog_not_ready" end
    for _, id in ipairs(ids) do
        local profile = catalog.by_id[id]
        if not profile or profile.resources_validated ~= true then return false, "unknown_outfit" end
    end
    return self:save_rules(value)
end

function Controller:configure(section, change)
    if type(change) ~= "table" then return false, "invalid_config" end
    if section == "random" then section = "replacement" end
    local before = self.store.value
    local current = before[section]
    if type(current) ~= "table" or section == "skeleton" then return false, "unknown_section" end
    if next(change) == nil then return true, "unchanged" end
    local result = shallow(before)
    local next_section = shallow(current)
    for key, field in pairs(change) do
        if section == "replacement" and key ~= "random_mode" then return false, "retired_random_pool" end
        local legacy = (section == "npc" or section == "hunters") and key == "assignments"
            or section == "npc" and key == "disabled_ids"
        if not legacy then
            if current[key] == nil then return false, "unknown_setting" end
            if type(field) ~= type(current[key]) then return false, "invalid_config" end
            if key == "small_foot_pose" and field ~= "ankle" and field ~= "toe" then return false, "invalid_npc_config" end
            next_section[key] = field
        end
    end
    result[section] = next_section
    if change.assignments ~= nil or change.disabled_ids ~= nil then
        local value, failure = Rules.replace_legacy(before.replacement, section == "hunters" and "hunter" or "npc",
            change.assignments, change.disabled_ids)
        if not value then return false, failure end
        result.replacement = value
    end
    local ok, why, effect = self:commit(result)
    if ok and why ~= "unchanged" and change.small_foot_pose ~= nil
        and before.npc.small_foot_pose ~= self.store.value.npc.small_foot_pose then
        return true, "next_game_start", effect
    end
    return ok, why, effect
end

local category_fields = {
    behavior = {
        npc = {"replacement_mode", "wyverian_enabled", "small_wyverian_enabled", "small_foot_pose"},
        replacement = {"random_mode"},
    },
    expressions = {
        performance = {"npc_expression_distance", "disable_npc_sks", "npc_expression_priority",
            "npc_expression_view_optimization", "npc_quest_expression_optimization"},
    },
}

function Controller:reset_category(category)
    local fields = category_fields[category]
    if not fields then return false, "unknown_settings_category" end
    local defaults, before = self.store:defaults(), self.store.value
    local candidate = shallow(before)
    for section, keys in pairs(fields) do
        local result = shallow(before[section])
        for _, key in ipairs(keys) do result[key] = defaults[section][key] end
        candidate[section] = result
    end
    return self:commit(candidate)
end

function Controller:legacy_assign(kind, ids, outfit, names, disabled)
    if type(ids) ~= "table" then return false, "invalid_" .. kind .. "_ids" end
    if names ~= nil and type(names) ~= "table" then return false, "invalid_hunter_names" end
    if disabled == true then return self:edit("exclude",kind,"one",ids,"all") end
    if outfit ~= nil then return self:edit("assign",kind,"one",ids,"list",{outfit},names) end
    local action, scope = disabled == false and "exclude" or "assign", disabled == false and "all" or "list"
    local removals, count = {}, 0
    for index, id in pairs(ids) do
        local target = Rules.target_id(kind,id)
        if not target or type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #ids then
            return false, "invalid_" .. kind .. "_id"
        end
        removals[Rules.key({action=action,target={kind=kind,scope="one",id=target},outfits={scope=scope}})] = true
        count = count + 1
    end
    if count ~= #ids then return false, "invalid_" .. kind .. "_ids" end
    local value, reason = Rules.remove(self.store.value.replacement, removals)
    if not value then return false, reason end
    return self:save_rules(value,kind,ids)
end

return Controller
