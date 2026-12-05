local Nearby = {}

local function finite(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

local function position(value)
    return type(value) == "table" and finite(value.x) and finite(value.y) and finite(value.z)
end

-- Invoked by the search button. Results contain scalars, never scene objects.
function Nearby.select(origin, candidates, eligible)
    if not position(origin) then return nil, "player_position_unavailable" end
    local selected = {}
    for _, candidate in ipairs(candidates) do
        if eligible(candidate) and candidate.loaded == true and position(candidate.position) then
            local p = candidate.position
            local squared = (p.x - origin.x)^2 + (p.y - origin.y)^2 + (p.z - origin.z)^2
            local prior = selected[candidate.npc_id]
            if finite(squared) and (not prior or squared < prior.distance_squared) then
                selected[candidate.npc_id] = { npc_id = candidate.npc_id,
                    name = type(candidate.name) == "string" and candidate.name or nil,
                    family = candidate.family, distance_squared = squared }
            end
        end
    end
    local result = {}
    for _, item in pairs(selected) do result[#result + 1] = item end
    table.sort(result, function(a, b)
        if a.distance_squared == b.distance_squared then return a.npc_id < b.npc_id end
        return a.distance_squared < b.distance_squared
    end)
    for i = #result, 11, -1 do result[i] = nil end
    for _, item in ipairs(result) do
        item.distance = math.sqrt(item.distance_squared)
        item.distance_squared = nil
    end
    return result
end

return Nearby
