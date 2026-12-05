-- Ordinary WMP outfits supply five armor parts. The actor owns its weapon and
-- sixth slot, so neither is reconstructed from an outfit ID or an AVM preset.
local Armor = {}
Armor.parts = { "Helm", "Body", "Arm", "Waist", "Leg" }

function Armor.gender(value)
    if value == "female" then return 1 end
    if value == "male" then return 0 end
    return value
end

-- It is the target physique, not the saved armor style, that selects a mesh family.
function Armor.resolve(profile, key)
    if not profile or not profile.variants then return profile end
    local sex = key:match("^(%a+):") or key
    if sex == "male" then return profile.variants.male end
    return profile.variants.female
end

-- Static USER templates take ordered numeric pairs. Keep each part's actual
-- package and variant, including mixed helmets, arms or legs in an AVM preset.
function Armor.static_slots(profile)
    if type(profile) ~= "table" or profile.resources_validated ~= true or type(profile.parts) ~= "table" then return nil end
    local gender = Armor.gender(profile.gender)
    if gender ~= 0 and gender ~= 1 then return nil end
    local slots = {}
    for i, name in ipairs(Armor.parts) do
        local part = profile.parts[name]
        if type(part) ~= "table" or type(part.id) ~= "number" or type(part.sub_id) ~= "number" then return nil end
        local id, sub = math.tointeger(part.id), math.tointeger(part.sub_id)
        -- Native material templates encode the three decimal digits in each asset key.
        if not id or id < 0 or id > 999 or not sub or sub < 0 or sub > 999 then return nil end
        slots[i] = {id, sub}
    end
    return slots, gender
end

return Armor
