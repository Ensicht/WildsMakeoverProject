-- P0 native reader/writer; no hooks, timers, scene searches or global SDK mutation.
-- new(sdk, shared_NpcSdk_api, NpcNative, {generation=0}) -> adapter | nil, reason
-- prepare(published_driver_entry, generation) -> spec, batch | nil, reason
-- collect(spec) -> {protected, targets, rejected} | nil, reason (explicit events only)
-- adapter.api supplies the policy's eight dot functions and optional checked setter.
-- retire(spec)/scene(next_generation)
-- revoke certificates only: policy destroy/scene owns all acquired leases and cleanup retry.
-- Integration: prepare -> policy.accept -> policy.protect(batch.protected) -> policy.event.
-- Later creator/material post: collect -> protect FIRST -> event. Descriptor changes require
-- policy's recreated event. Retire certificates BEFORE retiring the driver entry/ticket.
-- On collect failure do NOT forward old claims; retry only on another explicit event.
-- The adapter borrows driver references and acquires NO leases. Keep the entry/ticket alive
-- through policy.accept/protect; then the policy owns its independent shared-ledger leases.
-- Hair requires the native Hair region, not merely cFaceCreator's first-child fallback.
-- Visit registered creator objects and native slots without walking transform descendants.
-- Dynamic accessory/sub-controller discovery is excluded; children need creator registration.
-- This implements disk-verified contracts, NOT game-proven event coverage.
local Native = {}
local Adapter = {}; Adapter.__index = Adapter
local P = "app.mcNpcVisualController"
local C = P .. ".cPartsCreator"
local V = P .. ".cVisualSettingCreator"
local H = P .. ".cHunterEquipCreator"
local EVENT = "app.EventModelSetupper"
local CREATOR = "app.NpcVisualCreator"
local MINI = CREATOR .. ".MINI_COMPONENTS"
local PREVIEW = "app.mcNpcPreviewVisualController"
local B = "app.cNpcVisualDataBase"
local ROOT, REGION = "app.CharacterEditRegionRoot", "app.CharacterEditRegion"
local HASH = "app.characteredit.Definition.RegionNameHash"
local HOLDER = B .. ".cAttachmentModelHolder"
local LIST = "System.Collections.Generic.List`1<via.GameObject>"
local GARMENTS = {
    { source = "_CategoryData", type = "app.cNpcCategoryData_UniqueHuman", field = "_WarmClothesModel", role = "WARM_CLOTHES" },
    { source = "_CategoryData", type = "app.cNpcCategoryData_BaseCampHuman", field = "_WarmClothesModel", role = "WARM_CLOTHES" },
    { source = "_CategoryData", type = "app.cNpcCategoryData_DesertHuman", field = "_MantleModel", role = "MANTLE" },
    { source = "_CategoryData", type = "app.cNpcCategoryData_OilHuman", field = "_MantleModel", role = "MANTLE" },
    { source = "_ModelKindData", type = "app.cNpcHumanKindData_AdultSling", field = "_StoleModel", role = "STOLE" },
}
local LIMIT = { owners = 128, protected = 128, targets = 32, children = 16,
    components = 32, root_components = 128, attaches = 16, weapons = 4, calls = 4096, guards = 512, rejected = 64 }
local function need(ok, why) if not ok then error("visibility_native: " .. why, 0) end end
local function need_named(ok, prefix, name)
    if not ok then error("visibility_native: " .. prefix .. name, 0) end
end
local function need_capacity(ok, name, observed, limit)
    if not ok then error("visibility_native: array capacity " .. name
        .. " (observed=" .. tostring(observed) .. ", limit=" .. limit .. ")", 0) end
end
local function int(n, lo, hi) return type(n) == "number" and n % 1 == 0 and n >= lo and n <= hi end
local function reason(err)
    local ok, text = pcall(tostring, err); return ok and text:sub(1, 1024) or "unprintable native adapter error"
end
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}; for k, x in pairs(v) do out[k] = copy(x) end; return out
end
local function public_claim(c)
    local out = {}
    for _, k in ipairs({ "key", "role", "revision", "owner_id", "input_id", "generation",
        "creator", "creator_id", "mesh", "mesh_id", "evidence" }) do out[k] = c[k] end
    return out
end
local function safe(fn, ...)
    local ok, a, b = pcall(fn, ...)
    if not ok then return nil, reason(a) end
    return a, b
end

-- Bound closures retain metadata only; each query still observes the current object.
local function public_is(self, obj, n)
    if obj == nil then return false end
    local bound = self.public_predicates[self.defs[n]]
    if bound and self.sdk == self.public_sdk then
        local value = bound(obj)
        if value ~= nil then return value == true end
    end
    return Adapter._is(self, obj, n)
end

local function public_call(self, tx, method, obj, ...)
    tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
    local bound = self.public_predicates[self.method_owners[method]]
    if obj ~= nil and bound and self.sdk == self.public_sdk then
        local value = bound(obj)
        if value ~= nil then
            need(value, "method receiver type")
            return method:call(obj, ...)
        end
    end
    need(obj ~= nil and self.sdk.is_managed_object(obj)
        and obj:get_type_definition():is_a(self.method_owners[method]), "method receiver type")
    return method:call(obj, ...)
end

function Native.new(sdk, shared, owner_native, options)
    local public = rawget(_G, "wmp_visibility_predicate_v1")
    local started = false
    local function initialize(bind_type, bind_field)
        started = true
        need(type(sdk) == "table" and type(shared) == "table" and type(owner_native) == "table", "sdk/shared/native required")
        for _, name in ipairs({ "find_type_definition", "typeof", "is_managed_object" }) do
            need(type(sdk[name]) == "function", "missing sdk " .. name)
        end
        for _, name in ipairs({ "identity", "retain", "release" }) do
            need(type(shared[name]) == "function", "missing shared " .. name)
        end
        need(type(owner_native.owns_input) == "function", "NpcNative.owns_input required")
        options = options or {}; need(int(options.generation or 0, 0, 2147483647), "generation")
        local self = setmetatable({ sdk = sdk, shared = shared, owner_native = owner_native,
            generation = options.generation or 0, detached_hair = options.detached_hair == true, records = {}, owners = {}, fences = {}, static_inputs = {}, meshes = {},
            count = 0, sequence = 0, defs = {}, fields = {}, arrays = {}, array_guards = {},
            methods = {}, method_owners = {}, names = {} }, Adapter)
        if sdk == rawget(_G, "sdk") and type(public) == "table"
            and public.schema == "wmp.visibility_predicate.v1" and type(public.bind) == "function" then
            self.public_bind, self.public_predicates, self.public_sdk = public.bind, {}, sdk
            if type(public.bind_field_key) == "function" then self.field_key_bind = public.bind_field_key end
            self._is, self._call = public_is, public_call
        end
        local regular_bind, regular_field = self.public_bind, self.field_key_bind
        if regular_field and type(bind_type) == "function" and type(bind_field) == "function" then
            self.public_bind, self.field_key_bind = bind_type, bind_field
        end
        local function canonical(td, depth)
            need(td ~= nil and (depth or 0) < 8, "unresolved type")
            if self.names[td] then return self.names[td] end
            local n = td:get_full_name()
            need(type(n) == "string" and #n > 0 and #n <= 1024, "unresolved type name")
            n = n:gsub("%+", "."):gsub("%s+", "")
            if td:is_generic_type() and not td:is_generic_type_definition() then
                local args, values = td:get_generic_argument_types(), {}
                need(#args > 0 and #args <= 4, "generic arguments")
                for i, a in ipairs(args) do values[i] = canonical(a, (depth or 0) + 1) end
                n = td:get_generic_type_definition():get_full_name():gsub("%+", "."):match("^([^<%[]+)")
                    .. "<" .. table.concat(values, ",") .. ">"
            end
            need(not n:find("[", 1, true) or n:sub(-2) == "[]", "unsupported canonical name")
            if td:is_array() and n ~= "System.Array" then
                need(n:sub(-2) == "[]" and not n:find(",", 1, true), "array name mismatch")
            else need(n:sub(-2) ~= "[]", "array name mismatch") end
            self.names[td], self.defs[n] = n, self.defs[n] or td
            if self.public_bind then
                self.public_predicates[td] = self.public_bind(td:get_fqn_hash(), td:get_full_name()) or false
            end
            return n
        end
        self.canonical = canonical
        local function definition(n)
            local td = self.defs[n] or sdk.find_type_definition(n)
            need(td ~= nil and canonical(td) == n, "missing type " .. n)
            return td
        end
        local function fields(n, wanted, direct_only)
            if self.fields[n] then return self.fields[n] end
            local td, out = definition(n), {}
            local all
            if wanted and type(td.get_field) == "function" then
                all = {}
                for key in pairs(wanted) do
                    local f = td:get_field(key)
                    need(f ~= nil and f:get_name() == key, "field contract " .. n .. "." .. key)
                    all[#all + 1] = f
                end
            else
                all = td:get_fields()
            end
            need(#all <= 128, "metadata field budget")
            for _, f in ipairs(all) do
                need(canonical(f:get_declaring_type()) == n, "declared fields required")
                local key = f:get_name(); need(not out[key], "duplicate field")
                local ft = f:get_type()
                local descriptor = { native = f, type = canonical(ft), static = f:is_static(), td = td }
                out[key] = descriptor
                -- 仅用于即时核对的字段不会写入 FIELD_SLOT，保留实际读取和归属校验。
                if not direct_only and self.field_key_bind and not descriptor.static then
                    local ok, reader = pcall(self.field_key_bind, td:get_fqn_hash(), td:get_full_name(), key, ft:get_full_name())
                    descriptor.key_reader = ok and type(reader) == "function" and reader or false
                end
            end
            self.fields[n] = out; return out
        end
        local contracts = {
            [P] = { _VisualSetting = "app.user_data.NpcVisualSetting", _Access = "app.NpcAccessor",
                _IsActualDestroy = "System.Boolean", _BaseCreator = P .. ".cBaseCreator", _HelmCreator = P .. ".cHelmCreator",
                _FaceCreator = P .. ".cFaceCreator", _UniqueCreator = P .. ".cUniqueCreator",
                _AttachCreator = P .. ".cAttachCreator[]", _HunterEquipCreator = H },
            [C] = { _VisualSetting = "app.user_data.NpcVisualSetting", _Object = "via.GameObject",
                _ChildObjects = LIST, _Mesh = "via.render.Mesh", _Prefab = "via.Prefab" },
            [V] = { _ModelInfo = B .. ".cModelInfoBase" },
            [P .. ".cFaceCreator"] = { _HairObject = "via.GameObject" },
            [H] = { _ArmorCreator = H .. ".cArmorCreator[]", _WeaponCreator = H .. ".cWeaponCreator[]" },
            ["app.user_data.NpcVisualSetting"] = { _ModelData = "app.cNpcBaseModelData", _CategoryData = "app.cNpcCategoryData" },
            ["app.cNpcBaseModelData"] = { _FaceInfo = B .. ".cFaceModelInfo", _UniqueInfo = B .. ".cUniqueModelInfo" },
            [B .. ".cModelInfoBase"] = { _Prefab = "via.Prefab" },
            [HOLDER] = { _ModelInfo = B .. ".cAttachModelInfo" },
            [LIST] = { _items = "via.GameObject[]", _size = "System.Int32", _version = "System.Int32" },
            [REGION] = { _RegionNameHash = "app.cNameHash", _Root = ROOT, _MeshSetting = "ace.MeshSettingCore" },
            ["app.cNameHash"] = { _Hash = "System.UInt32" },
            ["app.NpcAccessoryBase"] = { _MeshSetting = "app.MeshSetting" },
            ["app.NpcChildBase"] = { _MeshSetting = "app.MeshSetting" },
        }
        -- Discover closed lists/anonymous arrays via their actual field metadata first.
        for _, n in ipairs({ P, C, H, "app.user_data.NpcVisualSetting", "app.cNpcBaseModelData" }) do fields(n) end
        for n, wanted in pairs(contracts) do
            local actual = fields(n)
            for k, ft in pairs(wanted) do need(actual[k] and actual[k].type == ft and not actual[k].static,
                "field contract " .. n .. "." .. k) end
        end
        self.garment_sources = {}
        for _, descriptor in ipairs(GARMENTS) do
            local ok = pcall(function()
                local source = self.fields["app.user_data.NpcVisualSetting"][descriptor.source]
                local source_type = descriptor.source == "_CategoryData" and "app.cNpcCategoryData" or "app.cNpcModelKindData"
                need(source and source.type == source_type and not source.static, "garment source field unavailable")
                local holder = fields(descriptor.type)[descriptor.field]
                need(holder and holder.type == HOLDER and not holder.static, "garment holder field unavailable")
            end)
            if ok then self.garment_sources[#self.garment_sources + 1] = descriptor end
        end
        local event_ready, event_error
        self.ensure_event_schema = function()
            if event_ready then return end
            if event_error then error(event_error, 0) end
            local ok, failure = pcall(function()
                local wanted = { _VisualController = P, _NPCVisualSetting = "app.user_data.NpcVisualSetting" }
                local actual = fields(EVENT, wanted, true)
                for k, ft in pairs(wanted) do
                    need(actual[k] and actual[k].type == ft and not actual[k].static, "field contract " .. EVENT .. "." .. k)
                end
                local runtime = sdk.typeof(EVENT)
                need(runtime ~= nil, "missing event setupper runtime type")
                self.runtime_setupper = runtime
            end)
            -- Optional schema failures are stable for this adapter, not per-actor waits.
            if not ok then event_error = reason(failure); error(event_error, 0) end
            event_ready = true
        end
        local creator_ready, creator_error
        self.ensure_creator_schema = function()
            if creator_ready then return end
            if creator_error then error(creator_error, 0) end
            local ok, failure = pcall(function()
                for n, wanted in pairs({
                    [CREATOR] = { _VisualSetting = "app.user_data.NpcVisualSetting", _MiniComponents = MINI },
                    [MINI] = { ["<VisualCtrl>k__BackingField"] = PREVIEW },
                }) do
                    local actual = fields(n, nil, true)
                    for k, ft in pairs(wanted) do
                        need(actual[k] and actual[k].type == ft and not actual[k].static, "field contract " .. n .. "." .. k)
                    end
                end
                definition(PREVIEW)
                local runtime = sdk.typeof(CREATOR)
                need(runtime ~= nil, "missing visual creator runtime type")
                self.runtime_creator = runtime
            end)
            if not ok then creator_error = reason(failure); error(creator_error, 0) end
            creator_ready = true
        end
        local function method(n, sig, params, ret)
            local td = definition(n); local m = td:get_method(sig)
            need(m ~= nil, "missing method " .. n .. "." .. sig)
            local ps, rt = m:get_param_types(), m:get_return_type()
            need(not m:is_static() and canonical(m:get_declaring_type()) == n
                and m:get_num_params() == #params and #ps == #params
                and (rt and canonical(rt) or "System.Void") == ret, "method contract " .. sig)
            for i, p in ipairs(params) do need(canonical(ps[i]) == p, "method parameter " .. sig) end
            self.methods[n .. ":" .. sig], self.method_owners[m] = m, td; return m
        end
        self.length = method("System.Array", "GetLength(System.Int32)", { "System.Int32" }, "System.Int32")
        self.components = method("via.GameObject", "get_Components()", {}, "via.Component[]") -- 756452
        self.component = method("via.GameObject", "getComponent(System.Type)", { "System.Type" }, "via.Component") -- 756431
        self.go_valid = method("via.GameObject", "get_Valid()", {}, "System.Boolean") -- 756453
        self.comp_valid = method("via.Component", "get_Valid()", {}, "System.Boolean") -- 1669
        self.comp_go = method("via.Component", "get_GameObject()", {}, "via.GameObject") -- 1668
        self.transform = method("via.GameObject", "get_Transform()", {}, "via.Transform")
        self.parent = method("via.Transform", "get_Parent()", {}, "via.Transform")
        for _, n in ipairs({ "via.Component[]", "via.GameObject[]", "System.UInt32[]",
            P .. ".cAttachCreator[]", H .. ".cArmorCreator[]", H .. ".cWeaponCreator[]" }) do
            if n == "System.UInt32[]" then fields(HASH) end
            local element_type = n:sub(1, -3)
            self.arrays[n] = method(n, "Get(System.Int32)", { "System.Int32" }, element_type)
            self.array_guards[n] = { native = self.arrays[n], type = element_type }
        end
        self.part = method(ROOT, "getPartsObject(System.UInt32)", { "System.UInt32" }, "via.GameObject") -- 288999
        self.creator_ready = method(C, "get_IsReady()", {}, "System.Boolean") -- 491207
        self.setting_mesh = method("ace.MeshSettingCore", "get_Mesh()", {}, "via.render.Mesh") -- 14213
        self.accessory_access = method("app.NpcAccessoryBase", "get_Access()", {}, "app.NpcAccessor") -- 250842
        self.child_access = method("app.NpcChildBase", "get_Access()", {}, "app.NpcAccessor") -- 741566
        self.attach_type = method(HOLDER, "get_AttachmentType()", {}, "System.Int32") -- 334392; NOT FixedID getter
        self.mesh_ready = method("via.render.Mesh", "get_MeshReady()", {}, "System.Boolean") -- 10135
        self.material_ready = method("via.render.Mesh", "get_MaterialReady()", {}, "System.Boolean") -- 10138
        self.material_num = method("via.render.Mesh", "get_MaterialNum()", {}, "System.UInt32") -- 10229
        self.enable_num = method("via.render.Mesh", "getMaterialsEnableCount()", {}, "System.UInt64") -- 10108
        self.enable_get = method("via.render.Mesh", "getMaterialsEnable(System.UInt64)", { "System.UInt64" }, "System.Boolean") -- 10107
        self.enable_set = method("via.render.Mesh", "setMaterialsEnable(System.UInt64, System.Boolean)",
            { "System.UInt64", "System.Boolean" }, "System.Void") -- 10123
        self.mesh_resource = method("via.render.Mesh", "getMesh()", {}, "via.render.MeshResourceHolder") -- 10109
        self.material_resource = method("via.render.Mesh", "get_Material()", {}, "via.render.MeshMaterialResourceHolder") -- 10136
        self.resource_path = method("via.ResourceHolder", "get_ResourcePath()", {}, "System.String") -- 2483
        self.runtime_root = sdk.typeof(ROOT); need(self.runtime_root ~= nil, "missing RegionRoot runtime type")
        for _, n in ipairs({ "app.NpcAcc100_200", "via.render.Mesh", "via.Prefab", P .. ".cUniqueCreator",
            P .. ".cAttachCreator", H .. ".cArmorCreator", H .. ".cWeaponCreator", "via.Component", "via.GameObject" }) do definition(n) end
        local hash_fields, enum_fields = fields(HASH), fields("app.NpcDef.ATTACHMENT_MODEL")
        for k, ft in pairs({ Face = "System.UInt32[]", Hair = "System.UInt32" }) do
            need(hash_fields[k] and hash_fields[k].static and hash_fields[k].type == ft, "RegionNameHash contract " .. k)
        end
        for _, k in ipairs({ "MANTLE", "STOLE", "WARM_CLOTHES" }) do
            need(enum_fields[k] and enum_fields[k].static and enum_fields[k].type == "app.NpcDef.ATTACHMENT_MODEL", "attachment enum " .. k)
        end
        self.api = {
            identity = shared.identity, retain = shared.retain, release = shared.release,
            verify_owner = function(ctx) return safe(self._verify_owner, self, ctx) end,
            verify_target = function(ctx, claim) return safe(self._verify_claim, self, ctx, claim) end,
            probe = function(mesh) return self:_probe(mesh) end,
            get_material = function(mesh, index) return self:_get(mesh, index) end,
            set_material = function(mesh, index, value) return self:_set(mesh, index, value) end,
            set_material_checked = function(ctx, claim, index, guard)
                need(type(guard) == "function", "policy write guard required")
                return self:_set(claim.mesh, index, false, ctx, claim, guard)
            end,
            restore_material_checked = function(ctx, claim, index, guard, expected)
                need(type(guard) == "function", "policy restore guard required")
                local attempted = false
                local ok, result = pcall(self._set, self, claim.mesh, index, true, ctx, claim, function()
                    need(guard() == true, "policy restore guard rejected")
                    attempted = true
                    return true
                end, true, expected)
                if ok then return result end
                if not attempted then return false, "not_submitted" end
                error(result, 0)
            end,
        }
        self.schema = { evidence = "current-disk TDB81 + ATTACHMENTS_RUNTIME; not native execution",
            components_array = "via.Component[] Get(Int32):32328", children = LIST .. " _items/_size/_version; GameObject[] Get(Int32):4013",
            material_setter = "via.render.Mesh.setMaterialsEnable(UInt64,bool):10123",
            resource_version = "exact detached mesh/MDF paths + counts; same-path in-place reload remains unknown" }
        -- 播片与预览可稍后才建立，沿用原绑定器，不保留启动期的临时数据。
        self.public_bind, self.field_key_bind = regular_bind, regular_field
        return self
    end
    local scope = sdk == rawget(_G, "sdk") and type(public) == "table" and rawget(public, "with_metadata")
    if type(scope) == "function" then
        local value, detail = safe(scope, rawget(public, "bind"), rawget(public, "bind_field_key"), initialize)
        -- 旧接口直接走原路径。已开始的装配保留本次结果或错误，不重放半次初始化。
        if started then return value, detail end
    end
    return safe(initialize)
end

function Adapter:_id(obj) return self.shared.identity(obj) end
function Adapter:_same(a, b)
    if a == nil or b == nil then return a == nil and b == nil end
    local id = self.shared.object_id
    if id then return id(a) == id(b) end
    return self:_id(a) == self:_id(b)
end
function Adapter:_is(obj, n)
    return obj ~= nil and self.sdk.is_managed_object(obj) and obj:get_type_definition():is_a(self.defs[n]) == true
end
function Adapter:_call(tx, method, obj, ...)
    tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
    need(obj ~= nil and self.sdk.is_managed_object(obj)
        and obj:get_type_definition():is_a(self.method_owners[method]), "method receiver type")
    return method:call(obj, ...)
end
-- Each guard stores the receiver, reader, slot and expected key in order.
-- The field and length selectors cannot collide with an integer array slot.
local GUARD_WIDTH, FIELD_SLOT, LENGTH_SLOT = 4, false, true
local MISSING_KEY = {}

local function guard_index(guards)
    local index = (guards.observed or #guards) + 1
    need(index <= LIMIT.guards * GUARD_WIDTH, "guard budget")
    return index
end

local function set_guard(guards, index, receiver, reader, slot, key)
    if key == nil then key = MISSING_KEY end
    local previous = guards.previous
    if previous then
        if rawequal(previous[index], receiver) and rawequal(previous[index + 1], reader)
            and previous[index + 2] == slot and rawequal(previous[index + 3], key) then
            guards.observed = index + GUARD_WIDTH - 1
            return
        end
        -- Fresh native observations still build the proof in order. Keep the
        -- old table immutable even if a hook is currently validating it.
        table.move(previous, 1, index - 1, 1, guards)
        guards.previous, guards.observed = nil, nil
    end
    guards[index] = receiver
    guards[index + 1] = reader
    guards[index + 2] = slot
    guards[index + 3] = key
end

local function finish_guards(guards)
    local previous = guards.previous
    if not previous then return guards end
    local count = guards.observed
    if count == #previous then return previous end
    guards.previous, guards.observed = nil, nil
    return table.move(previous, 1, count, 1, guards)
end

function Adapter:_array_guard(name)
    local reader = self.array_guards[name]
    local current = self.arrays[name]
    if not rawequal(reader.native, current) then
        -- Keep the reader captured by existing records if the active slot changes.
        reader = { native = current, type = reader.type }
        self.array_guards[name] = reader
    end
    return reader
end

function Adapter:_read(tx, obj, n, key, guards)
    need_named(self:_is(obj, n), "field object type ", n)
    local f = self.fields[n][key]
    tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
    local value = f.native:get_data(obj)
    if guards then
        local index = guard_index(guards)
        set_guard(guards, index, obj, f, FIELD_SLOT, self:_key(value, f.type))
    end
    return value
end
function Adapter:_key(value, ft)
    if ft == "System.Boolean" then need(type(value) == "boolean", "boolean field"); return value end
    if ft == "System.Int32" or ft == "System.UInt32" then
        need(int(value, ft == "System.Int32" and -2147483648 or 0, ft == "System.Int32" and 2147483647 or 4294967295), "integer field")
        return value
    end
    return value ~= nil and self:_id(value) or false
end
function Adapter:_array(tx, array, n, cap, guards)
    need_named(self:_is(array, n), "array type/not ready ", n)
    local count = self:_call(tx, self.length, array, 0)
    need_capacity(int(count, 0, cap), n, count, cap)
    local values = { count = count }
    -- 类型与方法在同一实例上已经核对。连续只读数组时保持原顺序、预算和下标，
    -- 不跨回调缓存数组内容，也不把数组元素当作已经验证的组件。
    local get = self.arrays[n]
    local typed = get ~= nil and self.defs[n] ~= nil and self.method_owners[get] == self.defs[n]
    for i = 0, count - 1 do
        local v
        if typed then
            tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
            need(self.sdk.is_managed_object(array), "method receiver type")
            v = get:call(array, i)
        else
            v = self:_call(tx, get, array, math.tointeger(i))
        end
        values[i + 1] = v
        if guards then
            local index = guard_index(guards)
            local reader = self:_array_guard(n)
            set_guard(guards, index, array, reader, i, self:_key(v, reader.type))
        end
    end
    if guards then
        set_guard(guards, guard_index(guards), array, false, LENGTH_SLOT, count)
    end
    return values
end
function Adapter:_guards(tx, guards, fields_only)
    for index = 1, #guards, GUARD_WIDTH do
        local slot = guards[index + 2]
        if not fields_only or slot == FIELD_SLOT then
            local receiver, reader, expected = guards[index], guards[index + 1], guards[index + 3]
            if expected == MISSING_KEY then expected = nil end
            local value
            if slot == FIELD_SLOT then
                tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
                -- The optional reader can return false as a verified key.
                if reader.key_reader then value = reader.key_reader(receiver) end
                if value == nil then
                    need(self:_is(receiver, self.names[reader.td]), "guard object type")
                    value = self:_key(reader.native:get_data(receiver), reader.type)
                end
            elseif slot == LENGTH_SLOT then
                value = self:_call(tx, self.length, receiver, 0)
            else
                value = self:_key(self:_call(tx, reader.native, receiver, math.tointeger(slot)), reader.type)
            end
            need(value == expected, "ownership graph changed; collect at an explicit event")
        end
    end
end
function Adapter:_record(spec)
    local r = type(spec) == "table" and self.records[spec.evidence]
    need(r and r.generation == self.generation, "retired/unknown certificate")
    return r
end
function Adapter:_event_owner(tx, r)
    local setupper = r.event_setupper
    need(r.access == nil and r.info.route == "event" and r.info.creator == nil
        and self:_same(r.info.owner, r.owner) and self:_same(r.info.object, r.object)
        and self:_same(r.info.setupper, setupper) and self:_is(setupper, EVENT), "event setupper certificate changed")
    need(self:_call(tx, self.comp_valid, setupper) == true
        and self:_same(self:_call(tx, self.comp_go, setupper), r.object)
        and self:_same(self:_call(tx, self.component, r.object, self.runtime_setupper), setupper)
        and self:_same(self:_read(tx, setupper, EVENT, "_VisualController"), r.owner)
        and self:_same(self:_read(tx, setupper, EVENT, "_NPCVisualSetting"), r.input), "event setupper owner/input changed")
end
function Adapter:_creator_owner(tx, r)
    local creator = r.input_creator
    need(r.access == nil and r.info.route == "creator" and r.info.setupper == nil
        and self:_same(r.info.owner, r.owner) and self:_same(r.info.object, r.object)
        and self:_same(r.info.creator, creator) and self:_is(creator, CREATOR)
        and self:_is(r.owner, PREVIEW), "visual creator certificate changed")
    need(self:_call(tx, self.comp_valid, creator) == true
        and self:_same(self:_call(tx, self.comp_go, creator), r.object)
        and self:_same(self:_call(tx, self.component, r.object, self.runtime_creator), creator)
        and self:_same(self:_read(tx, creator, CREATOR, "_VisualSetting"), r.input), "visual creator owner/input changed")
    -- MINI_COMPONENTS is a fresh value-type wrapper. Certify only its controller reference.
    local mini = self:_read(tx, creator, CREATOR, "_MiniComponents")
    need(mini ~= nil and mini:get_type_definition():is_a(self.defs[MINI]) == true, "visual creator components unavailable")
    tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
    local visual = self.fields[MINI]["<VisualCtrl>k__BackingField"].native:get_data(mini)
    need(self:_same(visual, r.owner), "visual creator controller changed")
end
function Adapter:_owner(tx, r)
    local e = r.entry
    need(not e.disposed and not e.inflight and e.source_held == true and e.info == r.info
        and r.info.generation == r.generation and self:_same(e.source, r.source)
        and self:_same(e.replacement, r.input) and (e.static_input == true) == r.static_input, "driver entry retired/changed")
    if r.static_input then
        -- Static assembly retains the exact native resource read by the actor.
        -- It has no dynamic clone ticket, and the resource is never a write target.
        need(e.ticket == nil and e.key == r.key and r.info.key == r.key
            and type(r.life_key) == "string" and e.life_key == r.life_key and r.info.life_key == r.life_key
            and e.root_key == r.input_id and self:_same(r.info.source, r.input)
            and self:_same(r.source, r.input), "static actor/source certificate changed")
    else
        need(e.ticket and self:_same(e.ticket.root, r.input), "driver entry retired/changed")
    end
    need(self.owner_native:owns_input(r.info, r.input) == true, "NpcNative no longer owns accepted input")
    need(self:_read(tx, r.owner, P, "_IsActualDestroy") == false
        and self:_same(self:_read(tx, r.owner, P, "_VisualSetting"), r.input)
        and self:_same(self:_read(tx, r.owner, P, "_Access"), r.access), "controller/input/access changed")
    need(self:_call(tx, self.go_valid, r.object) == true, "owner GameObject invalid")
    if r.event_setupper then self:_event_owner(tx, r)
    elseif r.input_creator then self:_creator_owner(tx, r) end
end
function Adapter:_verify_owner(ctx)
    local r = self:_record(ctx)
    need(r.ready and ctx.key == r.key and ctx.owner_id == r.owner_id and ctx.input_id == r.input_id
        and ctx.generation == r.generation and (ctx.static_input == true) == r.static_input
        and self:_same(ctx.owner, r.owner) and self:_same(ctx.input, r.input), "owner certificate mismatch/not ready")
    local tx = { calls = 0 }; self:_owner(tx, r); self:_guards(tx, r.guards)
    return true
end
function Adapter:_verify_target(ctx, c)
    self:_verify_owner(ctx)
    return self:_verify_claim(ctx, c)
end
function Adapter:_verify_claim(ctx, c)
    local r = self:_record(ctx); local target = r.targets[c.key]
    need(target ~= nil, "unrecognized target")
    for _, k in ipairs({ "role", "revision", "owner_id", "input_id", "generation", "creator_id", "mesh_id", "evidence" }) do
        need(c[k] == target.claim[k], "target certificate mismatch")
    end
    need(self:_same(c.mesh, target.claim.mesh) and self:_same(c.creator, target.claim.creator), "target wrapper identity mismatch")
    need(not self.fences[c.mesh_id] and not self.fences[c.creator_id] and not self.fences[target.object_id], "source_alias")
    local tx = { calls = 0 }; self:_guards(tx, target.guards)
    need(self:_call(tx, self.creator_ready, c.creator) == true, "creator not ready")
    need(self:_call(tx, self.comp_valid, c.mesh) == true
        and self:_same(self:_call(tx, self.comp_go, c.mesh), target.object)
        and self:_call(tx, self.go_valid, target.object) == true, "target component invalid/reparented")
    need(self:_same(self:_call(tx, self.setting_mesh, target.setting), c.mesh), "semantic MeshSetting changed")
    if target.region then
        need(self:_call(tx, self.comp_valid, target.root) == true
            and self:_same(self:_call(tx, self.component, r.object, self.runtime_root), target.root)
            and self:_same(self:_call(tx, self.part, target.root, math.tointeger(target.hash)), target.object), "native region registration changed")
        if target.direct_face_parent then self:_face_parent(tx, c.creator, target.object) end
    elseif target.component then
        if (r.event_setupper or r.input_creator) and target.claim.role == "eyewear" then
            self:_registered_eyewear(tx, r, c.creator, target.object, c.mesh, target.component, target.setting)
        elseif target.claim.role == "clothing" and (r.event_setupper or r.input_creator or target.garment_registration) then
            self:_registered_garment(tx, r, c.creator, target.object, c.mesh, target.component,
                target.setting, target.attachment, target.component_kind)
        else
            need(r.access ~= nil, "native accessory Access required")
            local method = target.claim.role == "eyewear" and self.accessory_access or self.child_access
            need(self:_call(tx, self.comp_valid, target.component) == true
                and self:_same(self:_call(tx, self.comp_go, target.component), target.object)
                and self:_same(self:_call(tx, method, target.component), r.access), "accessory owner changed")
        end
        if target.claim.role == "clothing" and r.access ~= nil then
            need(self:_call(tx, self.attach_type, target.holder) == target.slot, "garment holder role changed")
        end
    end
    return true
end

function Adapter:_registered_garment(tx, r, creator, object, mesh, component, setting, attachment, component_kind)
    if r.input_creator then self:_creator_owner(tx, r)
    elseif r.event_setupper then self:_event_owner(tx, r)
    else need(r.access ~= nil, "native garment owner required") end
    need(type(attachment) == "table" and self:_is(creator, P .. ".cAttachCreator")
        and self:_same(self:_read(tx, creator, C, "_VisualSetting"), r.input), "native garment creator/input changed")
    local slot, array = attachment.slot, attachment.array
    need(int(slot, 0, LIMIT.attaches - 1) and self:_hashes(tx).clothing[slot]
        and self:_same(self:_read(tx, r.owner, P, "_AttachCreator"), array), "native garment array/role changed")
    local count = self:_call(tx, self.length, array, 0)
    need(int(count, slot + 1, LIMIT.attaches)
        and self:_same(self:_call(tx, self.arrays[P .. ".cAttachCreator[]"], array, math.tointeger(slot)), creator),
        "native garment creator registration changed")
    local descriptor, certified = attachment.descriptor, false
    for _, source in ipairs(self.garment_sources) do if source == descriptor then certified = true end end
    need(certified and self:_hashes(tx).roles[descriptor.role] == slot, "native garment source role changed")
    local category = self:_read(tx, r.input, "app.user_data.NpcVisualSetting", descriptor.source)
    need(self:_same(category, attachment.category)
        and self:_same(self:_read(tx, category, descriptor.type, descriptor.field), attachment.holder),
        "native garment category/holder changed")
    need(self:_read(tx, attachment.holder, HOLDER, "_EnumFixedID") == attachment.fixed_id
        and self:_call(tx, self.attach_type, attachment.holder) == slot
        and self:_same(self:_read(tx, attachment.holder, HOLDER, "_ModelInfo"), attachment.model)
        and self:_same(self:_read(tx, creator, V, "_ModelInfo"), attachment.model), "native garment model changed")
    if attachment.child then
        local children, registered = self:_children(tx, creator), false
        for i = 1, children.count do if self:_same(children[i], object) then registered = true end end
        need(registered and not self:_same(self:_read(tx, creator, C, "_Object"), object),
            "native garment child registration changed")
    else
        need(self:_same(self:_read(tx, creator, C, "_Object"), object)
            and self:_same(self:_read(tx, creator, C, "_Mesh"), mesh), "native garment model/object changed")
    end
    need(self:_call(tx, self.comp_valid, component) == true
        and self:_same(self:_call(tx, self.comp_go, component), object)
        and self:_same(self:_call(tx, self.setting_mesh, setting), mesh), "native garment MeshSetting changed")
    local semantic_type = component_kind == "accessory" and "app.NpcAccessoryBase"
        or component_kind == "setting" and "app.MeshSetting" or "app.NpcChildBase"
    if component_kind == "setting" then
        need(attachment.child ~= true and self:_same(component, setting), "native garment setting requires the main object")
    else
        need(self:_same(self:_read(tx, component, semantic_type, "_MeshSetting"), setting), "native garment semantic changed")
        if r.access ~= nil then
            local getter = component_kind == "accessory" and self.accessory_access or self.child_access
            need(self:_same(self:_call(tx, getter, component), r.access), "native garment Access changed")
        end
    end
    if component_kind == "setting" or component_kind == "accessory" then
        need(self:_call(tx, self.comp_valid, setting) == true
            and self:_same(self:_call(tx, self.comp_go, setting), object), "native garment setting owner changed")
    end
    tx.components = tx.components or {}
    local all, semantic, found = self:_components(tx, object), nil, false
    for i = 1, all.count do
        if component_kind == "setting" then
            need(not self:_is(all[i], "app.NpcChildBase") and not self:_is(all[i], "app.NpcAccessoryBase"),
                "native garment semantic priority changed")
        elseif component_kind == "accessory" then
            need(not self:_is(all[i], "app.NpcChildBase"), "native garment semantic priority changed")
        end
        if self:_is(all[i], semantic_type) then
            need(not semantic, "multiple semantic components"); semantic = all[i]
        end
        if self:_same(all[i], mesh) then found = true end
    end
    need(semantic and self:_same(semantic, component) and found, "native garment component membership changed")
    local face = self:_read(tx, r.owner, P, "_FaceCreator")
    if face then
        need(not self:_same(self:_read(tx, face, C, "_Object"), object)
            and not self:_same(self:_read(tx, face, C, "_Mesh"), mesh), "native garment aliases Face/Hair")
        local children = self:_children(tx, face)
        for i = 1, children.count do need(not self:_same(children[i], object), "native garment aliases Face/Hair") end
    end
    need(not self.fences[self:_id(creator)] and not self.fences[self:_id(object)]
        and not self.fences[self:_id(mesh)], "source_alias")
end

function Adapter:_registered_eyewear(tx, r, creator, object, mesh, component, setting)
    if r.input_creator then self:_creator_owner(tx, r) else self:_event_owner(tx, r) end
    need(self:_is(creator, P .. ".cUniqueCreator")
        and self:_same(self:_read(tx, r.owner, P, "_UniqueCreator"), creator)
        and self:_same(self:_read(tx, creator, C, "_VisualSetting"), r.input), "native Unique registration/input changed")
    local registered = self:_same(self:_read(tx, creator, C, "_Object"), object)
    local children = self:_children(tx, creator)
    for i = 1, children.count do if self:_same(children[i], object) then registered = true end end
    need(registered, "native eyewear absent from Unique objects")
    -- A Unique slot cannot borrow Face/Hair, even while their own claims are unready.
    local face = self:_read(tx, r.owner, P, "_FaceCreator")
    if face then
        need(not self:_same(self:_read(tx, face, C, "_Object"), object)
            and not self:_same(self:_read(tx, face, C, "_Mesh"), mesh), "native Unique aliases Face/Hair")
        local face_children = self:_children(tx, face)
        for i = 1, face_children.count do
            need(not self:_same(face_children[i], object), "native Unique aliases Face/Hair")
        end
    end
    need(self:_same(self:_read(tx, component, "app.NpcAccessoryBase", "_MeshSetting"), setting)
        and self:_same(self:_call(tx, self.setting_mesh, setting), mesh), "native eyewear MeshSetting changed")
    tx.components = tx.components or {}
    local all, semantic, found = self:_components(tx, object), nil, false
    for i = 1, all.count do
        if self:_is(all[i], "app.NpcAcc100_200") then
            need(not semantic, "multiple semantic components"); semantic = all[i]
        end
        if self:_same(all[i], mesh) then found = true end
    end
    need(semantic and self:_same(semantic, component) and found, "native eyewear component membership changed")
    need(not self.fences[self:_id(creator)] and not self.fences[self:_id(object)]
        and not self.fences[self:_id(mesh)], "source_alias")
end

function Adapter:_components(tx, object, cap)
    local id = self:_id(object)
    if tx.components[id] then return tx.components[id] end
    need(self:_is(object, "via.GameObject") and self:_call(tx, self.go_valid, object) == true, "registered GameObject invalid")
    local list = self:_array(tx, self:_call(tx, self.components, object), "via.Component[]", cap or LIMIT.components)
    local valid, owner = self.comp_valid, self.comp_go
    local td = self.defs["via.Component"]
    local typed = td ~= nil and self.method_owners[valid] == td and self.method_owners[owner] == td
    for i = 1, list.count do
        local item = list[i]
        -- 同一组件的两个连续只读方法声明在同一类型上。先验证每个元素，
        -- 再按原顺序读取有效性和所属对象。归属结果不跨帧复用。
        need(self:_is(item, "via.Component"), "component ownership mismatch")
        if typed then
            tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
            need(valid:call(item) == true, "component ownership mismatch")
            tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
            need(self.sdk.is_managed_object(item), "method receiver type")
            need(self:_same(owner:call(item), object), "component ownership mismatch")
        else
            need(self:_call(tx, valid, item) == true and self:_same(self:_call(tx, owner, item), object),
                "component ownership mismatch")
        end
    end
    list.object = object
    tx.components[id] = list; return list
end
function Adapter:_protect(tx, r, obj, kind, why)
    if obj == nil then return end
    local id = self:_id(obj)
    if r.protected[id] then return end
    need(r.protected_count < LIMIT.protected, "protected budget")
    r.protected[id] = { object = obj, id = id, kind = kind, evidence = why }
    r.protected_count = r.protected_count + 1
    self.fences[id] = (self.fences[id] or 0) + 1
end
function Adapter:_protect_object(tx, r, obj, kind, why)
    if obj == nil then return end
    self:_protect(tx, r, obj, kind, why)
    -- The accepted character root also carries gameplay components, not just a renderer.
    local all = self:_components(tx, obj, self:_same(obj, r.object) and LIMIT.root_components or LIMIT.components)
    for i = 1, all.count do if self:_is(all[i], "via.render.Mesh") then self:_protect(tx, r, all[i], kind, why) end end
end
function Adapter:_children(tx, creator, guards)
    local list = self:_read(tx, creator, C, "_ChildObjects", guards)
    if list == nil then return { count = 0 } end
    local array = self:_read(tx, list, LIST, "_items", guards)
    local count = self:_read(tx, list, LIST, "_size", guards)
    self:_read(tx, list, LIST, "_version", guards)
    need(int(count, 0, LIMIT.children), "child count budget")
    need(self:_is(array, "via.GameObject[]"), "array type/not ready via.GameObject[]")
    local capacity = self:_call(tx, self.length, array, 0)
    need_capacity(int(capacity, 0, 128), "via.GameObject[]", capacity, 128)
    need(count <= capacity, "list backing count")
    local out = { count = count }
    -- Only the active prefix belongs to List; unused capacity is not a child.
    for i = 1, count do
        local value = self:_call(tx, self.arrays["via.GameObject[]"], array, math.tointeger(i - 1))
        need(value ~= nil, "null registered child"); out[i] = value
        if guards then
            local index = guard_index(guards)
            set_guard(guards, index, array, self:_array_guard("via.GameObject[]"), i - 1, self:_id(value))
        end
    end
    return out
end
function Adapter:_protect_creator(tx, r, creator, kind, why, guards)
    if creator == nil then return end
    self:_protect(tx, r, creator, kind, why)
    self:_protect_object(tx, r, self:_read(tx, creator, C, "_Object", guards), kind, why)
    self:_protect(tx, r, self:_read(tx, creator, C, "_Mesh", guards), kind, why)
    local children = self:_children(tx, creator, guards)
    for i = 1, children.count do self:_protect_object(tx, r, children[i], kind, why) end
end
function Adapter:_hashes(tx)
    if self.hashes then return self.hashes end
    local h = self.fields[HASH]; local faces = self:_array(tx, h.Face.native:get_data(nil), "System.UInt32[]", 16)
    local hair = h.Hair.native:get_data(nil); need(int(hair, 1, 4294967295) and faces.count > 0, "region statics not initialized")
    local out = { hair = hair, faces = {}, face_hair = {}, clothing = {}, roles = {} }
    for i = 1, faces.count do need(int(faces[i], 1, 4294967295), "face hash"); out.faces[faces[i]] = true end
    -- Optional regions vary with the native face creator. Never treat every
    -- child of Face (teeth, eyes or costume attachments) as facial hair.
    for _, key in ipairs({ "Eyebrows", "Eyebrow", "EyeBrow", "Beard", "Moustache", "Mustache" }) do
        local field = h[key]
        if field and field.static and field.type == "System.UInt32" then
            local id = field.native:get_data(nil)
            if int(id, 1, 4294967295) and id ~= hair and not out.faces[id] then out.face_hair[id] = true end
        end
    end
    for _, k in ipairs({ "MANTLE", "STOLE", "WARM_CLOTHES" }) do
        local n = self.fields["app.NpcDef.ATTACHMENT_MODEL"][k].native:get_data(nil)
        need(int(n, 0, LIMIT.attaches - 1) and not out.clothing[n], "attachment enum initialization")
        out.clothing[n] = true
        out.roles[k] = n
    end
    self.hashes = out; return out
end
-- Wake routing can see the registered Hair before its mesh is ready.
function Adapter:registered_head_parts(object)
    return safe(function()
        local tx = { calls = 0 }
        local root = self:_call(tx, self.component, object, self.runtime_root)
        if not self:_is(root, ROOT) then return end
        local ok, hashes = pcall(self._hashes, self, tx)
        if not ok then return root end
        local parts = {}
        local function registered(hash)
            local part = self:_call(tx, self.part, root, math.tointeger(hash))
            if part and self:_call(tx, self.go_valid, part) == true then parts[#parts+1] = part; return part end
        end
        registered(hashes.hair)
        for hash in pairs(hashes.face_hair) do registered(hash) end
        return root, parts
    end)
end

function Adapter:is_hair_region(region)
    if not self.hashes or not self:_is(region, REGION) then return false end
    local tx = { calls = 0 }
    local name = self:_read(tx, region, REGION, "_RegionNameHash")
    local hash = name and self:_read(tx, name, "app.cNameHash", "_Hash")
    return hash ~= nil and (hash == self.hashes.hair or self.hashes.face_hair[hash] == true)
end

function Adapter:_face_parent(tx, creator, object)
    local face = self:_read(tx, creator, C, "_Object")
    need(face and self:_call(tx, self.go_valid, face) == true, "current Face object invalid")
    local transform = self:_call(tx, self.transform, object)
    need(transform and self:_call(tx, self.comp_valid, transform) == true, "head part Transform missing")
    local parent = self:_call(tx, self.parent, transform)
    need(parent and self:_call(tx, self.comp_valid, parent) == true
        and self:_same(self:_call(tx, self.comp_go, parent), face), "head part is not a direct child of current Face")
end

function Adapter:_reject(batch, key, role, err)
    if #batch.rejected < LIMIT.rejected then batch.rejected[#batch.rejected + 1] = { key = key, role = role, reason = reason(err) }
    else batch.rejected_overflow = true end
end
function Adapter:_reject_absent(batch, key, role, why, guards, holder, slot)
    self:_reject(batch, key, role, "visibility_native: " .. why)
    batch.absences = batch.absences or {}
    local absences = batch.absences
    absences[#absences + 1] = { guards = guards, holder = holder, slot = slot }
end
function Adapter:_candidate(tx, r, batch, next_targets, key, role, creator, object, expected_mesh, guards, root, hash, semantic, attachment)
    need(self:_same(self:_read(tx, creator, C, "_VisualSetting", guards), r.input), "creator input mismatch")
    need(self:_call(tx, self.creator_ready, creator) == true, "creator not ready")
    need(object ~= nil, "native object not ready")
    local all, mesh, region, component, setting = self:_components(tx, object)
    local component_kind, garment_registration, direct_face_parent
    if role == "native_face" or role == "native_hair" then
        for i = 1, all.count do if self:_is(all[i], REGION) then need(not region, "multiple native regions"); region = all[i] end end
        need(region and self:_is(root, ROOT), "native region/root missing")
        local name = self:_read(tx, region, REGION, "_RegionNameHash", guards)
        local actual = self:_read(tx, name, "app.cNameHash", "_Hash", guards)
        need((role == "native_hair" and actual == hash)
            or (role == "native_face" and self:_hashes(tx).faces[actual]), "region role not certified")
        hash = actual
        local linked_root = self:_read(tx, region, REGION, "_Root", guards)
        if not self:_same(linked_root, root) then
            need(false, "region root mismatch (expected=" .. self:_id(root)
                .. ", observed=" .. (linked_root and self:_id(linked_root) or "nil") .. ")")
        end
        local registered = self:_call(tx, self.part, root, math.tointeger(hash))
        if not self:_same(registered, object) then
            need(false, "region object mismatch (hash=" .. tostring(hash)
                .. ", expected=" .. self:_id(object) .. ", observed=" .. (registered and self:_id(registered) or "nil") .. ")")
        end
        setting = self:_read(tx, region, REGION, "_MeshSetting", guards)
        mesh = setting and self:_call(tx, self.setting_mesh, setting)
        need(mesh and (not expected_mesh or self:_same(mesh, expected_mesh)), "region/creator mesh mismatch")
        if role == "native_hair" and hash == self:_hashes(tx).hair and not self.detached_hair then
            local children, registered = self:_children(tx, creator, guards), false
            for i = 1, children.count do if self:_same(children[i], object) then registered = true end end
            if not registered then self:_face_parent(tx, creator, object); direct_face_parent = true end
        end
    else
        local detached_accessory = (r.event_setupper ~= nil or r.input_creator ~= nil)
            and (role == "eyewear" or role == "clothing" and attachment ~= nil)
        need(r.access ~= nil or detached_accessory, "native accessory Access required")
        local wanted = role == "eyewear" and "app.NpcAcc100_200" or "app.NpcChildBase"
        for i = 1, all.count do if self:_is(all[i], wanted) then need(not component, "multiple semantic components"); component = all[i] end end
        if role == "clothing" then
            component_kind = "child"
            if not component and attachment and not attachment.child then
                for i = 1, all.count do
                    if self:_is(all[i], "app.NpcAccessoryBase") then
                        need(not component, "multiple semantic components"); component = all[i]
                    end
                end
                component_kind = "accessory"
                if not component then
                    for i = 1, all.count do
                        if self:_is(all[i], "app.MeshSetting") then
                            need(not component, "multiple native MeshSettings"); component = all[i]
                        end
                    end
                    component_kind = "setting"
                end
                garment_registration = true
            end
        end
        need(component ~= nil, "native semantic component missing")
        local accessory = role == "eyewear" or component_kind == "accessory"
        local base = accessory and "app.NpcAccessoryBase" or "app.NpcChildBase"
        if not detached_accessory and component_kind ~= "setting" then
            local getter = accessory and self.accessory_access or self.child_access
            local access = self:_call(tx, getter, component)
            need(self:_same(access, r.access), "native accessory Access mismatch")
        end
        setting = component_kind == "setting" and component or self:_read(tx, component, base, "_MeshSetting", guards)
        if role == "clothing" then
            need(self:_call(tx, self.comp_valid, component) == true
                and self:_same(self:_call(tx, self.comp_go, component), object), "native garment component owner invalid")
            need(setting and self:_call(tx, self.comp_valid, setting) == true
                and self:_same(self:_call(tx, self.comp_go, setting), object), "native garment setting owner invalid")
        end
        mesh = setting and self:_call(tx, self.setting_mesh, setting)
        need(mesh and (not expected_mesh or self:_same(mesh, expected_mesh)), "semantic/creator mesh mismatch")
        if detached_accessory or garment_registration then
            if role == "eyewear" then self:_registered_eyewear(tx, r, creator, object, mesh, component, setting)
            else
                if attachment.fixed_id == nil then
                    local fixed = self.fields[HOLDER]._EnumFixedID
                    need(fixed and fixed.type == "System.Int32" and not fixed.static, "garment FixedID field contract")
                    attachment.fixed_id = self:_read(tx, attachment.holder, HOLDER, "_EnumFixedID", guards)
                end
                self:_registered_garment(tx, r, creator, object, mesh, component, setting, attachment, component_kind)
            end
        end
    end
    local found = false
    for i = 1, all.count do if self:_same(all[i], mesh) then found = true end end
    need(found and self:_is(mesh, "via.render.Mesh"), "mesh absent from native components")
    local mid, cid, oid = self:_id(mesh), self:_id(creator), self:_id(object)
    need(not self.fences[mid] and not self.fences[cid] and not self.fences[oid], "source_alias")
    need(not next_targets[key] and #batch.targets < LIMIT.targets, "target budget/duplicate slot")
    for _, t in pairs(next_targets) do need(t.claim.mesh_id ~= mid, "ambiguous role/mesh alias") end
    local linked = self.meshes[mid]; need(not linked or linked.record == r, "cross-owner native mesh alias")
    local fingerprint = { role, cid, mid, oid, root and self:_id(root) or "-", tostring(hash), semantic or "-", component_kind or "-" }
    for index = 1, #guards, GUARD_WIDTH do
        local value = guards[index + 3]
        -- The original fingerprint includes a nil value for a length check.
        if guards[index + 2] == LENGTH_SLOT or value == MISSING_KEY then value = nil end
        fingerprint[#fingerprint + 1] = tostring(value)
    end
    fingerprint = table.concat(fingerprint, "|")
    local old = r.targets[key]
    local revision = old and old.fingerprint == fingerprint and old.claim.revision or (r.revisions[key] or 0) + 1
    need(revision <= 2147483647, "revision exhausted")
    local claim = { key = key, role = role, revision = revision, owner_id = r.owner_id, input_id = r.input_id,
        generation = r.generation, creator = creator, creator_id = cid, mesh = mesh, mesh_id = mid,
        evidence = r.evidence .. "/" .. key .. "/" .. revision }
    need(#claim.evidence <= 256, "evidence length")
    next_targets[key] = { claim = claim, guards = guards, object = object, object_id = oid, region = region,
        component = component, root = root, hash = hash, fingerprint = fingerprint }
    next_targets[key].setting = setting
    next_targets[key].attachment = attachment
    next_targets[key].component_kind, next_targets[key].garment_registration = component_kind, garment_registration
    next_targets[key].direct_face_parent = direct_face_parent
    batch.targets[#batch.targets + 1] = public_claim(claim)
end
function Adapter:_collect_garment(tx, r, batch, targets, attempt, attach_array, descriptor, category, discovery_guards)
    local g = {}; self:_read(tx, r.owner, P, "_AttachCreator", g)
    local attaches = self:_array(tx, attach_array, P .. ".cAttachCreator[]", LIMIT.attaches, g)
    need(self:_same(self:_read(tx, r.input, "app.user_data.NpcVisualSetting", descriptor.source, g), category),
        "garment source changed during collection")
    local holder = self:_read(tx, category, descriptor.type, descriptor.field, g)
    need(holder ~= nil, "garment holder missing")
    local slot = self:_call(tx, self.attach_type, holder)
    need(int(slot, 0, attaches.count - 1) and slot == self:_hashes(tx).roles[descriptor.role], "non-clothing/invalid attachment type")
    local creator = attaches[slot + 1]
    if creator == nil then
        self:_reject_absent(batch, "garment", "clothing", "garment creator not ready", g, holder, slot)
        return
    end
    local mi = self:_read(tx, holder, HOLDER, "_ModelInfo", g)
    need(mi ~= nil and self:_same(self:_read(tx, creator, V, "_ModelInfo", g), mi), "garment model mismatch")
    local prefab = self:_read(tx, mi, B .. ".cModelInfoBase", "_Prefab", g)
    if prefab == nil or self:_read(tx, creator, C, "_Prefab", g) == nil then
        self:_reject_absent(batch, "garment", "clothing", "garment prefab missing", g, holder, slot)
        return
    end
    local obj = self:_read(tx, creator, C, "_Object", g)
    local mesh = self:_read(tx, creator, C, "_Mesh", g)
    local attachment = { array = attach_array, slot = slot, category = category, category_type = descriptor.type,
        holder = holder, model = mi, descriptor = descriptor }
    if r.event_setupper or r.input_creator then
        local fixed = self.fields[HOLDER]._EnumFixedID
        need(fixed and fixed.type == "System.Int32" and not fixed.static, "garment FixedID field contract")
        attachment.fixed_id = self:_read(tx, holder, HOLDER, "_EnumFixedID", g)
    end
    local function candidate(key, object, expected, guards, registered)
        self:_candidate(tx, r, batch, targets, key, "clothing", creator, object, expected,
            guards, nil, nil, tostring(slot), registered)
        targets[key].holder, targets[key].slot = holder, slot
    end
    -- A late main Mesh must not suppress already registered child Meshes.
    attempt("garment", "clothing", function() candidate("garment:" .. slot, obj, mesh, g, attachment) end)
    attempt("garment_children", "clothing", function()
        local base = {}; for i, guard in ipairs(g) do base[i] = guard end
        local previous_count = #base
        local children = self:_children(tx, creator, base)
        for i = previous_count + 1, #base do discovery_guards[#discovery_guards + 1] = base[i] end
        for i = 1, children.count do
            local key = "garment:" .. slot .. ":child:" .. i
            attempt(key, "clothing", function()
                local guards = {}; for j, guard in ipairs(base) do guards[j] = guard end
                local registered = {}; for name, value in pairs(attachment) do registered[name] = value end
                registered.child = true
                candidate(key, children[i], nil, guards, registered)
            end)
        end
    end)
end

function Adapter:_collect(r)
    r.ready = false
    local tx = { calls = 0, components = {} }; self:_owner(tx, r)
    local batch = { protected = {}, targets = {}, rejected = {} }
    local guards = #r.guards > 0 and { previous = r.guards, observed = 0 } or {}
    local discovery_guards = {}
    self:_protect(tx, r, r.source, "equipment", "driver original source root")
    self:_protect_object(tx, r, r.object, "equipment", "accepted owner root/registered meshes")
    for _, k in ipairs({ "_BaseCreator", "_HelmCreator" }) do
        self:_protect_creator(tx, r, self:_read(tx, r.owner, P, k, guards), "equipment", k, guards)
    end
    local hunter = self:_read(tx, r.owner, P, "_HunterEquipCreator", guards)
    need(hunter ~= nil, "hunter creator not ready")
    self:_protect(tx, r, hunter, "equipment", "native hunter creator")
    for _, row in ipairs({ { "_ArmorCreator", H .. ".cArmorCreator[]", 6, "equipment" },
        { "_WeaponCreator", H .. ".cWeaponCreator[]", LIMIT.weapons, "weapon" } }) do
        local a = self:_read(tx, hunter, H, row[1], guards)
        local list = self:_array(tx, a, row[2], row[3], guards)
        if row[4] == "equipment" then need(list.count == 6, "all six armor creator slots required") end
        self:_protect(tx, r, a, row[4], row[1])
        for i = 1, list.count do self:_protect_creator(tx, r, list[i], row[4], row[1] .. ":" .. (i - 1), guards) end
    end
    guards = finish_guards(guards)
    local hashes, targets = self:_hashes(tx), {}
    local model = self:_read(tx, r.input, "app.user_data.NpcVisualSetting", "_ModelData", discovery_guards)
    local root = self:_call(tx, self.component, r.object, self.runtime_root)
    local face = self:_read(tx, r.owner, P, "_FaceCreator", discovery_guards)
    local function attempt(key, role, fn)
        local ok, err = pcall(fn)
        if not ok then self:_reject(batch, key, role, err) end
    end
    local function model_guards(creator, field, metadata, prefab_only)
        local g = {}
        need(self:_is(creator, self.fields[P][field].type), "creator runtime type mismatch")
        need(self:_same(self:_read(tx, r.owner, P, field, g), creator), "creator registration changed")
        local current_model = self:_read(tx, r.input, "app.user_data.NpcVisualSetting", "_ModelData", g)
        need(self:_same(model, current_model) and current_model ~= nil, "model data missing")
        local mi = self:_read(tx, current_model, "app.cNpcBaseModelData", metadata, g)
        need(mi ~= nil, "model info missing")
        if not prefab_only then need(self:_same(self:_read(tx, creator, V, "_ModelInfo", g), mi), "creator model info mismatch") end
        local prefab = self:_read(tx, mi, B .. ".cModelInfoBase", "_Prefab", g)
        -- Native setup duplicates Prefab; Unique may select a catalog variant instead.
        -- Stable fields plus completed, registered instance ownership certify the target.
        local ready = prefab ~= nil and self:_read(tx, creator, C, "_Prefab", g) ~= nil
        if not prefab_only then need(ready, "creator prefab missing") end
        return g, ready
    end
    if r.entry.hide_native_face == true then
        attempt("face", "native_face", function()
            local g = model_guards(face, "_FaceCreator", "_FaceInfo")
            local object = self:_read(tx, face, C, "_Object", g)
            local mesh = self:_read(tx, face, C, "_Mesh", g); need(mesh ~= nil, "face mesh not ready")
            self:_candidate(tx, r, batch, targets, "face", "native_face", face, object, mesh, g, root)
        end)
    end
    if r.entry.hide_native_hair == true then
        attempt("hair", "native_hair", function()
            local g = model_guards(face, "_FaceCreator", "_FaceInfo")
            -- _HairObject is a first-child hint; the registered Hair part is authoritative.
            need(self:_is(root, ROOT), "native region/root missing")
            local hair = self:_call(tx, self.part, root, math.tointeger(hashes.hair))
            if hair == nil or self:_same(hair, self:_read(tx, face, C, "_Object", g)) then
                self:_reject_absent(batch, "hair", "native_hair", "independent hair not ready", g)
                return
            end
            self:_candidate(tx, r, batch, targets, "hair", "native_hair", face, hair, nil, g, root, hashes.hair)
        end)
        if self:_is(root, ROOT) then
            for hash in pairs(hashes.face_hair) do
                local key = "face_hair:" .. hash
                attempt(key, "native_hair", function()
                    -- Brows and facial hair can be separately registered, not
                    -- necessarily children of the mesh owned by cFaceCreator.
                    local part = self:_call(tx, self.part, root, math.tointeger(hash))
                    if not part then return end
                    local g = model_guards(face, "_FaceCreator", "_FaceInfo")
                    if self:_same(part, self:_read(tx, face, C, "_Object", g)) then return end
                    self:_candidate(tx, r, batch, targets, key, "native_hair", face, part, nil, g, root, hash)
                end)
            end
        end
    end
    local unique = self:_read(tx, r.owner, P, "_UniqueCreator", discovery_guards)
    if unique then attempt("unique", "eyewear", function()
        local base, ready = model_guards(unique, "_UniqueCreator", "_UniqueInfo", true)
        if not ready then
            self:_reject_absent(batch, "unique", "eyewear", "creator prefab missing", base)
            return
        end
        local object = self:_read(tx, unique, C, "_Object", base)
        local expected = self:_read(tx, unique, C, "_Mesh", base)
        local children = self:_children(tx, unique, base)
        for i = 0, children.count do
            local key, obj = "unique:" .. i, i == 0 and object or children[i]
            attempt(key, "eyewear", function()
                local g = {}; for j, v in ipairs(base) do g[j] = v end
                self:_candidate(tx, r, batch, targets, key, "eyewear", unique, obj, i == 0 and expected or nil, g)
            end)
        end
    end) end
    local attach_array = self:_read(tx, r.owner, P, "_AttachCreator", discovery_guards)
    local containers, matched_sources = {}, {}
    if attach_array then
        for _, descriptor in ipairs(self.garment_sources) do
            attempt("garment_source:" .. descriptor.source, "clothing", function()
                if containers[descriptor.source] == nil then
                    -- Cache an unsuccessful read for this collection only.
                    containers[descriptor.source] = false
                    containers[descriptor.source] = self:_read(tx, r.input, "app.user_data.NpcVisualSetting", descriptor.source, discovery_guards) or false
                end
                local category = containers[descriptor.source]
                if not matched_sources[descriptor.source] and self:_is(category ~= false and category or nil, descriptor.type) then
                    matched_sources[descriptor.source] = true
                    attempt("garment", "clothing", function()
                        self:_collect_garment(tx, r, batch, targets, attempt, attach_array, descriptor, category, discovery_guards)
                    end)
                end
            end)
        end
    end
    if attach_array and next(matched_sources) == nil then
        self:_reject(batch, "garment", "clothing", "visibility_native: garment category not certified")
    end
    self:_owner(tx, r); self:_guards(tx, guards)
    for _, target in pairs(targets) do self:_guards(tx, target.guards) end
    for id, p in pairs(r.protected) do batch.protected[#batch.protected + 1] = { id = id, object = p.object, kind = p.kind, evidence = p.evidence } end
    table.sort(batch.protected, function(a, b) return a.id < b.id end)
    for key, target in pairs(targets) do r.revisions[key] = target.claim.revision end
    for _, target in pairs(r.targets) do
        local linked = self.meshes[target.claim.mesh_id]
        if linked and linked.record == r then self.meshes[target.claim.mesh_id] = nil end
    end
    local component_cohorts = {}
    for id, all in pairs(tx.components) do
        local ids = {}
        for i = 1, all.count do ids[i] = self:_id(all[i]) end
        component_cohorts[id] = { object = all.object, ids = ids }
    end
    r.guards, r.targets, r.ready = guards, targets, true
    r.discovery_guards, r.component_cohorts = discovery_guards, component_cohorts
    r.refresh_complete = #batch.rejected == 0
    local absences = batch.absences
    batch.absences, r.partial_refresh = nil, nil
    if absences and #absences == #batch.rejected and not batch.rejected_overflow then
        local order = {}
        for i, claim in ipairs(batch.targets) do order[i] = claim.key end
        r.partial_refresh = {
            absences = absences, rejected = copy(batch.rejected), order = order, root = root,
            hide_face = r.entry.hide_native_face == true, hide_hair = r.entry.hide_native_hair == true,
        }
        batch.partial_refresh = true
    end
    for _, target in pairs(targets) do self.meshes[target.claim.mesh_id] = { record = r, target = target } end
    batch.calls = tx.calls
    return batch
end

function Adapter:prepare(entry, generation)
    return safe(function()
        need(generation == self.generation and self.count < LIMIT.owners, "generation/owner capacity")
        need(type(entry) == "table" and type(entry.info) == "table", "published driver entry required")
        local info = entry.info
        need(info.input_event == true and info.accept_field == "_VisualSetting" and self:_is(info.owner, P)
            and info.object ~= nil and entry.source ~= nil and entry.replacement ~= nil, "only accepted controller input route supported")
        local oid, iid = self:_id(info.owner), self:_id(entry.replacement)
        local static_input = entry.static_input == true
        need(not self.owners[oid] and (static_input or not self:_same(entry.source, entry.replacement)),
            "duplicate owner/source alias")
        if static_input then
            need(self:_is(entry.replacement, "app.user_data.NpcVisualSetting"), "static input type")
        end
        self.sequence = self.sequence + 1; need(self.sequence <= 2147483647, "certificate sequence exhausted")
        local proof = "nv:" .. generation .. ":" .. self.sequence .. ":" .. oid .. ":" .. iid
        need(#proof <= 192, "owner identity length")
        local r = { entry = entry, info = info, owner = info.owner, object = info.object, source = entry.source,
            input = entry.replacement, owner_id = oid, input_id = iid, key = entry.key, generation = generation,
            static_input = static_input, life_key = entry.life_key,
            evidence = proof, protected = {}, protected_count = 0, targets = {}, revisions = {}, guards = {} }
        need(type(r.key) == "string" and #r.key > 0 and #r.key <= 256, "driver key")
        local tx = { calls = 0 }; r.access = self:_read(tx, r.owner, P, "_Access")
        if r.access == nil then
            if info.route == "creator" and info.creator ~= nil and info.setupper == nil then
                r.input_creator = info.creator
                self.ensure_creator_schema()
            else
                need(info.route == "event" and info.setupper ~= nil and info.creator == nil, "missing Access/uncertified event route")
                r.event_setupper = info.setupper
                self.ensure_event_schema()
            end
        end
        -- A read-only VisualSetting may serve multiple static actors. A fence
        -- from any other use still blocks accepting that identity as an input.
        need(not self.fences[oid] and self.fences[iid] == (static_input and self.static_inputs[iid] or nil),
            "owner alias")
        local ok, batch = pcall(self._collect, self, r)
        if not ok then
            for id in pairs(r.protected) do local n = self.fences[id] - 1; self.fences[id] = n > 0 and n or nil end
            error(batch, 0)
        end
        self.records[proof], self.owners[oid], self.count = r, r, self.count + 1
        if static_input then self.static_inputs[iid] = (self.static_inputs[iid] or 0) + 1 end
        local spec = { key = r.key, owner = r.owner, input = r.input, generation = generation,
            static_input = static_input or nil, accepted = true, protection_complete = true,
            evidence = proof, protected = batch.protected }
        return spec, batch
    end)
end
function Adapter:collect(spec) return safe(function() return self:_collect(self:_record(spec)) end) end

function Adapter:_verify_absences(tx, r, proof)
    need(proof.hide_face == (r.entry.hide_native_face == true)
        and proof.hide_hair == (r.entry.hide_native_hair == true), "native visibility policy changed")
    local root = self:_call(tx, self.component, r.object, self.runtime_root)
    need(self:_same(root, proof.root), "native region root changed")
    for _, absence in ipairs(proof.absences) do
        self:_guards(tx, absence.guards)
        if absence.holder then
            need(self:_call(tx, self.attach_type, absence.holder) == absence.slot, "garment holder role changed")
        end
    end
    if not proof.hide_hair then return end
    need(self:_is(root, ROOT) and self:_call(tx, self.comp_valid, root) == true, "native region/root missing")
    local face = self:_read(tx, r.owner, P, "_FaceCreator")
    local face_object = self:_read(tx, face, C, "_Object")
    local function verify_missing(hash)
        local part = self:_call(tx, self.part, root, math.tointeger(hash))
        need(part == nil or self:_same(part, face_object), "native hair part became available")
    end
    local hashes = self:_hashes(tx)
    if not r.targets.hair then verify_missing(hashes.hair) end
    for hash in pairs(hashes.face_hair) do
        if not r.targets["face_hair:" .. hash] then verify_missing(hash) end
    end
end

-- A material notification can reuse a batch with authoritatively missing parts.
-- Recheck those parts and the existing ownership and Mesh certificates on use.
function Adapter:refresh(spec, event, source_id)
    return safe(function()
        local r = self:_record(spec)
        local partial = event == "material_setup" and r.partial_refresh
        need(r.ready and (r.refresh_complete or partial) and type(source_id) == "string", "full collection required")
        local matched = false
        for _, target in pairs(r.targets) do
            local source = event == "material_setup" and target.setting
                or event == "region_registered" and target.region
                or event == "accessory_started" and target.component
            if source and self:_id(source) == source_id then matched = true end
        end
        need(matched, "uncollected notification source")
        local tx = { calls = 0, components = {} }
        self:_owner(tx, r); self:_guards(tx, r.guards)
        self:_guards(tx, r.discovery_guards)
        -- Previously protected meshes remain fenced even if later moved. Check
        -- every observed GO, not only today's hide targets, before reusing a batch.
        for _, cohort in pairs(r.component_cohorts) do
            need(self:_is(cohort.object, "via.GameObject")
                and self:_call(tx, self.go_valid, cohort.object) == true, "component owner changed")
            local cap = self:_same(cohort.object, r.object) and LIMIT.root_components or LIMIT.components
            local all = self:_array(tx, self:_call(tx, self.components, cohort.object), "via.Component[]", cap)
            need(all.count == #cohort.ids, "component cohort changed")
            for i = 1, all.count do need(self:_id(all[i]) == cohort.ids[i], "component cohort changed") end
        end
        local batch = { protected = {}, targets = {}, rejected = {}, refreshed = true }
        if partial then
            batch.partial_refresh, batch.rejected = true, copy(partial.rejected)
            for i, key in ipairs(partial.order) do
                local claim = r.targets[key].claim
                self:_verify_claim(spec, claim)
                batch.targets[i] = public_claim(claim)
            end
        else
            for _, target in pairs(r.targets) do
                self:_verify_claim(spec, target.claim)
                batch.targets[#batch.targets + 1] = public_claim(target.claim)
            end
        end
        -- Absent parts are only needed to publish this read-only batch.
        if partial then self:_verify_absences(tx, r, partial) end
        self:_owner(tx, r); self:_guards(tx, r.guards)
        self:_guards(tx, r.discovery_guards)
        for _, target in pairs(r.targets) do self:_guards(tx, target.guards) end
        for id, p in pairs(r.protected) do
            batch.protected[#batch.protected + 1] = { id = id, object = p.object, kind = p.kind, evidence = p.evidence }
        end
        table.sort(batch.protected, function(a, b) return a.id < b.id end)
        return batch
    end)
end

function Adapter:retire(spec)
    return safe(function()
        local r = self:_record(spec)
        r.ready = false
        for _, target in pairs(r.targets) do
            local linked = self.meshes[target.claim.mesh_id]
            if linked and linked.record == r then self.meshes[target.claim.mesh_id] = nil end
        end
        for id in pairs(r.protected) do local n = self.fences[id] - 1; self.fences[id] = n > 0 and n or nil end
        if r.static_input then
            local left = self.static_inputs[r.input_id] - 1
            self.static_inputs[r.input_id] = left > 0 and left or nil
        end
        self.records[r.evidence], self.owners[r.owner_id], self.count = nil, nil, self.count - 1
        return true
    end)
end
function Adapter:scene(generation)
    return safe(function()
        need(int(generation, self.generation + 1, 2147483647), "scene generation must advance")
        self.generation, self.records, self.owners, self.fences, self.static_inputs, self.meshes, self.count =
            generation, {}, {}, {}, {}, {}, 0
        return true
    end)
end
function Adapter:_mesh(mesh)
    need(self:_is(mesh, "via.render.Mesh"), "expected native Mesh")
    local tx = { calls = 0 }
    need(self:_call(tx, self.comp_valid, mesh) == true, "invalid Mesh")
    return tx
end
function Adapter:_probe(mesh)
    local tx = self:_mesh(mesh)
    local ready = self:_call(tx, self.mesh_ready, mesh)
    local material_ready = self:_call(tx, self.material_ready, mesh)
    need(type(ready) == "boolean" and type(material_ready) == "boolean", "readiness boolean")
    if not ready or not material_ready then return { ready = false } end
    local count, enables = self:_call(tx, self.material_num, mesh), self:_call(tx, self.enable_num, mesh)
    need(int(count, 0, 128) and int(enables, count, 2147483647), "material count/budget")
    local geometry = self:_call(tx, self.mesh_resource, mesh)
    local material = self:_call(tx, self.material_resource, mesh)
    if geometry == nil or material == nil then return { ready = false } end
    local a = self:_call(tx, self.resource_path, geometry)
    local b = self:_call(tx, self.resource_path, material)
    need(type(a) == "string" and #a > 0 and type(b) == "string" and #b > 0
        and #a + #b <= 236, "resource paths unavailable/over budget")
    -- 10109/10136 allocate new holders (disk native 0x14c856a00/0x14c856e30).
    -- Exact paths/counts avoid wrapper-address instability. Same-path in-place reload,
    -- concurrent native mutation and unobserved re-enable still require live validation.
    return { ready = true, material_count = count, enable_count = enables,
        version = string.pack("<I4I4s2s2", count, enables, a, b) }
end
function Adapter:_index(mesh, index)
    local tx = self:_mesh(mesh)
    need(self:_call(tx, self.mesh_ready, mesh) == true
        and self:_call(tx, self.material_ready, mesh) == true, "material no longer ready")
    local n, enables = self:_call(tx, self.material_num, mesh), self:_call(tx, self.enable_num, mesh)
    need(int(n, 0, 128) and int(enables, n, 2147483647) and int(index, 0, n - 1), "material index/count")
    return tx, math.tointeger(index)
end
function Adapter:_get(mesh, index)
    local tx, i = self:_index(mesh, index)
    local value = self:_call(tx, self.enable_get, mesh, i)
    need(type(value) == "boolean", "material boolean")
    return value
end
function Adapter:_set(mesh, index, value, ctx, claim, guard, restoring, expected)
    need(value == false or value == true and restoring == true and type(guard) == "function",
        "only false material writes allowed outside checked restoration")
    local mid = self:_id(mesh); need(not self.fences[mid], "source_alias")
    local linked = self.meshes[mid]; need(linked ~= nil, "uncertified native Mesh")
    local r = linked.record
    ctx = ctx or { key = r.key, owner = r.owner, owner_id = r.owner_id, input = r.input,
        input_id = r.input_id, generation = r.generation, evidence = r.evidence, static_input = r.static_input or nil }
    claim = claim or linked.target.claim
    need(self:_record(ctx) == r and claim.key == linked.target.claim.key
        and self:_same(claim.mesh, mesh), "setter certificate mismatch")
    self:_verify_target(ctx, claim)
    local tx, i = self:_index(mesh, index)
    need(self:_call(tx, self.enable_get, mesh, i) == not value, "material no longer " .. (value and "false" or "true"))
    need(self.meshes[mid] == linked and r.targets[claim.key] == linked.target
        and self.records[r.evidence] == r and r.generation == self.generation
        and not self.fences[mid] and not self.fences[claim.creator_id], "setter certificate changed/source_alias")
    if restoring then
        need(type(expected) == "table", "material restore version required")
        self:_verify_target(ctx, claim)
        local now = self:_probe(mesh)
        need(now.ready and now.version == expected.version and now.material_count == expected.material_count
            and now.enable_count == expected.enable_count, "material restore graph changed")
        -- These cached field reads also reject a source change inside the last
        -- target/resource getter; nil-Access events additionally recertify below.
        need(self:_same(self:_read(tx, r.owner, P, "_VisualSetting"), r.input)
            and self:_same(self:_read(tx, r.owner, P, "_Access"), r.access)
            and self:_read(tx, r.owner, P, "_IsActualDestroy") == false, "material restore input changed")
    end
    if r.event_setupper or r.input_creator or linked.target.garment_registration then
        if claim.role == "eyewear" or claim.role == "clothing" then
            self:_verify_target(ctx, claim)
            self:_guards(tx, r.guards)
            self:_guards(tx, linked.target.guards)
        end
        self:_owner(tx, r)
    end
    tx.calls = tx.calls + 1; need(tx.calls <= LIMIT.calls, "native call budget")
    need(self.sdk.is_managed_object(mesh) and mesh:get_type_definition():is_a(self.method_owners[self.enable_set]),
        "material setter receiver type")
    need(self.records[r.evidence] == r and r.generation == self.generation and not r.entry.disposed
        and not r.entry.inflight and r.entry.source_held == true
        and not self.fences[mid] and not self.fences[claim.creator_id], "material setter owner retired")
    -- Final cached-field pass for writes only; the policy guard below is scalar-only.
    self:_guards(tx, r.guards, true)
    self:_guards(tx, linked.target.guards, true)
    if guard then need(guard() == true, "policy write guard rejected") end
    self.enable_set:call(mesh, i, value)
    return true
end
return Native
