-- Run from the repository root: lua54 tests/npc_scene_reclamation.lua
local Reclamation = assert(loadfile("src/runtime/NpcSceneReclamation.lua"))()
local start = "app.EnvironmentManager.evSceneLoadBefore"
local warp = "app.mcFastTravel.setupLoadingEvent"

local function fixture()
    local env = {state = "app.IngameState", loading = false, reads = 0, binds = 0, calls = 0}
    local flow = {}
    local sdk = {get_managed_singleton = function(name)
        assert(name == "app.GameFlowManager")
        env.reads = env.reads + 1
        return flow
    end, find_type_definition = function(name)
        assert(name == "app.GameFlowManager")
        env.binds = env.binds + 1
        return {
            get_field = function(_, field)
                assert(field == "_CurrentGameState")
                return {get_data = function(_, owner)
                    assert(owner == flow)
                    if env.state then
                        return {get_type_definition = function()
                            return {get_full_name = function() return env.state end}
                        end}
                    end
                end}
            end,
            get_method = function(_, method)
                assert(method == "get_Loading")
                return {call = function(_, owner)
                    assert(owner == flow)
                    if env.read then env.read() end
                    return env.loading
                end}
            end,
        }
    end}

    local visibility = {generation = 10, count = 1, retiring = {},
        manager = {generation = 10, count = 1, held_refs = 1, entries={{generation = 10}}}}
    local driver = {generation = 10, count = 1, visibility = visibility, cleanup = {}, static_inflight = {}}
    local remote = {selection = {generation = 10}, event_loading = false, driver = {busy = {}, preparing = {}}}
    local reclamation = Reclamation.new(sdk, function(mode)
        assert(mode == "collect")
        env.calls = env.calls + 1
        if env.on_collect then env.on_collect() end
    end)

    function env.drain(generation)
        generation = generation or 11
        visibility.generation, visibility.count = generation, 0
        visibility.manager.generation, visibility.manager.count, visibility.manager.held_refs = generation, 0, 0
        visibility.manager.entries = {}
        driver.generation, driver.count = generation, 0
        remote.selection.generation, remote.event_loading = generation, true
        env.loading = true
    end
    function env.prepare(kind, label)
        return reclamation:prepare(driver, 11, kind or "start", label or start)
    end
    function env.work() return reclamation:work(driver, remote) end
    return env, driver, remote, reclamation
end

-- Dormant calls neither access REF nor do GC. Only the actual native events arm.
do
    local env, driver, _, reclaim = fixture()
    for _ = 1, 5 do assert(env.work() == false) end
    assert(env.reads == 0 and env.binds == 0)
    assert(reclaim:prepare(driver, 11, "start", "scene_identity_fallback") == nil)
    assert(env.work() == false and env.calls == 0)
end

-- One actor is enough when there is an actual old WMP cohort. Both a same-field
-- and a different-field native scene load use the same fresh-generation proof.
for _, event in ipairs({{"start", start}, {"black_start", warp}}) do
    local env, driver, _, reclaim = fixture()
    local task = assert(env.prepare(table.unpack(event)))
    assert(env.work() == false and env.calls == 0)
    assert(reclaim:prepare(driver, 11, event[1], event[2]) == nil)
    assert(reclaim:arm(task))
    assert(reclaim:prepare(driver, 11, "start", start) == nil)
    env.drain()
    assert(env.work() == false and env.calls == 1)
    local report = reclaim:report()
    assert(report.collections == 1 and report.last.generation == 11 and report.last.trigger == event[2])
    assert(report.last.status == "collected" and report.last.old_visibility_refs == 1)
    local reads = env.reads
    assert(env.work() == false and env.reads == reads and env.binds == 1 and env.calls == 1)
end

-- Do not run while any write or logical reference in the retiring cohort survives.
do
    local env, driver, remote, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    env.loading = false
    assert(env.work() and env.calls == 0)
    env.loading = true
    for _, block in ipairs({
        {driver, "explicit_reload", {}}, {driver, "cleanup", {{info = {generation = 10}}}},
        {driver, "cleanup", {{}}},
        {driver, "static_inflight", {key = true}},
        {driver.visibility, "busy", true}, {driver.visibility.manager, "busy", true},
        {driver.visibility, "pending_scene", 11}, {driver.visibility, "orphan_cleanup", true},
        {driver.visibility, "retiring", {[{generation = 10}] = true}},
        {driver.visibility.manager, "entries", {{generation = 10}}},
        {remote.driver, "busy", {key = true}},
        {remote.driver, "preparing", {key = true}},
    }) do
        local object, field, value = table.unpack(block)
        local old = object[field]
        object[field] = value
        assert(env.work() and env.calls == 0, field)
        object[field] = old
    end
    assert(env.work() == false and env.calls == 1)
end

-- Ignore startup/read-save/title processes and never collect after decay or cancellation.
for _, bad_state in ipairs({"app.TitleState", "app.LogoState", "app.IngameSetupState", "app.IngameCleanupState"}) do
    local env, _, _, reclaim = fixture()
    env.state = bad_state
    assert(env.prepare() == nil and env.work() == false and env.calls == 0)
    env, _, _, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    env.state = bad_state
    assert(env.work() == false and env.calls == 0 and reclaim:report().last.reason == "gameplay_loading_unverified")
end
do
    local env, driver, remote, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    driver.cleanup = {{info = {generation = 10}}}
    assert(env.work() and env.calls == 0)
    env.loading, driver.cleanup = false, {}
    assert(env.work() == false and env.calls == 0 and reclaim:report().last.reason == "loading_ended")
    assert(env.work() == false and env.calls == 0)
    env, driver, remote, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    remote.selection.generation = 12
    assert(env.work() == false and reclaim:report().last.reason == "native_scene_changed")
    env, driver, remote, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    reclaim:cancel("runtime_closed")
    assert(env.work() == false and env.calls == 0 and reclaim:report().last.reason == "runtime_closed")
end

-- Actual Loading can outlive the Lua load-end hook and new-generation NPCs
-- can assemble during that interval. They do not delay retirement of the old cohort.
do
    local env, driver, remote, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    remote.event_loading, remote.wait_fade = false, false
    driver.count, driver.visibility.count = 1, 1
    driver.cleanup = {{info = {generation = 11}}}
    driver.visibility.manager.count, driver.visibility.manager.held_refs = 1, 32
    driver.visibility.manager.entries = {{generation = 11}}
    assert(env.work() == false and env.calls == 1)
end

-- Losing the native boundary during readback, an overlapping scene, and failed
-- or reentrant GC are all terminal for that original scene's request.
do
    local env, driver, _, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    env.read = function() reclaim:cancel("scene_settled") end
    assert(env.work() == false and env.calls == 0)
    env, driver, _, reclaim = fixture()
    local old = assert(env.prepare())
    assert(reclaim:prepare(driver, 12, "start", start) == nil)
    assert(reclaim:arm(old) == false and env.work() == false)
    env, driver, _, reclaim = fixture()
    assert(reclaim:arm(env.prepare()))
    env.drain()
    env.on_collect = function()
        assert(env.work() == false and env.calls == 1)
        assert(reclaim:prepare(driver, 12, "start", start) == nil)
        error("unknown outcome fixture")
    end
    assert(env.work() == false and env.calls == 1)
    assert(reclaim:report().collections == 0 and reclaim:report().last.status == "unknown")
    assert(env.work() == false and env.calls == 1)
end

print("npc scene reclamation: native load, old leases, same-stage loads, and once-only collection verified")