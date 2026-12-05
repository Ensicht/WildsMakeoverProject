-- Compare a managed weapon value with the typed fields decoded from its RSZ USER.
local Weapon = {}
local WEAPON = "app.user_data.NpcHunterEquipData.cWeaponData"
local WRAPPER = "app.WeaponDef.TYPE_Serializable"
local CONDITION = "app.WeaponDef.CUSTOM_PARTS_CONDITION_TYPE"
local CONDITIONS = CONDITION .. "[]"

local function name(object)
    local kind = type(object)
    local definition = (kind == "userdata" or kind == "table") and object:get_type_definition()
    return definition and definition:get_full_name()
end

local function enum_value(value, enum_type)
    if math.type(value) == "integer" then return value end
    local class = name(value)
    if class == enum_type then value = value:get_field("value__")
    elseif class == "System.Int32" then value = value:get_field("m_value") end
    if math.type(value) == "integer" then return value end
end

function Weapon.read(weapon, expected_conditions)
    local witness = {}
    local ok, reason = pcall(function()
        witness.weapon_type = name(weapon)
        if witness.weapon_type ~= WEAPON then return "weapon_object_type_unverified" end
        witness.instantiated = weapon:get_field("_IsInstantiate")
        witness.id = weapon:get_field("_WeaponID")
        if type(witness.instantiated) ~= "boolean" or math.type(witness.id) ~= "integer" then
            return "weapon_scalar_unverified"
        end
        local wrapper = weapon:get_field("_WpType")
        witness.enum_wrapper = name(wrapper)
        if witness.enum_wrapper ~= WRAPPER then return "weapon_enum_wrapper_unverified" end
        local value = enum_value(wrapper:get_field("_Value"), "app.WeaponDef.TYPE")
        if value == nil then return "weapon_enum_value_unverified" end
        witness.type = value
        local array = weapon:get_field("_CustomPartsConditionList")
        witness.condition_array = name(array)
        if witness.condition_array ~= CONDITIONS then return "weapon_condition_array_unverified" end
        local size = array:get_size()
        if math.type(size) ~= "integer" or size < 0 then return "weapon_condition_count_unverified" end
        witness.custom_count = size
        if expected_conditions ~= nil then
            if type(expected_conditions) ~= "table" or size ~= #expected_conditions then return "weapon_condition_count_mismatch" end
            witness.conditions = {}
            for i = 1, size do
                local value = enum_value(array:get_element(i-1), CONDITION)
                if value == nil then return "weapon_condition_value_unverified" end
                witness.conditions[i] = value
            end
        end
    end)
    if ok then witness.reason = reason else witness.reason = "weapon_managed_read_failed" end
    return witness
end

function Weapon.matches(witness, expected)
    return type(expected) == "table" and witness.reason == nil
        and witness.instantiated == expected.instantiated and witness.id == expected.id
        and witness.type == expected.type and witness.custom_count == expected.custom_count
end

-- Read the original condition elements only on the first receipt of an actor
-- with an authored helper. Other consumers retain their existing scalar check.
function Weapon.matches_author(weapon, expected)
    if type(expected) ~= "table" or math.type(expected.custom_count) ~= "integer" then return false end
    local conditions = expected.conditions
    if expected.custom_count ~= 0 and type(conditions) ~= "table" then return false end
    local witness = Weapon.read(weapon, conditions)
    if not Weapon.matches(witness, expected) then return false end
    for i = 1, witness.custom_count do
        if witness.conditions[i] ~= conditions[i] then return false end
    end
    return true
end

return Weapon
