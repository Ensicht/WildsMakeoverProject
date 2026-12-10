-- Only the explicit SKS drop_rigs call site may use this helper.
local Cleanup = {}
Cleanup.__index = Cleanup

local function checked_bounds(info)
    assert(info.linedefined > 0 and info.lastlinedefined >= info.linedefined
        and info.lastlinedefined - info.linedefined <= 16 and info.lastlinedefined <= 20000,
        "release_refs_definition_unavailable")
end

local function held_owner(fn, env, dbg, info, actual)
    local table_name, owner = dbg.getupvalue(fn, 1)
    local env_name, captured_env = dbg.getupvalue(fn, 2)
    assert(table_name == "G" and type(owner) == "table" and env_name == "_ENV" and captured_env == env,
        "changed_release_refs_closure")

    local blank = string.rep("\n", info.linedefined - 1)
    local tail = string.rep("\n", info.lastlinedefined - info.linedefined)
    local function reference(prefix)
        local source = blank .. prefix .. "local G = {}; return function() "
            .. "if not G.held then return false end; G.held = false; collectgarbage('collect'); return true"
            .. tail .. " end"
        local canonical = assert(env.load(source, "=WMP_held_collect_reference", "t", env))()
        return env.string.dump(canonical, true)
    end

    -- Keep the whole prototype identical except for the enclosing slot that
    -- supplies the already-proven Guard table. Moving a local ahead of G
    -- changes this descriptor without changing the release contract.
    local zero, one = reference(""), reference("local unused; ")
    assert(#zero == #one and #actual == #zero, "release_refs_has_extra_effects")
    local index = 1
    while zero:byte(index) == one:byte(index) and index <= #zero do index = index + 1 end
    assert(zero:byte(index) == 0 and one:byte(index) == 1
        and zero:sub(index + 1) == one:sub(index + 1), "held_reference_layout_unavailable")
    assert(actual:sub(1, index - 1) == zero:sub(1, index - 1)
        and actual:sub(index + 1) == zero:sub(index + 1), "release_refs_has_extra_effects")
    return owner
end

local function pure_full_gc(fn, env)
    local dbg = assert(env.debug, "debug_unavailable")
    local info = assert(dbg.getinfo(fn, "Su"), "function_metadata_unavailable")
    assert(info.what == "Lua" and info.source:gsub("\\", "/"):match("ShapeKeySystem_Core/Guard%.lua$"),
        "not_original_guard")
    assert(info.nparams == 0 and info.isvararg == false, "changed_release_refs_closure")
    checked_bounds(info)

    local actual = env.string.dump(fn, true)
    if info.nups == 2 then return held_owner(fn, env, dbg, info, actual) end
    local name, value = dbg.getupvalue(fn, 1)
    assert(info.nups == 1 and name == "_ENV" and value == env, "changed_release_refs_closure")
    local blank, tail = string.rep("\n", info.linedefined - 1),
        string.rep("\n", info.lastlinedefined - info.linedefined)
    for _, body in ipairs({
        "collectgarbage('collect')",
        "return collectgarbage('collect')",
        "local collect = collectgarbage; collect('collect')",
    }) do
        local source = blank .. "return function() " .. body .. tail .. " end"
        local reference = assert(env.load(source, "=WMP_collect_only_reference", "t", env))()
        if actual == env.string.dump(reference, true) then return end
    end
    error("release_refs_is_not_pure_full_gc", 0)
end

function Cleanup.new(env)
    return setmetatable({ env = env or _G, proofs = setmetatable({}, {__mode = "k"}),
        calls = 0, skipped_full_gc = 0, original_calls = 0, already_released = 0, authentications = 0,
        checked = false, verified = false, reason = "not_checked" }, Cleanup)
end

function Cleanup:prepare(guard)
    local original = guard.release_refs
    local proof = type(original) == "function" and self.proofs[original]
    if not proof then
        self.authentications = self.authentications + 1
        local ok, owner_or_failure = pcall(pure_full_gc, original, self.env)
        local success = owner_or_failure and "held_collect_verified" or "collect_only_verified"
        proof = {verified = ok, owner = ok and owner_or_failure or nil,
            reason = ok and success or tostring(owner_or_failure)}
        if type(original) == "function" then self.proofs[original] = proof end
    end
    self.checked, self.verified, self.reason = true, proof.verified, proof.reason
    if proof.owner and (not rawequal(proof.owner, guard) or getmetatable(guard) ~= nil) then
        self.verified, self.reason = false, "release_refs_guard_changed"
    end
    return self.verified, proof.owner ~= nil
end

function Cleanup:release(guard, enabled)
    self.calls = self.calls + 1
    if enabled then
        local verified, tracks_held = self:prepare(guard)
        if verified and not tracks_held then
            self.skipped_full_gc = self.skipped_full_gc + 1
            return
        elseif verified then
            local held = rawget(guard, "held")
            if held == false then
                self.already_released = self.already_released + 1
                return false
            elseif held == true then
                rawset(guard, "held", false)
                self.skipped_full_gc = self.skipped_full_gc + 1
                return true
            end
            self.verified, self.reason = false, "release_refs_held_state_unknown"
        end
    end
    self.original_calls = self.original_calls + 1
    return guard.release_refs()
end

function Cleanup:snapshot()
    return {checked = self.checked, verified = self.verified, reason = self.reason,
        calls = self.calls, skipped_full_gc = self.skipped_full_gc, original_calls = self.original_calls,
        already_released = self.already_released, authentications = self.authentications,
        scope = "SKS drop_rigs only; normal REF GC unchanged"}
end

return Cleanup
