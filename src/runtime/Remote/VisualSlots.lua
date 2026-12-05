-- Only use on a proven local appearance object on its native owner thread.
-- This module does not discover players, install Hooks, or bypass loading gates.
local VisualSlots = {}
local fields = { "_Helm", "_Body", "_Arm", "_Waist", "_Leg", "_Slinger" }

local function int32(value)
    return type(value) == "number" and value >= -2147483648 and value <= 2147483647 and value % 1 == 0
end

function VisualSlots.read(info)
    local whole = assert(info:get_field("ArmorSetID_WholeBody"), "missing armor value")
    local result = {}
    for _, field in ipairs(fields) do
        local pair = assert(whole:get_field(field), "missing armor slot " .. field)
        local id, sub = pair:get_field("_ID"), pair:get_field("_SubID")
        assert(int32(id) and int32(sub), "invalid source armor pair")
        result[field] = { id = id, sub_id = sub }
    end
    return result
end

function VisualSlots.same(a, b)
    for _, field in ipairs(fields) do
        if not a[field] or not b[field] or a[field].id ~= b[field].id or a[field].sub_id ~= b[field].sub_id then
            return false
        end
    end
    return true
end

function VisualSlots.validate(wanted)
    assert(type(wanted) == "table", "invalid desired slots")
    local count = 0
    for _ in pairs(wanted) do count = count + 1 end
    assert(count == #fields, "desired slots must contain exactly six fields")
    for _, name in ipairs(fields) do
        local pair = wanted[name]
        assert(type(pair) == "table" and int32(pair.id) and int32(pair.sub_id), "invalid desired slot " .. name)
    end
end

-- Resolve once, on the first real clone. Inline sizes are NOT ValueType.get_size().
function VisualSlots.resolve_layout(types)
    local info = assert(types["app.cHunterCreateInfo"])
    local whole = assert(types["app.ARMOR_SET_ID_WHOLE_BODY"])
    local pair = assert(types["app.ARMOR_SET_ID"])
    assert(pair:get_valuetype_size() == 8 and whole:get_valuetype_size() == 48, "unsupported inline armor size")
    local function field(td, name, offset, kind)
        local value = assert(td:get_field(name), "missing layout field " .. name)
        assert(not value:is_static() and value:get_offset_from_fieldptr() == offset,
            "unsupported field layout " .. name)
        if kind then assert(value:get_type():get_full_name() == kind, "unexpected field type " .. name) end
        return value
    end
    field(pair, "_ID", 0, "System.Int32")
    field(pair, "_SubID", 4, "System.Int32")
    for i, name in ipairs(fields) do field(whole, name, (i - 1) * 8, "app.ARMOR_SET_ID") end
    local armor = field(info, "ArmorSetID_WholeBody", 0x88, "app.ARMOR_SET_ID_WHOLE_BODY")
    local base, size = armor:get_offset_from_base(), info:get_size()
    assert(base == 0x98 and size == 0xF8, "unsupported create-info object layout")
    local neighbors = { _WpType = 0xB8, _ReserveWpType = 0xBC, _ReserveWpID = 0xC0,
        _AmuletType = 0xC4, _AmuletLevel = 0xC8, _OuterReserveWpID = 0xCC,
        _ReserveWpModelID = 0xD0, _ReserveWpCharmType = 0xD4, _WpID = 0xD8 }
    for name, offset in pairs(neighbors) do
        assert(field(info, name, offset):get_offset_from_base() == offset + 0x10, "inconsistent object header")
    end
    local guards = { base - 4 }
    for offset = base + 48, size - 4, 4 do guards[#guards + 1] = offset end
    return { base = base, guards = guards }
end

-- Only an unpublished, independent MemberwiseClone may reach this writer.
function VisualSlots.write_clone(clone, expected, wanted, layout)
    VisualSlots.validate(wanted)
    assert(clone:get_type_definition():get_full_name() == "app.cHunterCreateInfo", "invalid armor write object")
    local base = layout.base
    for i, name in ipairs(fields) do
        local offset, pair = base + (i - 1) * 8, expected[name]
        assert(clone:read_dword(offset) == (pair.id & 0xFFFFFFFF)
            and clone:read_dword(offset + 4) == (pair.sub_id & 0xFFFFFFFF), "armor offset/source mismatch")
    end
    local guards = {}
    for i, offset in ipairs(layout.guards) do guards[i] = clone:read_dword(offset) end
    -- Exactly 12 uint32 stores, never a 64-byte set_field copy into a 48-byte field.
    for i, name in ipairs(fields) do
        local offset, pair = base + (i - 1) * 8, wanted[name]
        clone:write_dword(offset, pair.id & 0xFFFFFFFF)
        clone:write_dword(offset + 4, pair.sub_id & 0xFFFFFFFF)
    end
    for i, offset in ipairs(layout.guards) do
        assert(clone:read_dword(offset) == guards[i], "armor write changed adjacent data")
    end
    for i, name in ipairs(fields) do
        local offset, pair = base + (i - 1) * 8, wanted[name]
        assert(clone:read_dword(offset) == (pair.id & 0xFFFFFFFF)
            and clone:read_dword(offset + 4) == (pair.sub_id & 0xFFFFFFFF), "bounded armor write failed")
    end
end

return VisualSlots
