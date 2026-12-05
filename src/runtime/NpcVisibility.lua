-- Event-only visibility policy. Native ownership certification is injected.
local Visibility = {}
local Manager = {}; Manager.__index = Manager
local ROLES = { native_face = true, native_hair = true, clothing = true, eyewear = true }
local EVENTS = { created = true, ready = true, material_setup = true, recreated = true }
local HARD = { owners = 128, protected = 256, targets = 32, refs = 1024,
    total_refs = 8192, materials = 128, attempts = 16, history = 128, journals = 128 }
local DEFAULT = { owners = 128, protected = 128, targets = 32, refs = 512,
    total_refs = 8192, materials = 128, attempts = 8, history = 64, journals = 64 }
local function need(ok, why) if not ok then error("visibility: " .. why, 0) end end
local function integer(n, lo, hi)
    return type(n) == "number" and n % 1 == 0 and n >= lo and n <= hi
end
local function message(value)
    local ok, text = pcall(tostring, value)
    return ok and text or "unprintable adapter error"
end
local function label(value, limit)
    if type(value) == "string" then return value:sub(1, limit or 256) end
    if type(value) == "number" or type(value) == "boolean" then return tostring(value) end
    return nil
end
local function token(value, what)
    need(type(value) == "string" and #value > 0 and #value <= 256, "invalid " .. what)
    return value
end
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}; for k, x in pairs(v) do out[k] = copy(x) end; return out
end
local function dense(list, limit)
    need(type(list) == "table" and getmetatable(list) == nil, "plain array required")
    local n = 0
    for k in pairs(list) do need(integer(k, 1, limit), "array key/budget"); n = n + 1 end
    need(n <= limit and n == #list, "array budget/holes")
    for i = 1, n do need(list[i] ~= nil, "array hole") end
    return n
end
local function context(e)
    return { key = e.key, owner = e.owner, owner_id = e.owner_id, input = e.input,
        input_id = e.input_id, generation = e.generation, evidence = e.evidence, static_input = e.static_input or nil }
end
local function claim_copy(c)
    return { key = c.key, role = c.role, revision = c.revision, owner_id = c.owner_id,
        input_id = c.input_id, generation = c.generation, creator = c.creator,
        creator_id = c.creator_id, mesh = c.mesh, mesh_id = c.mesh_id, evidence = c.evidence }
end

function Visibility.new(options)
    local ok, result = pcall(function()
        need(type(options) == "table" and type(options.api) == "table", "api required")
        for _, k in ipairs({ "identity", "retain", "release", "verify_owner", "verify_target",
            "probe", "get_material", "set_material" }) do
            need(type(options.api[k]) == "function", "missing api " .. k)
        end
        need(options.api.set_material_checked == nil or type(options.api.set_material_checked) == "function",
            "invalid checked setter")
        need(options.restore == nil or type(options.restore) == "boolean", "invalid restore option")
        need(not options.restore or type(options.api.restore_material_checked) == "function",
            "checked restore setter required")
        need(integer(options.generation or 0, 0, 2147483647), "generation")
        need(options.limits == nil or type(options.limits) == "table", "limits")
        local limits = {}
        for k in pairs(options.limits or {}) do need(HARD[k] ~= nil, "unknown limit") end
        for k, hard in pairs(HARD) do
            local v = options.limits and options.limits[k]
            if v == nil then v = DEFAULT[k] end
            need(integer(v, 1, hard), "invalid limit " .. k); limits[k] = v
        end
        return setmetatable({ api = options.api, generation = options.generation or 0, limits = limits,
            restore_enabled = options.restore == true,
            entries = {}, retired = {}, retired_order = {}, keys = {}, owners = {},
            protected = {}, static_inputs = {}, claims = {}, creators = {}, count = 0, held_refs = 0, history = {},
            stats = { accepted = 0, rejected = 0, events = 0, pending = 0,
                hidden = 0, deduplicated = 0, write_attempts = 0, confirmed = 0, failures = 0 }, busy = false }, Manager)
    end)
    if not ok then return nil, message(result) end
    return result
end

function Manager:_record(op, e, c, reason)
    self.history[#self.history + 1] = { operation = op, generation = self.generation,
        owner_key = e and e.key, owner_id = e and e.owner_id, input_id = e and e.input_id,
        key = c and label(rawget(c, "key")), role = c and label(rawget(c, "role"), 64),
        mesh_id = c and label(rawget(c, "mesh_id")), creator_id = c and label(rawget(c, "creator_id")),
        evidence = c and label(rawget(c, "evidence")) or (e and e.evidence), reason = label(reason, 1024) }
    if #self.history > self.limits.history then table.remove(self.history, 1) end
end
function Manager:_run(op, handle, c, fn)
    if self.busy then self.cancelled = true; return nil, "visibility: reentrant call; queue the event" end
    self.busy, self.cancelled = true, false
    local ok, a, b = pcall(fn)
    self.busy = false
    if not ok then
        local err = message(a)
        self.stats.failures = self.stats.failures + 1
        self:_record(op, self.entries[handle], type(c) == "table" and c or nil, err)
        return nil, err
    end
    return a, b
end
function Manager:_id(obj) return token(self.api.identity(obj), "identity") end
function Manager:_entry(handle, revalidate_owner)
    local e = self.entries[handle]
    need(e and e.generation == self.generation
        and (e.status == "active" or (revalidate_owner and e.status == "blocked" and e.owner_proof_error)),
        "owner not active/current")
    need(not self.cancelled, "reentrant event interrupted operation")
    need(not e.restoring, "owner restoration has revoked forward writes")
    return e
end
function Manager:_owner_valid(e)
    local ok, why = self.api.verify_owner(context(e))
    if ok ~= true then
        e.status, e.owner_proof_error = "blocked", message(why)
        error("visibility: owner proof failed: " .. e.owner_proof_error, 0)
    end
    need(not self.cancelled, "reentrant event interrupted operation")
end
function Manager:_hold(e, obj, id)
    if e.held[id] then return end
    need(#e.refs < self.limits.refs and self.held_refs < self.limits.total_refs, "reference budget")
    e.acquiring = obj
    need(self.api.retain(obj) == true, "retain failed")
    e.refs[#e.refs + 1] = { object = obj, id = id }
    e.held[id], e.acquiring = true, nil
    if e.protection_evidence[id] then e.protection_evidence[id].held = true end
    self.held_refs = self.held_refs + 1
    need(not self.cancelled, "reentrant event interrupted operation")
end
function Manager:_block_alias(id)
    local conflict = false
    local function block(linked)
        conflict = true
        linked.target.status, linked.target.error = "blocked", "source_alias"
        linked.entry.banned[id] = true
        linked.target.last_failure = { reason = "source_alias", attempt = linked.target.attempts,
            evidence = linked.target.claim.evidence, mesh_id = linked.target.claim.mesh_id,
            last_write = copy(linked.target.last_write) }
        self:_record("late_protected_alias", linked.entry, linked.target.claim, "source_alias; parent must inspect prior writes")
    end
    local linked = self.claims[id]
    if linked then block(linked) end
    for target, entry in pairs(self.creators[id] or {}) do
        if not linked or linked.target ~= target then block({ target = target, entry = entry }) end
    end
    return conflict
end
function Manager:_add_protected(e, id)
    if e.protected[id] then return end
    e.protected[id] = true
    self.protected[id] = (self.protected[id] or 0) + 1
    return self:_block_alias(id)
end
function Manager:_protection_plan(list)
    local out, seen = {}, {}
    for i = 1, dense(list, self.limits.protected) do
        local p = list[i]
        need(type(p) == "table" and getmetatable(p) == nil
            and (p.kind == "equipment" or p.kind == "weapon"), "protected role")
        local id = token(p.id, "protected identity")
        need(self:_id(p.object) == id, "protected identity mismatch")
        token(p.evidence, "protected evidence")
        if not seen[id] then out[#out + 1] = { id = id, object = p.object,
            kind = p.kind, evidence = p.evidence }; seen[id] = true end
    end
    return out
end
function Manager:_unlink(e, t)
    local c = t.claim
    local linked = self.claims[c.mesh_id]
    if linked and linked.entry == e and linked.target == t then self.claims[c.mesh_id] = nil end
    local creators = self.creators[c.creator_id]
    if creators then
        creators[t] = nil
        if next(creators) == nil then self.creators[c.creator_id] = nil end
    end
end
function Manager:_unregister(e)
    if self.keys[e.key] == e then self.keys[e.key] = nil end
    if self.owners[e.owner_id] == e then
        self.owners[e.owner_id] = nil
        if e.static_input then
            local left = self.static_inputs[e.input_id] - 1
            self.static_inputs[e.input_id] = left > 0 and left or nil
        end
    end
    for id in pairs(e.protected) do
        local n = self.protected[id] - 1; self.protected[id] = n > 0 and n or nil
    end
    e.protected = {}
    for _, t in pairs(e.targets) do self:_unlink(e, t) end
    e.status = "retiring"
end
function Manager:_cleanup(handle, e)
    local errors = {}
    for i = #e.refs, 1, -1 do
        local ref = e.refs[i]
        local ok, released = pcall(self.api.release, ref.object)
        if not ok or released == false then errors[#errors + 1] = message(ok and "release returned false" or released)
        else
            e.refs[i] = false; e.held[ref.id] = nil; self.held_refs = self.held_refs - 1
            if e.protection_evidence[ref.id] then e.protection_evidence[ref.id].held = false end
        end
    end
    local remaining = {}; for _, ref in ipairs(e.refs) do if ref then remaining[#remaining + 1] = ref end end
    e.refs, e.acquiring = remaining, nil
    if #errors > 0 then
        e.cleanup_error = table.concat(errors, "; ")
        self:_record("cleanup_failed", e, nil, e.cleanup_error)
        return nil, e.cleanup_error
    end
    self.retired[handle] = { status = "released", key = e.key, owner_id = e.owner_id,
        input_id = e.input_id, generation = e.generation, evidence = e.evidence }
    self.retired_order[#self.retired_order + 1] = handle
    if #self.retired_order > self.limits.history then self.retired[table.remove(self.retired_order, 1)] = nil end
    self.entries[handle], self.count = nil, self.count - 1
    return true
end

function Manager:accept(spec)
    return self:_run("accept", nil, spec, function()
        need(type(spec) == "table" and getmetatable(spec) == nil
            and spec.accepted == true and spec.protection_complete == true,
            "accepted owner and complete protection certificate required")
        need(spec.generation == self.generation, "stale generation")
        need(self.count < self.limits.owners, "owner/cleanup capacity")
        local key, proof = token(spec.key, "owner key"), token(spec.evidence, "owner evidence")
        local owner_id, input_id = self:_id(spec.owner), self:_id(spec.input)
        need(owner_id ~= input_id and not self.keys[key] and not self.owners[owner_id], "duplicate/aliased owner")
        -- Only native-certified static input leases may account for an existing
        -- input fence. Each actor still has its own owner, protection and journal.
        local static_input = spec.static_input == true
        need(not self.protected[owner_id] and self.protected[input_id] == (static_input and self.static_inputs[input_id] or nil),
            "accepted input/owner alias")
        local plan = self:_protection_plan(spec.protected or {})
        local handle = {}
        local e = { key = key, owner = spec.owner, input = spec.input, owner_id = owner_id,
            input_id = input_id, generation = spec.generation, evidence = proof, status = "preparing",
            static_input = static_input, refs = {}, held = {}, protected = {}, protection_evidence = {}, protected_count = 0,
            targets = {}, target_count = 0, banned = {}, journals = self.restore_enabled and {} or nil, journal_count = 0 }
        for _, p in ipairs(plan) do
            e.protection_evidence[p.id] = { kind = p.kind, evidence = p.evidence, held = false }
            e.protected_count = e.protected_count + 1
        end
        self.entries[handle], self.count = e, self.count + 1
        local ok, err = pcall(function()
            self:_owner_valid(e)
            self:_hold(e, e.owner, owner_id); self:_hold(e, e.input, input_id)
            for _, p in ipairs(plan) do self:_hold(e, p.object, p.id) end
            self:_owner_valid(e)
            self:_add_protected(e, owner_id); self:_add_protected(e, input_id)
            for _, p in ipairs(plan) do self:_add_protected(e, p.id) end
            e.status, self.keys[key], self.owners[owner_id] = "active", e, e
            if static_input then self.static_inputs[input_id] = (self.static_inputs[input_id] or 0) + 1 end
        end)
        if not ok then
            self.stats.rejected = self.stats.rejected + 1
            self:_record("accept_failed", e, nil, message(err))
            self:_unregister(e)
            local cleaned, cleanup_error = self:_cleanup(handle, e)
            if not cleaned then self:_record("accept_cleanup", e, nil, cleanup_error) end
            error(message(err), 0)
        end
        self.stats.accepted = self.stats.accepted + 1
        self:_record("accept", e, nil, "accepted")
        return handle
    end)
end

function Manager:protect(handle, list)
    return self:_run("protect", handle, nil, function()
        -- The native event provides a fresh protection set for the same retained owner.
        local e = self:_entry(handle, true)
        local previous_proof_error = e.owner_proof_error
        self:_owner_valid(e)
        local plan, additions = self:_protection_plan(list), 0
        for _, p in ipairs(plan) do if not e.protection_evidence[p.id] then additions = additions + 1 end end
        need(e.protected_count + additions <= self.limits.protected, "protected budget")
        -- Fence first: a failed retain must not leave a known source alias writable.
        local conflict = false
        for _, p in ipairs(plan) do
            if not e.protection_evidence[p.id] then
                e.protected_count = e.protected_count + 1
                e.protection_evidence[p.id] = { kind = p.kind, evidence = p.evidence, held = e.held[p.id] == true }
            end
            if self:_add_protected(e, p.id) then conflict = true end
        end
        local ok, err = pcall(function()
            for _, p in ipairs(plan) do
                self:_hold(e, p.object, p.id)
                e.protection_evidence[p.id].held = true
            end
        end)
        if not ok then
            e.status, e.owner_proof_error = "blocked", nil
            error(message(err), 0)
        end
        need(not conflict, "source_alias fenced; prior writes require parent review")
        e.status, e.owner_proof_error = "active", nil
        self:_record("protect", e, nil, "protected")
        return true, previous_proof_error
    end)
end

local function same_claim(a, b)
    for _, k in ipairs({ "role", "revision", "creator_id", "mesh_id", "evidence" }) do
        if a[k] ~= b[k] then return false end
    end
    return true
end
function Manager:_verify(e, c)
    self:_owner_valid(e)
    self:_write_guard(e, c)
    local ok, why = self.api.verify_target(context(e), claim_copy(c))
    need(ok == true, "target proof failed: " .. message(why))
    need(not self.cancelled, "reentrant event interrupted operation")
end
function Manager:_write_guard(e, c)
    need(not self.cancelled, "reentrant event interrupted operation")
    need(e.status == "active" and e.generation == self.generation, "owner not active/current")
    need(not self.protected[c.mesh_id] and not self.protected[c.creator_id]
        and not e.banned[c.mesh_id] and not e.banned[c.creator_id], "source_alias")
    return true
end
function Manager:_probe(c)
    local p = self.api.probe(c.mesh)
    need(type(p) == "table" and type(p.ready) == "boolean", "invalid readiness")
    need(not self.cancelled, "reentrant event interrupted operation")
    if not p.ready then return { ready = false } end
    need(integer(p.material_count, 0, self.limits.materials), "material budget/count")
    need(integer(p.enable_count, 0, 2147483647) and p.enable_count >= p.material_count, "enable count")
    return { ready = true, material_count = p.material_count, enable_count = p.enable_count,
        version = token(p.version, "detached material version") }
end
function Manager:_stable(c, p)
    local now = self:_probe(c)
    need(now.ready and now.material_count == p.material_count and now.enable_count == p.enable_count
        and now.version == p.version, "material graph changed during event")
end
local function receipt(t)
    return { status = t.status, key = t.claim.key, role = t.claim.role, revision = t.claim.revision,
        owner_id = t.claim.owner_id, input_id = t.claim.input_id, generation = t.claim.generation,
        mesh_id = t.claim.mesh_id, creator_id = t.claim.creator_id, evidence = t.claim.evidence,
        attempts = t.attempts, retries = t.retries, duplicates = t.duplicates,
        reads = t.reads, write_attempts = t.write_attempts,
        confirmed = t.confirmed, error = t.error, last_write = copy(t.last_write),
        last_failure = copy(t.last_failure), material_version = t.material_version,
        deduplicated = t.deduplicated == true }
end
function Manager:_journal(e, t, c, p, before)
    if not self.restore_enabled then return nil end
    local id = c.creator_id .. ":" .. c.mesh_id .. ":" .. p.version
    local journal = e.journals[id]
    if not journal then
        need(e.journal_count < self.limits.journals, "material original journal capacity")
        journal = { claim = claim_copy(c), version = p.version, material_count = p.material_count,
            enable_count = p.enable_count, original = copy(before), writes = {} }
        e.journals[id], e.journal_count = journal, e.journal_count + 1
    else
        need(journal.claim.key == c.key and journal.claim.role == c.role
            and journal.material_count == p.material_count and journal.enable_count == p.enable_count,
            "material original journal identity changed")
        journal.claim = claim_copy(c)
    end
    for _, write in pairs(journal.writes) do need(write.known and not write.restore_unknown, "material write outcome unknown") end
    t.journal = journal
    return journal
end
function Manager:event(handle, event, supplied)
    return self:_run("event:" .. (label(event, 64) or "?"), handle, supplied, function()
        need(EVENTS[event], "explicit event required; no tick/poll")
        local e = self:_entry(handle)
        need(type(supplied) == "table" and getmetatable(supplied) == nil, "plain claim required")
        local c = claim_copy(supplied)
        token(c.key, "target key"); need(ROLES[c.role], "unknown/forbidden role")
        need(integer(c.revision, 1, 2147483647), "claim revision")
        token(c.evidence, "target evidence"); token(c.creator_id, "creator identity"); token(c.mesh_id, "mesh identity")
        need(c.generation == e.generation and c.owner_id == e.owner_id and c.input_id == e.input_id, "claim owner/input/generation mismatch")
        local t = e.targets[c.key]
        need(not self.protected[c.mesh_id] and not self.protected[c.creator_id]
            and not e.banned[c.mesh_id] and not e.banned[c.creator_id], "source_alias")
        local linked = self.claims[c.mesh_id]
        need(not linked or (linked.entry == e and linked.target == t), "mesh already claimed by another target/owner")
        if t and not same_claim(t.claim, c) then
            need(event == "recreated" and c.revision > t.claim.revision, "changed claim requires newer recreated event")
        end
        need(self:_id(c.creator) == c.creator_id and self:_id(c.mesh) == c.mesh_id, "claim identity mismatch")
        if not t then
            need(e.target_count < self.limits.targets, "target budget")
            t = { claim = c, status = "pending", attempts = 0, retries = 0, duplicates = 0,
                reads = 0, write_attempts = 0, confirmed = 0 }
            e.targets[c.key], e.target_count = t, e.target_count + 1
        end
        t.attempts = t.attempts + 1; self.stats.events = self.stats.events + 1
        t.deduplicated = false
        local budget_limited = false
        local confirmed = t.confirmed
        local before_write = function() return self:_write_guard(e, c) end
        local ok, err = pcall(function()
            self:_verify(e, c)
            local p = self:_probe(c)
            if t.status == "hidden" and same_claim(t.claim, c) then
                if p.ready and p.version == t.material_version
                    and p.material_count == t.material_count and p.enable_count == t.enable_count then
                    local hidden = true
                    for i = 0, p.material_count - 1 do
                        local value = self.api.get_material(c.mesh, i); t.reads = t.reads + 1
                        need(type(value) == "boolean", "material read unavailable")
                        if value then hidden = false end
                    end
                    self:_stable(c, p)
                    if hidden then
                        -- The current certificate and every material were checked.
                        -- No writes need a second proof or material-read pass.
                        self:_write_guard(e, c)
                        t.duplicates = math.min(t.duplicates + 1, self.limits.attempts)
                        t.deduplicated = true
                        self.stats.deduplicated = self.stats.deduplicated + 1
                        return
                    end
                end
            end
            -- Only a certified claim or observed material version may renew a retry epoch.
            if not t.budget_claim or not same_claim(t.budget_claim, c)
                or (p.ready and p.version ~= t.budget_version) then
                t.retries, t.duplicates = 0, 0
                t.budget_claim = { role = c.role, revision = c.revision, creator_id = c.creator_id,
                    mesh_id = c.mesh_id, evidence = c.evidence }
                t.budget_version = p.ready and p.version or nil
            end
            budget_limited = t.retries >= self.limits.attempts
            need(not budget_limited, "target retry budget")
            self:_hold(e, c.creator, c.creator_id); self:_hold(e, c.mesh, c.mesh_id)
            self:_unlink(e, t)
            t.claim = c; self.claims[c.mesh_id] = { entry = e, target = t }
            self.creators[c.creator_id] = self.creators[c.creator_id] or {}
            self.creators[c.creator_id][t] = e
            if not p.ready or p.material_count == 0 then
                t.retries = t.retries + 1
                t.status, t.error = "pending", "materials not ready"
                self.stats.pending = self.stats.pending + 1
                return
            end
            local before = {}
            for i = 0, p.material_count - 1 do
                before[i] = self.api.get_material(c.mesh, i); t.reads = t.reads + 1
                need(type(before[i]) == "boolean", "material read unavailable")
            end
            self:_stable(c, p)
            local journal = self:_journal(e, t, c, p, before)
            for i = 0, p.material_count - 1 do
                if before[i] then
                    if not self.api.set_material_checked then self:_verify(e, c) end
                    self:_stable(c, p)
                    local current = self.api.get_material(c.mesh, i); t.reads = t.reads + 1
                    need(type(current) == "boolean", "material prewrite read unavailable")
                    if current then
                        need(not self.cancelled, "reentrant event interrupted operation")
                        need(not journal or not journal.writes[i] or journal.writes[i].known,
                            "material write outcome unknown")
                        t.write_attempts = t.write_attempts + 1; self.stats.write_attempts = self.stats.write_attempts + 1
                        t.last_write = { index = i, mesh_id = c.mesh_id, version = p.version, outcome = "uncertain" }
                        if journal then journal.writes[i] = { attempted = true, known = false } end
                        local result
                        if self.api.set_material_checked then
                            result = self.api.set_material_checked(context(e), claim_copy(c), i, before_write)
                        else
                            before_write(); result = self.api.set_material(c.mesh, i, false)
                        end
                        need(result ~= false, "material setter rejected")
                        if journal then
                            journal.writes[i].known = true
                            need(not self.cancelled, "reentrant event interrupted operation")
                        end
                        local after = self.api.get_material(c.mesh, i); t.reads = t.reads + 1
                        need(after == false, "material write readback failed")
                        t.last_write.outcome = "confirmed"
                        t.confirmed = t.confirmed + 1; self.stats.confirmed = self.stats.confirmed + 1
                    end
                end
            end
            self:_verify(e, c); self:_stable(c, p)
            for i = 0, p.material_count - 1 do
                local v = self.api.get_material(c.mesh, i); t.reads = t.reads + 1
                need(v == false, "material reenabled during event")
            end
            need(not self.cancelled, "reentrant event interrupted operation")
            if t.confirmed == confirmed then
                t.duplicates = math.min(t.duplicates + 1, self.limits.attempts)
            else t.duplicates = 0 end
            t.retries = 0
            t.status, t.error, t.material_version = "hidden", nil, p.version
            t.material_count, t.enable_count = p.material_count, p.enable_count
            self.stats.hidden = self.stats.hidden + 1
        end)
        if not ok then
            if not budget_limited then t.retries = math.min(t.retries + 1, self.limits.attempts) end
            t.status, t.error = "error", message(err)
            t.last_failure = { reason = t.error, attempt = t.attempts, evidence = c.evidence,
                key = c.key, role = c.role, revision = c.revision, creator_id = c.creator_id,
                owner_id = c.owner_id, input_id = c.input_id, generation = c.generation,
                mesh_id = c.mesh_id, last_write = copy(t.last_write) }
            error(t.error, 0)
        end
        self:_record(event, e, c, t.status)
        return receipt(t)
    end)
end

-- Explicit pre-recreate restoration. It keeps the old input certificate and leases
-- alive, but permanently stops forward events on this handle before any reads.
function Manager:restore(handle)
    return self:_run("restore", handle, nil, function()
        need(self.restore_enabled, "material restoration unavailable")
        local e = self.entries[handle]
        need(e and e.status == "active" and e.generation == self.generation, "owner not active/current")
        need(not self.cancelled, "reentrant event interrupted operation")
        if e.restored then return { status = "restored", owned_materials_restored = true } end
        e.restoring = true
        local plan = {}
        -- Preflight every retained journal before re-enabling a single material.
        for _, journal in pairs(e.journals) do
            local c, t = journal.claim, e.targets[journal.claim.key]
            need(not journal.invalidated, "material reconstruction not certified for restoration")
            need(t and t.journal == journal and same_claim(t.claim, c), "material journal no longer current")
            self:_verify(e, c)
            local p = self:_probe(c)
            need(p.ready and p.version == journal.version and p.material_count == journal.material_count
                and p.enable_count == journal.enable_count, "material journal graph changed")
            for i, write in pairs(journal.writes) do
                need(write.known and not write.restore_unknown, "material write outcome unknown")
                if journal.original[i] == true then
                    local value = self.api.get_material(c.mesh, i)
                    need(type(value) == "boolean", "material restore read unavailable")
                    need(not self.cancelled, "reentrant event interrupted operation")
                    need(value or not write.restore_known, "known material restore not observed")
                    if value == false then plan[#plan + 1] = { journal = journal, index = i, write = write, probe = p } end
                end
            end
            self:_stable(c, p)
        end
        local restored = 0
        for _, item in ipairs(plan) do
            local journal, write, c = item.journal, item.write, item.journal.claim
            self:_verify(e, c); self:_stable(c, item.probe)
            local value = self.api.get_material(c.mesh, item.index)
            need(type(value) == "boolean", "material restore prewrite read unavailable")
            need(not self.cancelled, "reentrant event interrupted operation")
            if not value then
                local function guard()
                    self:_write_guard(e, c)
                    need(e.restoring and not e.restored and e.targets[c.key]
                        and e.targets[c.key].journal == journal and journal.writes[item.index] == write,
                        "material restore operation changed")
                    return true
                end
                write.restore_attempted, write.restore_unknown = true, true
                local called, ok, state = pcall(self.api.restore_material_checked,
                    context(e), claim_copy(c), item.index, guard, copy(item.probe))
                if called and ok == false and state == "not_submitted" then
                    write.restore_unknown = nil
                    error("visibility: material restore setter not submitted", 0)
                end
                need(called and ok == true, "material restore setter outcome unknown")
                write.restore_unknown, write.restore_known = nil, true
                need(not self.cancelled, "reentrant event interrupted operation")
                need(self.api.get_material(c.mesh, item.index) == true, "material restore readback failed")
                restored = restored + 1
            end
        end
        for _, journal in pairs(e.journals) do
            self:_verify(e, journal.claim)
            self:_stable(journal.claim, { ready = true, version = journal.version,
                material_count = journal.material_count, enable_count = journal.enable_count })
            for i, write in pairs(journal.writes) do
                if journal.original[i] == true then
                    need(not write.restore_unknown and self.api.get_material(journal.claim.mesh, i) == true,
                        "material restoration not observed")
                    need(not self.cancelled, "reentrant event interrupted operation")
                end
            end
        end
        self:_owner_valid(e)
        e.restored = true
        self:_record("restore", e, nil, "owned material writes restored; forward events suspended")
        return { status = "restored", owned_materials_restored = true, restored = restored }
    end)
end

function Manager:destroy(handle)
    return self:_run("destroy", handle, nil, function()
        if self.retired[handle] then return true end
        local e = self.entries[handle]; need(e ~= nil, "unknown handle")
        if e.status ~= "retiring" then self:_unregister(e) end
        self:_record("destroy", e, nil, "retiring; no material restore")
        return self:_cleanup(handle, e)
    end)
end
function Manager:scene(generation)
    return self:_run("scene", nil, nil, function()
        need(integer(generation, self.generation + 1, 2147483647), "scene generation must advance")
        self.generation = generation
        for _, e in pairs(self.entries) do if e.status ~= "retiring" then self:_unregister(e) end end
        local errors = {}
        local pending = {}; for h, e in pairs(self.entries) do pending[#pending + 1] = { h, e } end
        for _, pair in ipairs(pending) do
            local ok, err = self:_cleanup(pair[1], pair[2]); if not ok then errors[#errors + 1] = err end
        end
        if #errors > 0 then return nil, table.concat(errors, "; ") end
        return true
    end)
end
function Manager:collect()
    return self:_run("collect", nil, nil, function()
        local pending, errors = {}, {}
        for h, e in pairs(self.entries) do if e.status == "retiring" then pending[#pending + 1] = { h, e } end end
        for _, pair in ipairs(pending) do
            local ok, err = self:_cleanup(pair[1], pair[2]); if not ok then errors[#errors + 1] = err end
        end
        if #errors > 0 then return nil, table.concat(errors, "; ") end
        return true
    end)
end
function Manager:status(handle)
    local e = self.entries[handle]
    if not e then
        if self.retired[handle] then return copy(self.retired[handle]) end
        return nil, "visibility: unknown handle"
    end
    local out = { key = e.key, status = e.status, owner_id = e.owner_id, input_id = e.input_id,
        generation = e.generation, evidence = e.evidence, held_refs = #e.refs,
        protected = copy(e.protection_evidence), cleanup_error = e.cleanup_error, targets = {} }
    if e.journals then
        out.restoring, out.owned_materials_restored = e.restoring == true, e.restored == true
        out.material_journals = {}
        for id, journal in pairs(e.journals) do
            out.material_journals[id] = { key = journal.claim.key, mesh_id = journal.claim.mesh_id,
                creator_id = journal.claim.creator_id, version = journal.version,
                original = copy(journal.original), writes = copy(journal.writes), invalidated = journal.invalidated == true }
        end
    end
    for k, t in pairs(e.targets) do out.targets[k] = receipt(t) end
    return out
end
function Manager:diagnostics()
    return { generation = self.generation, entries = self.count, held_refs = self.held_refs,
        stats = copy(self.stats), history = copy(self.history) }
end
return Visibility
