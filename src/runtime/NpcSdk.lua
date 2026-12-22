-- REFramework binding adapter. No process access, hooks, raw writes or global sdk.
local NpcSdk = {}
local function need(ok, reason) if not ok then error("sdk: " .. reason, 0) end end
local function integer(n, lo, hi)
    return type(n) == "number" and n % 1 == 0 and n >= lo and n <= hi
end
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}; for k, x in pairs(v) do out[k] = copy(x) end; return out
end
local function spelling(s)
    need(type(s) == "string" and #s > 0 and #s < 1024, "unresolved type name")
    return (s:gsub("%+", "."):gsub("%s+", ""))
end

-- Startup only. Missing managed methods are errors, never pointer-write fallbacks.
function NpcSdk.new(sdk, types, access)
    local ok, result = pcall(function()
        need(type(sdk) == "table" and type(types) == "table", "sdk/types required")
        for _, n in ipairs({ "find_type_definition", "create_instance", "create_managed_array", "is_managed_object",
            "to_ptr", "get_native_field", "set_native_field" }) do
            need(type(sdk[n]) == "function", "missing binding " .. n)
        end
        local defs, names, schemas, fields, enum_types, values = {}, {}, {}, {}, {}, {}
        local allowed, reflected = {}, 0
        for _, s in ipairs(types.all()) do allowed[s.name] = true end
        local function canonical(td, depth)
            need(td ~= nil and (depth or 0) <= 8, "type recursion")
            if names[td] then return names[td] end
            local name = spelling(td:get_full_name())
            if td:is_generic_type() and not td:is_generic_type_definition() then
                local args = td:get_generic_argument_types()
                need(#args > 0 and #args <= 8, "generic arguments")
                local base = spelling(td:get_generic_type_definition():get_full_name())
                base = base:match("^([^<%[]+)")
                local parts = {}
                for i = 1, #args do parts[i] = canonical(args[i], (depth or 0) + 1) end
                name = base .. "<" .. table.concat(parts, ",") .. ">"
            end
            need(not name:find("[", 1, true) or name:sub(-2) == "[]", "unsupported reflection name " .. name)
            if td:is_array() and name ~= "System.Array" then
                need(name:sub(-2) == "[]" and not name:find(",", 1, true), "unsupported array name " .. name)
            else
                need(name:sub(-2) ~= "[]", "array metadata mismatch")
            end
            names[td] = name
            -- Definition identity is metadata, not managed object identity.
            need(not defs[name] or defs[name]:get_crc_hash() == td:get_crc_hash(), "duplicate canonical type " .. name)
            defs[name] = td
            enum_types[name], values[name] = td:is_enum(), td:is_value_type()
            return name
        end
        -- Discover anonymous arrays and closed Nullable via field metadata, not guessed lookups.
        for _, s in ipairs(types.all()) do
            if not s.element_type and not s.name:find("<", 1, true) then
                local td = sdk.find_type_definition(s.name)
                need(td ~= nil and canonical(td) == s.name, "missing type " .. s.name)
            end
        end
        local function reflect(name)
            if schemas[name] then return end
            local td = defs[name]; need(td ~= nil, "missing field-discovered type " .. name)
            local parent = td:get_parent_type()
            local d = { name = name, parent = parent and canonical(parent) or nil, fields = {} }
            if td:is_array() then d.element_type = name:sub(1, -3) end
            local list = td:get_fields()
            need(#list <= 256, "field count " .. name)
            fields[name] = {}
            for i = 1, #list do
                local f = list[i]
                need(canonical(f:get_declaring_type()) == name, "get_fields not declared-only " .. name)
                local key, ft = f:get_name(), canonical(f:get_type())
                need(type(key) == "string" and not fields[name][key], "duplicate field " .. name)
                local is_static = f:is_static()
                fields[name][key] = { definition = f, type = ft, static = is_static }
                d.fields[#d.fields + 1] = { name = key, type = ft, static = is_static }
            end
            schemas[name] = d; reflected = reflected + 1
        end
        -- Ordinary class fields discover all five array types and Nullable<Single>.
        for _, s in ipairs(types.all()) do if defs[s.name] then reflect(s.name) end end
        for _, s in ipairs(types.all()) do reflect(s.name) end
        local api = {}
        function api.describe(name) return copy(schemas[name]) end
        local _, receipt = types.validate(api)
        api.schema_receipt = copy(receipt)
        api.startup_reflected_types = reflected
        local function method(owner, signature, param_names, return_name, static)
            local td = defs[owner] or sdk.find_type_definition(owner)
            need(td ~= nil, "missing method owner " .. owner)
            canonical(td)
            local m = td:get_method(signature)
            need(m ~= nil, "unavailable managed method " .. owner .. "." .. signature)
            local params = m:get_param_types()
            local ret = m:get_return_type()
            need(m:is_static() == static and m:get_num_params() == #param_names and #params == #param_names
                and (ret and canonical(ret) or "System.Void") == return_name, "method signature " .. owner .. "." .. signature)
            need(canonical(m:get_declaring_type()) == owner, "method owner " .. signature)
            for i = 1, #params do need(canonical(params[i]) == param_names[i], "method parameter " .. signature) end
            return m
        end
        local clone = method("System.Object", "MemberwiseClone()", {}, "System.Object", false)
        local prefab_path = method("via.Prefab", "get_Path()", {}, "System.String", false)
        local length = method("System.Array", "GetLength(System.Int32)", { "System.Int32" }, "System.Int32", false)
        local gets, sets = {}, {}
        for _, s in ipairs(types.all()) do
            if s.element_type then
                gets[s.name] = method(s.name, "Get(System.Int32)", { "System.Int32" }, s.element_type, false)
                sets[s.name] = method(s.name, "Set(System.Int32, " .. s.element_type .. ")",
                    { "System.Int32", s.element_type }, "System.Void", false)
            end
        end
        local created = setmetatable({}, { __mode = "k" })
        local leases = {}
        -- 地址只在本次比较内使用，跨事件的登记键仍用原十六进制文本。
        -- 共享 REF 的公开方法，不缓存实例，也不省略存活及地址检查。
        local get_address = access and access.address or function(obj) return obj:get_address() end
        local object_type = access and access.object_type or function(obj) return obj:get_type_definition() end
        function api.object_id(obj)
            need(obj ~= nil and sdk.is_managed_object(obj), "expected managed reference")
            local address = get_address(obj)
            need(math.type(address) == "integer" and address > 0, "non-integer managed address")
            return address
        end
        function api.identity(obj)
            return string.format("%x", api.object_id(obj))
        end
        api.object_type = object_type
        function api.type_name(obj)
            need(obj ~= nil and sdk.is_managed_object(obj), "expected managed reference")
            local td = object_type(obj)
            -- No field enumeration or schema reflection in build/check paths.
            return names[td] or canonical(td)
        end
        local function field(name, key)
            while name do
                local f = fields[name] and fields[name][key]
                if f then return f end
                name = schemas[name] and schemas[name].parent
            end
            error("sdk: unknown field " .. tostring(key), 0)
        end
        local nullable_name = "System.Nullable`1<System.Single>"
        local size_field = field(types.names.visual, "_OverwriteBodySize")
        local size_offset = size_field.definition:get_offset_from_base()
        local nullable_type = defs[nullable_name]
        local nullable_span = nullable_type:get_valuetype_size()
        local has_offset = field(nullable_name, "_HasValue").definition:get_offset_from_fieldptr()
        local value_offset = field(nullable_name, "_Value").definition:get_offset_from_fieldptr()
        need(integer(size_offset, 0, 4096) and integer(nullable_span, 5, 32)
            and integer(has_offset, 0, nullable_span - 1) and integer(value_offset, 0, nullable_span - 4)
            and (has_offset < value_offset or has_offset >= value_offset + 4), "Nullable field layout")
        local function nullable_address(obj, f)
            need(f == size_field and obj:get_type_definition() == defs[types.names.visual], "Nullable owner type")
            need(size_offset + nullable_span <= obj:get_object_size(), "Nullable extends past owner")
            return sdk.to_ptr(obj:get_address() + size_offset)
        end
        local function nullable_values(value)
            need(type(value) == "table" and type(value._HasValue) == "boolean"
                and type(value._Value) == "number" and value._Value > -math.huge
                and value._Value < math.huge, "invalid detached Nullable")
            return value._HasValue, value._Value
        end
        local function array_name(obj)
            local name = api.type_name(obj)
            need(schemas[name] and schemas[name].element_type, "unknown typed array")
            return schemas[name].element_type
        end
        function api.array_length(obj)
            array_name(obj)
            local n = length:call(obj, 0)
            need(integer(n, 0, 128), "array length out of bound")
            return n
        end
        local function index(obj, key)
            need(integer(key, 0, api.array_length(obj) - 1), "array index")
            return math.tointeger(key)
        end
        function api.get_field(obj, key)
            if type(key) == "number" then
                local element = array_name(obj); key = index(obj, key)
                -- Typed enum return is parsed to its underlying int32 by REFramework.
                return gets[element .. "[]"]:call(obj, key)
            end
            local f = field(api.type_name(obj), key)
            need(not f.static, "instance read of static field")
            if f.type == nullable_name then
                local address = nullable_address(obj, f)
                local value = { _HasValue = sdk.get_native_field(address, nullable_type, "_HasValue"),
                    _Value = sdk.get_native_field(address, nullable_type, "_Value") }
                nullable_values(value)
                return value
            end
            return f.definition:get_data(obj)
        end
        function api.get_static_field(name, key)
            local f = field(name, key); need(f.static, "nonstatic field read")
            return f.definition:get_data(nil)
        end
        function api.retain(obj)
            local id = api.identity(obj)
            local lease = leases[id]
            if lease then need(not lease.unknown, "ambiguous reference operation must not repeat"); lease.count = lease.count + 1; return true end
            -- Promote ephemeral SDK wrappers and retain the wrapper for all logical leases.
            -- REF tracks one reference for the wrapper and releases it at collection.
            lease = { object = obj, count = 1, unknown = true }
            leases[id] = lease
            obj:add_ref()
            lease.unknown = false
            return true
        end
        function api.release(obj)
            local id = api.identity(obj)
            local lease = leases[id]; need(lease ~= nil, "release without adapter lease")
            need(not lease.unknown, "ambiguous reference operation must not repeat")
            if lease.count > 1 then lease.count = lease.count - 1; return true end
            -- End write access and drop WMP's strong handle. An explicit release here
            -- would consume the wrapper's reference while other Lua aliases may still use it.
            created[lease.object] = nil
            leases[id] = nil
            return true
        end
        local function allocation(obj)
            need(obj ~= nil and sdk.is_managed_object(obj), "allocation not managed")
            need(not leases[api.identity(obj)], "allocator reused leased object")
            need(not created[obj], "allocator reused unretained output")
            created[obj] = true
            return obj
        end
        function api.clone(obj)
            local name = api.type_name(obj)
            need(allowed[name] and not values[name] and name ~= "via.Prefab" and not schemas[name].element_type,
                "unsupported MemberwiseClone type")
            need(not defs[name]:is_a(defs["via.UserData"]), "UserData requires a detached shell")
            local out = clone:call(obj)
            need(out ~= nil and api.identity(out) ~= api.identity(obj), "MemberwiseClone alias")
            return allocation(out)
        end
        function api.new_instance(name)
            need(allowed[name] and not values[name] and not schemas[name].element_type, "unsupported ctor type")
            -- sdk.create_instance(..., false) runs Activator.CreateInstance(System.Type).
            return allocation(sdk.create_instance(name, false))
        end
        function api.new_array(element, count)
            need(schemas[element .. "[]"] and defs[element] and integer(count, 0, 128), "unsupported typed array")
            return allocation(sdk.create_managed_array(defs[element], math.tointeger(count)))
        end
        function api.prefab_is_empty(obj)
            need(api.type_name(obj) == "via.Prefab", "expected Prefab")
            -- Empty/EmptyNoStandby may contain a null path. get_IsEmpty dereferences
            -- its length unconditionally; the native creation path checks null first.
            local path = prefab_path:call(obj)
            need(path == nil or type(path) == "string", "invalid Prefab.Path result")
            return path == nil or path == ""
        end
        local function scalar(value, ft)
            if ft == "System.Boolean" then need(type(value) == "boolean", "bool value")
            elseif ft == "System.Int32" or enum_types[ft] then need(integer(value, -2147483648, 2147483647), "int32 value")
            elseif ft == "System.UInt32" then need(integer(value, 0, 4294967295), "uint32 value")
            elseif ft == "System.Single" then
                need(type(value) == "number" and value > -math.huge and value < math.huge, "finite Single required")
            elseif ft == nullable_name then nullable_values(value)
            elseif values[ft] then error("sdk: inline value writes unsupported " .. ft, 0)
            else
                need(value == nil or (sdk.is_managed_object(value) and defs[ft]
                    and value:get_type_definition():is_a(defs[ft])), "reference field type " .. ft)
            end
        end
        function api.set_field(obj, key, value)
            local lease = leases[api.identity(obj)]
            need(created[obj] and lease ~= nil and not lease.unknown, "setter target not an allocated retained output")
            if type(key) == "number" then
                local element = array_name(obj); key = index(obj, key); scalar(value, element)
                -- build_args distinguishes integer from floating Lua numbers. Passing
                -- 1.0 to an int32/enum invoke parameter sends double bits, not 1.
                if enum_types[element] then value = math.tointeger(value) end
                -- These exact TDB array methods take (Int32, T), not (Object, Int32).
                -- Enum T is an int32 scalar; reference T uses the native RC-safe Set.
                sets[element .. "[]"]:call(obj, key, value)
            else
                local f = field(api.type_name(obj), key)
                need(not f.static, "static writes forbidden")
                scalar(value, f.type)
                if f.type == nullable_name then
                    -- REF's ValueType buffer can include a boxed header's size.
                    -- Copy only the two reflected scalar fields, never that buffer.
                    local address = nullable_address(obj, f)
                    sdk.set_native_field(address, nullable_type, "_Value", value._Value)
                    sdk.set_native_field(address, nullable_type, "_HasValue", value._HasValue)
                else
                    obj:set_field(key, value)
                end
            end
            return true
        end
        local function float(value)
            need(type(value) == "number" and value > -math.huge and value < math.huge, "nonfinite inline Single")
            return string.pack("<f", value)
        end
        function api.value_key(value, name)
            -- Float4 is Vector4f; Nullable is the bounded two-scalar snapshot above.
            -- Do not call ValueType methods through managed invoke, or compare wrappers.
            if name == "via.Float4" then
                return float(value.x) .. float(value.y) .. float(value.z) .. float(value.w)
            elseif name == "System.Nullable`1<System.Single>" then
                local has, number = nullable_values(value)
                return (has and "1" or "0") .. float(number)
            end
            error("sdk: unsupported detached value " .. tostring(name), 0)
        end
        return api
    end)
    if not ok then
        local printable, message = pcall(tostring, result)
        return nil, printable and message or "sdk: unprintable startup error"
    end
    return result
end
return NpcSdk
