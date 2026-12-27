-- Controls the existing stock post callback. Never copies a pose from Lua.
local Module = {}
local MAGIC, REFRESH = 0x48434231, 0.25
local STOCK_LIFE_BASE, STOCK_LIMIT = 0x4000000000000000, 128
Module.MAGIC = MAGIC
Module.ops = { probe = 0, attach = 1, allow = 2, detach = 3, close = 4, snapshot = 5 }
Module.counters = { 'recordCount', 'intercepts', 'forwarded', 'culled', 'conflicts', 'restored', 'forgotten' }
local function finite(n)
    return type(n) == 'number' and n == n and math.abs(n) < math.huge
end
local function xyz(v)
    if v and finite(v.x) and finite(v.y) and finite(v.z) then return v.x, v.y, v.z end
end
local function integer(n)
    return type(n) == 'number' and math.tointeger(n)
end
local function succeeded(value) return value == true or value == 1 end

function Module.adapter(fn)
    local function control(op, receiver, life, value)
        return fn(MAGIC, op, receiver or 0, life or 0, value or 0, 0, 0, '', 0)
    end
    if control(0) ~= 1 then return nil, 'stock gate capability unavailable' end
    return {
        attach = function(receiver, life, allowed) return control(1, receiver, life, allowed and 1 or 0) end,
        set_allowed = function(receiver, life, allowed) return control(2, receiver, life, allowed and 1 or 0) end,
        detach = function(receiver, life) return control(3, receiver, life) end,
        forget_retired = function(receiver, life) return control(6, receiver, life) end,
        close = function() return control(4) end,
        snapshot = function()
            local result = {}
            for id, name in ipairs(Module.counters) do result[name] = control(5, id - 1) end
            return result
        end,
    }
end
local function load_native(bindings)
    local fn = bindings and bindings.wmp_npc_face_gate_control
    if type(fn) ~= 'function' then return nil, 'stock gate capability unavailable' end
    return Module.adapter(fn)
end

function Module.new(private, options)
    private, options = private or {}, options or {}
    local bindings = private.WMPStaticSession and private.WMPStaticSession.bindings
    local query_owners = options.sks_owners
    if query_owners == nil and type(options.face_identity) == 'function' and bindings
        and type(bindings.wmp_bone_query_face_owners) == 'function' then
        query_owners = bindings.wmp_bone_query_face_owners
    end
    local ownership_revision, shape_count = nil, 0
    local stock, stock_count, stock_owned, stock_sequence = {}, 0, 0, 0
    local stock_dirty = false
    local native, unavailable = options.native
    if native == nil then
        local ok, value, message = pcall(load_native, bindings)
        if ok then native, unavailable = value, message else unavailable = value end
    end
    local available = type(native) == 'table'
    for _, name in ipairs({'attach', 'set_allowed', 'detach', 'close', 'snapshot'}) do
        available = available and type(native[name]) == 'function'
    end
    local records, special, cleanup, failures = {}, {}, {}, {}
    local count, special_count, cleanup_count = 0, 0, 0
    local distance, enabled, stopped, busy, at = 20, true, false, false, nil
    local close_failed, recital_active, quest_active = false, false, false
    local distance_squared = 400
    local expression_policy = options.expression_policy
    local now = options.now or os.clock
    local stats = { binds = 0, stock_attempts = 0, refreshes = 0, resolves = 0,
        origin_reads = 0, permit_checks = 0, attaches = 0, allows = 0, detaches = 0,
        errors = 0, retired = 0, retire_errors = 0, cleanup_retries = 0 }
    local last_error = unavailable and tostring(unavailable):sub(1, 240)
    local self = {}
    local function fault(message)
        stats.errors = stats.errors + 1
        last_error = tostring(message):sub(1, 240)
    end
    local function control(name, record, value)
        local ok, result = pcall(native[name], record.receiver, record.life, value)
        if not ok or not succeeded(result) then
            fault('stock gate ' .. name .. ' failed: ' .. tostring(result))
            return false
        end
        return true
    end
    local function unqueue(token)
        if cleanup[token] then cleanup[token] = nil; cleanup_count = cleanup_count - 1 end
    end
    local function detach(token, record)
        if not record.attached then unqueue(token); return true end
        if not control('detach', record) then
            if not cleanup[token] then cleanup[token] = record; cleanup_count = cleanup_count + 1 end
            return false
        end
        stats.detaches = stats.detaches + 1
        record.attached, record.allowed = false, nil
        unqueue(token)
        return true
    end
    local function notify(token)
        if options.retire then
            local ok, message = pcall(options.retire, token)
            if not ok then stats.retire_errors = stats.retire_errors + 1; fault(message) end
        end
    end
    local function retire(token)
        local record = records[token]
        if not record then return end
        records[token] = nil
        count = count - 1
        if record.shape_owned then shape_count = shape_count - 1 end
        if special[token] then special[token] = nil; special_count = special_count - 1 end
        if not cleanup[token] then detach(token, record) end
        stats.retired = stats.retired + 1
        notify(token)
    end
    local function gate(token, record, attached, allowed)
        if cleanup[token] then return false end
        if not attached then return detach(token, record) end
        if not record.attached then
            -- An exception may have attached. Always attempt restoration, never replay attach.
            record.attached = true
            if not control('attach', record, allowed) then return false end
            stats.attaches = stats.attaches + 1
            record.allowed = allowed
        elseif record.allowed ~= allowed then
            if not control('set_allowed', record, allowed) then return false end
            stats.allows = stats.allows + 1
            record.allowed = allowed
        end
        return true
    end
    local function apply_policy(token, record, attached, allowed)
        record.policy_attached, record.policy_allowed = attached, allowed
        return gate(token, record, attached or record.shape_owned, allowed and not record.shape_owned)
    end
    local function current(token, record, sample)
        stats.resolves = stats.resolves + 1
        local value = options.resolve(token, sample, record == nil)
        if not value or value.live ~= true or value.npc ~= true
            or not integer(value.life) or value.life <= 0 or not value.edit_root
            or not value.receiver or not value.face or not value.part or value.face == value.part
            or not integer(value.bind_hash) then return end
        local address = integer(value.receiver:get_address())
        if not address or address <= 0 then return end
        if record and (record.life ~= value.life or record.receiver ~= address) then return end
        return value, address
    end
    local function face_identity(value)
        if not query_owners or type(options.face_identity) ~= 'function' then return end
        local ok, source, mesh = pcall(options.face_identity, value)
        if ok and integer(source) and source > 0 and integer(mesh) and mesh > 0 then
            return source, mesh
        end
    end

    local function shape_owner(record)
        return record.source ~= nil and query_owners(record.source, record.mesh) == true
    end

    local function verify_stock(record)
        local ok, source, mesh = pcall(record.resolve)
        return ok and source == record.source and mesh == record.mesh
    end

    local function release_stock(record)
        if not record.attached then return end
        local ok, _, _, live = pcall(record.resolve)
        local complete = ok and live == true and control('detach', record)
        if not complete then control('forget_retired', record) end
        record.attached = nil
        stock_owned = stock_owned - 1
    end

    function self:clear_stock()
        for _, record in pairs(stock) do release_stock(record) end
        stock, stock_count, stock_dirty = {}, 0, false
    end

    function self:stock_observer()
        if not available or not query_owners or type(options.stock_scope) ~= 'function'
            or type(native.forget_retired) ~= 'function' or type(options.stock_bind) ~= 'function' then return end
        return function(address, ...)
            local prior = stock[address]
            if prior then
                release_stock(prior)
                stock[address], stock_count = nil, stock_count - 1
            end
            local results = table.pack(options.stock_bind(address, ...))
            if not stopped and results[1] == true and integer(address) and address > 0 and stock_count < STOCK_LIMIT then
                local ok, resolve = pcall(options.stock_scope, address)
                local proven, source, mesh
                if ok and resolve then proven, source, mesh = pcall(resolve) end
                if proven and integer(source) and source > 0 and integer(mesh) and mesh > 0 then
                    stock_sequence = stock_sequence + 1
                    stock[address] = { receiver = address, life = STOCK_LIFE_BASE + stock_sequence,
                        source = source, mesh = mesh, resolve = resolve }
                    stock_count, stock_dirty = stock_count + 1, true
                end
            end
            return table.unpack(results, 1, results.n)
        end
    end

    -- Reuse the current scope's lifetime proof before adding a new native gate.
    -- An ownership revision can release the shape claim while leaving distance
    -- and recital policy in control of the same callback.
    local function sync_shape_owners()
        if not query_owners or count + stock_count == 0 then return end
        local revision, claims = query_owners()
        if not integer(revision) or not integer(claims) or claims < 0 then return end
        if revision == ownership_revision and not stock_dirty then return end
        ownership_revision, stock_dirty = revision, false
        if claims == 0 and shape_count + stock_owned == 0 then return end
        for address, record in pairs(stock) do
            local owns = claims > 0 and shape_owner(record)
            if owns and not record.attached then
                if verify_stock(record) and control('attach', record, false) then
                    record.attached = true
                    stock_owned = stock_owned + 1
                else
                    stock[address], stock_count = nil, stock_count - 1
                end
            elseif not owns and record.attached then
                release_stock(record)
            end
        end
        for token, record in pairs(records) do
            local owns = claims > 0 and shape_owner(record)
            if owns and not record.shape_owned then
                local ok, value = pcall(current, token, record, false, false)
                local source, mesh
                if ok and value then source, mesh = face_identity(value) end
                owns = source == record.source and mesh == record.mesh
            end
            if owns ~= record.shape_owned then
                record.shape_owned = owns
                shape_count = shape_count + (owns and 1 or -1)
                if not apply_policy(token, record, record.policy_attached, record.policy_allowed) then retire(token) end
            end
        end
    end

    local function permit(token, record)
        if not record.special then return true end
        stats.permit_checks = stats.permit_checks + 1
        return enabled and (not options.allow_binding or options.allow_binding(token) ~= false)
    end

    local function check_fallback_priority(record)
        return record.special and expression_policy and expression_policy.identify_npc
    end

    local function permit_current(token, record, value)
        if not permit(token, record) then return false end
        if not check_fallback_priority(record) then return true end
        -- Keep the existing fallback binding for a hot switch to ordinary NPC rules.
        -- Only its forwarding is muted while this live actor receives SKS priority.
        value = value or current(token, record, nil)
        return value ~= nil and not expression_policy:is_priority_npc(value.subject)
    end

    local function recital_target(time)
        if not enabled or type(options.recital_target) ~= 'function' then return end
        local ok, target = pcall(options.recital_target, time or now())
        if ok and integer(target) and target > 0 then return target end
    end

    local function quest_optimization_active(time)
        return enabled and expression_policy and expression_policy:quest_optimization_active(time) == true
    end

    function self:configure(value)
        value = value or private.WMPNpcPerformance or {}
        local d = value.npc_expression_distance
        if d == nil then d = 20 end
        if not finite(d) or d < 0 then return false, 'invalid expression distance' end
        distance_squared = d * d
        distance, enabled, at = d, value.enabled ~= false, nil
        if expression_policy then expression_policy:configure(value, enabled) end
        local quest = quest_optimization_active()
        local configured = true
        -- Configuration is an event, not a recurring zero-mode scan.
        for token, record in pairs(records) do
            local ok, allowed = pcall(permit_current, token, record)
            if not ok then configured = false; fault(allowed); retire(token)
            elseif not enabled or (record.special and not allowed)
                or (distance == 0 and not recital_active and not quest) then
                if not apply_policy(token, record, not allowed, false) then configured = false; retire(token) end
            end
        end
        if not configured or cleanup_count > 0 then return false, last_error or 'stock gate restoration pending' end
        return true
    end
    self:configure()

    function self:bind(address, token)
        if stopped or busy or not available or type(options.stock_bind) ~= 'function'
            or type(options.resolve) ~= 'function' or type(options.event_retirement) ~= 'function' then
            return false, last_error or 'stock gate unavailable', false
        end
        if (type(token) ~= 'string' and type(token) ~= 'number') or not integer(address) or address <= 0 then
            return false, 'binding requires scalar receiver and owner/life key', false
        end
        if records[token] then return true, nil, true end
        if failures[token] then return false, 'uncertain binding is not replayed', true end
        local ok, value, actual = pcall(current, token, nil, false)
        if stopped or not ok or not value or actual ~= address or options.event_retirement(token) ~= true then
            return false, 'NPC binding scope or retirement mismatch', false
        end
        local record = { receiver = address, life = value.life,
            special = options.special_binding and options.special_binding(token) == true or false }
        local permit_ok, allowed = pcall(permit_current, token, record, value)
        if not permit_ok then fault(allowed); return false, last_error, false end
        failures[token] = true
        stats.stock_attempts = stats.stock_attempts + 1
        local bound, result = pcall(options.stock_bind, address)
        if not bound or result == false or stopped or options.event_retirement(token) ~= true then
            fault('stock bind failed or outcome unknown: ' .. tostring(result))
            return false, last_error, true
        end
        records[token], count = record, count + 1
        if record.special then special[token] = record; special_count = special_count + 1 end
        stats.binds = stats.binds + 1
        record.source, record.mesh = face_identity(value)
        record.shape_owned = shape_owner(record)
        if record.shape_owned then shape_count = shape_count + 1 end
        local recital = recital_target()
        if recital and value.npc_root then
            allowed = allowed and value.npc_root == recital
            recital_active = true
        elseif allowed and quest_optimization_active() then
            allowed = expression_policy:allow_expression(value.subject) ~= false
            quest_active = true
        end
        local gated = enabled and distance > 0 or not allowed
        if not apply_policy(token, record, gated, allowed) or stopped or records[token] ~= record then
            retire(token)
            -- Reentrant close can run before attach returns.
            if record.attached and not cleanup[token] then detach(token, record) end
            return false, last_error or 'closed during attach', true
        end
        failures[token] = nil
        return true, nil, true
    end

    local function step(token, record, origin, recital, quest)
        local allowed = permit(token, record)
        local sample_distance = enabled and distance > 0 and recital == nil
        local check_priority = check_fallback_priority(record)
        if allowed and (recital or sample_distance or quest or check_priority) then
            local read_position = sample_distance and not expression_policy
            local value, subject, root
            if expression_policy and options.review then
                subject, root = options.review(token, record.life, record.receiver)
            end
            if subject then
                stats.resolves = stats.resolves + 1
            else
                value = current(token, record, read_position)
                if not value then retire(token); return end
                subject, root = value.subject, value.npc_root
            end
            if check_priority and expression_policy:is_priority_npc(subject) then
                allowed = false
            elseif recital and root then
                allowed = root == recital
            elseif expression_policy then
                allowed = expression_policy:allow_expression(subject) ~= false
            elseif options.allow_expression and sample_distance then
                allowed = options.allow_expression(value.subject or value) ~= false
            elseif sample_distance then
                local x, y, z = xyz(value.position)
                local ox, oy, oz = xyz(origin)
                if x and ox then
                    local dx, dy, dz = x - ox, y - oy, z - oz
                    allowed = dx * dx + dy * dy + dz * dz <= distance_squared
                end
            end
        end
        if stopped or records[token] ~= record then return end
        if not apply_policy(token, record, enabled and distance > 0 or not allowed, allowed) then retire(token) end
    end

    function self:update()
        if busy or (stopped and cleanup_count == 0) then return end
        busy = true
        sync_shape_owners()
        busy = false
        local ranged = not stopped and enabled and count > 0 and distance > 0
        local can_watch = not stopped and enabled and count > 0 and type(options.recital_target) == 'function'
        local can_sample_quest = not stopped and enabled and count > 0
            and expression_policy and expression_policy.quest_optimization
        if not ranged and not can_watch and not can_sample_quest and not recital_active and not quest_active
            and special_count == 0 and cleanup_count == 0 then return end
        local time = now()
        if at and time >= at and time - at < REFRESH then return end
        at = time
        local recital = can_watch and recital_target(time) or nil
        local quest = can_sample_quest and quest_optimization_active(time) or false
        -- At unlimited distance, exiting a recital or quest only needs one restoration pass.
        local refresh_owners = ranged or recital ~= nil or recital_active or quest or quest_active
        recital_active, quest_active = recital ~= nil, quest
        if not refresh_owners and special_count == 0 and cleanup_count == 0 then return end
        busy = true
        stats.refreshes = stats.refreshes + 1
        for token, record in pairs(cleanup) do
            stats.cleanup_retries = stats.cleanup_retries + 1
            detach(token, record) -- Idempotent restoration only, never retry attach/allow/bind.
        end
        local origin
        if ranged and not recital and not expression_policy and not options.allow_expression and options.origin then
            stats.origin_reads = stats.origin_reads + 1
            local ok, value = pcall(options.origin)
            if ok then origin = value end
        end
        local active = refresh_owners and records or special
        for token, record in pairs(active) do
            if stopped then break end
            local ok, message = pcall(step, token, record, origin, recital, quest)
            if not ok then fault(message); retire(token) end
        end
        busy = false
    end

    function self:close(token)
        if token ~= nil then retire(token); return cleanup[token] == nil end
        if stopped then return not close_failed and cleanup_count == 0 end
        stopped = true
        self:clear_stock()
        for key in pairs(records) do retire(key) end
        if available then
            local ok, result = pcall(native.close)
            if ok and succeeded(result) then cleanup, cleanup_count = {}, 0
            else close_failed = true; fault('stock gate close failed: ' .. tostring(result)) end
        end
        return not close_failed and cleanup_count == 0
    end

    function self:snapshot()
        local result = { available = available, enabled = enabled, closed = stopped, active = count,
            distance = distance, refresh_seconds = REFRESH, candidate_only = true,
            pending_cleanup = cleanup_count, close_failed = close_failed,
            special = special_count, sks_muted = shape_count, stock_sks_muted = stock_owned,
            stock_receivers = stock_count, copied = 0, writes = 0,
            last_error = last_error }
        for key, value in pairs(stats) do result[key] = value end
        if available then
            local ok, value = pcall(native.snapshot)
            if ok then result.native = value else result.native_error = tostring(value):sub(1, 240) end
        end
        return result
    end
    if options.register then options.register(function() self:update() end) end
    return self
end
return Module
