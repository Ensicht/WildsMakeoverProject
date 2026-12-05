local extensions = require("WildsMakeoverProject.Extensions.Registry")

local Settings = {}

function Settings.normalize(raw)
    if raw ~= nil and type(raw) ~= "table" then return nil, "invalid_performance_settings" end
    raw = raw or {}
    local distance = raw.npc_expression_distance
    if distance == nil then distance = 20 end
    if type(distance) ~= "number" or distance ~= distance or distance < 0 or distance == math.huge then
        return nil, "invalid_npc_expression_distance"
    end
    if raw.disable_npc_sks ~= nil and type(raw.disable_npc_sks) ~= "boolean" then
        return nil, "invalid_disable_npc_sks"
    end
    if raw.npc_expression_view_optimization ~= nil and type(raw.npc_expression_view_optimization) ~= "boolean" then
        return nil, "invalid_npc_expression_view_optimization"
    end
    if raw.npc_quest_expression_optimization ~= nil and type(raw.npc_quest_expression_optimization) ~= "boolean" then
        return nil, "invalid_npc_quest_expression_optimization"
    end
    if raw.npc_expression_priority ~= nil and type(raw.npc_expression_priority) ~= "boolean" then
        return nil, "invalid_npc_expression_priority"
    end
    -- Legacy per-NPC overrides are ignored when loading and omitted on save.
    return { npc_expression_distance = distance, disable_npc_sks = raw.disable_npc_sks ~= false,
        npc_expression_view_optimization = raw.npc_expression_view_optimization ~= false,
        npc_quest_expression_optimization = raw.npc_quest_expression_optimization ~= false,
        npc_expression_priority = raw.npc_expression_priority ~= false }
end

function Settings.compatibility(raw)
    if raw ~= nil and type(raw) ~= "table" then return nil, "invalid_compatibility_settings" end
    raw = raw or {}
    local result = {}
    for _, extension in ipairs(extensions) do
        local key = extension.setting
        if key then
            if raw[key] ~= nil and type(raw[key]) ~= "boolean" then return nil, "invalid_compatibility_setting:" .. key end
            result[key] = raw[key] ~= false
        end
    end
    return result
end

return Settings
