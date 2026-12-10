-- Replay the exact author's Guard and the same helper embedded in the companion.
local input = assert(load(io.read("a"), "=cleanup replay inputs", "t", {}))()
local calls = {full=0, incremental=0, extra=0}
local env = setmetatable({
    require = function(name)
        assert(name == "ShapeKeySystem_Core.Writer")
        return {}
    end,
    sdk = {
        find_type_definition = function()
            return {get_method = function() return {} end}
        end,
    },
    collectgarbage = function(mode)
        if mode == "collect" then calls.full = calls.full + 1
        elseif mode == "step" then calls.incremental = calls.incremental + 1
        else error("unexpected collector mode") end
    end,
    extra = function() calls.extra = calls.extra + 1 end,
}, {__index = _G})
local Cleanup = assert(load(input.cleanup, "@WMPDependencyCompatibility/SksCleanup.lua", "t", env))()
local function load_guard(source)
    return assert(load(source, "@ShapeKeySystem_Core/Guard.lua", "t", env))()
end

local legacy = load_guard(input.old_guard)
local old = Cleanup.new(env)
assert(old:prepare(legacy) and old.reason == "collect_only_verified")
old:release(legacy, true)
assert(calls.full == 0 and old.skipped_full_gc == 1 and old.authentications == 1)
old:release(legacy, false)
assert(calls.full == 1 and old.original_calls == 1)
env.collectgarbage("step")
assert(calls.incremental == 1)

local guard = load_guard(input.new_guard)
local release, hold = guard.release_refs, guard.hold
local fallback = load_guard(input.new_guard)
local current = Cleanup.new(env)
local full_start = calls.full
assert(current:prepare(guard) and current.reason == "held_collect_verified")
assert(current:release(guard, true) == true)
assert(guard.held == false and calls.full == full_start)
assert(current:release(guard, true) == false)
assert(current.already_released == 1 and current.skipped_full_gc == 1)
guard.hold()
assert(current:release(guard, true) == true and guard.held == false and current.skipped_full_gc == 2)

assert(current:release(guard, false) == false and calls.full == full_start)
guard.hold()
assert(current:release(guard, false) == true and calls.full == full_start + 1 and guard.held == false)
assert(current.original_calls == 2 and guard.release_refs == release and guard.hold == hold)

-- Equal behavior on unusual state, even if another script supplied it.
guard.held, fallback.held = "external", "external"
local prior = calls.full
assert(current:release(guard, true) == fallback.release_refs())
assert(guard.held == fallback.held and current.reason == "release_refs_held_state_unknown"
    and calls.full == prior + 2)
local proxy = {release_refs=release, held=true}
guard.hold()
assert(current:release(proxy, true) == true and guard.held == false and proxy.held == true)
assert(current.reason == "release_refs_guard_changed")

-- A shifted defining slot is still the same branch. An extra side effect or
-- a different collector mode is not admitted.
local shifted = load_guard("local unrelated; " .. input.new_guard)
local normalized = Cleanup.new(env)
assert(normalized:release(shifted, true) == true and normalized.skipped_full_gc == 1)
local extra_source, count = input.new_guard:gsub('collectgarbage%("collect"%)', 'extra(); collectgarbage("collect")')
assert(count == 1)
local changed = load_guard(extra_source)
assert(normalized:release(changed, true) == true and calls.extra == 1)
assert(normalized.reason:match("release_refs_has_extra_effects$") and normalized.original_calls == 1)
local another = load_guard((input.new_guard:gsub('collectgarbage%("collect"%)', 'collectgarbage("step")')))
assert(normalized:release(another, true) == true and calls.incremental == 2 and normalized.original_calls == 2)
assert(normalized.skipped_full_gc == 1)

local summary = current:snapshot()
assert(summary.calls == summary.skipped_full_gc + summary.original_calls + summary.already_released)
assert(summary.authentications == 1)
print("1.24.0 collect-only; 1.26.0 held bool, no-op, disabled, unknown and altered closure paths passed")
