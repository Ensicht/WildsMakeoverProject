-- Result-only native head regions; no retained actor, tree search or callback.
local Hair = {}
local Adapter = {}; Adapter.__index = Adapter
local FACE_HASH = 935285574
local fields = {}
function Hair.checked_field(object, key)
    return pcall(function()
        local td = object:get_type_definition()
        local row = fields[td]
        if not row then row = {}; fields[td] = row end
        local descriptor = row[key]
        if not descriptor then
            local parent = td
            for _ = 1, 16 do
                if not parent then break end
                descriptor = parent:get_field(key)
                if descriptor then break end
                parent = parent:get_parent_type()
            end
            assert(descriptor, "result Hair field unavailable: " .. key)
            row[key] = descriptor
        end
        return descriptor:get_data(object)
    end)
end
local function count(value)
    return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 128
end
local function optional_same(api, x, y)
    if x == y then return true end
    if x == nil or y == nil or type(x) ~= "table" and type(x) ~= "userdata" then return false end
    return api.same(x, y)
end

function Hair.new(api)
    assert(type(api.hash) == "number" and api.hash % 1 == 0 and api.hash > 0 and api.hash <= 0xffffffff,
        "result Hair hash unavailable")
    api.checked_field = api.checked_field or Hair.checked_field
    return setmetatable({ api = api }, Adapter)
end

function Hair.region_hashes(definition)
    local function read(name)
        local field = definition:get_field(name)
        if not field or not field:is_static() or field:get_type():get_full_name() ~= "System.UInt32" then return end
        local id = field:get_data(nil)
        if math.type(id) == "integer" and id > 0 and id <= 0xffffffff then return id end
    end
    local hair = assert(read("Hair"), "result Hair hash unavailable")
    local regions, seen = {}, { [hair] = true, [FACE_HASH] = true }
    local face = definition:get_field("Face")
    local values = face and face:is_static() and face:get_type():get_full_name() == "System.UInt32[]"
        and face:get_data(nil)
    if values then
        local count = values:call("get_Length")
        assert(math.type(count) == "integer" and count > 0 and count <= 16, "result Face region budget")
        for i = 0, count - 1 do seen[values:call("Get(System.Int32)", i)] = true end
    end
    for _, names in ipairs({ { "Eyebrows", "Eyebrow", "EyeBrow" }, { "Beard" }, { "Moustache", "Mustache" } }) do
        for _, name in ipairs(names) do
            local id = read(name)
            if id and not seen[id] then
                regions[#regions + 1], seen[id] = { name = name, hash = id }, true
                break
            end
        end
    end
    return hair, regions
end

-- Only the current native Face creator can certify the head. Separately
-- registered facial hair may not belong to its child array.
function Adapter:provenance(ctx, object, mesh, role)
    local a, guards = self.api, {}
    local function same(x, y) return optional_same(a, x, y) end
    local function read(o, key)
        if not o then return nil end
        local ok, value = a.checked_field(o, key)
        assert(ok, "result Hair protection field read failed: " .. key)
        guards[#guards + 1] = function()
            local read_ok, current = a.checked_field(o, key)
            assert(read_ok, "result Hair protection field reread failed: " .. key)
            return same(current, value)
        end
        return value
    end
    local function array(o, cap)
        if not o then return {} end
        local n = a.call(o, "get_Length")
        assert(type(n) == "number" and n % 1 == 0 and n >= 0 and n <= cap, "result creator array budget")
        guards[#guards + 1] = function() return a.call(o, "get_Length") == n end
        local rows = {}
        for i = 0, n - 1 do
            local value = a.call(o, "Get(System.Int32)", i)
            guards[#guards + 1] = function() return same(a.call(o, "Get(System.Int32)", i), value) end
            rows[i + 1] = value or false
        end
        return rows
    end
    local function children(creator)
        local list = read(creator, "_ChildObjects")
        if not list then return {} end
        local n, items = read(list, "_size"), read(list, "_items")
        read(list, "_version")
        assert(type(n) == "number" and n % 1 == 0 and n >= 0 and n <= 16, "result child list budget")
        local capacity = items and a.call(items, "get_Length") or 0
        assert(type(capacity) == "number" and n <= capacity and capacity <= 128, "result child backing array")
        local rows = {}
        for i = 0, n - 1 do
            local value = assert(a.call(items, "Get(System.Int32)", i), "null result registered child")
            guards[#guards + 1] = function() return a.same(a.call(items, "Get(System.Int32)", i), value) end
            rows[#rows + 1] = value
        end
        return rows
    end
    local function current_visual()
        local ok, components = a.checked_field(ctx.creator, "_MiniComponents")
        assert(ok, "result MiniComponents field read failed")
        if not components then return nil end
        local visual_ok, visual = a.checked_field(components, "<VisualCtrl>k__BackingField")
        assert(visual_ok, "result VisualCtrl field read failed")
        return visual
    end
    -- MINI_COMPONENTS is a value type; only its controller reference is a certificate.
    local visual = current_visual()
    if not visual or not a.same(read(visual, "_Owner"), ctx.owner) then return nil, "result visual controller pending" end
    local input = read(visual, "_VisualSetting")
    if not input or not a.same(read(ctx.creator, "_VisualSetting"), input) then return nil, "result visual input changed" end
    local face = read(visual, "_FaceCreator")
    local model = read(input, "_ModelData")
    local info = read(model, "_FaceInfo")
    if not face or not info or not a.same(read(face, "_VisualSetting"), input)
        or not a.same(read(face, "_ModelInfo"), info) or not read(info, "_Prefab") or not read(face, "_Prefab")
        or not a.same(read(face, "_Object"), ctx.face) or a.call(face, "get_IsReady") ~= true then
        return nil, "native result Face creator pending"
    end
    if role == "face" then
        if not a.same(read(face, "_Mesh"), mesh) then return nil, "native result Face mesh changed" end
    elseif role == "hair" then
        local found = false
        for _, child in ipairs(children(face)) do if a.same(child, object) then found = true end end
        if not found then return nil, "Hair is not a registered native Face child" end
    end
    local function protected_object(o)
        if not o then return true end
        local m = a.component(o, "via.render.Mesh")
        guards[#guards + 1] = function() return same(a.component(o, "via.render.Mesh"), m) end
        return not a.same(o, object) and not a.same(m, mesh)
    end
    local function protected_creator(c)
        if not c then return true end
        if a.same(read(c, "_Mesh"), mesh) or not protected_object(read(c, "_Object")) then return false end
        for _, child in ipairs(children(c)) do if not protected_object(child) then return false end end
        return true
    end
    local creators = { read(visual, "_BaseCreator") or false, read(visual, "_HelmCreator") or false }
    local hunter = read(visual, "_HunterEquipCreator")
    if not hunter then return nil, "result hunter equipment creator pending" end
    local armor = array(read(hunter, "_ArmorCreator"), 6)
    if #armor ~= 6 then return nil, "result six-slot creator registration pending" end
    for _, c in ipairs(armor) do creators[#creators + 1] = c end
    for _, c in ipairs(array(read(hunter, "_WeaponCreator"), 4)) do creators[#creators + 1] = c end
    if role ~= "hair" then
        creators[#creators + 1] = read(visual, "_UniqueCreator") or false
        for _, c in ipairs(array(read(visual, "_AttachCreator"), 16)) do creators[#creators + 1] = c end
    end
    for _, c in ipairs(creators) do
        if not protected_creator(c or nil) then
            return nil, (role == "face" and "Face" or "Hair") .. " aliases equipment child"
        end
    end
    return function()
        if not ctx.current() or a.call(face, "get_IsReady") ~= true then return false end
        for _, verify in ipairs(guards) do if not verify() then return false end end
        if not ctx.current() or not a.same(current_visual(), visual) then return false end
        return ctx.current()
    end
end

function Adapter:check(ctx, region_name)
    return self:check_region(ctx, region_name and region_name.hash or self.api.hash,
        region_name and "facial" or "hair", "Hair")
end

function Adapter:check_face(ctx)
    return self:check_region(ctx, FACE_HASH, "face", "Face")
end

function Adapter:check_region(ctx, hash, role, label)
    local a = self.api
    local function pending(reason) return { status = reason, writes = 0 } end
    if not ctx.current() then return pending("result ownership changed") end
    local object = a.call(ctx.root, "getPartsObject", hash)
    if not object then return pending("waiting for registered native " .. label) end
    if a.same(object, ctx.owner) or a.same(object, ctx.face) ~= (role == "face") then
        return pending("result region aliases owner or mismatches Face")
    end
    local mesh = a.component(object, "via.render.Mesh")
    local region, setting
    if role ~= "face" then
        region = a.component(object, "app.CharacterEditRegion")
        local name = region and a.field(region, "_RegionNameHash")
        if not region or a.field(name, "_Hash") ~= hash or not a.same(a.field(region, "_Root"), ctx.root) then
            return pending("waiting for native Hair reverse registration")
        end
        setting = a.field(region, "_MeshSetting")
        if not setting or not a.same(a.call(setting, "get_Mesh"), mesh) then
            return pending("waiting for native Hair Mesh")
        end
    end
    if not mesh or a.call(object, "get_Valid") ~= true or a.call(mesh, "get_Valid") ~= true
        or not a.same(a.call(mesh, "get_GameObject"), object) then
        return pending("waiting for native " .. label .. " Mesh")
    end
    local n = a.call(mesh, "get_MaterialNum")
    if not count(n) or n == 0 then return pending("waiting for native " .. label .. " materials") end
    local info = { status = "registered " .. label .. " already hidden; no write", object_address = a.identity(object),
        mesh_address = a.identity(mesh), material_count = n, before_visible = 0, reads = 0, writes = 0 }
    local function visible(index)
        local value = a.call(mesh, "getMaterialsEnable", index)
        info.reads = info.reads + 1
        assert(type(value) == "boolean", "result material read unavailable")
        return value
    end
    for index = 0, n - 1 do
        if visible(index) then info.before_visible = info.before_visible + 1 end
    end
    if not ctx.current() then return pending("result ownership changed during material reads") end
    if info.before_visible == 0 then info.after_visible = 0; return info end
    local native_current, reason = self:provenance(ctx, object, mesh, role)
    if not native_current then info.status = reason; return info end
    local controller = a.call(ctx.creator, "get_CharaMakeController")
    if not controller or a.call(controller, "isFinishPartsSetup") ~= true then
        return pending("waiting for result equipment setup")
    end
    -- Exclude all six authored equipment carriers, including an outfit's own hair.
    local protected = {}
    for slot = 0, 5 do
        local part = a.call(controller, "getPartsObject(app.ArmorDef.ARMOR_PARTS)", slot)
        local part_mesh = part and a.component(part, "via.render.Mesh")
        if a.same(object, part) or part_mesh and a.same(mesh, part_mesh) then
            return pending(label .. " aliases equipment")
        end
        protected[slot + 1] = { part = part, mesh = part_mesh }
    end
    local function same(x, y) return optional_same(a, x, y) end
    local function current()
        if not ctx.current() or not a.same(a.call(ctx.root, "getPartsObject", hash), object)
            or not a.same(a.component(object, "via.render.Mesh"), mesh)
            or not a.same(a.call(mesh, "get_GameObject"), object)
            or not a.same(a.call(ctx.creator, "get_CharaMakeController"), controller) then return false end
        if region and (not a.same(a.component(object, "app.CharacterEditRegion"), region)
            or a.field(a.field(region, "_RegionNameHash"), "_Hash") ~= hash
            or not a.same(a.field(region, "_Root"), ctx.root)
            or not a.same(a.field(region, "_MeshSetting"), setting)
            or not a.same(a.call(setting, "get_Mesh"), mesh)) then return false end
        for slot = 0, 5 do
            local part = a.call(controller, "getPartsObject(app.ArmorDef.ARMOR_PARTS)", slot)
            local saved = protected[slot + 1]
            if not same(part, saved.part) or part and not same(a.component(part, "via.render.Mesh"), saved.mesh) then
                return false
            end
        end
        return native_current() and ctx.current()
    end
    if not current() then return pending("result " .. label .. " changed before material read") end
    local remaining = 0
    for index = 0, n - 1 do
        if visible(index) then
            if a.call(mesh, "get_MaterialNum") ~= n or not current() then
                info.status = "result " .. label .. " changed before write"; return info
            end
            local ok, reason = a.set(mesh, "setMaterialsEnable", index, false)
            assert(ok, tostring(reason))
            info.writes = info.writes + 1
            if not current() then info.status = "result " .. label .. " changed after write"; return info end
            if visible(index) then remaining = remaining + 1 end
        end
    end
    if not ctx.current() then info.status = "result ownership changed during readback"; return info end
    info.after_visible = remaining
    info.status = remaining == 0 and "native " .. label .. " materials verified hidden"
        or "native " .. label .. " write did not persist; retry pending"
    return info
end

return Hair
