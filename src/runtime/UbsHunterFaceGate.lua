-- Follow the live actor IDs exported by UBS. Clearing a native binding on SKS
-- takeover preserves the upstream binding's identity and restores it on release.
local Module = {}
local FACE = 935285574

local function positive(value)
    return type(value) == "number" and math.tointeger(value) and value > 0
end

-- Reuse a current actor only while the author script is calling its native API.
-- The caller checks its own actor identity before using this table.
function Module.find_upstream_actor(debug, matches, expected)
    if not debug or not debug.getinfo or not debug.getlocal then return end
    local level = 2
    while true do
        local info = debug.getinfo(level, "S")
        if not info then return end
        local path = info.source:gsub("\\", "/"):lower()
        if path == "@unifiedbonesystem.lua" or path:match("/unifiedbonesystem%.lua$") then
            local index = 1
            while true do
                local name, value = debug.getlocal(level, index)
                if not name then break end
                if type(value) == "table" and matches(value, expected) then return value end
                index = index + 1
            end
        end
        level = level + 1
    end
end

function Module.new(env, on_scan)
    local sdk = env.sdk
    local types, actors, roots, bindings, leases = {}, {}, {}, {}, {}
    local scans = 0
    local native, scan, bind, clear, wrap_scan, wrap_bind, wrap_clear
    local last_revision, needs_review
    local stats = { hunter_bindings = 0, hunter_paused = 0, hunter_resumed = 0, hunter_faults = 0, hunter_rebinds = 0 }
    local self = {}
    local ok, query = pcall(env.package.loadlib, "reframework/plugins/WMPStockFaceGate.dll",
        "wmp_bone_query_face_owners")
    if ok and type(query) == "function" then self.query = query end
    query = self.query

    local function component(object, name)
        if not object then return end
        local type_object = types[name]
        if not type_object then
            type_object = sdk.typeof(name)
            types[name] = type_object
        end
        return type_object and object:call("getComponent(System.Type)", type_object)
    end

    local function region(root)
        if not root or root:call("get_Valid") ~= true then return end
        local editor = component(root, "app.CharacterEditRegionRoot")
        if editor then return editor end
        editor = component(root, "app.CharacterEditRegion")
        return editor and editor:call("getRoot")
    end

    function self.part_driver(root, hash)
        local owner = region(root)
        local part = owner and owner:call("getPartsObject", hash)
        local driver = component(part, "via.motion.Motion") or component(part, "via.motion.ChildSecondary")
        return part, driver
    end

    local function face_pair(actor, hash)
        local root = sdk.to_managed_object(actor.address)
        local owner = region(root)
        if not owner then return end
        local face = owner:call("getPartsObject", FACE)
        local part = owner:call("getPartsObject", hash)
        if not face or not part then return end
        local source = face:call("get_Transform")
        local mesh = component(part, "via.render.Mesh")
        return source and source:get_address(), mesh and mesh:get_address(), part:get_address()
    end

    local function refresh(...)
        local rows, reason = scan(...)
        if type(rows) ~= "table" then return rows, reason end
        local live, by_address = {}, {}
        for _, row in ipairs(rows) do
            if type(row) == "table" and positive(row.id) and positive(row.address)
                and type(row.generation) == "number" then
                local actor = actors[row.id]
                if not actor or actor.address ~= row.address or actor.generation ~= row.generation
                    or actor.name ~= row.name then
                    actor = { id = row.id, generation = row.generation, address = row.address, name = row.name }
                end
                live[actor.id], by_address[actor.address] = actor, actor
            end
        end
        for id, record in pairs(bindings) do
            local next_actor = live[id]
            if not next_actor or next_actor.generation ~= record.generation or next_actor.address ~= record.address then
                bindings[id] = nil
            end
        end
        for id, lease in pairs(leases) do
            if live[id] ~= lease.actor then leases[id] = nil end
        end
        actors, roots, scans = live, by_address, scans + 1
        if on_scan then pcall(on_scan, by_address, native) end
        return rows, reason
    end

    local function paused(id, record)
        local done, accepted = pcall(clear, id)
        if not done or accepted == false then
            stats.hunter_faults = stats.hunter_faults + 1
            return
        end
        record.paused = true
        stats.hunter_paused = stats.hunter_paused + 1
    end

    local function matches_actor(value, actor)
        if rawget(value, "nid") ~= actor.id or rawget(value, "ngen") ~= actor.generation then return false end
        local object = rawget(value, "go")
        return object and object:get_address() == actor.address
    end

    local function track(id, generation, hash, names, ...)
        if not positive(id) then return bind(id, generation, hash, names, ...) end
        bindings[id] = nil
        local ok, count, reason = pcall(bind, id, generation, hash, names, ...)
        local actor = actors[id]
        local registered = ok and positive(count)
        if actor and actor.generation == generation and (registered or query and (not ok or count == nil)) then
            if registered then leases[id] = nil end
            local record = {generation = generation, address = actor.address, hash = hash, names = names}
            local valid, source, mesh, receiver = pcall(face_pair, actor, hash)
            if valid then
                record.receiver = receiver
                if query and positive(source) and positive(mesh) then
                    record.source, record.mesh = source, mesh
                    local found, owner = pcall(Module.find_upstream_actor, env.debug, matches_actor, actor)
                    if found and owner then
                        record.author_actor = owner
                        if not registered then record.lua_owner = owner end
                    end
                end
            end
            if registered or record.lua_owner then
                bindings[id] = record
                stats.hunter_bindings = stats.hunter_bindings + 1
                needs_review = true
                if not record.lua_owner and record.source and query(record.source, record.mesh) == true then
                    paused(id, record)
                end
            end
        end
        if not ok then error(count, 0) end
        return count, reason
    end

    function self.install(value)
        if native or type(value) ~= "table" or type(value.scan) ~= "function"
            or type(value.bind_face) ~= "function" or type(value.bind_clear) ~= "function" then return end
        native, scan, bind, clear = value, value.scan, value.bind_face, value.bind_clear
        wrap_scan, wrap_bind = refresh, track
        wrap_clear = function(id, ...)
            local result = clear(id, ...)
            if result ~= false and positive(id) then bindings[id], leases[id] = nil, nil end
            return result
        end
        value.scan, value.bind_face, value.bind_clear = wrap_scan, wrap_bind, wrap_clear
    end

    function self.bound_to(root, life)
        local actor = roots[root]
        if not actor then return false end
        if bindings[actor.id] then return true end
        local lease = leases[actor.id]
        return lease ~= nil and lease.life ~= life
    end

    -- A quest result can inherit the actor root and replace its gear.
    -- The writer owns the receiving part's joints, even if the source face
    -- or the material mesh changes before the next UBS scan.
    function self.writes_receiver(root, receiver)
        local actor = roots[root]
        if not actor then return false end
        local record = bindings[actor.id] or leases[actor.id]
        return record ~= nil and (not record.receiver or not receiver or record.receiver == receiver)
    end

    function self.scan_revision() return scans end

    function self.npc_actor(root)
        local actor = roots[root]
        if actor and type(actor.name) == "string" and actor.name:sub(1, 3) == "NPC"
            and not bindings[actor.id] then return actor end
    end

    -- Use the original function so WMP's lease is separate from a hunter
    -- registered by UBS itself. Every access is tied to the latest scan row.
    function self.bind_npc(actor, life, hash, names, receiver)
        local id = actor.id
        if actors[id] ~= actor or bindings[id] or leases[id] then return nil end
        local lease = {actor = actor, life = life, receiver = receiver}
        leases[id] = lease
        local count = bind(id, actor.generation, hash, names)
        if leases[id] ~= lease then return nil end
        if not positive(count) then leases[id] = nil end
        return count
    end

    function self.owns_npc(actor, life)
        local lease = leases[actor.id]
        return lease ~= nil and lease.actor == actor and lease.life == life
    end

    function self.clear_npc(actor, life)
        local id = actor.id
        local lease = leases[id]
        if not lease or lease.actor ~= actor or lease.life ~= life or actors[id] ~= actor then return true end
        local done, accepted = pcall(clear, id)
        if not done or accepted == false then return false end
        if leases[id] == lease then leases[id] = nil end
        return true
    end

    local function same_pair(record)
        local valid, source, mesh = pcall(face_pair, record, record.hash)
        return valid and source == record.source and mesh == record.mesh
    end

    local function reconcile_fallback(record, owns)
        local owner = record.lua_owner
        local applied = rawget(owner, "applied")
        if record.applied and record.applied ~= applied then return false end
        if type(applied) ~= "string" then needs_review = true; return true end
        record.applied = applied
        if not same_pair(record) then return false end
        local list = rawget(owner, "bind")
        if owns then
            if type(list) == "table" then
                record.saved_pairs, owner.bind = list, nil
                stats.hunter_paused = stats.hunter_paused + 1
            end
        elseif record.saved_pairs then
            if list == nil then
                owner.bind = record.saved_pairs
                stats.hunter_resumed = stats.hunter_resumed + 1
            end
            record.saved_pairs = nil
        end
        return true
    end

    local function request_original_rebind(id, record)
        local actor, owner = actors[id], record.author_actor
        if not actor or not owner or actor.address ~= record.address or actor.generation ~= record.generation
            or rawget(owner, "nid") ~= id or rawget(owner, "ngen") ~= record.generation
            or not record.author_policy or rawget(owner, "applied") ~= record.author_policy then return end
        -- Let UBS clear and rebuild its own binding. It can reuse its normal
        -- Lua fallback when the native recovery is rejected again.
        owner.applied, owner.dirty = nil, true
        stats.hunter_rebinds = stats.hunter_rebinds + 1
    end

    function self.update()
        if not query or not next(bindings) then return end
        local revision = query()
        if not needs_review and revision == last_revision then return end
        last_revision, needs_review = revision, false
        for id, record in pairs(bindings) do
            if record.source then
                if record.author_actor and not record.author_policy then
                    local policy = rawget(record.author_actor, "applied")
                    if type(policy) == "string" then record.author_policy = policy end
                end
                local owns = query(record.source, record.mesh) == true
                if record.lua_owner then
                    if not reconcile_fallback(record, owns) then bindings[id] = nil end
                elseif owns ~= (record.paused == true) then
                    if not same_pair(record) then
                        bindings[id] = nil
                    elseif owns then
                        paused(id, record)
                    else
                        local done, count = pcall(bind, id, record.generation, record.hash, record.names)
                        if not done or not positive(count) then
                            bindings[id] = nil
                            stats.hunter_faults = stats.hunter_faults + 1
                            if not done or count == nil then request_original_rebind(id, record) end
                        else
                            record.paused = nil
                            stats.hunter_resumed = stats.hunter_resumed + 1
                        end
                    end
                end
            end
        end
    end

    function self.snapshot()
        local view = { hunter_gate = native ~= nil and query ~= nil, npc_native_available = native ~= nil, sks_ownership = query ~= nil }
        for key, count in pairs(stats) do view[key] = count end
        return view
    end

    function self.close()
        if not native then return end
        if native.scan == wrap_scan then native.scan = scan end
        if native.bind_face == wrap_bind then native.bind_face = bind end
        if native.bind_clear == wrap_clear then native.bind_clear = clear end
        native, actors, roots, bindings, leases, last_revision = nil, {}, {}, {}, {}, nil
    end

    return self
end

return Module
