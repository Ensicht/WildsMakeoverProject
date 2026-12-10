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

-- 读取当前 VisualSetting 的实际胸甲槽。创建器对象名可以由外观作者自定义。
function Armor.source_body_id(source, read_original)
    local equip = source and source:get_field("_HunterEquipData")
    if source and not equip then return nil, false end
    local armor = equip and equip:get_field("_ArmorData")
    local parts = armor and armor:get_field("_ArmorParts")
    local chest = parts and parts:get_size() > 1 and parts:get_element(1)
    if not chest then return nil end
    local instantiated
    if read_original then instantiated = chest:get_field("_IsInstantiate") end
    local id, sub = chest:get_field("_ArmorID"), chest:get_field("_ArmorSubID")
    if id == -1 and sub == -1 then return nil, false end
    local gender = source:get_field("_Gender")
    if type(id) ~= "number" or type(sub) ~= "number" or id < 0 or id > 999 or sub < 0 or sub > 999
        or (gender ~= 0 and gender ~= 1) then
        if instantiated == false then return nil, false end
        return nil
    end
    local body = string.format("%s_%03d_%03d2", gender == 1 and "ch03" or "ch02", id, sub)
    if instantiated == true then return body, body end
    if instantiated == false then return body, false end
    return body
end

return Armor
