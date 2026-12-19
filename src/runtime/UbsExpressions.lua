-- UBS owns continuous joint transfer when its native actor and receiver are
-- available. WMP keeps the instance admission, policy, and SKS ownership.
local prefix = "WildsMakeoverProject."
local Native = require(prefix .. "NpcExpressionNative")
local Receiver = require(prefix .. "NpcFaceReceiver")
local Reader = require(prefix .. "NpcReader")
local HunterGate = require(prefix .. "UbsHunterFaceGate")
local Module = {}
local PARTS = {3471977595, 2156620752, 639293466, 1274174449}
local MAGIC, REFRESH = 0x48434231, 0.25

local function instance_address(object)
    return object and math.tointeger(object:get_address())
end

local function read_config(env)
    local ok, config = pcall(env.json.load_file, "BoneSystem.json")
    config = ok and type(config) == "table" and config or {}
    return function(data, key)
        if data[key] ~= nil then return data[key] end
        return config[key]
    end
end

local function joints(object)
    local transform = object:call("get_Transform")
    local array = transform and transform:call("get_Joints")
    return array and array:get_elements()
end

local function joint_names(root, face)
    local own, names = {}, {}
    local main, source = joints(root), joints(face)
    if not main or not source then return end
    for _, joint in ipairs(main) do
        local name = joint:call("get_Name")
        if name then own[name] = true end
    end
    for _, joint in ipairs(source) do
        local name = joint:call("get_Name")
        if type(name) == "string" and not own[name] then names[#names + 1] = name end
    end
    if #names > 0 then return names end
end

function Module.new(env, provider, on_scan)
    local settings = env.WMPNpcPerformance or {}
    local config = read_config(env)
    local reader = { sdk = env.sdk }
    local native = Native.new(env.sdk, config, Receiver, function() return Reader.origin(reader) end, true)
    local address = native.address or instance_address
    local hunter = HunterGate.new(env, on_scan)
    local records, copies, retiring = {}, {}, {}
    local bindings = env.WMPStaticSession and env.WMPStaticSession.bindings
    local verify = bindings and bindings.wmp_npc_face_validate
    local copy = bindings and bindings.wmp_npc_face_copy
    local query = hunter.query
    local clock = env.os and env.os.clock or os.clock
    local stats = { npc_registered = 0, npc_bound = 0, npc_copies = 0, denied = 0, faults = 0,
        native_binds = 0, native_clears = 0, native_declined = 0, native_clear_faults = 0 }
    local self, instance_enabled = {}, true
    local dirty, reviewed_at, revision, roster = true

    local function clear_native(record)
        if not record.bound then return true end
        if not hunter.clear_npc(record.bound, record.context.life) then
            stats.native_clear_faults = stats.native_clear_faults + 1
            return false
        end
        record.bound = nil
        record.attempted = nil
        stats.native_clears = stats.native_clears + 1
        return true
    end

    local function retire(life)
        local record = records[life]
        records[life], copies[life] = nil, nil
        if record and not clear_native(record) then retiring[life] = record end
    end

    function self.set_instance_enabled(value)
        instance_enabled, dirty = value == true, true
    end

    function self.configure(value)
        settings, dirty = value, true
        native.expression_policy:configure(value, value.enabled ~= false)
        return true, "applied_without_reload"
    end
    self.configure(settings)

    function self.bind(root, data, context)
        if not instance_enabled or not verify or not copy or data.Enable == false or records[context.life] then return end
        local explicit = config(data, "BindFace") == true
        local fallback = not data.ubs_selected and not explicit and not context.event and settings.disable_npc_sks == true
            and config({}, "BindFace") == true and native.allow_fallback(root)
        if not explicit and not fallback then return end
        local life = context.life
        local record = { context = context, data = data, fallback = fallback, next_probe = 0 }
        local unsubscribe = context.subscribe_retirement(function() retire(life) end)
        if not unsubscribe then return end
        record.unsubscribe = unsubscribe
        records[life], copies[life], dirty = record, record, true
        stats.npc_registered = stats.npc_registered + 1
        return true
    end

    -- Older adapters only expose snapshot resolution. Pass that snapshot back to
    -- its own identity reader. The current adapter needs no shared scratch state.
    local function parts(scope, validating)
        if type(native.face_identity_parts) == "function" and type(scope.resolve_parts) == "function" then
            local face, part, hash, edit, driver, life = scope.resolve_parts(validating)
            return face, part, hash, nil, edit, driver, life
        end
        local value = scope.resolve(false, validating)
        if value then
            return value.face, value.part, value.bind_hash, value, value.edit_root, value.receiver, value.life
        end
    end

    local function identity(face, part, snapshot)
        if snapshot then return native.face_identity(snapshot) end
        return native.face_identity_parts(face, part)
    end

    local function npc_write(fn, face, part, hash, edit, driver, life)
        return fn(MAGIC, address(edit), address(driver), address(face), address(part), hash, life, "", 0)
    end

    local function current(record, root, now)
        if record.scope then
            local face, part, hash, snapshot, edit, driver, life = parts(record.scope, false)
            if face then return face, part, hash, snapshot, edit, driver, life end
            record.scope = nil
        end
        if now < record.next_probe then return end
        record.next_probe = now + REFRESH
        local selected = native.select_receiver(root, record.data)
        local hash = PARTS[selected]
        if not hash then return end
        local part, driver = hunter.part_driver(root, hash)
        local driver_address = address(driver)
        if not part or not driver_address then return end
        local scope = native.create_scope(root, { BindPart = selected }, driver_address, record.context)
        if not scope then return end
        local face, target, bind_hash, snapshot, edit, receiver, life = parts(scope, true)
        if not face or npc_write(verify, face, target, bind_hash, edit, receiver, life) ~= 1 then return end
        record.scope = scope
        stats.npc_bound = stats.npc_bound + 1
        return face, target, bind_hash, snapshot, edit, receiver, life
    end

    local function permitted_root(record)
        if not instance_enabled or settings.enabled == false then return end
        local context = record.context
        local resolve = context.resolve
        local root, checked = resolve(false)
        if not root then return end
        local id = resolve == context.checked_resolver and checked
        if hunter.bound_to(id or address(root), context.life) then return end
        if record.fallback and (not settings.disable_npc_sks
            or native.expression_policy:is_priority_npc(root)) then return end
        if native.expression_policy:allow_expression(root) ~= false then return root, id end
    end

    -- Returns true only when this lifetime still needs WMP's local copier.
    local function review(record, now, scan_revision)
        local root, id = permitted_root(record)
        if not root then
            clear_native(record)
            return false
        end

        local actor = hunter.npc_actor(id or address(root))
        if not actor then return clear_native(record) end
        local scope, previous = record.scope, record.recipe
        if record.bound and previous and previous.actor == actor and scope and scope.review
            and scope.bind_hash == previous.hash
            and scope.review(record.context.life, scope.receiver_id, previous.source, previous.mesh) then
            -- 即使外观没换，SKS 也可能刚取得同一部件的写入权。
            if query and query(previous.source, previous.mesh) == true then
                clear_native(record)
                return false
            end
            if hunter.owns_npc(record.bound, record.context.life) then return false end
            record.bound, record.attempted = nil, nil
        end
        local face, part, hash, snapshot = current(record, root, now)
        if not face then return clear_native(record) end
        local source, mesh = identity(face, part, snapshot)
        if not source or not mesh then return clear_native(record) end
        local recipe = record.recipe
        if not recipe or recipe.actor ~= actor or recipe.source ~= source or recipe.mesh ~= mesh
            or recipe.hash ~= hash then
            if not clear_native(record) then return false end
            recipe = {actor = actor, source = source, mesh = mesh, hash = hash}
            record.recipe, record.attempted = recipe, nil
        end
        if query and query(source, mesh) == true then
            clear_native(record)
            return false
        end
        if record.bound then
            if hunter.owns_npc(record.bound, record.context.life) then return false end
            record.bound, record.attempted = nil, nil
        end
        if recipe.unsupported or record.attempted == scan_revision then return true end
        record.attempted = scan_revision
        if not recipe.names then recipe.names = joint_names(root, face) end
        if not recipe.names then return true end

        local ok, count = pcall(hunter.bind_npc, actor, record.context.life, recipe.hash, recipe.names,
            address(part))
        if not ok then
            -- An interrupted registration may have installed its native table.
            record.bound = actor
            stats.faults = stats.faults + 1
            return clear_native(record)
        end
        if type(count) == "number" and count > 0 then
            record.bound = actor
            stats.native_binds = stats.native_binds + 1
            if record.context.event then stats.event_native_binds = (stats.event_native_binds or 0) + 1 end
            return false
        end
        recipe.unsupported = count == 0
        stats.native_declined = stats.native_declined + 1
        return true
    end

    local function update_copy(record, now)
        local root = permitted_root(record)
        if not root then return end
        local face, part, hash, snapshot, edit, driver, life = current(record, root, now)
        if not face then return end
        if query then
            local source, mesh = identity(face, part, snapshot)
            if source and mesh and query(source, mesh) == true then
                stats.denied = stats.denied + 1
                return
            end
        end
        local count = npc_write(copy, face, part, hash, edit, driver, life)
        if type(count) == "number" and count >= 0 then stats.npc_copies = stats.npc_copies + 1
        else record.scope = nil end
    end

    function self.arbitrate()
        local active = provider()
        if not active then return false end
        hunter.install(active)
        hunter.update()
        return true
    end

    function self.update()
        if not self.arbitrate() or not next(records) and not next(retiring) then return end
        local now = clock()
        local owner_revision = query and query()
        local scan_revision = hunter.scan_revision()
        if dirty or revision ~= owner_revision or roster ~= scan_revision
            or now < reviewed_at or now - reviewed_at >= REFRESH then
            dirty, reviewed_at, revision, roster = false, now, owner_revision, scan_revision
            for life, record in pairs(retiring) do
                if clear_native(record) then retiring[life] = nil end
            end
            for life, record in pairs(records) do
                local ok, fallback = pcall(review, record, now, scan_revision)
                if not ok then
                    stats.faults = stats.faults + 1
                    fallback = clear_native(record)
                end
                if records[life] == record then
                    copies[life] = fallback and record or nil
                elseif not clear_native(record) then
                    retiring[life] = record
                end
            end
        end
        for life, record in pairs(copies) do
            local ok = pcall(update_copy, record, now)
            if not ok then
                record.unsubscribe()
                retire(life)
                stats.faults = stats.faults + 1
            end
        end
    end

    function self.allow_result_face(owner, face, part)
        if hunter.writes_receiver(address(owner), address(part)) then return false end
        if not query then return true end
        local source, mesh = native.face_identity({face = face, part = part})
        return not (source and mesh and query(source, mesh) == true)
    end

    function self.snapshot()
        local view = hunter.snapshot()
        for key, count in pairs(stats) do view[key] = count end
        return view
    end

    function self.close()
        for life, record in pairs(records) do
            record.unsubscribe()
            retire(life)
        end
        for _, record in pairs(retiring) do clear_native(record) end
        hunter.close()
    end

    hunter.install(provider())
    return self
end

return Module
