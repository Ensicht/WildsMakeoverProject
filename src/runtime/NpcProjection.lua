-- Detached input construction only. No discovery, identity policy, Hooks or reloads.
local Projection = {}
local live_allocations = setmetatable({}, { __mode = "v" })
local HARD = { nodes = 256, array = 128, depth = 16, reads = 4096, writes = 2048 }
local parts = require("WildsMakeoverProject.ArmorProfile").parts
local Compatibility = require("WildsMakeoverProject.NpcCompatibility")
local required = { "describe", "type_name", "identity", "get_field", "set_field", "array_length",
    "clone", "new_instance", "new_array", "retain", "release", "value_key", "prefab_is_empty" }
local scalar = { ["System.Boolean"] = "bool", ["System.Int32"] = "int",
    ["System.UInt32"] = "uint", ["System.Single"] = "float",
    ["app.CharacterDef.GENDER"] = "int", ["app.NpcDef.PARAM_PACK_OW_CATEGORY_Fixed"] = "int",
    ["app.WeaponDef.CUSTOM_PARTS_CONDITION_TYPE"] = "int",
    ["app.NpcDef.RETARGET_FACTOR_VISUAL_Fixed"] = "int", ["app.NpcDef.UNIQUE_VISUAL_Fixed"] = "int",
    ["via.Float4"] = "value", ["System.Nullable`1<System.Single>"] = "value" }

local function integer(v, lo, hi)
    return type(v) == "number" and v == v and v % 1 == 0 and v >= lo and v <= hi
end
local function expect(ok, message) if not ok then error(message, 0) end end

local function keep_native_expression(tx, head, hidden)
    if hidden ~= true or not head then return false end
    local ok, uri = pcall(function()
        local prefab = tx:read(head, "_Prefab")
        return prefab and prefab:call("get_Path")
    end)
    return ok and Compatibility.preserve_native_expression_face(uri, hidden)
end
-- Successful checks must not allocate their long type/field diagnostics.
local function expect_named(ok, prefix, name)
    if not ok then error(prefix .. name, 0) end
end
local function expect_field(ok, name, field)
    if not ok then error("verify: " .. name .. "." .. field, 0) end
end
local function error_text(value)
    local ok, message = pcall(tostring, value)
    return ok and message or "unprintable adapter error"
end

local function transaction(api, types, limits)
    -- Only synchronous construction uses this memo. Final proof and tickets do not.
    local identity_memo = setmetatable({}, { __mode = "k" })
    local function clear_identity_memo() identity_memo = nil end
    local tx = { api = api, types = types, limits = limits, reads = 0, writes = 0,
        source_count = 0, nodes = {}, held = {}, owned = {}, forbidden = {},
        sources = {}, source_order = {}, outputs = {}, memo = {}, layouts = {}, released = false }
    -- Scalar-only private metadata is optional; arbitrary providers retain copies.
    function tx:layout(name)
        local layout = self.layouts[name]
        if not layout then
            local next_field, parent, element_type
            if type(types._projection_layout) == "function" then
                next_field, parent, element_type = types._projection_layout(types, name)
            end
            if next_field then
                local by_name = {}
                for _, field_name, field_type in next_field, name, 0 do by_name[field_name] = field_type end
                layout = { schema = { parent = parent, element_type = element_type },
                    next_field = next_field, field_state = name, by_name = by_name }
            else
                local schema = assert(types.describe(name), "schema: unknown " .. name)
                local list, by_name = types.instance_fields(name), {}
                for _, field in ipairs(list) do by_name[field.name] = field.type end
                layout = { schema = schema, fields = list, by_name = by_name }
            end
            self.layouts[name] = layout
        end
        return layout
    end
    function tx:id(obj)
        local cacheable = type(obj) == "userdata" or type(obj) == "table"
        local known = identity_memo and cacheable and identity_memo[obj]
        if known ~= nil and known ~= false then return known end
        local id = api.identity(obj)
        expect(type(id) == "string" or (type(id) == "number" and id == id), "identity: invalid key")
        if identity_memo and cacheable then identity_memo[obj] = id end
        return id
    end
    function tx:reserve(obj)
        if obj ~= nil then self.forbidden[self:id(obj)] = true end
    end
    function tx:read(obj, field, budget)
        local counter = budget or self
        counter.reads = counter.reads + 1
        expect(counter.reads <= limits.reads, "budget: reads")
        return api.get_field(obj, field)
    end
    function tx:key(value, type_name)
        local kind = scalar[type_name]
        if kind == "bool" then expect_named(type(value) == "boolean", "value: bool ", type_name)
        elseif kind == "int" then expect_named(integer(value, -2147483648, 2147483647), "value: int ", type_name)
        elseif kind == "uint" then expect(integer(value, 0, 4294967295), "value: uint")
        elseif kind == "float" then
            expect(type(value) == "number" and value > -math.huge and value < math.huge, "value: float")
        elseif kind == "value" then
            expect_named(value ~= nil, "value: missing ", type_name)
            local key = api.value_key(value, type_name)
            expect_named(type(key) == "string", "value: detached key ", type_name)
            return key
        else
            return value ~= nil and self:id(value) or nil
        end
        return value
    end
    function tx:snapshot(obj, name)
        expect_named(api.type_name(obj) == name, "type: expected ", name)
        local schema = self:layout(name).schema
        local snap = { object = obj, name = name, fields = {}, keys = {} }
        if schema.element_type then
            local length = api.array_length(obj)
            expect(integer(length, 0, limits.array), "budget: array")
            snap.length, snap.element_type = length, schema.element_type
            for i = 0, length - 1 do
                local v = self:read(obj, i)
                snap.fields[i], snap.keys[i] = v, self:key(v, schema.element_type)
                if not scalar[schema.element_type] then self:reserve(v) end
            end
        else
            local layout = self:layout(name)
            if layout.next_field then
                for _, field_name, field_type in layout.next_field, layout.field_state, 0 do
                    local v = self:read(obj, field_name)
                    snap.fields[field_name], snap.keys[field_name] = v, self:key(v, field_type)
                    if not scalar[field_type] then self:reserve(v) end
                end
            else
                for _, f in ipairs(layout.fields) do
                    local v = self:read(obj, f.name)
                    snap.fields[f.name], snap.keys[f.name] = v, self:key(v, f.type)
                    if not scalar[f.type] then self:reserve(v) end
                end
            end
        end
        return snap
    end
    function tx:capture(obj, name, depth)
        expect_named(obj ~= nil, "source: missing ", name)
        expect(depth <= limits.depth, "budget: depth")
        local id = self:id(obj)
        if self.sources[id] then
            expect(self.sources[id].name == name, "alias: incompatible source types")
            return self.sources[id]
        end
        self.source_count = self.source_count + 1
        expect(self.source_count <= limits.nodes, "budget: source nodes")
        self:reserve(obj)
        local snap = self:snapshot(obj, name)
        self.sources[id] = snap
        self.source_order[#self.source_order + 1] = snap
        return snap
    end
    function tx:check(snap, budget)
        expect(api.type_name(snap.object) == snap.name, "verify: type changed")
        if snap.length then
            expect(api.array_length(snap.object) == snap.length, "verify: array length")
            for i = 0, snap.length - 1 do
                expect(self:key(self:read(snap.object, i, budget), snap.element_type) == snap.keys[i], "verify: array value")
            end
        else
            local layout = self:layout(snap.name)
            if layout.next_field then
                for _, field_name, field_type in layout.next_field, layout.field_state, 0 do
                    expect_field(self:key(self:read(snap.object, field_name, budget), field_type) == snap.keys[field_name],
                        snap.name, field_name)
                end
            else
                for _, f in ipairs(layout.fields) do
                    expect_field(self:key(self:read(snap.object, f.name, budget), f.type) == snap.keys[f.name],
                        snap.name, f.name)
                end
            end
        end
    end
    function tx:check_unchanged()
        local budget = { reads = 0 }
        local ok, reason = pcall(function()
            expect(not self.released and not self.retiring and self.root ~= nil, "ticket: not reusable")
            for _, snap in ipairs(self.source_order) do self:check(snap, budget) end
            for _, snap in pairs(self.outputs) do self:check(snap, budget) end
            expect(api.prefab_is_empty(self.empty_prefab) == true, "verify: Prefab no longer empty")
            if self.face_prefab then
                expect(self.face_prefab:call("get_Path") == self.face_path, "verify: face Prefab path changed")
            end
        end)
        self.check_reads = budget.reads
        if not ok then return nil, error_text(reason) end
        return true
    end
    function tx:own(obj, name)
        expect_named(obj ~= nil, "allocation: nil ", name)
        expect(#self.nodes < limits.nodes, "budget: output nodes")
        -- Keep the return on a Lua root and acquire native ownership before queries.
        self.nodes[#self.nodes + 1] = obj
        expect(api.retain(obj) == true, "retain: failed")
        self.held[#self.held + 1] = obj
        local id = self:id(obj)
        expect(not self.forbidden[id] and not self.owned[id] and not live_allocations[id],
            "alias: allocation is not fresh")
        expect_named(api.type_name(obj) == name, "allocation: wrong type ", name)
        self.owned[id] = true
        live_allocations[id] = self
        local snap = self:snapshot(obj, name)
        self.outputs[id] = snap
        return obj
    end
    function tx:hold_prefab(obj)
        expect(obj ~= nil, "reference: nil face Prefab")
        expect(api.retain(obj) == true, "retain: face Prefab failed")
        self.held[#self.held+1] = obj
        expect(api.type_name(obj) == types.names.prefab, "reference: expected face Prefab")
        self:reserve(obj)
        return obj
    end
    function tx:new(name) return self:own(api.new_instance(name), name) end
    function tx:array(element, length)
        expect(integer(length, 0, limits.array), "budget: new array")
        return self:own(api.new_array(element, length), element .. "[]")
    end
    function tx:shallow(source, name, separate)
        local id = self:id(source)
        if not separate and self.memo[id] then return self.memo[id] end
        local original = assert(self.sources[id], "source: not captured")
        local parent = name
        while parent and parent ~= "via.UserData" do
            local schema = self:layout(parent).schema
            parent = schema and schema.parent
        end
        local out
        if parent == "via.UserData" then
            -- UserData owns native backing state outside its managed fields.
            -- A fresh shell copies configuration, never the resource handle.
            out = self:new(name)
            local layout = self:layout(name)
            if layout.next_field then
                for _, field_name in layout.next_field, layout.field_state, 0 do
                    self:write(out, field_name, original.fields[field_name])
                end
            else
                for _, f in ipairs(layout.fields) do
                    self:write(out, f.name, original.fields[f.name])
                end
            end
        else
            out = self:own(api.clone(source), name)
        end
        local snap = self.outputs[self:id(out)]
        for field, key in pairs(original.keys) do
            expect(snap.keys[field] == key, "clone: changed " .. tostring(field))
        end
        -- nil reference fields do not occur in pairs(keys), so check those too.
        for field in pairs(snap.keys) do
            expect(original.keys[field] == snap.keys[field], "clone: extra value " .. tostring(field))
        end
        if not separate then self.memo[id] = out end
        return out
    end
    function tx:write(obj, field, value)
        local snap = self.outputs[self:id(obj)]
        expect(snap ~= nil, "write: not an owned output")
        local field_type
        if snap.length then
            expect(integer(field, 0, snap.length - 1), "write: array index")
            field_type = snap.element_type
        else
            field_type = self:layout(snap.name).by_name[field]
            expect(field_type ~= nil, "write: unknown/static field")
        end
        local key = self:key(value, field_type)
        self.writes = self.writes + 1
        expect(self.writes <= limits.writes, "budget: writes")
        -- Numeric array indices also pass through the injected managed setter.
        expect(api.set_field(obj, field, value) ~= false, "write: rejected " .. tostring(field))
        expect(self:key(self:read(obj, field), field_type) == key, "write: readback " .. tostring(field))
        snap.fields[field], snap.keys[field] = value, key
    end
    function tx:release()
        if self.released then return true end
        self.retiring = true
        local remaining, errors = {}, {}
        for i = #self.held, 1, -1 do
            local obj = self.held[i]
            local ok, result = pcall(api.release, obj)
            if not ok or result == false then
                remaining[#remaining + 1] = obj
                errors[#errors + 1] = error_text(ok and "release returned false" or result)
            end
        end
        self.held = remaining
        if #remaining > 0 then return nil, table.concat(errors, "; ") end
        for id in pairs(self.owned) do
            if live_allocations[id] == self then live_allocations[id] = nil end
        end
        self.root, self.empty_prefab, self.face_prefab = nil, nil, nil
        self.nodes, self.sources, self.source_order = {}, {}, {}
        self.outputs, self.memo, self.owned, self.forbidden = {}, {}, {}, {}
        self.layouts = {}
        self.released = true
        return true
    end
    return tx, clear_identity_memo
end

local function construct(tx, source, profile, options, clear_identity_memo, size_plan, human_size)
    local api, N = tx.api, tx.types.names
    local function capture(obj, name, depth) return tx:capture(obj, name, depth).fields end
    local root = capture(source, N.visual, 1)
    local model = capture(root._ModelData, N.model, 2)
    capture(model._ModelInfo, N.body, 3)
    local eq, weapon, armor
    local function capture_color(value, depth)
        if value ~= nil then capture(value, N.color, depth) end
    end
    if root._HunterEquipData ~= nil then
        eq = capture(root._HunterEquipData, N.equip, 2)
        weapon = capture(eq._WeaponData, N.weapon, 3)
        capture(weapon._WpType, N.weapon_type, 4)
        capture(weapon._CustomPartsConditionList, N.condition .. "[]", 4)
        armor = capture(eq._ArmorData, N.armor, 3)
        for _, f in ipairs({ "_SColor_A", "_SColor_B", "_UColor_Upper", "_UColor_Lower" }) do
            capture_color(armor[f], 4)
        end
        local list = tx:capture(armor._ArmorParts, N.info .. "[]", 4)
        expect(list.length == 6, "source: expected six armor slots")
        for i = 0, 5 do
            local info = capture(list.fields[i], N.info, 5)
            capture_color(info._SColor_A, 6)
            capture_color(info._SColor_B, 6)
        end
    end
    -- All original identities have been protected before the first allocation/write.
    local output = tx:shallow(source, N.visual)
    local output_model = tx:shallow(root._ModelData, N.model)
    local body = tx:shallow(model._ModelInfo, N.body)
    -- Normal allocation initializes native Prefab state. Clone may return an
    -- already-released shell; never clone or modify the shared Empty sentinel.
    local prefab = tx:new(N.prefab)
    expect(api.prefab_is_empty(prefab) == true, "prefab: new shell not empty")
    tx:write(body, "_Prefab", prefab)
    tx:write(body, "_PartsList", tx:array(N.part, 0))
    tx:write(body, "_MatList", tx:array(N.material, 0))
    tx:write(output_model, "_ModelInfo", body)
    tx:write(output, "_ModelData", output_model)
    tx:write(output, "_Gender", profile.gender)
    local force_hunter_face = options.small_wyverian
        or options.face_native and root._Gender == 0 and profile.gender == 1
    if force_hunter_face then
        local face = options.face_native
        local name = "app.cNpcVisualDataBase.cFaceModelInfo"
        expect(face and model._FaceInfo, "npc_face_unavailable: missing hunter face binding")
        capture(model._FaceInfo, name, 3)
        local appearance, source, prefab, path = face:replacement_hunter_face(options.face_target_id, profile.gender, options.live_reload)
        if not appearance or not prefab then error("npc_face_unavailable: " .. tostring(source), 0) end
        tx:hold_prefab(prefab)
        local info = tx:shallow(model._FaceInfo, name)
        tx:write(info, "_Prefab", prefab)
        tx:write(output_model, "_FaceInfo", info)
        tx:write(output, "_CharacterEditAppearance", appearance)
        tx.face_template, tx.face_prefab, tx.face_path = source, prefab, path
    end
    local face = options.face_native
    local service = face and face.appearance_source
    local matching = service and service.face_sources and service.face_sources.matching
    -- 原脸与原发均隐藏时，保留通用猎人脸不能播放的原生专用表情。
    if not force_hunter_face and root._Gender == 1 and profile.gender == 1
        and service and service.female_face_pool
        and (not matching or matching:customizes_female("npc", options.face_target_id))
        and not keep_native_expression(tx, model._FaceInfo, options.native_head_hidden) then
        local ok, appearance, kind, detail = pcall(face.face_appearance, face, options.face_target_id, true,
            root._CharacterEditAppearance, false, options.live_reload)
        local head = model._FaceInfo and capture(model._FaceInfo, "app.cNpcVisualDataBase.cFaceModelInfo", 3)
        if ok and appearance and head and head._Prefab then
            local built, prefab, path = pcall(face.female_face_prefab, face, head._Prefab, true)
            if built and prefab then
                tx:hold_prefab(prefab)
                local info = tx:shallow(model._FaceInfo, "app.cNpcVisualDataBase.cFaceModelInfo")
                tx:write(info, "_Prefab", prefab)
                tx:write(output_model, "_FaceInfo", info)
                tx:write(output, "_CharacterEditAppearance", appearance)
                tx.face_prefab, tx.face_path, tx.face_template = prefab, path, kind
            else
                tx.face_template_error = "female_face_prefab_unavailable"
                tx.face_template_detail = error_text(built and path or prefab):sub(1,256)
            end
        elseif kind ~= "original_face" and kind ~= "no_eligible_face_source" and kind ~= "face_sources_unsupported" then
            tx.face_template_error = error_text(ok and kind or appearance):sub(1, 256)
            tx.face_template_detail = detail
        end
    end
    if options.core_category ~= nil then tx:write(output, "_ParamPackOwCategory", options.core_category) end
    if size_plan then
        tx:write(output, "_OverwriteBodySize", { _HasValue = true, _Value = size_plan.override })
    end

    local function color(value)
        if value == nil then return nil end
        return tx:shallow(value, N.color)
    end
    local function new_color()
        local out = tx:new(N.color)
        tx:write(out, "_IsApply", false)
        -- Preserve the native ctor's inline Float4. Do not guess its initialized constant.
        return out
    end
    local equip, out_weapon, out_armor
    if eq then
        equip = tx:shallow(root._HunterEquipData, N.equip)
        out_weapon = tx:shallow(eq._WeaponData, N.weapon)
        tx:write(out_weapon, "_WpType", tx:shallow(weapon._WpType, N.weapon_type))
        local conditions = tx.sources[tx:id(weapon._CustomPartsConditionList)]
        local array = tx:array(N.condition, conditions.length)
        for i = 0, conditions.length - 1 do tx:write(array, i, conditions.fields[i]) end
        tx:write(out_weapon, "_CustomPartsConditionList", array)
        out_armor = tx:shallow(eq._ArmorData, N.armor)
    else
        equip, out_weapon, out_armor = tx:new(N.equip), tx:new(N.weapon), tx:new(N.armor)
        local weapon_type = tx:new(N.weapon_type)
        -- The current native no-arg ctor stores 15 (INVALID fixed), not -1.
        expect(tx:read(weapon_type, "_Value") == 15, "constructor: unknown invalid weapon type")
        tx:write(out_weapon, "_WpType", weapon_type)
        tx:write(out_weapon, "_IsInstantiate", false)
        tx:write(out_weapon, "_WeaponID", -1)
        tx:write(out_weapon, "_CustomPartsConditionList", tx:array(N.condition, 0))
        tx:write(out_armor, "_OverwriteSlingerPrefab", nil)
    end
    for _, f in ipairs({ "_SColor_A", "_SColor_B", "_UColor_Upper", "_UColor_Lower" }) do
        tx:write(out_armor, f, armor and color(armor[f]) or (not armor and new_color() or nil))
    end
    local armor_array = tx:array(N.info, 6)
    for i = 0, 5 do
        local original = armor and tx.sources[tx:id(armor._ArmorParts)].fields[i]
        -- Split slot aliases deliberately, including a sixth slot aliased to slot zero.
        local node = original and tx:shallow(original, N.info, true) or tx:new(N.info)
        local values = original and tx.sources[tx:id(original)].fields
        for _, f in ipairs({ "_SColor_A", "_SColor_B" }) do
            tx:write(node, f, values and color(values[f]) or (not values and new_color() or nil))
        end
        if i < 5 then
            local pair = profile.parts[parts[i + 1]]
            tx:write(node, "_IsInstantiate", true)
            tx:write(node, "_ArmorID", pair.id)
            tx:write(node, "_ArmorSubID", pair.sub_id)
        elseif not original then
            tx:write(node, "_IsInstantiate", false)
            tx:write(node, "_ArmorID", -1)
            tx:write(node, "_ArmorSubID", -1)
        end
        tx:write(armor_array, i, node)
    end
    tx:write(out_armor, "_ArmorParts", armor_array)
    tx:write(equip, "_WeaponData", out_weapon)
    tx:write(equip, "_ArmorData", out_armor)
    tx:write(equip, "_IsUnique", false)
    tx:write(output, "_HunterEquipData", equip)
    if size_plan then
        local valid, reason = human_size:verify(output, size_plan, api)
        expect(valid == true, reason or "human_size_not_ready: native size verification")
    end
    clear_identity_memo()
    for _, snap in ipairs(tx.source_order) do tx:check(snap) end
    for _, snap in pairs(tx.outputs) do tx:check(snap) end
    expect(api.prefab_is_empty(prefab) == true, "verify: Prefab no longer empty")
    tx.root, tx.empty_prefab = output, prefab
    -- Final construction proof succeeded; keep only fresh-proof and lease state.
    for _, snap in ipairs(tx.source_order) do snap.fields = nil end
    for _, snap in pairs(tx.outputs) do snap.fields = nil end
    tx.sources, tx.memo, tx.forbidden, tx.nodes = nil, nil, nil, nil
    for _, layout in pairs(tx.layouts) do layout.schema, layout.by_name = nil, nil end
    return output
end

-- Returns root, ticket on success; nil, error[, cleanup_ticket] on failure.
-- The caller supplies a verified selected input and decides identity/core eligibility.
function Projection.build(source, profile, options)
    local tx, clear_identity_memo
    local ok, result = pcall(function()
        expect(type(options) == "table", "options: required")
        local api, types = options.api, options.types
        expect(type(api) == "table" and type(types) == "table", "options: api/types required")
        for _, name in ipairs(required) do expect(type(api[name]) == "function", "api: missing " .. name) end
        expect(type(profile) == "table" and (profile.gender == 0 or profile.gender == 1), "profile: gender must be 0/1")
        expect(type(profile.parts) == "table", "profile: parts required")
        for _, part in ipairs(parts) do
            local pair = profile.parts[part]
            expect(type(pair) == "table" and integer(pair.id, 0, 2147483647)
                and integer(pair.sub_id, 0, 2147483647), "profile: invalid " .. part)
        end
        expect(options.core_category == nil or integer(options.core_category, -2147483648, 2147483647),
            "options: invalid core category")
        expect(options.empty_prefab_mode == nil or options.empty_prefab_mode == "ctor",
            "options: unsupported Prefab mode")
        local size_plan, human_size
        if options.size_plan ~= nil then
            expect(type(options.size_plan) == "table" and type(options.human_size) == "table"
                and type(options.human_size.verify) == "function", "options: human size provider required")
            size_plan, human_size = {}, options.human_size
            local count = 0
            for key, value in pairs(options.size_plan) do
                count = count + 1
                expect(count <= 16 and type(key) == "string" and (type(value) == "boolean" or type(value) == "string"
                    or type(value) == "number" and value > -math.huge and value < math.huge), "options: scalar size plan required")
                size_plan[key] = value
            end
            for _, key in ipairs({ "scale", "override" }) do
                local value = size_plan[key]
                expect(type(value) == "number" and value > 0 and value < math.huge
                    and string.unpack("<f", string.pack("<f", value)) == value, "options: positive Single size required")
            end
        end
        local limits = {}
        expect(options.limits == nil or type(options.limits) == "table", "options: limits")
        for key in pairs(options.limits or {}) do expect(HARD[key] ~= nil, "options: unknown limit") end
        for key, hard in pairs(HARD) do
            local value = options.limits and options.limits[key]
            if value == nil then value = hard end
            expect(integer(value, 1, hard), "options: invalid limit " .. key)
            limits[key] = value
        end
        types.validate(api)
        tx, clear_identity_memo = transaction(api, types, limits)
        return construct(tx, source, profile, options, clear_identity_memo, size_plan, human_size)
    end)
    -- Clear before every return and before cleanup, even if cleanup later fails.
    if clear_identity_memo then clear_identity_memo() end
    if not ok then
        local err = error_text(result)
        if tx then
            local cleaned, cleanup_error = tx:release()
            if not cleaned then return nil, err .. "; cleanup: " .. cleanup_error, tx end
        end
        return nil, err
    end
    return result, tx
end
return Projection
