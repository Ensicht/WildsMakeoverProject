-- Serialized female-face graphs use the validated RSZ UserData layout from
-- WMPStaticNpcTrial. Graphs contain only scalar fields and backward references.
local Types = require("WildsMakeoverProject.StaticFaceSchema")
local Codec = {}
local root_type = "app.characteredit.protagonist.cXXAppearance"
local npc_type = "app.characteredit.tribes.cXXAppearance"
local wrapper_type = "app.user_data.CharacterEditAppearance"
local identity_type = "app.characteredit.basic.cGenderIdentity"
local identity_value_type = "app.characteredit.Definition.GENDER_Serializable"
local formats = {i32="<i4", u32="<I4", f32="<I4", bool="<B", ref="<I4"}
local mismatch = {}
local full_schema = "wmp.full-personal-appearance.v1"
local face_fields = {}
for _, name in ipairs(require("WildsMakeoverProject.Remote.FaceSources").face_nodes) do
    face_fields[name] = true
end
local recipient_fields = {_GenderIdentity=true, _BodyDetails=true}

local function array_size(rows, limit)
    assert(type(rows) == "table", "invalid face array")
    local size, count = #rows, 0
    assert(size <= limit, "face array too large")
    for index in pairs(rows) do
        assert(math.type(index) == "integer" and index >= 1 and index <= size, "invalid face array index")
        count = count + 1
    end
    assert(count == size, "sparse face array")
    return size
end

local function compatible(name, declared)
    while name and name ~= "" do
        if name == declared then return true end
        local spec = Types[name]
        name = spec and spec[3]
    end
    return false
end

local function scalar(kind, value, capture)
    if kind == "bool" then
        assert(type(value) == "boolean", "invalid face Boolean")
        return value
    end
    if kind == "f32" and capture then
        assert(type(value) == "number" and value == value and math.abs(value) < math.huge, "invalid face float")
        value = string.unpack("<I4", string.pack("<f", value))
    end
    if kind == "u32" and capture and type(value) == "number" and value >= -0x80000000 and value < 0 then
        value = value + 0x100000000
    end
    assert(type(value) == "number", "invalid face integer")
    local integer = math.tointeger(value)
    local min, max = 0, 0xffffffff
    if kind == "i32" then min, max = -0x80000000, 0x7fffffff end
    assert(integer and integer >= min and integer <= max, "face integer out of range")
    if kind == "f32" then
        assert((integer & 0x7f800000) ~= 0x7f800000, "non-finite face float encoding")
    end
    return integer
end

local function validated(graph, shape)
    local count = array_size(graph, 512)
    local wrapper, root = graph[count], graph[count-1]
    assert(type(wrapper) == "table" and wrapper.type == wrapper_type and type(wrapper.fields) == "table"
        and wrapper.fields._Appearance == count-1 and type(root) == "table"
        and ((shape ~= "tribal_recipient" and root.type == root_type) or (shape ~= "donor" and root.type == npc_type)),
        "unexpected face graph roots")
    local projection = shape == "donor" and face_fields or shape == "tribal_recipient" and recipient_fields
    local reached = {[count] = true}
    local function reference(ref, index, declared, required)
        assert(type(ref) == "number" and math.tointeger(ref) and ref >= 0 and ref < index,
            "invalid face reference")
        if ref == 0 then
            assert(not required, "required face node missing")
            return
        end
        assert(type(graph[ref]) == "table" and compatible(graph[ref].type, declared), "wrong face reference type")
        reached[ref] = true
    end
    for index = count, 1, -1 do
        local node = graph[index]
        local spec = type(node) == "table" and Types[node.type]
        assert(reached[index] and spec, "unexpected or unreachable face node")
        local values, names = node.fields, {}
        if values == nil and #spec[4] == 0 then values = {} end
        assert(type(values) == "table", "invalid face fields")
        for _, field in ipairs(spec[4]) do
            local name, kind, _, declared, array = table.unpack(field)
            if not projection or index ~= count-1 or projection[name] then
                names[name] = true
                local value = values[name]
                if array then
                    local size = array_size(value, 128)
                    for n = 1, size do reference(value[n], index, declared) end
                elseif kind == "ref" then
                    reference(value, index, declared, projection and index == count-1 or index == count)
                else
                    scalar(kind, value, false)
                end
            end
        end
        for name in pairs(values) do assert(names[name], "unexpected face field " .. tostring(name)) end
    end
end

local function member(t, name)
    return t:get_field(name) or t:get_field("_" .. name)
end

local function contract(value, message)
    if not value then error({kind=mismatch, message=message}, 0) end
    return value
end

local function inline_slot(sdk, object, definition, owner, component)
    local outer = contract(member(definition, owner), "inline face field missing")
    local inline_type = outer:get_type()
    contract(not outer:is_static() and inline_type:is_value_type(), "inline face type changed")
    local inner = contract(member(inline_type, component), "inline face member missing")
    local base, span = outer:get_offset_from_base(), inline_type:get_valuetype_size()
    local offset = inner:get_offset_from_fieldptr()
    contract(not inner:is_static() and inner:get_type():get_full_name() == "System.Int32"
        and math.type(base) == "integer" and math.type(span) == "integer" and math.type(offset) == "integer"
        and base >= 16 and span >= 4 and offset >= 0 and offset + 4 <= span
        and base + span <= object:get_object_size(), "inline face bounds changed")
    return sdk.to_ptr(object:get_address() + base), inline_type, inner:get_name()
end

local function capture(sdk, root, kind, projected, whole)
    assert(root and sdk.is_managed_object(root), "female appearance unavailable")
    local actual = root:get_type_definition():get_full_name()
    local expected = kind == "npc" and npc_type or root_type
    local supported = whole and (actual == root_type or kind == "npc" and actual == npc_type)
        or not whole and actual == expected
    contract(supported, "unsupported female appearance type")
    -- Tribal NPCs use their concrete female type. The hunter physique
    -- enum is required on the converted object and on actual hunter sources.
    if actual == root_type then
        local style = root:call("get_PhysiqueStyle")
        assert(style and style ~= 0, "female physique unavailable")
        contract(style == 2, "female physique required")
    end
    local graph, seen, visiting, count = {}, {}, {}, 0
    local function read(object, is_root)
        if object == nil then return 0 end
        assert(sdk.is_managed_object(object), "non-managed face node")
        local address = object:get_address()
        assert(math.type(address) == "integer" and address ~= 0, "invalid face object")
        if seen[address] then return seen[address] end
        contract(not visiting[address] and count < 511, "face graph cycle or size limit")
        visiting[address], count = true, count + 1
        local definition = object:get_type_definition()
        local type_name = is_root and not whole and root_type or definition:get_full_name()
        local plan = contract(Types[type_name], "unexpected face type " .. type_name)[4]
        local values = {}
        for _, field in ipairs(plan) do
            local name, kind, _, _, array = table.unpack(field)
            if not is_root or not projected or face_fields[name] then
                local owner, component = name:match("^STRUCT__(.-)__(%a+)$")
                local value
                if owner then
                    contract(kind == "i32" and not array, "unsupported inline face field")
                    value = sdk.get_native_field(inline_slot(sdk, object, definition, owner, component))
                else
                    local metadata = contract(definition:get_field(name), "missing face field " .. name)
                    contract(not metadata:is_static(), "static face field " .. name)
                    value = object:get_field(name)
                end
                if array then
                    -- USR object-array encoding has no distinct null representation.
                    contract(not whole or value ~= nil, "null array has no exact USR encoding")
                    local result = {}
                    local size = value and value:get_size() or 0
                    contract(math.type(size) == "integer" and size >= 0 and size <= 128, "invalid native face array")
                    for i = 0, size-1 do result[i+1] = read(value:get_element(i)) end
                    values[name] = result
                elseif kind == "ref" then
                    values[name] = read(value)
                else
                    values[name] = scalar(kind, value, true)
                end
            end
        end
        graph[#graph+1] = {type=type_name, fields=values}
        seen[address], visiting[address] = #graph, nil
        return #graph
    end
    local root_index = read(root, true)
    graph[#graph+1] = {type=wrapper_type, fields={_Appearance=root_index}}
    local ok, why = pcall(validated, graph, projected and "donor" or nil)
    contract(ok, why)
    return graph
end

function Codec.capture_donor(sdk, face, kind)
    if kind ~= "npc" and kind ~= "local" and kind ~= "preset" and kind ~= "saved" then
        return nil, "unsupported"
    end
    local ok, value = pcall(capture, sdk, face, kind, true)
    if ok then return value end
    if type(value) == "table" and value.kind == mismatch then return nil, "unsupported", value.message end
    return nil, "pending", type(value)=="string" and value:sub(1,180) or "managed_face_capture_pending"
end

-- Read the serialized identity of the same selected source. Old consumers
-- can still use the 23 detached face fields when the SDK cannot prove it.
function Codec.gender_identity(value)
    local integer = type(value) == "number" and math.tointeger(value)
    if integer and integer >= -0x80000000 and integer <= 0x7fffffff then return integer end
end

local function identity_field(sdk, object, expected, name)
    assert(object and sdk.is_managed_object(object), "selected identity object unavailable")
    local definition = object:get_type_definition()
    assert(definition and definition:get_full_name() == expected, "selected identity type differs")
    local field = definition:get_field(name)
    assert(field and not field:is_static(), "selected identity field unavailable")
    return object:get_field(name)
end

function Codec.read_gender_identity(sdk, appearance, kind)
    local source = kind == "npc" and npc_type or root_type
    local node = identity_field(sdk, appearance, source, "_GenderIdentity")
    local value = identity_field(sdk, node, identity_type, "_Value")
    return Codec.gender_identity(identity_field(sdk, value, identity_value_type, "_Value"))
end

function Codec.capture_donor_identity(sdk, face, kind)
    local graph, reason, detail = Codec.capture_donor(sdk, face, kind)
    if not graph then return nil, reason, detail end
    local ok, identity = pcall(function()
        assert(face:call("get_PhysiqueStyle") == 2, "selected donor female physique unavailable")
        return Codec.read_gender_identity(sdk, face, kind)
    end)
    return graph, nil, nil, ok and identity or nil
end

function Codec.capture_recipient(sdk, female_face)
    return capture(sdk, female_face, "neutral", false)
end

function Codec.validate_donor(graph)
    return pcall(validated, graph, "donor")
end

-- Use recipient-derived fields for everything outside the facial subgraph,
-- including both voice nodes, original appearance gear, and body proportions.
-- Restore an embedded hunter donor into a fresh native female factory object.
-- Reuse its initialized children where possible. Only these owned objects are
-- writable, and the donor values never come from an active character or file.
function Codec.restore_fixed(sdk, graph, root)
    validated(graph)
    assert(root and sdk.is_managed_object(root) and root:call("get_PhysiqueStyle") == 2,
        "fixed face needs a female factory object")
    local target = #graph - 1
    assert(graph[target].type == root_type, "fixed face root must be a hunter appearance")
    local instances, claimed = {}, {}
    local build
    local function array_values(object, declared, refs)
        if not object or claimed[object:get_address()] or object:get_size() ~= #refs then
            object = assert(sdk.create_managed_array(declared, #refs), "cannot allocate face array")
        end
        claimed[object:get_address()] = true
        local ty = object:get_type_definition()
        assert(ty:get_full_name() == declared .. "[]", "unexpected face array type")
        local setter = assert(ty:get_method("Set(System.Int32, " .. declared .. ")"), "face array setter unavailable")
        for index, ref in ipairs(refs) do
            local before = object:get_element(index-1)
            local after = build(ref, before)
            if not rawequal(before, after) then setter:call(object, index-1, after) end
        end
        return object
    end
    local scalar_types = {i32="System.Int32", u32="System.UInt32", f32="System.Single", bool="System.Boolean"}
    build = function(index, object)
        if index == 0 then return nil end
        if instances[index] then return instances[index] end
        local node = graph[index]
        local definition = object and object:get_type_definition()
        if not definition or definition:get_full_name() ~= node.type or claimed[object:get_address()] then
            assert(index ~= target, "unexpected female factory type")
            object = assert(sdk.create_instance(node.type, false), "cannot allocate face node")
            definition = object:get_type_definition()
        end
        assert(sdk.is_managed_object(object) and definition:get_full_name() == node.type,
            "unexpected face node type")
        instances[index], claimed[object:get_address()] = object, true
        for _, field in ipairs(Types[node.type][4]) do
            local name, kind, _, declared, array = table.unpack(field)
            local value = node.fields[name]
            local owner, component = name:match("^STRUCT__(.-)__(%a+)$")
            if owner then
                local ptr, ty, member_name = inline_slot(sdk, object, definition, owner, component)
                sdk.set_native_field(ptr, ty, member_name, value)
            else
                local metadata = assert(definition:get_field(name), "missing fixed face field " .. name)
                assert(not metadata:is_static(), "static fixed face field " .. name)
                local field_type = metadata:get_type()
                if kind == "ref" then
                    local before = object:get_field(name)
                    value = array and array_values(before, declared, value) or build(value, before)
                    assert(not value or value:get_type_definition():is_a(field_type), "wrong fixed face field type " .. name)
                    if not rawequal(value, before) then object:set_field(name, value) end
                else
                    assert(field_type:get_full_name() == scalar_types[kind] or kind == "i32" and field_type:is_enum(),
                        "wrong fixed face scalar type " .. name)
                    if kind == "f32" then value = string.unpack("<f", string.pack("<I4", value)) end
                    object:set_field(name, value)
                end
            end
        end
        return object
    end
    return build(target, root)
end

local function merge_appearance(donor, recipient, selected_identity, body_only)
    validated(donor, "donor")
    local identity = Codec.gender_identity(selected_identity)
    local recipient_type, recipient_root, recipient_nodes
    if body_only then
        assert(identity ~= nil, "selected donor gender identity unavailable")
        assert(type(recipient) == "table" and type(recipient.nodes) == "table"
            and math.type(recipient.root) == "integer", "invalid recipient body graph")
        local count = array_size(recipient.nodes, 507)
        assert(recipient.root == count and (count == 0
            or recipient.nodes[count].type == "app.characteredit.cEditValues"), "invalid recipient body root")
        recipient_type, recipient_root, recipient_nodes = npc_type, {_BodyDetails=recipient.root}, recipient.nodes
    else
        recipient_type, recipient_root, recipient_nodes = recipient[#recipient-1].type, recipient[#recipient-1].fields, recipient
        validated(recipient, recipient_type == npc_type and "tribal_recipient" or nil)
        assert(selected_identity == nil or identity ~= nil, "invalid selected donor gender identity")
    end
    local output = {}
    local function import(graph)
        local mapped = {}
        local function copy(index)
            if index == 0 then return 0 end
            if mapped[index] then return mapped[index] end
            local node, fields = graph[index], {}
            local function child(ref)
                assert(math.type(ref) == "integer" and ref >= 0 and ref < index, "invalid recipient face reference")
                return copy(ref)
            end
            for _, field in ipairs(Types[node.type][4]) do
                local name, kind, _, _, array = table.unpack(field)
                local value = (node.fields or {})[name]
                if array then
                    local refs = {}
                    for i = 1, array_size(value, 128) do refs[i] = child(value[i]) end
                    value = refs
                elseif kind == "ref" then
                    value = child(value)
                end
                fields[name] = value
            end
            output[#output+1] = {type=node.type, fields=fields}
            mapped[index] = #output
            return #output
        end
        return copy
    end
    local from_donor, from_recipient = import(donor), import(recipient_nodes)
    local donor_root, combined = donor[#donor-1].fields, {}
    for _, field in ipairs(Types[recipient_type][4]) do
        local name = field[1]
        if face_fields[name] then
            combined[name] = from_donor(donor_root[name])
        elseif name ~= "_GenderIdentity" or identity == nil then
            combined[name] = from_recipient(recipient_root[name])
        end
    end
    if identity ~= nil then
        -- Native staging checks this typed tail against the frozen donor.
        output[#output+1] = {type=identity_value_type, fields={_Value=identity}}
        output[#output+1] = {type=identity_type, fields={_Value=#output}}
        combined._GenderIdentity = #output
    end
    output[#output+1] = {type=recipient_type, fields=combined}
    output[#output+1] = {type=wrapper_type, fields={_Appearance=#output}}
    validated(output)
    return output
end

function Codec.merge(donor, recipient, selected_identity)
    return merge_appearance(donor, recipient, selected_identity, false)
end

function Codec.merge_selected(donor, body, selected_identity)
    return merge_appearance(donor, body, selected_identity, true)
end

local function pad(text, alignment)
    return text .. string.rep("\0", (-#text) % alignment)
end

function Codec.encode(graph)
    validated(graph)
    local info, data = {string.rep("\0", 8)}, {}
    local size = 0
    for _, node in ipairs(graph) do
        local spec = Types[node.type]
        info[#info+1] = string.pack("<I4I4", spec[1], spec[2])
        for _, field in ipairs(spec[4]) do
            local name, kind, alignment, _, array = table.unpack(field)
            local value = node.fields[name]
            local count = (-size) % (array and 4 or alignment)
            local bytes
            if array then
                local packed = {string.pack("<I4", #value)}
                for _, ref in ipairs(value) do packed[#packed+1] = string.pack("<I4", ref) end
                bytes = table.concat(packed)
            else
                if kind == "bool" then value = value and 1 or 0 end
                bytes = string.pack(formats[kind], value)
            end
            data[#data+1] = string.rep("\0", count) .. bytes
            size = size + count + #bytes
        end
    end
    -- Empty USR resource and userdata tables. RSZ version and flags match the
    -- validated official scaffold and the byte-identical trial face resource.
    local usr = string.pack("<I4I4I4I4I8I8I8I8", 0x00525355, 0, 0, 0, 48, 48, 48, 0)
    local roots = pad(string.pack("<I4", #graph), 8)
    local instance_offset = 48 + #roots
    local instances = pad(roots .. table.concat(info), 16):sub(#roots+1)
    local data_offset = instance_offset + #instances
    local rsz = string.pack("<I4I4I4I4I4I4I8I8I8", 0x005A5352, 16, 1, #graph+1, 0, 0,
        instance_offset, data_offset, data_offset)
    return usr .. rsz .. roots .. instances .. table.concat(data)
end

local function full_projection(graph)
    local output, remap = {}, {}
    local function copy(ref)
        if ref == 0 then return 0 end
        if remap[ref] then return remap[ref] end
        local original, fields = graph[ref], {}
        for _, field in ipairs(Types[original.type][4]) do
            local name, kind, _, _, array = table.unpack(field)
            local value = original.fields[name]
            if array then
                local children = {}
                for index, child in ipairs(value) do children[index] = copy(child) end
                value = children
            elseif kind == "ref" then
                value = copy(value)
            end
            fields[name] = value
        end
        output[#output+1] = {type=original.type, fields=fields}
        remap[ref] = #output
        return #output
    end
    local source, fields = graph[#graph-1].fields, {}
    for _, field in ipairs(Types[root_type][4]) do
        local name = field[1]
        if face_fields[name] then fields[name] = copy(source[name]) end
    end
    output[#output+1] = {type=root_type, fields=fields}
    output[#output+1] = {type=wrapper_type, fields={_Appearance=#output}}
    validated(output, "donor")
    local node = graph[source._GenderIdentity]
    local identity = node and graph[node.fields._Value]
    return output, identity and Codec.gender_identity(identity.fields._Value)
end

-- REF JSON represents an empty untyped Lua table as null. Preserve an
-- observed empty RSZ array explicitly and reject omitted data.
local empty_refs = "wmp.empty-rsz-object-array.v1"
local function full_wire(graph, encode)
    assert(type(graph) == "table", "invalid full graph")
    local nodes = {}
    for i = 1, array_size(graph, 512) do
        local original = graph[i]
        local fields, spec = {}, Types[original.type][4]
        for key in pairs(original) do assert(key == "type" or key == "fields", "full appearance node key") end
        for key, value in pairs(original.fields or {}) do fields[key] = value end
        for _, field in ipairs(spec) do
            local name, _, _, _, array = table.unpack(field)
            if array then
                if encode and type(fields[name]) == "table" and not next(fields[name]) then
                    fields[name] = empty_refs
                elseif not encode and fields[name] == empty_refs then
                    fields[name] = {}
                end
            end
        end
        nodes[i] = {type=original.type, fields=fields}
    end
    return nodes
end

local function full_material(packet, sha256)
    assert(type(packet) == "table" and packet.schema == full_schema and type(packet.graph) == "table",
        "full personal appearance envelope")
    for key in pairs(packet) do
        assert(key == "schema" or key == "subtype" or key == "graph" or key == "user_sha256", "full personal appearance key")
    end
    local whole = full_wire(packet.graph, false)
    validated(whole)
    local root = whole[#whole-1]
    assert(root.type == packet.subtype, "full personal appearance subtype mismatch")
    local graph, identity = full_projection(whole)
    assert(identity ~= nil, "full personal identity missing")
    local bytes = Codec.encode(whole)
    local hash = sha256(bytes)
    assert(type(hash) == "string" and #hash == 64 and hash:match("^[a-f0-9]+$"), "full personal hash unavailable")
    local body = whole[root.fields._BodyDetails]
    local values = body and body.type == "app.characteredit.cEditValues" and body.fields._Values
    local has_body = type(values) == "table" and #values > 0
    if has_body then
        for _, reference in ipairs(values) do
            if reference == 0 then has_body = false; break end
        end
    end
    return bytes, graph, identity, hash, has_body
end

function Codec.capture_complete(sdk, face, kind, sha256)
    if type(sha256) ~= "function" then return nil end
    local ok, packet, detached, identity, bytes, has_body = pcall(function()
        local graph = capture(sdk, face, kind, false, true)
        local result = {schema=full_schema, subtype=graph[#graph-1].type, graph=full_wire(graph, true)}
        local user, projection, signed, hash, body = full_material(result, sha256)
        result.user_sha256 = hash
        return result, projection, signed, user, body
    end)
    if ok then return packet, detached, identity, bytes, has_body end
    local reason = type(packet) == "table" and packet.message or packet
    return nil, nil, nil, nil, nil, type(reason) == "string" and reason:sub(1, 192) or "full_appearance_capture_failed"
end

function Codec.capture_full_personal(sdk, face, kind, sha256)
    if kind == "local" or kind == "saved" then
        return Codec.capture_complete(sdk, face, kind, sha256)
    end
end

function Codec.replay_full_personal(packet, sha256)
    if type(sha256) ~= "function" then return nil end
    local ok, bytes, graph, identity, hash, has_body = pcall(full_material, packet, sha256)
    if ok and packet.user_sha256 == hash then return bytes, graph, identity, has_body end
end

-- cWeaponEdit 在编辑器里有运行时字段，但原生 Appearance USER 的实例没有数据段。
-- 识别这套已核对的成员形态，使用引擎的当期类型签名，避免误改不同布局的对象。
local weapon_editor_fields = {
    "_Type", "_ID", "_OverrideModelId", "_Charm", "_KinsectID",
    "_ArtianPerformance", "_ArtianBonusList", "_OverwriteAttr",
}

-- 原生类型签名只在静态文件发布前查一次。旧缓存仍使用固定编码复验。
function Codec.live_resource_types(sdk)
    if type(sdk) ~= "table" or type(sdk.find_type_definition) ~= "function" then return end
    local signatures = {}
    for name, spec in pairs(Types) do
        local ok, crc, empty = pcall(function()
            local definition = sdk.find_type_definition(name)
            if not definition or definition:get_fqn_hash() ~= spec[1] then return end
            local value = definition:get_crc_hash()
            if math.type(value) ~= "integer" or value == 0 then return end
            local empty_file_layout = false
            if name == "app.characteredit.protagonist.cWeaponEdit" and #spec[4] == 0 then
                local fields = definition:get_fields()
                empty_file_layout = #fields == #weapon_editor_fields
                for i, expected in ipairs(weapon_editor_fields) do
                    local field = fields[i]
                    if not field or field:is_static() or field:get_name() ~= expected then
                        empty_file_layout = false
                        break
                    end
                end
            end
            return value & 0xffffffff, empty_file_layout
        end)
        if ok and crc then
            signatures[spec[1]] = crc
            if empty then signatures.weapon_layout_verified = true end
        end
    end
    if next(signatures) then return signatures end
end

return Codec
