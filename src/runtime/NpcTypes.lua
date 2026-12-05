-- Current disk TDB81. Offsets are field-area evidence, never raw write offsets.
local Types = { VERSION = 1, TDB = 81,
    EXE_SHA256 = "aa38eb46ae1f3c6c94fb2dd94af59b4665bd4c8ccee56bc36b88cf82397a5b4a" }
local U = "app.user_data."
local H = U .. "NpcHunterEquipData"
local V = "app.cNpcVisualDataBase"
local B = V .. ".cBaseModelInfo"
local A = H .. ".cArmorData"
local C = A .. ".cColorInfo"
local I = A .. ".cArmorInfo"
local W = H .. ".cWeaponData"
local WT = "app.WeaponDef.TYPE_Serializable"
local COND = "app.WeaponDef.CUSTOM_PARTS_CONDITION_TYPE"
Types.names = { visual = U .. "NpcVisualSetting", model = "app.cNpcBaseModelData",
    body = B, equip = H, armor = A, info = I, color = C, weapon = W,
    weapon_type = WT, condition = COND, prefab = "via.Prefab",
    part = B .. ".cPartsInfo", material = B .. ".cMaterialInfo" }

local schemas = {}
local function define(name, id, crc, parent, rows, element)
    local fields = {}
    for _, row in ipairs(rows or {}) do
        fields[#fields + 1] = { name = row[1], type = row[2], static = row[3], offset = row[4] }
    end
    schemas[name] = { name = name, tdb_id = id, crc = crc, parent = parent,
        fields = fields, element_type = element }
end
define("System.Object", 114857, 0x298b81ac, nil)
define("System.Enum", 142269, 0xb55eafdc, "System.ValueType")
define("via.UserData", 80848, 0x8a629db6, "System.Object")
define(U .. "NpcVisualBase", 49581, 0xc921fad8, "via.UserData")
define(V, 48195, 0x297cd7d6, "System.Object")
define(V .. ".cModelInfoBase", 27691, 0x02fc09c1, "System.Object", {
    { "_Prefab", "via.Prefab", false, 0 } })
define(B, 98053, 0x91974321, V .. ".cModelInfoBase", {
    { "_PartsList", B .. ".cPartsInfo[]", false, 8 },
    { "_MatList", B .. ".cMaterialInfo[]", false, 16 },
    { "_SkinName", "System.String", true, 0 }, { "_SkinHash", "System.UInt32", true, 0 },
    { "_SkinVariableName", "System.String", true, 0 }, { "_SkinVariableHash", "System.UInt32", true, 4 } })
define(V .. ".cFaceModelInfo", 66725, 0x7d34a8be, V .. ".cModelInfoBase")
define(V .. ".cUniqueModelInfo", 137276, 0x3bee416d, V .. ".cModelInfoBase", {
    { "_UniqueVisual", "app.NpcDef.UNIQUE_VISUAL_Fixed", false, 8 } })
define("app.cNpcBaseModelData", 69841, 0x765cc835, V, {
    { "_ModelInfo", B, false, 0 }, { "_HelmInfo", B, false, 8 },
    { "_FaceInfo", V .. ".cFaceModelInfo", false, 16 },
    { "_UniqueInfo", V .. ".cUniqueModelInfo", false, 24 } })
define(U .. "NpcVisualSetting", 78593, 0xa666ea8a, U .. "NpcVisualBase", {
    { "_Gender", "app.CharacterDef.GENDER", false, 48 },
    { "_ParamPackOwCategory", "app.NpcDef.PARAM_PACK_OW_CATEGORY_Fixed", false, 52 },
    { "_CategoryData", "app.cNpcCategoryData", false, 0 },
    { "_ModelKindData", "app.cNpcModelKindData", false, 8 },
    { "_ModelData", "app.cNpcBaseModelData", false, 16 }, { "_HunterEquipData", H, false, 24 },
    { "_CharaMakeData", U .. "CharaMakeData", false, 32 },
    { "_CharacterEditAppearance", U .. "CharacterEditAppearance", false, 40 },
    { "_BodySize", "System.Single", false, 56 },
    { "_OverwriteBodySize", "System.Nullable`1<System.Single>", false, 60 } })
define("System.Nullable`1<System.Single>", 90500, 0x8f830805, "System.ValueType", {
    { "_HasValue", "System.Boolean", false, 0 }, { "_Value", "System.Single", false, 4 } })
define("via.Float4", 106766, 0xd50f4db4, "System.ValueType", {
    { "Zero", "via.Float4", true, 0 }, { "One", "via.Float4", true, 16 },
    { "x", "System.Single", false, 0 }, { "y", "System.Single", false, 4 },
    { "z", "System.Single", false, 8 }, { "w", "System.Single", false, 12 } })
define(H, 35564, 0xe5f0c534, "via.UserData", {
    { "_IsUnique", "System.Boolean", false, 16 }, { "_WeaponData", W, false, 0 },
    { "_ArmorData", A, false, 8 } })
define(W, 14255, 0x756f6658, "System.Object", {
    { "_IsInstantiate", "System.Boolean", false, 20 }, { "_WpType", WT, false, 0 },
    { "_WeaponID", "System.Int32", false, 16 },
    { "_CustomPartsConditionList", COND .. "[]", false, 8 } })
define(WT, 99371, 0xbe8b9b76, "System.Object", {
    { "INVALID", WT, true, 0 }, { "_Value", "System.Int32", false, 0 } })
define(A, 99068, 0x18975742, "System.Object", {
    { "_SColor_A", C, false, 0 }, { "_SColor_B", C, false, 8 },
    { "_UColor_Upper", C, false, 16 }, { "_UColor_Lower", C, false, 24 },
    { "_ArmorParts", I .. "[]", false, 32 }, { "_OverwriteSlingerPrefab", "via.Prefab", false, 40 } })
define(I, 141764, 0x02975741, "System.Object", {
    { "_IsInstantiate", "System.Boolean", false, 24 }, { "_ArmorID", "System.Int32", false, 20 },
    { "_ArmorSubID", "System.Int32", false, 16 }, { "_SColor_A", C, false, 0 },
    { "_SColor_B", C, false, 8 } })
define(C, 116742, 0xae4170ce, "System.Object", {
    { "_IsApply", "System.Boolean", false, 16 }, { "Alpha", "via.Float4", true, 0 },
    { "_Value", "via.Float4", false, 0 } })
define("via.Prefab", 146979, 0x18fea248, "System.Object", {
    { "Empty", "via.Prefab", true, 0 }, { "EmptyNoStandby", "via.Prefab", true, 8 } })
define(B .. ".cInfoBase", 82505, 0x06639622, "System.Object", {
    { "_Hash", "System.UInt32", false, 0 } })
define(B .. ".cPartsInfo", 104782, 0x11912147, "System.Object", {
    { "_PartsNo", "System.UInt32", false, 0 }, { "_IsEnabled", "System.Boolean", false, 8 },
    { "_RetargetFactor", "app.NpcDef.RETARGET_FACTOR_VISUAL_Fixed", false, 4 } })
define(B .. ".cMaterialInfo", 149499, 0x9c480bd5, B .. ".cInfoBase", {
    { "_Params", B .. ".cParamInfo[]", false, 8 } })
define(B .. ".cParamInfo", 78002, 0xca37a680, B .. ".cInfoBase", {
    { "_Value", "via.Float4", false, 4 }, { "_IsNoApply", "System.Boolean", false, 20 } })
local condition_fields = { { "value__", "System.Int32", false, 0 } }
for _, name in ipairs({ "NONE", "GUARD", "UNIQUE_1", "UNIQUE_2", "UNIQUE_3", "UNIQUE_4", "MAX" }) do
    condition_fields[#condition_fields + 1] = { name, COND, true, 0 }
end
define(COND, 121251, 0x0c79ef70, "System.Enum", condition_fields)
for _, row in ipairs({ { I, 18539, 0x74ca7cb2 }, { COND, 114034, 0x9ab213f7 },
    { B .. ".cPartsInfo", 133968, 0x5153db39 }, { B .. ".cMaterialInfo", 117870, 0x5a9afbcc },
    { B .. ".cParamInfo", 113794, 0xed24aa33 } }) do
    define(row[1] .. "[]", row[2], row[3], "System.Array", {}, row[1])
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end
function Types.describe(name) return copy(schemas[name]) end
function Types.all()
    local out = {}
    for _, s in pairs(schemas) do out[#out + 1] = copy(s) end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end
function Types.instance_fields(name)
    local out = {}
    local function visit(n)
        local s = schemas[n]
        if not s then return end
        visit(s.parent)
        for _, f in ipairs(s.fields) do if not f.static then out[#out + 1] = copy(f) end end
    end
    visit(name)
    return out
end

-- Only scalar metadata escapes this optional Projection path, never schema rows.
local projection_fields = {}
local describe, instance_fields = Types.describe, Types.instance_fields
local function projection_field_list(name)
    local fields = projection_fields[name]
    if fields then return fields end
    local schema = schemas[name]
    if not schema then return nil end
    fields = {}
    local parent = schema.parent and projection_field_list(schema.parent)
    for _, field in ipairs(parent or {}) do fields[#fields + 1] = field end
    for _, field in ipairs(schema.fields) do
        if not field.static then fields[#fields + 1] = field end
    end
    projection_fields[name] = fields
    return fields
end
local function next_projection_field(name, index)
    index = index + 1
    local field = projection_fields[name][index]
    if field then return index, field.name, field.type end
end
function Types._projection_layout(provider, name)
    -- Inherited/copied providers and overridden public schemas keep their old path.
    if provider ~= Types or Types.describe ~= describe or Types.instance_fields ~= instance_fields then return nil end
    local schema = schemas[name]
    if not schema then return nil end
    projection_field_list(name)
    return next_projection_field, schema.parent, schema.element_type
end

-- Adapter describe() returns DECLARED fields, canonical arrays/closed generics.
-- Numeric offsets/CRCs stay offline evidence: native get_offset has a different origin.
local validated = setmetatable({}, { __mode = "k" })
function Types.validate(api)
    assert(type(api.describe) == "function", "schema: missing describe")
    local previous = validated[api]
    if previous and previous.describe == api.describe then return true, previous.receipt end
    for _, want in ipairs(Types.all()) do
        local got = assert(api.describe(want.name), "schema: missing " .. want.name)
        assert(got.name == want.name and got.parent == want.parent
            and got.element_type == want.element_type, "schema: type " .. want.name)
        assert(type(got.fields) == "table" and #got.fields == #want.fields,
            "schema: fields " .. want.name)
        local seen = {}
        for _, f in ipairs(got.fields) do
            assert(type(f.name) == "string" and not seen[f.name], "schema: duplicate field")
            seen[f.name] = f
        end
        for _, f in ipairs(want.fields) do
            local actual = seen[f.name]
            assert(actual and actual.type == f.type and actual.static == f.static,
                "schema: field " .. want.name .. "." .. f.name)
        end
    end
    -- The immutable startup schema is certified once per adapter/describe closure.
    -- Receipts from callers are never trusted as a way to skip validation.
    local receipt = { version = Types.VERSION, tdb = Types.TDB, exe_sha256 = Types.EXE_SHA256 }
    validated[api] = { describe = api.describe, receipt = receipt }
    return true, receipt
end
function Types.invalidate(api) validated[api] = nil end
return Types
