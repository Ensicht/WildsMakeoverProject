-- Event-only composition of the frozen visibility adapter/policy and Driver.
local Runtime = {}
Runtime.__index = Runtime
local P = "app.mcNpcVisualController"
local ROOT, REGION = "app.CharacterEditRegionRoot", "app.CharacterEditRegion"
local H = P .. ".cHunterEquipCreator"
local CLOSURE = P .. ".cPartsCreator.<>c__DisplayClass14_0"
local LIST = "System.Collections.Generic.List`1<via.GameObject>"
local MAX_OWNERS, MAX_COMPONENTS, MAX_DRAIN = 128, 32, 8
local function name(td)
    local n = td:get_full_name():gsub("%+", "."):gsub("%s+", "")
    if td:is_generic_type() and not td:is_generic_type_definition() then
        local args, values = td:get_generic_argument_types(), {}
        assert(#args <= 4, "visibility route generic budget")
        for i, arg in ipairs(args) do values[i] = name(arg) end
        n = td:get_generic_type_definition():get_full_name():match("^([^<%[]+)") .. "<" .. table.concat(values, ",") .. ">"
    end
    return n
end
local function message(err) return tostring(err):sub(1, 1024) end

function Runtime.new(options)
    local ok, result = pcall(function()
        local self = setmetatable({ sdk = options.sdk, api = options.api, native = options.native,
            restore_enabled = options.restore == true, skin = options.skin, head = options.head,
            generation = options.generation or 0, by_entry = {}, owners = {}, settings = {}, creators = {}, regions = {}, accessories = {},
            hair_roots = {}, retiring = {}, count = 0, forward_count = 0, setting_count = 0, errors = {}, busy = false, closed = false,
            sks_revision = 0,
            armor_queue = {}, armor_pending = 0, deferred_queue = {}, deferred_pending = 0,
            clock = options.clock or os.clock,
            installed = false, stats = { accepted = 0, events = 0, pending = 0, rejected = 0,
                armor_ready = 0, armor_wait_cycles = 0, armor_batches = 0, armor_coalesced = 0 } }, Runtime)
        self.adapter = assert(options.adapter.new(options.sdk, options.api, options.native,
            { generation = self.generation, detached_hair = options.detached_hair == true }))
        self.manager = assert(options.policy.new({ api = self.adapter.api, generation = self.generation,
            restore = self.restore_enabled }))
        local sdk, defs = self.sdk, {}
        local function definition(n)
            if not defs[n] then defs[n] = assert(sdk.find_type_definition(n), "missing " .. n) end
            assert(name(defs[n]) == n, "visibility route type changed: " .. n)
            return defs[n]
        end
        local function method(n, signature, params, ret)
            local m = assert(definition(n):get_method(signature), "missing " .. signature)
            local ps = m:get_param_types()
            local returned = m:get_return_type()
            local return_name = returned and name(returned) or "System.Void"
            assert(not m:is_static() and name(m:get_declaring_type()) == n
                and m:get_num_params() == #params and #ps == #params
                and return_name == ret, "visibility route method changed: " .. signature)
            for i, expected in ipairs(params) do assert(name(ps[i]) == expected, "visibility route parameter changed") end
            return m
        end
        local function field(n, key, ft)
            for _, f in ipairs(definition(n):get_fields()) do
                if f:get_name() == key then
                    assert(not f:is_static() and name(f:get_declaring_type()) == n and name(f:get_type()) == ft,
                        "visibility route field changed: " .. key)
                    defs[ft] = f:get_type()
                    return f
                end
            end
            error("missing visibility route field " .. key)
        end
        self.owner_field = field(CLOSURE, "owner", "via.GameObject")
        self.creator_field = field(CLOSURE, "<>4__this", P .. ".cPartsCreator")
        self.creator_input = field(P .. ".cPartsCreator", "_VisualSetting", "app.user_data.NpcVisualSetting")
        self.creator_object = field(P .. ".cPartsCreator", "_Object", "via.GameObject")
        self.creator_children = field(P .. ".cPartsCreator", "_ChildObjects", LIST)
        self.owner_creators = {
            field(P, "_FaceCreator", P .. ".cFaceCreator"),
            field(P, "_UniqueCreator", P .. ".cUniqueCreator"),
        }
        self.owner_attaches = field(P, "_AttachCreator", P .. ".cAttachCreator[]")
        self.owner_hunter = field(P, "_HunterEquipCreator", H)
        self.hunter_armors = field(H, "_ArmorCreator", H .. ".cArmorCreator[]")
        self.list_items = field(LIST, "_items", "via.GameObject[]")
        self.list_size = field(LIST, "_size", "System.Int32")
        self.closure_type, self.creator_type = definition(CLOSURE), definition(P .. ".cPartsCreator")
        self.controller_type = definition(P)
        assert(type(sdk.to_ptr) == "function", "visibility pointer conversion unavailable")
        self.creator_ready = method(P .. ".cPartsCreator", "get_IsReady()", {}, "System.Boolean")
        self.methods = {
            { event = "created", method = method(CLOSURE, "<creating>b__0(via.GameObject)", { "via.GameObject" }, "System.Void") },
            { event = "creator_step", method = method(P .. ".cPartsCreator", "creating(via.GameObject)", { "via.GameObject" }, "System.Boolean") },
            { event = "material_setup", method = method("app.MeshSetting", "doSetupMaterialAfter()", {}, "System.Void") },
            { event = "region_registered", method = method("app.CharacterEditRegion", "register()", {}, "System.Void") },
            { event = "accessory_started", method = method("app.NpcAccessoryBase", "doStart()", {}, "System.Void") },
        }
        local has_register, register = pcall(method, ROOT, "register(app.CharacterEditRegion)", { REGION }, "System.Boolean")
        if has_register then
            self.methods[#self.methods + 1] = { event = "hair_root_registered", method = register, optional = true }
        end
        self.go_valid = method("via.GameObject", "get_Valid()", {}, "System.Boolean")
        self.component_valid = method("via.Component", "get_Valid()", {}, "System.Boolean")
        self.object_type, self.component_type = definition("via.GameObject"), definition("via.Component")
        self.components = method("via.GameObject", "get_Components()", {}, "via.Component[]")
        self.length = method("System.Array", "GetLength(System.Int32)", { "System.Int32" }, "System.Int32")
        self.get_component = method("via.Component[]", "Get(System.Int32)", { "System.Int32" }, "via.Component")
        self.get_object = method("via.GameObject[]", "Get(System.Int32)", { "System.Int32" }, "via.GameObject")
        self.get_attach = method(P .. ".cAttachCreator[]", "Get(System.Int32)", { "System.Int32" }, P .. ".cAttachCreator")
        self.get_armor = method(H .. ".cArmorCreator[]", "Get(System.Int32)", { "System.Int32" }, H .. ".cArmorCreator")
        self.semantic = {}
        for _, n in ipairs({ "app.CharacterEditRegion", "app.NpcAccessoryBase", "app.NpcChildBase" }) do
            self.semantic[#self.semantic + 1] = { td = definition(n), region = n == "app.CharacterEditRegion",
                accessory = n == "app.NpcAccessoryBase",
                field = field(n, "_MeshSetting", n == "app.CharacterEditRegion" and "ace.MeshSettingCore" or "app.MeshSetting") }
        end
        return self
    end)
    if not ok then return nil, message(result) end
    return result
end

function Runtime:_error(stage, err, record)
    local row = { stage = stage, message = message(err), key = record and record.key, generation = self.generation }
    self.errors[#self.errors + 1] = row
    if #self.errors > 16 then table.remove(self.errors, 1) end
    if record then record.error = row.message end
end

local function clear_routes(self, record)
    if record.hair_root and self.hair_roots[record.hair_root] == record then self.hair_roots[record.hair_root] = nil end
    if self.owners[record.object_id] == record then self.owners[record.object_id] = nil end
    for id in pairs(record.settings) do
        if self.settings[id] == record then self.settings[id] = nil; self.setting_count = self.setting_count - 1 end
    end
    for id in pairs(record.creators) do if self.creators[id] == record then self.creators[id] = nil end end
    for id in pairs(record.regions) do if self.regions[id] == record then self.regions[id] = nil end end
    for id in pairs(record.accessories) do if self.accessories[id] == record then self.accessories[id] = nil end end
end

local function remember_sks_face(self, record, creator, face)
    if record.sks_face_creator == creator and record.sks_face_object == face then return end
    record.sks_face_creator, record.sks_face_object = creator, face
    self.sks_revision = (self.sks_revision or 0) + 1
end

function Runtime:_unroute(record)
    remember_sks_face(self, record)
    clear_routes(self, record)
    record.settings, record.creators, record.regions, record.accessories = {}, {}, {}, {}
    record.route_objects, record.hair_root = nil, nil
end

function Runtime:_drop_armor(record)
    if self.armor_queue[record] then
        self.armor_queue[record] = nil
        self.armor_pending = self.armor_pending - 1
        if self.loading_parts and not self.deferred_queue[record] then self.loading_parts[record] = nil end
    end
end

-- 已有接管凭据的普通角色才可在装载时接续就绪事件。播片、重入和换装
-- 仍交回原来的事件路径。只在收到通知时检查，不在空闲帧轮询场景。
function Runtime:_loading_owner(record)
    if self.closed or self.busy or record.forward_stopped then return false end
    -- 首次收到创建器通知时，已登记路由但还没有显隐目标。立即登记当前
    -- 创建器与 SKS，整套网格的核验则和同一角色的部件就绪通知一起处理。
    local routed = record.handle or (record.state == "active_no_targets" and not record.spec
        and not record.skin_tint and not record.head_adaptation)
    if routed and self.work_limit and self.wake and self.native and self.native.loading
        and record.active and record.generation == self.generation and not record.entry.disposed
        and record.entry.info and record.entry.info.route ~= "event"
        and not record.entry.inflight and not self.pending_scene then
        local ok, loading = pcall(self.native.loading, self.native)
        return ok and loading == true
    end
    return false
end

function Runtime:_mark_loading_ready(record)
    if not record.retry_due and self:_loading_owner(record) then
        self.loading_parts = self.loading_parts or {}
        self.loading_parts[record] = true
        self.stats.ready_notifications = (self.stats.ready_notifications or 0) + 1
    end
end

function Runtime:_queue_armor(record)
    record.armor_serial = (record.armor_serial or 0) + 1
    -- 加载中只提前处理本轮已登记、全部就绪的防具部件。缺槽不计入，
    -- 未齐的任务仍在原队列中，恢复画面后照常运行，不阻塞脸、头发或单独换装。
    if not (self.loading_parts and self.loading_parts[record]) then
        local ready = true
        for id, slot in pairs(record.creators) do
            if type(slot) == "number" and not record.ready_creators[id] then
                ready = false
                break
            end
        end
        if ready then self:_mark_loading_ready(record) end
    end
    if self.armor_queue[record] then
        self.stats.armor_coalesced = self.stats.armor_coalesced + 1
        return true
    end
    self.armor_queue[record], self.armor_pending = true, self.armor_pending + 1
    if self.wake then self.wake() end
    return true
end

function Runtime:has_work()
    return not self.closed and (self.armor_pending > 0 or self.deferred_pending > 0)
end

-- Main refills this once in its existing UpdateBehavior work phase. Immediate
-- native visibility events keep their original synchronous handling.
function Runtime:configure_work_limit(limit)
    assert(math.type(limit) == "integer" and limit >= 1 and limit <= MAX_DRAIN, "invalid NPC work limit")
    self.work_used = self.work_used or 0
    self.work_limit, self.work_remaining = limit, math.max(0, limit - self.work_used)
end

function Runtime:begin_work_frame()
    if self.work_limit then self.work_used, self.work_remaining = 0, self.work_limit end
end

function Runtime:due(now)
    if not self:has_work() then return false end
    for record in pairs(self.armor_queue) do
        if not record.retry_due or now >= record.retry_due then return true end
    end
    for record in pairs(self.deferred_queue) do
        if not record.retry_due or now >= record.retry_due then return true end
    end
    return false
end

function Runtime:_drop_deferred(record)
    if self.loading_parts then self.loading_parts[record] = nil end
    if self.deferred_queue[record] then
        self.deferred_queue[record] = nil
        self.deferred_pending = self.deferred_pending - 1
    end
end

function Runtime:_defer(record, event)
    if event then
        record.queued, record.event_serial = event, (record.event_serial or 0) + 1
    end
    if self.deferred_queue[record] then return end
    self.deferred_queue[record], self.deferred_pending = true, self.deferred_pending + 1
    if self.wake then self.wake() end
end

function Runtime:_run(record, event, now, source_id)
    if self.loading_parts then self.loading_parts[record] = nil end
    local scheduled = self.armor_queue[record] or self.deferred_queue[record]
    local serial = record.event_serial
    record.queued, self.busy, self.processing = nil, true, record
    local ok, complete = pcall(self._process, self, record, event, source_id)
    self.busy, self.processing = false, nil
    if not ok then self:_error("event", complete, record) end
    if record.active and not record.forward_stopped and record.generation == self.generation
        and not record.entry.disposed then
        if ok and complete then
            record.retry_due = nil
            if record.event_serial == serial then self:_drop_deferred(record) end
        elseif scheduled then
            -- A ready notification is not consumed by a transient collect failure.
            -- Retry only owned queued work, at the existing one-second cadence.
            record.queued = record.queued or event
            record.retry_due = (now or self.clock()) + 1.0
            self:_defer(record)
        end
    end
    self:_cleanup()
end

function Runtime:drain(safe, now, parts)
    if safe ~= true or self.closed or self.busy then return false, "visibility_work_paused" end
    if not self:has_work() then return true end
    local limit = self.work_limit and self.work_remaining or MAX_DRAIN
    if parts then limit = math.min(limit, 2) end
    if limit == 0 then return true end
    now = now or self.clock()
    local work, seen = {}, {}
    for _, queue in ipairs(parts and { parts } or { self.armor_queue, self.deferred_queue }) do
        for record in pairs(queue) do
            if #work >= limit then break end
            if not seen[record] and (not record.retry_due or now >= record.retry_due) then
                work[#work + 1], seen[record] = record, true
            end
        end
    end
    for _, record in ipairs(work) do
        if self.work_limit and self.work_remaining == 0 then break end
        local pending = self.armor_queue[record] or self.deferred_queue[record]
        if parts and not parts[record] then
            -- 本帧前一位角色的回调已处理或撤销此项。
        elseif pending and record.active and not record.forward_stopped and record.generation == self.generation
            and not record.entry.disposed then
            if self.armor_queue[record] then self.stats.armor_batches = self.stats.armor_batches + 1 end
            if self.work_limit then
                self.work_used, self.work_remaining = self.work_used + 1, self.work_remaining - 1
            end
            self.stats.background_processed = (self.stats.background_processed or 0) + 1
            self:_run(record, record.queued or "ready", now)
        else
            self:_drop_armor(record)
            self:_drop_deferred(record)
        end
    end
    return true
end

function Runtime:_index_owner(record)
    local entry, index = record.entry, { settings = {}, creators = {}, regions = {}, accessories = {}, objects = {}, object_count = 0 }
    if record.skin_tint or record.head_adaptation then index.armors = {} end
    assert(self.native:owns_input(entry.info, entry.replacement) == true, "visibility wake owner changed")
    local id, object_type = self.api.object_id, self.api.object_type
    -- 只复用类型定义与路由字段的对应关系。组件、归属和设置仍逐实例读取。
    local routes = self.semantic_routes
    if not routes then
        routes = setmetatable({}, { __mode = "k" })
        self.semantic_routes = routes
    end
    local function object(go)
        if not go then return end
        assert(self.sdk.is_managed_object(go) and go:get_type_definition():is_a(self.object_type)
            and self.go_valid:call(go) == true, "visibility wake GameObject invalid")
        local oid = self.api.identity(go)
        if index.objects[oid] then return end
        index.object_count = index.object_count + 1
        assert(index.object_count <= 64, "visibility wake object budget")
        index.objects[oid] = true
        local all = self.components:call(go)
        local count = self.length:call(all, 0)
        assert(math.type(count) == "integer" and count >= 0 and count <= MAX_COMPONENTS, "visibility route component budget")
        for i = 0, count - 1 do
            local component = self.get_component:call(all, i)
            assert(component and self.sdk.is_managed_object(component), "visibility wake component invalid")
            -- 一个组件只取一次类型，后续仍逐项检查语义与实例有效性。
            local td = object_type and object_type(component) or component:get_type_definition()
            assert(td:is_a(self.component_type)
                and self.component_valid:call(component) == true, "visibility wake component invalid")
            local matched = routes[td]
            if not matched then
                matched = {}
                for _, semantic in ipairs(self.semantic) do
                    if td:is_a(semantic.td) then matched[#matched + 1] = semantic end
                end
                routes[td] = matched
            end
            for _, semantic in ipairs(matched) do
                if semantic.region then index.regions[self.api.identity(component)] = true end
                if semantic.accessory then index.accessories[self.api.identity(component)] = true end
                local setting = semantic.field:get_data(component)
                if setting then index.settings[self.api.identity(setting)] = true end
            end
        end
    end
    -- 先建立事件路由。原生脸、独立头发、眼镜和附件都必须由本轮已就绪的创建器持有。
    -- 列表为空或全部未就绪时，重复枚举整套装备不会产生可操作对象。
    local waiting = not record.spec and not record.handle and not record.skin_tint and not record.head_adaptation
    local function creator(value, armor_slot, face)
        if not value then return end
        assert(self.sdk.is_managed_object(value) and value:get_type_definition():is_a(self.creator_type),
            "visibility creator invalid")
        local input = self.creator_input:get_data(value)
        local identify = id or self.api.identity
        if not input or identify(input) ~= identify(entry.replacement) then return end
        local creator_id = id and id(value) or tonumber(self.api.identity(value), 16)
        assert(math.type(creator_id) == "integer" and creator_id > 0, "visibility creator identity")
        if armor_slot ~= nil then
            assert(index.creators[creator_id] == nil, "visibility armor route duplicate")
            index.creators[creator_id] = armor_slot
            if index.armors then index.armors[armor_slot] = value end
        else index.creators[creator_id] = index.creators[creator_id] or true end
        if armor_slot ~= nil then return end
        local created = self.creator_object:get_data(value)
        object(created)
        local ready
        if waiting or (face and created and entry.info.route ~= "event") then
            local ok
            ok, ready = pcall(self.creator_ready.call, self.creator_ready, value)
            -- 接口返回非布尔或抛错时，仍交由完整的所有权核验处理。
            if waiting and (not ok or ready ~= false) then waiting = false end
            if not ok then ready = nil end
        end
        local list = self.creator_children:get_data(value)
        if list then
            local items, size = self.list_items:get_data(list), self.list_size:get_data(list)
            assert(math.type(size) == "integer" and size >= 0 and size <= 16, "visibility wake child budget")
            assert(items and self.length:call(items, 0) >= size, "visibility wake child backing")
            for i = 0, size - 1 do object(self.get_object:call(items, i)) end
        end
        return creator_id, created, ready
    end
    for i, field in ipairs(self.owner_creators) do
        local current = field:get_data(entry.info.owner)
        local creator_id, created, ready = creator(current, nil, i == 1)
        if i == 1 and created and entry.info.route ~= "event" then
            -- 复用已有的创建器与本轮 VisualSetting 证明，只记录当前实装 Face 的身份。
            if ready == true then
                index.sks_face_creator, index.sks_face_object = creator_id, self.api.identity(created)
            end
        end
    end
    if entry.hide_native_hair == true or record.head_adaptation then
        local root, parts = self.adapter:registered_head_parts(entry.info.object)
        if root then
            if self.hair_registration_hook then index.hair_root = tonumber(self.api.identity(root), 16) end
            for _, part in ipairs(parts or {}) do object(part) end
        end
    end
    local attaches = self.owner_attaches:get_data(entry.info.owner)
    if attaches then
        local count = self.length:call(attaches, 0)
        assert(math.type(count) == "integer" and count >= 0 and count <= 16, "visibility wake attach budget")
        for i = 0, count - 1 do creator(self.get_attach:call(attaches, i)) end
    end
    -- Armor readiness wakes this owner, never grants material-write permission.
    -- Do not enumerate armor children, the sixth slot or weapon creators here.
    local hunter = self.owner_hunter:get_data(entry.info.owner)
    local armors = hunter and self.hunter_armors:get_data(hunter)
    if armors then
        local count, selected = self.length:call(armors, 0), {}
        assert(math.type(count) == "integer" and count >= 0 and count <= 6, "visibility armor route budget")
        for slot = 0, math.min(5, count) - 1 do
            local value = self.get_armor:call(armors, slot)
            selected[slot + 1] = value and self.api.identity(value) or false
            creator(value, slot)
        end
        assert(self.api.identity(self.owner_hunter:get_data(entry.info.owner)) == self.api.identity(hunter)
            and self.api.identity(self.hunter_armors:get_data(hunter)) == self.api.identity(armors)
            and self.length:call(armors, 0) == count, "visibility armor route changed")
        for slot = 0, math.min(5, count) - 1 do
            local value = self.get_armor:call(armors, slot)
            assert((value and self.api.identity(value) or false) == selected[slot + 1], "visibility armor cohort changed")
        end
    end
    index.waiting = waiting
    return index
end

function Runtime:_route_settings(record, index)
    local previous_ready = record.ready_creators
    -- _index_owner 为本轮独立构造四张标量表。所有冲突检查通过后才接管。
    local settings, creators = index.settings, index.creators
    local regions, accessories, ready = index.regions, index.accessories, {}
    for id in pairs(creators) do
        assert(not self.creators[id] or self.creators[id] == record, "visibility creator route alias")
        ready[id] = previous_ready[id]
    end
    -- Known creator/child semantic settings may finish after the creator's ready event.
    -- Wake permission never certifies a target; every event still collects/protects it.
    for id in pairs(settings) do
        assert(not self.settings[id] or self.settings[id] == record, "visibility setting route alias")
    end
    -- Registration happens after parts creation. This grants wake permission only;
    -- collect must still certify both RegionRoot directions before any material write.
    for id in pairs(regions) do
        assert(not self.regions[id] or self.regions[id] == record, "visibility region route alias")
    end
    -- doStart replaces the component's own MeshSetting after early creator events.
    for id in pairs(accessories) do
        assert(not self.accessories[id] or self.accessories[id] == record, "visibility accessory route alias")
    end
    local hair_root = index.hair_root
    assert(not hair_root or not self.hair_roots[hair_root] or self.hair_roots[hair_root] == record,
        "visibility region root route alias")
    -- Commit only after all native reads and collision checks succeed.
    clear_routes(self, record)
    record.settings, record.creators, record.ready_creators, record.regions = settings, creators, ready, regions
    record.accessories = accessories
    record.route_objects, record.hair_root = index.objects, hair_root
    if hair_root then self.hair_roots[hair_root] = record end
    self.owners[record.object_id] = record
    for id in pairs(creators) do self.creators[id] = record end
    for id in pairs(settings) do self.settings[id] = record; self.setting_count = self.setting_count + 1 end
    for id in pairs(regions) do self.regions[id] = record end
    for id in pairs(accessories) do self.accessories[id] = record end
end

local function same_routes(record, index)
    if record.hair_root ~= index.hair_root then return false end
    for _, key in ipairs({ "settings", "creators", "regions", "accessories", "objects" }) do
        local previous = key == "objects" and record.route_objects or record[key]
        if not previous then return false end
        for id, value in pairs(index[key]) do if previous[id] ~= value then return false end end
        for id, value in pairs(previous) do if index[key][id] ~= value then return false end end
    end
    return true
end

function Runtime:_process(record, event, source_id)
    if not record.active or record.forward_stopped or record.generation ~= self.generation or record.entry.disposed then return end
    if record.entry.inflight then record.pending = true; return end
    local armor_serial, event_serial = record.armor_serial, record.event_serial
    self.stats.events = self.stats.events + 1
    local index = self:_index_owner(record)
    if not record.active or record.generation ~= self.generation then return end
    remember_sks_face(self, record, index.sks_face_creator, index.sks_face_object)
    -- 角色初建时先订阅创建器、护甲及独立头发事件。没有可操作对象时，
    -- 不必枚举整套装备和武器。创建、就绪、补登记仍进入同一条完整核对路径。
    if (index.object_count == 0 or index.waiting) and not record.spec and not record.handle
        and not record.skin_tint and not record.head_adaptation then
        self:_route_settings(record, index)
        record.state, record.pending, record.rejected, record.target_count = "active_no_targets", false, 0, 0
        self.stats.empty_routes = (self.stats.empty_routes or 0) + 1
        if index.object_count > 0 then self.stats.unready = (self.stats.unready or 0) + 1 end
        if record.armor_serial == armor_serial then self:_drop_armor(record) end
        return true
    end
    local batch, err
    if record.spec and not record.handle then
        local revoked, failure = self.adapter:retire(record.spec)
        if not revoked then self:_error("revoke", failure, record); return end
        record.spec = nil
    end
    if not record.spec then
        record.spec, batch = self.adapter:prepare(record.entry, self.generation)
        if not record.spec then
            record.pending, record.state = true, "prepare_pending"
            self:_route_settings(record, index)
            self:_error("prepare", batch, record)
            return
        end
        local before_accept = self.manager.count
        record.handle, err = self.manager:accept(record.spec)
        if not record.handle then
            if self.manager.count > before_accept then self.orphan_cleanup = true end
            self:_error("accept", err, record)
            local retired, failure = self.adapter:retire(record.spec)
            if retired then record.spec = nil else self:_error("revoke", failure, record) end
            record.pending, record.state = true, "accept_pending"
            self:_route_settings(record, index)
            return
        end
    else
        local reusable = record.rejected == 0 or (event == "material_setup" and record.partial_refresh)
        if source_id and not record.pending and reusable
            and not self.armor_queue[record] and not self.deferred_queue[record]
            and record.event_serial == event_serial and same_routes(record, index) then
            batch = self.adapter:refresh(record.spec, event, source_id)
            if record.event_serial ~= event_serial or record.armor_serial ~= armor_serial
                or self.armor_queue[record] or self.deferred_queue[record] then batch = nil end
            if batch then
                self.stats.refreshes = (self.stats.refreshes or 0) + 1
                if batch.partial_refresh then
                    self.stats.partial_refreshes = (self.stats.partial_refreshes or 0) + 1
                end
            else self.stats.refresh_fallbacks = (self.stats.refresh_fallbacks or 0) + 1 end
        end
        if not record.active or record.generation ~= self.generation or record.entry.disposed then return end
        if not batch then batch, err = self.adapter:collect(record.spec) end
        if not batch then
            record.pending, record.state = true, "collect_pending"
            self:_route_settings(record, index)
            self:_error("collect", err, record)
            return
        end
    end
    if not record.active or record.generation ~= self.generation then return end
    local protected, proof_error = self.manager:protect(record.handle, batch.protected)
    if not protected then self:_error("protect", proof_error, record); return end
    if proof_error then
        record.owner_revalidations = (record.owner_revalidations or 0) + 1
        record.last_owner_proof_error, record.error = proof_error, nil
    end
    if not batch.refreshed then
        local routed, route_error = pcall(self._route_settings, self, record, index)
        if not routed then self:_error("route", route_error, record) end
    end
    record.pending, record.rejected, record.target_count = false, #batch.rejected, #batch.targets
    record.rejected_details = batch.rejected
    record.partial_refresh = batch.partial_refresh == true
    record.state = #batch.targets == 0 and "active_no_targets" or "active"
    self.stats.rejected = self.stats.rejected + #batch.rejected
    for _, claim in ipairs(batch.targets) do
        if not record.active or record.generation ~= self.generation then return end
        local previous = record.revisions[claim.key]
        local kind = previous and previous ~= claim.revision and "recreated" or event
        if kind == "creator_step" or kind == "region_registered" or kind == "accessory_started" then kind = "ready" end
        -- A failed probe can still register this authenticated claim in the policy.
        record.revisions[claim.key] = claim.revision
        local receipt, reason = self.manager:event(record.handle, kind, claim)
        if receipt then
            if receipt.status == "pending" then record.pending = true; self.stats.pending = self.stats.pending + 1 end
        else self:_error("material", reason, record) end
    end
    -- Reuse the armor completion events. The existing deferred queue also
    -- covers materials that become ready after the creator's terminal event.
    local skin_serial = armor_serial or 0
    if record.skin_tint and (record.skin_serial ~= skin_serial or record.skin_retries) then
        local retries = record.skin_serial == skin_serial and (record.skin_retries or 0) or 0
        record.skin_serial, record.skin_retries = skin_serial, nil
        local ok, writes, waiting, material_error = pcall(self.skin.apply, self.skin,
            record.entry, record.skin_tint, index.armors, function()
                return record.active and record.generation == self.generation and not record.entry.disposed
                    and self.native:owns_input(record.entry.info, record.entry.replacement)
            end)
        if ok then
            record.skin_writes = (record.skin_writes or 0) + writes
            if material_error then self:_error("skin_material", material_error, record) end
            if waiting and retries < 2 then
                record.skin_retries = retries + 1
                record.retry_due = self.clock() + 1
                self:_defer(record)
                return false
            end
        else self:_error("skin_tint", writes, record) end
    end
    if record.head_adaptation then
        if not record.head_backend_ready then
            -- 只有挂骨未完成时，沿用一秒重试，避免同一回调末尾立即重读整套装备。
            -- 新通知、材料未就绪及原有队列仍走原路径；挂骨完成会立即清除等待。
            local wait_only = not record.pending and record.rejected == 0 and not record.error
                and not self.armor_queue[record] and not self.deferred_queue[record]
            record.pending, record.head_status, record.head_reason = true, "pending", "waiting_for_bone_completion"
            self:_defer(record)
            if wait_only and self.deferred_pending <= MAX_DRAIN then
                local due = self.clock() + 1.0
                if record.active and not record.forward_stopped and not record.entry.disposed
                    and not record.entry.inflight and record.generation == self.generation and not self.pending_scene
                    and self.deferred_queue[record] and not record.head_backend_ready
                    and record.event_serial == event_serial and record.armor_serial == armor_serial then
                    record.retry_due = due
                end
            end
            return false
        end
        local ok, ready, reason, receipt = pcall(self.head.apply, self.head,
            record.entry, index.armors, function()
                return record.active and record.generation == self.generation and not record.entry.disposed
                    and self.native:owns_input(record.entry.info, record.entry.replacement)
            end)
        record.head_status, record.head_reason, record.head_receipt = ok and (ready and "ready" or "pending") or "failed",
            ok and reason or tostring(ready), receipt
        if not ok then self:_error("head_adaptation", ready, record) end
        if not ok or ready ~= true then
            record.pending = true
            self:_defer(record)
            return false
        end
    end
    -- A later native event may already have collected the same completed cohort.
    -- Preserve a reentrant new notification instead of clearing its work.
    if record.armor_serial == armor_serial then self:_drop_armor(record) end
    return true
end

function Runtime:_cleanup(collect_orphans)
    if self.pending_scene then
        local generation = self.pending_scene
        self.pending_scene = nil
        local ok, err = self.manager:scene(generation)
        if not ok then
            self:_error("scene_cleanup", err)
            return false, err
        end
        self.orphan_cleanup = false
        for record in pairs(self.retiring) do
            record.handle = nil
            self.retiring[record], self.by_entry[record.entry] = nil, nil
        end
    end
    -- A failed accept may retain a private policy entry without returning a handle.
    -- Keep the originating Driver leases until an explicit cleanup proves it released.
    if self.orphan_cleanup then
        if not collect_orphans then return false, "visibility failed-accept leases retained" end
        local ok, err = self.manager:collect()
        if not ok then self:_error("accept_cleanup", err); return false, err end
        self.orphan_cleanup = false
    end
    if next(self.retiring) == nil then return true, "" end
    local failures, pending = {}, {}
    for record in pairs(self.retiring) do pending[#pending + 1] = record end
    for _, record in ipairs(pending) do
        local ok, err = true, nil
        if record.handle then ok, err = self.manager:destroy(record.handle) end
        if ok then
            record.handle = nil
            self.retiring[record], self.by_entry[record.entry] = nil, nil
        else self:_error("release", err, record); failures[#failures + 1] = message(err) end
    end
    return #failures == 0, table.concat(failures, "; ")
end

-- 在真正的加载阶段合并同一演员的部件通知。创建器和 SKS 所有者的登记仍然同步，
-- 只把整身的显隐重读交给现有工作队列。队列使用原记录，不保留部件或 native 参数。
function Runtime:_loading_index(record)
    local index = self:_index_owner(record)
    if not record.active or record.generation ~= self.generation or record.entry.disposed then return end
    remember_sks_face(self, record, index.sks_face_creator, index.sks_face_object)
    self:_route_settings(record, index)
end

function Runtime:waiting_for_parts()
    return self.loading_parts and next(self.loading_parts)
end

function Runtime:_event(record, event, source_id)
    if record.forward_stopped then return true end
    if self.busy then self:_defer(record, event); return true end
    if self:_loading_owner(record) then
        -- 同一角色在加载中已排好完整核对。已登记的部件再次通知时只更新队列，
        -- 创建器变更、首次通知和不明归属仍立即重建映射。出队再按当前对象核对。
        local routed = self.loading_parts and self.loading_parts[record] and self.deferred_queue[record]
            and source_id ~= nil and ((event == "material_setup" and self.settings[source_id] == record)
                or (event == "region_registered" and self.regions[source_id] == record)
                or (event == "accessory_started" and self.accessories[source_id] == record))
        if not routed then
            self.busy, self.processing = true, record
            routed = pcall(self._loading_index, self, record)
            self.busy, self.processing = false, nil
        end
        if self.pending_scene or not record.active or record.generation ~= self.generation
            or record.entry.disposed or record.forward_stopped then
            self:_cleanup()
            return true
        end
        if routed then
            self.loading_parts = self.loading_parts or {}
            if self.loading_parts[record] then self.stats.part_merges = (self.stats.part_merges or 0) + 1 end
            self.stats.part_events = (self.stats.part_events or 0) + 1
            self.loading_parts[record], record.retry_due = true, nil
            self:_defer(record, event)
            self:_cleanup()
            return true
        end
    end
    self:_run(record, event, nil, source_id)
    if self.deferred_pending == 0 then return true end
    local work, now = {}, nil
    if self.deferred_pending > 0 then now = self.clock() end
    for current in pairs(self.deferred_queue) do
        if #work >= MAX_DRAIN then break end
        if not (self.loading_parts and self.loading_parts[current])
            and (not current.retry_due or now >= current.retry_due) then work[#work + 1] = current end
    end
    for _, current in ipairs(work) do
        if self.deferred_queue[current] and current.active and not current.forward_stopped
            and current.generation == self.generation and not current.entry.disposed then
            self:_run(current, current.queued or "ready", now)
        else self:_drop_deferred(current) end
    end
    return true
end

function Runtime:accepted(entry)
    local record = self.by_entry[entry]
    if record and record.forward_stopped then return true end
    if self.closed or not entry.info or not entry.info.input_event or entry.info.accept_field ~= "_VisualSetting"
        or entry.inflight or entry.disposed or entry.info.generation ~= self.generation then return true end
    if not self.sdk.is_managed_object(entry.info.owner)
        or not entry.info.owner:get_type_definition():is_a(self.controller_type) then return true end
    if not record then
        local total = 0; for _ in pairs(self.by_entry) do total = total + 1 end
        assert(total < MAX_OWNERS, "visibility owner/cleanup route capacity")
        local info = entry.info
        local object_id = self.api.identity(info.object)
        assert(not self.owners[object_id], "visibility owner route alias")
        record = { entry = entry, key = entry.key, object_id = object_id, generation = self.generation,
            active = true, settings = {}, creators = {}, regions = {}, accessories = {}, ready_creators = {}, revisions = {}, pending = true }
        if self.skin then
            local ok, tint = pcall(self.skin.reference, entry)
            if ok then record.skin_tint = tint
            else self:_error("skin_reference", tint, record) end
        end
        if self.head then record.head_adaptation = self.head.reference(entry) == true end
        self.by_entry[entry], self.owners[object_id] = record, record
        self.count, self.stats.accepted = self.count + 1, self.stats.accepted + 1
        self.forward_count = self.forward_count + 1
    end
    return self:_event(record, "created")
end

function Runtime:backend_ready(token)
    local record = self.owners[token.actor]
    if not record or not record.active or record.forward_stopped or record.entry.disposed
        or record.generation ~= self.generation or record.key ~= token.owner
        or self.api.identity(record.entry.replacement) ~= token.input then
        return nil, "visibility_owner_changed"
    end
    if record.head_adaptation and not record.head_backend_ready then
        record.head_backend_ready, record.pending, record.retry_due = true, true, nil
        -- 挂骨完成后仍由现有的部件就绪事件核对原生配件，保留原来的所有权检查。
        self:_defer(record, "ready")
    end
    return true
end

function Runtime:reload_status(token)
    if self.closed then return nil, "visibility_unavailable" end
    local record = self.owners[token.actor]
    if not record or not record.active or record.forward_stopped or record.entry.disposed then
        return nil, "visibility_owner_missing"
    end
    if record.generation ~= self.generation or record.key ~= token.owner
        or self.api.identity(record.entry.replacement) ~= token.input then
        return nil, "visibility_owner_changed"
    end
    if record.state == "rejected" then return nil, "visibility_rejected" end
    if record.pending or record.queued or self.armor_queue[record] or self.deferred_queue[record]
        or self.processing == record then return false, "visibility_pending" end
    return true
end

function Runtime:capture(event, pointer, region_pointer)
    if self.closed or self.forward_count == 0 then return nil end
    if event == "hair_root_registered" then
        local root_id = self.sdk.to_int64(pointer)
        local record = self.hair_roots[root_id]
        if not record or not record.active or record.forward_stopped then return nil end
        local region_id = self.sdk.to_int64(region_pointer)
        if math.type(region_id) ~= "integer" or region_id <= 0 then return nil end
        -- Known regions already wake through their own register() post hook.
        if self.regions[string.format("%x", region_id)] == record
            or not self.adapter:is_hair_region(self.sdk.to_managed_object(region_pointer)) then return nil end
        return { record = record, generation = self.generation, event = event, root_id = root_id }
    end
    local record, created_id, source_id
    if event == "material_setup" or event == "creator_step" or event == "region_registered" or event == "accessory_started" then
        local address = self.sdk.to_int64(pointer)
        if math.type(address) ~= "integer" or address <= 0 then return nil end
        -- A closure inside the original creating() can register this creator.
        -- Preserve only scalars, including for unrelated creators; no managed conversion/token allocation.
        if event == "creator_step" then return address, self.generation end
        local key = string.format("%x", address)
        source_id = key
        if event == "region_registered" then record = self.regions[key]
        elseif event == "accessory_started" then record = self.accessories[key]
        else record = self.settings[key] end
    elseif event == "created" then
        local closure = self.sdk.to_managed_object(pointer)
        if not closure or not closure:get_type_definition():is_a(self.closure_type) then return nil end
        local owner = self.owner_field:get_data(closure)
        if not owner then return nil end
        record = self.owners[self.api.identity(owner)]
        if not record then return nil end
        local creator = self.creator_field:get_data(closure)
        if not creator or not creator:get_type_definition():is_a(self.creator_type)
            or self.api.identity(self.creator_input:get_data(creator)) ~= self.api.identity(record.entry.replacement) then return nil end
        created_id = tonumber(self.api.identity(creator), 16)
    end
    if not record or not record.active or record.forward_stopped or record.generation ~= self.generation then return nil end
    return { record = record, generation = self.generation, event = event, creator_id = created_id, source_id = source_id }
end

function Runtime:complete(token, generation, terminal, raw_creator_result)
    if not token or self.closed then return true end
    local record, event
    if type(token) == "number" then
        if generation ~= self.generation then return true end
        record, event = self.creators[token], "creator_step"
        if not record or not record.active or record.forward_stopped then return true end
        -- 大量非接管对象共用此回调。保留等待周期和取消判定，仅延后读取返回值。
        if raw_creator_result then terminal = self.sdk.to_int64(terminal) == 0 end
        if terminal ~= true then
            if record.ready_creators[token] and type(record.creators[token]) == "number" then
                self.stats.armor_wait_cycles = self.stats.armor_wait_cycles + 1
            end
            record.ready_creators[token] = nil
            return true
        end
        if record.ready_creators[token] then return true end
        -- The executing creator is known, but false also covers cancellation.
        local creator = self.sdk.to_managed_object(self.sdk.to_ptr(token))
        if not creator or not creator:get_type_definition():is_a(self.creator_type)
            or self.creator_ready:call(creator) ~= true then return true end
        if not record.active or self.generation ~= generation or record.entry.disposed then return true end
        if self.api.identity(self.creator_input:get_data(creator)) ~= self.api.identity(record.entry.replacement) then return true end
        if not record.active or self.generation ~= generation or record.entry.disposed then return true end
        record.ready_creators[token] = true
        if type(record.creators[token]) == "number" then
            self.stats.armor_ready = self.stats.armor_ready + 1
            self.stats.last_armor_ready = { key = record.key, generation = generation,
                slot = record.creators[token], creator = string.format("%x", token) }
            return self:_queue_armor(record)
        end
    else
        if token.generation ~= self.generation then return true end
        record, event = token.record, token.event
        if not record or record.forward_stopped then return true end
        if event == "hair_root_registered" then
            -- Drain after the outer registration finishes updating the part's back-reference.
            if terminal and record.active and self.hair_roots[token.root_id] == record then
                self:_mark_loading_ready(record)
                self:_defer(record, "ready")
            end
            return true
        end
        if event == "created" and token.creator_id and record.active then
            record.ready_creators[token.creator_id] = nil
            -- Armor creation is not readiness; its existing terminal notification coalesces the cohort.
            if type(record.creators[token.creator_id]) == "number" then
                self.stats.armor_created_deferred = (self.stats.armor_created_deferred or 0) + 1
                return true
            end
        end
    end
    if not record or not record.active then return true end
    return self:_event(record, event, type(token) == "table" and token.source_id or nil)
end

function Runtime:restore(entry)
    if not self.restore_enabled or self.closed then return false, "visibility restoration unavailable" end
    if self.busy or self.manager.busy then return false, "visibility_restore_busy" end
    local record = self.by_entry[entry]
    if not record or not record.active or record.generation ~= self.generation or entry.disposed then
        return false, "visibility original journal unavailable"
    end
    local generation, handle, spec = self.generation, record.handle, record.spec
    local function current()
        return not self.closed and self.by_entry[entry] == record and record.active
            and self.generation == generation and record.generation == generation and not entry.disposed
            and record.handle == handle and record.spec == spec
    end
    if not record.forward_stopped then self.forward_count = self.forward_count - 1 end
    record.forward_stopped, record.queued, record.pending = true, nil, false
    self:_drop_armor(record)
    self:_drop_deferred(record)
    self:_unroute(record)
    self.busy = true
    local called, receipt, reason
    if handle then
        called, receipt, reason = pcall(function()
            if spec then
                -- Refresh ownership fences only; the original journals and claims stay unchanged.
                local batch, failure = self.adapter:collect(spec)
                if not current() then return nil, "visibility restoration retired" end
                if not batch then return nil, failure end
                local protected, err = self.manager:protect(handle, batch.protected)
                if not current() then return nil, "visibility restoration retired" end
                if not protected then return nil, err end
            end
            return self.manager:restore(handle)
        end)
    else
        -- No handle means no policy event could have written materials. Do not
        -- manufacture a baseline or acquire an old certificate during clearing.
        called, receipt = true, { status = "restored", owned_materials_restored = true, no_owned_writes = true }
    end
    self.busy = false
    self:_cleanup(true)
    if not current() then
        return false, "visibility restoration retired"
    end
    if not called or not receipt or receipt.owned_materials_restored ~= true then
        record.state, record.restore_error = "restore_failed", message(called and reason or receipt)
        self:_error("restore", record.restore_error, record)
        return false, record.restore_error
    end
    record.state, record.restore_error, record.restoration = "restored", nil, receipt
    return true, receipt
end

function Runtime:retire(entry)
    local record = self.by_entry[entry]
    if not record then return true end
    self:_drop_armor(record)
    self:_drop_deferred(record)
    if record.active then
        record.active = false; self.count = self.count - 1
        if not record.forward_stopped then self.forward_count = self.forward_count - 1 end
    end
    record.queued = nil
    self:_unroute(record)
    if record.spec then
        local ok, err = self.adapter:retire(record.spec)
        if not ok then self:_error("revoke", err, record); return false, err end
        record.spec = nil
    end
    self.retiring[record] = true
    if self.busy then
        if record.handle and self.manager.busy then self.manager:destroy(record.handle) end
        return false, "visibility retirement deferred until event completes"
    end
    self:_cleanup(true)
    if self.by_entry[entry] then return false, "visibility cleanup retains leases" end
    return true
end

function Runtime:sks_face_revision()
    return self.sks_revision or 0
end

-- 只由 SKS 现有重扫调用。复核已登记的原生 Face；退出后不保留实例对象。
function Runtime:sks_faces()
    local faces, seen = {}, {}
    if self.closed then return faces end
    local generation = self.generation
    for _, record in pairs(self.owners) do
        local face_id, creator_id = record.sks_face_object, record.sks_face_creator
        if face_id and record.active and not record.forward_stopped
            and record.generation == generation and not record.entry.disposed and not record.entry.inflight then
            local ok, transform = pcall(function()
                local entry, face_field = record.entry, self.owner_creators[1]
                local info = entry.info
                if info.generation ~= generation or info.route == "event"
                    or not self.native:owns_input(info, entry.replacement) then return end
                local creator = face_field:get_data(info.owner)
                if not creator or tonumber(self.api.identity(creator), 16) ~= creator_id
                    or self.api.identity(self.creator_input:get_data(creator)) ~= self.api.identity(entry.replacement)
                    or self.creator_ready:call(creator) ~= true then return end
                local face = self.creator_object:get_data(creator)
                if not face or self.api.identity(face) ~= face_id
                    or self.go_valid:call(face) ~= true then return end
                local v = self.adapter.transform:call(face)
                local parent = v and self.adapter.parent:call(v)
                if not parent or self.api.identity(self.adapter.comp_go:call(v)) ~= face_id
                    or self.api.identity(self.adapter.comp_go:call(parent)) ~= record.object_id then return end
                if self.api.identity(face_field:get_data(info.owner)) ~= self.api.identity(creator)
                    or self.api.identity(self.creator_object:get_data(creator)) ~= face_id then return end
                return v
            end)
            if ok and transform and self.generation == generation and record.active
                and record.sks_face_object == face_id and record.sks_face_creator == creator_id
                and self.owners[record.object_id] == record and not seen[face_id] then
                faces[#faces+1], seen[face_id] = transform, true
            end
        end
    end
    if self.generation ~= generation or self.closed then return {} end
    return faces
end

function Runtime:scene(generation)
    assert(generation >= self.generation, "visibility generation cannot regress")
    if generation == self.generation then return true end
    self.generation, self.owners, self.settings, self.creators, self.regions, self.count, self.setting_count = generation, {}, {}, {}, {}, 0, 0
    self.forward_count = 0
    self.armor_queue, self.armor_pending = {}, 0
    self.deferred_queue, self.deferred_pending, self.loading_parts = {}, 0, nil
    self.accessories, self.hair_roots = {}, {}
    for _, record in pairs(self.by_entry) do
        remember_sks_face(self, record)
        record.active, record.spec, record.queued, record.settings, record.creators, record.regions = false, nil, nil, {}, {}, {}
        record.accessories = {}
        record.route_objects, record.hair_root = nil, nil
        self.retiring[record] = true
    end
    local ok, err = self.adapter:scene(generation)
    if not ok then self:_error("scene_revoke", err); return false, err end
    if self.busy then
        self.pending_scene = generation
        -- Cancel an active policy write, but defer all cleanup until borrowed reads return.
        if self.manager.busy then self.manager:scene(generation) end
        return false, "visibility scene deferred until event completes"
    end
    local cleaned, failure = self.manager:scene(generation)
    if not cleaned then
        self:_error("scene_cleanup", failure)
        return false, failure
    end
    self.orphan_cleanup = false
    for record in pairs(self.retiring) do
        record.handle = nil
        self.retiring[record], self.by_entry[record.entry] = nil, nil
    end
    return true
end

function Runtime:close()
    if self.closed then return true end
    self.closed = true
    return self:scene(self.generation + 1)
end

function Runtime:snapshot(full)
    local rows, cleanup, regions, accessories = {}, 0, 0, 0
    for _ in pairs(self.regions) do regions = regions + 1 end
    for _ in pairs(self.accessories) do accessories = accessories + 1 end
    for record in pairs(self.retiring) do cleanup = cleanup + 1 end
    for _, record in pairs(self.by_entry) do
        if record.active then
            local rejected = {}
            for i, item in ipairs(record.rejected_details or {}) do
                if not full and i > 6 then break end
                rejected[#rejected + 1] = { key = item.key, role = item.role, reason = item.reason }
            end
            local row = { key = record.key, generation = record.generation,
                pending = record.pending, state = record.state, targets = record.target_count,
                error = record.error, rejected = record.rejected, rejected_details = rejected }
            if record.head_adaptation then
                row.head = {status = record.head_status, reason = record.head_reason, receipt = record.head_receipt}
            end
            if full then
                row.owner_revalidations = record.owner_revalidations
                row.last_owner_proof_error = record.last_owner_proof_error
                row.skin_writes = record.skin_writes
            end
            rows[#rows + 1] = row
        end
    end
    table.sort(rows, function(a, b) return a.key < b.key end)
    local errors = {}; for i, err in ipairs(self.errors) do errors[i] = { stage = err.stage, message = err.message,
        key = err.key, generation = err.generation } end
    local manager = self.manager:diagnostics()
    -- Live status keeps counters and current failures; full reports retain event history.
    if not full then manager.history = nil end
    local stats = {}
    for key, value in pairs(self.stats) do
        if type(value) == "table" then
            stats[key] = {}; for field, scalar in pairs(value) do stats[key][field] = scalar end
        else stats[key] = value end
    end
    return { installed = self.installed, closed = self.closed, generation = self.generation, stats = stats,
        armor_pending = self.armor_pending,
        deferred_pending = self.deferred_pending,
        background_per_frame = self.work_limit or MAX_DRAIN,
        owners = rows, owner_count = self.count, setting_count = self.setting_count, region_count = regions,
        accessory_count = accessories,
        cleanup_pending = math.max(cleanup, manager.entries - self.count), manager = manager, errors = errors }
end

return Runtime
