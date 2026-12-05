local Identity = {}
Identity.TETSUZAN = "NPC201_00_035"
Identity.NATA = "NPC101_00_004"
local nata_early = "NPC101_00_003"

-- Fixed appearance rules group Nata's two native identities, not their actors
-- or lifetimes. All other IDs, including future NPCs, pass through unchanged.
function Identity.rule_id(id)
    return id == nata_early and Identity.NATA or id
end

function Identity.members(id)
    if Identity.rule_id(id) == Identity.NATA then return { nata_early, Identity.NATA } end
    return { id }
end

function Identity.assignments(source)
    local result = {}
    for id, outfit in pairs(source or {}) do
        if id ~= nata_early then result[id] = outfit end
    end
    if result[Identity.NATA] == nil then result[Identity.NATA] = (source or {})[nata_early] end
    return result
end

-- The original local rule editor accepts scene actors individually. Author
-- rules additionally support confirmed scene aliases; sharing HunterEquip
-- alone cannot establish that two actors are the same person.
local author_aliases = {
    NPC111_22_901 = "NPC101_00_030", -- Rosso, Grand Hub
    NPC111_22_902 = "NPC111_00_011", -- Griffin, Grand Hub
    NPC112_01_050 = "NPC112_21_040", -- chainmail NPC, lobby
    NPC112_22_912 = "NPC112_21_040", -- chainmail NPC, st202
}

function Identity.author_id(id)
    return author_aliases[id] or Identity.rule_id(id)
end

function Identity.author_members(id)
    local canonical = Identity.author_id(id)
    local result = Identity.members(canonical)
    for alias, owner in pairs(author_aliases) do
        if owner == canonical then result[#result+1] = alias end
    end
    table.sort(result)
    return result
end

return Identity
