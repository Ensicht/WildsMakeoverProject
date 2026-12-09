local Avm = {}
local empty = {}

function Avm.body_id(value)
    return type(value) == "string" and value:match("^ch0[23]_%d%d%d_%d%d%d2$") ~= nil
end

local function name(value)
    return type(value) == "string" and #value > 0
end

local function ordered(values, order)
    local result, seen, remaining = {}, {}, {}
    for _, key in ipairs(type(order) == "table" and order or empty) do
        if name(key) and type(values[key]) == "table" and not seen[key] then
            result[#result + 1], seen[key] = key, true
        end
    end
    for key, data in pairs(values) do
        if name(key) and type(data) == "table" and not seen[key] then remaining[#remaining + 1] = key end
    end
    table.sort(remaining)
    table.move(remaining, 1, #remaining, #result + 1, result)
    return result
end

local function table_or_empty(value)
    return type(value) == "table" and value or empty
end

function Avm.describe(config)
    local groups, rows = table_or_empty(config.groups), {}
    local function add(key, group)
        local presets = ordered(table_or_empty(group.presets), group.preset_order)
        if #presets > 0 then
            rows[#rows + 1] = {name=key, presets=presets,
                default=name(group.default_preset) and group.default_preset or nil}
        end
    end
    add("", config)
    for _, key in ipairs(ordered(groups, config.group_order)) do add(key, groups[key]) end
    return rows
end

function Avm.normalize(raw, npc_id)
    if type(raw) ~= "table" then return nil end
    local result = {}
    for id, outfits in pairs(raw) do
        if npc_id(id) ~= id or type(outfits) ~= "table" then return nil end
        local entries = {}
        for body, groups in pairs(outfits) do
            if not Avm.body_id(body) or type(groups) ~= "table" then return nil end
            local choices = {}
            for group, preset in pairs(groups) do
                if type(group) ~= "string" or not name(preset) then return nil end
                choices[group] = preset
            end
            if next(choices) then entries[body] = choices end
        end
        if next(entries) then result[id] = entries end
    end
    return result
end

function Avm.active_choices(settings, npc_id)
    if type(settings) ~= "table" or settings.outfit_source ~= "avm" then return nil end
    local replacement = table_or_empty(settings.replacement)
    local choices = table_or_empty(replacement.avm_presets)
    if npc_id then return type(choices[npc_id]) == "table" and choices[npc_id] or nil end
    return choices
end

function Avm.choices(settings, npc_id, body_id)
    local actor = table_or_empty(Avm.active_choices(settings,npc_id))
    return type(actor[body_id]) == "table" and actor[body_id] or nil
end

local function merge(target, data, global)
    for index = 0, 5 do
        local key = tostring(index)
        local slot = data[key] or data[index]
        if type(slot) == "table" then
            local part = target[key] or {materials={}}
            target[key] = part
            if not global and type(slot.mesh_enabled) == "boolean" then part.mesh_enabled = slot.mesh_enabled end
            for material, enabled in pairs(table_or_empty(slot.materials)) do
                if type(material) == "string" and type(enabled) == "boolean"
                    and (not global or enabled == false or part.materials[material] == nil) then
                    part.materials[material] = enabled
                end
            end
        end
    end
end

function Avm.compose(config, choices)
    local result, global, owned = {}, {}, {}
    local used = {default_preset="", group_presets={}, overridden=false}
    local groups = table_or_empty(config.groups)
    local function add(key, group)
        local names = table_or_empty(group.presets)
        local selected = choices and choices[key]
        if name(selected) and type(names[selected]) == "table" then
            used.overridden = true
        else
            selected = group.default_preset
        end
        if not name(selected) or type(names[selected]) ~= "table" then return end
        if key == "" then used.default_preset = selected
        else used.group_presets[#used.group_presets + 1] = key .. ":" .. selected end
        local is_global = key ~= "" and group.is_global == true
        merge(is_global and global or result, names[selected], is_global)
    end
    add("", config)
    for _, key in ipairs(ordered(groups, config.group_order)) do
        local group = groups[key]
        if group.is_global ~= true then
            for slot, mask in pairs(table_or_empty(group.mask)) do
                slot = tostring(slot)
                local owner = owned[slot] or {}
                owned[slot] = owner
                for material, enabled in pairs(table_or_empty(mask)) do if enabled then owner[material] = true end end
            end
        end
        add(key, group)
    end
    -- Global groups hide across all groups and may re-enable unowned materials.
    for key, layer in pairs(global) do
        local part, mask = result[key] or {materials={}}, owned[key] or empty
        result[key] = part
        for material, enabled in pairs(layer.materials) do
            if not enabled or part.materials[material] == nil or not mask[material] then
                part.materials[material] = enabled
            end
        end
    end
    return result, used
end

return Avm
