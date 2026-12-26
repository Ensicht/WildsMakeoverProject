-- Run from the repository root: lua54 tests/npc_scene_reclamation.lua
local Reclamation = assert(loadfile("src/runtime/NpcSceneReclamation.lua"))()
local start = "app.EnvironmentManager.evSceneLoadBefore"
local warp = "app.mcFastTravel.setupLoadingEvent"

local function fixture(skeleton_lifetime)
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
    end, function()
        env.sks_queries = (env.sks_queries or 0) + 1
        return env.sks
    end, skeleton_lifetime)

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

local function companion(env)
    local log = {begin = 0, read = 0, drain = 0, cancel = 0, ticket = 7, status = "pending"}
    env.sks = {
        schema = "wmp.sks.scene_lifetime.v1",
        begin = function(generation)
            log.begin = log.begin + 1
            log.generation = generation
            if log.on_begin then return log.on_begin() end
            return log.ticket
        end,
        state = function(ticket)
            assert(ticket == log.ticket)
            log.read = log.read + 1
            return log.status
        end,
        drain = function(ticket)
            assert(ticket == log.ticket)
            log.drain = log.drain + 1
            if log.on_drain then log.on_drain() end
        end,
        cancel = function(ticket)
            assert(ticket == log.ticket)
            log.cancel = log.cancel + 1
        end,
    }
    return log
end

-- An ordinary refresh must not participate. After a genuine load starts,
-- both owners must retire before one collection, with a single drain request.
do
    local env, driver, _, reclaim = fixture()
    local sks = companion(env)
    assert(not env.work() and env.sks_queries == nil)
    assert(reclaim:prepare(driver, 11, "start", "scene_identity_fallback") == nil)
    assert(sks.begin == 0 and env.sks_queries == nil)
    env.drain()
    assert(not env.work() and env.calls == 0)

    env, driver, _, reclaim = fixture()
    sks = companion(env)
    local task = assert(env.prepare())
    assert(sks.begin == 1 and sks.generation == 11)
    assert(not env.prepare() and sks.begin == 1)
    assert(reclaim:arm(task))
    env.drain()
    env.loading = false
    assert(env.work() and sks.read == 0 and sks.drain == 0 and env.calls == 0)
    env.loading = true
    driver.cleanup = {{info = {generation = 10}}}
    assert(env.work() and sks.read == 0 and sks.drain == 0 and env.calls == 0)
    driver.cleanup = {}
    sks.on_drain = function() assert(env.work() and sks.drain == 1 and env.calls == 0) end
    assert(env.work() and sks.drain == 1 and sks.read == 2 and env.calls == 0)
    assert(env.work() and sks.drain == 1 and sks.read == 3 and env.calls == 0)
    sks.status = "drained"
    env.on_collect = function()
        assert(reclaim.collecting == task and reclaim.pending == nil and task.sks_status == "drained")
    end
    assert(not env.work() and sks.drain == 1 and sks.cancel == 1 and env.calls == 1)
    local report = reclaim:report()
    assert(report.collections == 1 and report.coordinated_collections == 1)
    assert(report.last.sks_status == "drained" and report.last.sks_ticket == 7 and report.last.sks_drain_requested)
    assert(not env.work() and sks.cancel == 1 and env.calls == 1)
end

-- An SKS-only load can participate without NPC visibility support. An already
-- drained ticket does not require a redundant drop. An empty ticket has no owner.
do
    local env, driver, _, reclaim = fixture()
    local sks = companion(env)
    driver.count, driver.visibility = 0, nil
    sks.status = "drained"
    assert(reclaim:arm(env.prepare()))
    env.drain()
    assert(not env.work() and sks.drain == 0 and sks.cancel == 1 and env.calls == 1)
    assert(reclaim:report().last.old_visibility_refs == 0)
    env, driver, _, reclaim = fixture()
    sks = companion(env)
    sks.ticket = 0
    assert(reclaim:arm(env.prepare()))
    env.drain()
    assert(not env.work() and sks.read == 0 and sks.cancel == 0 and env.calls == 1)
    assert(reclaim:report().last.sks_status == "empty" and reclaim:report().coordinated_collections == 0)
    env, driver, _, reclaim = fixture()
    sks = companion(env)
    sks.ticket, driver.count, driver.visibility = 0, 0, nil
    assert(not env.prepare() and sks.begin == 1 and not env.work() and env.calls == 0)
end

-- Once a participant has published its contract, losing its acknowledgement
-- leaves this cycle to the regular collector.
do
    local env, _, _, reclaim = fixture()
    local sks = companion(env)
    sks.ticket = nil
    assert(not env.prepare() and not env.work() and env.calls == 0)
    assert(reclaim:report().last.reason == "sks_scene_lifetime_unavailable")
    env, _, _, reclaim = fixture()
    sks = companion(env)
    assert(reclaim:arm(env.prepare()))
    env.drain()
    env.sks = {}
    assert(not env.work() and sks.cancel == 1 and sks.read == 0 and env.calls == 0)
    assert(reclaim:report().last.reason == "sks_scene_lifetime_unavailable")
    env, _, _, reclaim = fixture()
    sks = companion(env)
    assert(reclaim:arm(env.prepare()))
    env.drain()
    assert(env.work() and sks.drain == 1)
    env.loading, sks.status = false, "drained"
    assert(not env.work() and sks.cancel == 1 and env.calls == 0)
    assert(reclaim:report().last.reason == "loading_ended")
end

-- SKS drain may synchronously change the native boundary. Consume its request
-- before calling it and revalidate the boundary and WMP retirement afterward.
for _, scenario in ipairs({"loading", "generation", "cancel", "error", "wmp_pending"}) do
    local env, driver, remote, reclaim = fixture()
    local sks = companion(env)
    assert(reclaim:arm(env.prepare()))
    env.drain()
    local reasons = {loading = "loading_ended", generation = "native_scene_changed",
        cancel = "game_closed", error = "sks_scene_cleanup_failed"}
    sks.on_drain = function()
        sks.status = "drained"
        if scenario == "loading" then env.loading = false
        elseif scenario == "generation" then remote.selection.generation = 12
        elseif scenario == "cancel" then reclaim:cancel("game_closed")
        elseif scenario == "error" then error("unknown SKS drain outcome fixture")
        elseif scenario == "wmp_pending" then driver.cleanup = {{info = {generation = 10}}} end
    end
    local pending = scenario == "wmp_pending"
    assert(env.work() == pending and sks.drain == 1 and env.calls == 0)
    if pending then
        driver.cleanup = {}
        assert(not env.work() and sks.drain == 1 and sks.cancel == 1 and env.calls == 1)
    else
        assert(not env.work() and sks.cancel == 1 and env.calls == 0)
        assert(reclaim:report().last.reason == reasons[scenario])
    end
end

-- A stale cancellation can never discard the current ticket.
do
    local env, driver, _, reclaim = fixture()
    local sks = companion(env)
    local old = assert(env.prepare())
    assert(reclaim:prepare(driver, 12, "start", start) == nil)
    assert(sks.cancel == 1 and reclaim:arm(old) == false)
    driver.generation = 12
    local new = assert(reclaim:prepare(driver, 13, "start", start))
    reclaim:cancel("stale_call", old)
    assert(sks.cancel == 1 and reclaim:arm(new))
    env.drain(13)
    sks.status = "drained"
    assert(not env.work() and env.calls == 1 and sks.cancel == 2)
end

-- Capability selection follows the live compatibility switch and required
-- functions, independent of the installed SKS version.
do
    local bridge = assert(loadfile("src/runtime/Compatibility/Sks.lua"))()
    local env = {}
    companion(env)
    local key = "__WMP_SksSceneLifetime_v1"
    local initial = rawget(_G, key)
    rawset(_G, key, env.sks)
    assert(bridge.scene_lifetime() == nil)
    assert(bridge.install() and bridge.scene_lifetime() == env.sks)
    local drain = env.sks.drain
    env.sks.drain = nil
    assert(bridge.scene_lifetime() == nil)
    env.sks.drain = drain
    assert(bridge.set_enabled(false) and bridge.scene_lifetime() == nil)
    assert(bridge.uninstall())
    rawset(_G, key, initial)
end

-- Loading waits for detached WMP instance repair references before asking SKS.
do
    local ready, passes = false, 0
    local skeleton = {has_scene_references = function() return true end,
        retire_loading_scene = function() passes = passes + 1; return ready end}
    local env, driver, _, reclaim = fixture(skeleton)
    local log = companion(env)
    log.on_drain = function() log.status = "drained" end
    assert(reclaim:arm(env.prepare()))
    env.drain()
    assert(env.work() and env.calls == 0 and passes == 1 and log.drain == 0)
    ready = true
    assert(env.work() == false and env.calls == 1 and passes == 2 and log.drain == 1)
    assert(reclaim:report().last.skeleton_retired == true)

    env, driver, _, reclaim = fixture(skeleton)
    driver.visibility.manager.held_refs = 0
    assert(reclaim:arm(env.prepare()))
    env.drain()
    assert(env.work() == false and env.calls == 1 and reclaim:report().last.skeleton_retired == true)
end

-- ST502 与 ST404 实测时，正常的快速移动不一定设置通用 Loading。
-- 测试同时覆盖可选接口、重复准备、关闭、迟到事件以及 SKS 回调中的重入。
do
    table.insert(package.searchers, 1, function(name)
        local path = name:match("^WildsMakeoverProject%.(.+)$")
        if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
    end)
    local Hooks = require("WildsMakeoverProject.Remote.SceneHooks")
    local Runtime = require("WildsMakeoverProject.Remote.Runtime")
    local before = "app.PlayerManager.evLoadBefore_FastTravel"
    local after = "app.PlayerManager.evSceneLoadEnd_FastTravel"
    for _,kind in ipairs({"present", "missing", "shape", "throw", "refused"}) do
        local events, callback = {}, {}
        local sdk = {}
        function sdk.find_type_definition()
            return {get_method=function(_,name)
                local special = name=="evLoadBefore_FastTravel"
                if special and kind=="missing" then return end
                return {name=name, special=special,
                    get_num_params=function() return (name=="setupLoadingEvent" or special and kind=="shape") and 1 or 0 end,
                    get_return_type=function() return {get_full_name=function() return "System.Void" end} end}
            end}
        end
        function sdk.hook(method, pre, post)
            if method.special then
                if kind=="refused" then return false end
                if kind=="throw" then error("no hook") end
            end
            callback[method.name]={pre,post}
        end
        local count=Hooks.install(sdk,function(k,id) events[#events+1]=k.."/"..id end)
        assert(count==(kind=="present" and 6 or 5))
        callback.setupLoadingEvent[1]()
        if kind=="present" then
            assert(callback.evLoadBefore_FastTravel[2](673)==673)
            assert(events[2]=="travel_load/"..before)
        end
        assert(callback.evSceneLoadEnd_FastTravel[2](531)==531)
        assert(events[1]=="black_start/"..warp and events[#events]=="end/"..after)
    end
    for _,case in ipairs({"ready","rig","no_sks","no_begin","prior","ordinary","title","late","cancel","reentrant","empty","repeated"}) do
        local count=0
        local api={
            has_scene_references=function() return true end,
            retire_loading_scene=function(_,window)
                count=count+1
                assert(window=="fast_travel")
                return case~="rig" or count>1
            end,
        }
        local env,_,remote,reclaim=fixture(api)
        remote.ready=true
        remote.state,remote.live_reload={}, {summary={}}
        local event=function(k,l) Runtime.scene_event(remote,k,l) end
        local sks
        if case~="no_sks" then
            sks=companion(env)
            sks.on_drain=function()
                sks.status="drained"
                if case=="reentrant" then event("end",after) end
            end
            if case=="empty" then sks.ticket=0 end
        end
        if case=="prior" then event("travel_load",before) end
        assert(reclaim:arm(env.prepare(case=="ordinary" and "start" or "black_start",case=="ordinary" and start or warp)))
        env.drain()
        remote.wait_fade=true
        env.loading=false
        for i=1,4 do event("black_start",warp);assert(env.work() and env.calls==0) end
        if case=="late" then event("end",after) end
        if case~="prior" and case~="no_begin" then event("travel_load",before) end
        if case=="cancel" then event("fade_end","app.CameraManager.onSceneLoadFadeIn") end
        if case=="title" then env.state="app.TitleState" end
        if case=="rig" then assert(env.work() and count==1 and sks.drain==0) end
        if case=="repeated" then event("black_start",warp);event("travel_load",before) end
        env.work()
        local success=case=="ready" or case=="rig" or case=="no_sks" or case=="empty" or case=="repeated"
        assert(env.calls==(success and 1 or 0),case)
        if success then assert(reclaim:report().last.window=="fast_travel") end
        if case=="reentrant" then assert(sks.drain==1 and not reclaim.pending) end
        event("end",after);event("travel_load",before);event("fade_end","app.CameraManager.onSceneLoadFadeIn")
        assert(not env.work() and env.calls==(success and 1 or 0))
        if sks and case~="empty" then assert(sks.cancel==1) end
        assert(not remote.travel_load_generation)
    end
end

-- Exercise first-load scheduling separately from normal scene retirement.
do
    local function original()
        local function failed() error("the new scene may not be dropped") end
        local e,d,r,c=fixture({retire_loading_scene=failed,has_scene_references=function()return true end})
        e.sks={begin=failed,drain=failed,cancel=failed,state=failed}
        e.state,e.loading="app.IngameSetupState",true
        assert(e.prepare()==nil)
        e.drain()
        r.last_scene_event="app.PlayerManager.evSceneLoadEnd"
        r.event_loading=false
        d.count=0
        d.visibility.manager.entries={{generation=d.generation}}
        e.mode=function() return e.current or "gameplay" end
        local h={capturing=function()return e.staging==true end,active=function()return not e.idle end}
        return e,d,r,c,h
    end
    local e,d,r,c,h=original()
    assert(c:setup_ready(d,r,h,e.mode) and not c:setup_ready(d,r,h,e.mode))
    for _=1,40 do assert(e.work()) end
    for n=1,33 do d.count=n;assert(e.work()) end
    e.current="unknown"
    e.staging=true
    for _=1,6 do assert(e.work()) end
    e.staging=false
    e.current="gameplay"
    for _=1,5 do assert(e.work()) end
    assert(e.calls==0)
    e.staging=true
    for _=1,10 do assert(e.work()) end
    e.staging=false
    d.static_inflight[1]=true
    assert(e.work() and e.calls==0)
    d.static_inflight[1]=nil
    assert(not e.work() and e.calls==1)
    assert(#d.visibility.manager.entries==1 and d.count==33)
    assert(c:report().last.window=="game_setup" and c:report().coordinated_collections==0)
    local n=e.reads
    for _=1,1000 do assert(not e.work()) end
    assert(e.reads==n and e.calls==1 and not c:setup_ready(d,r,h,e.mode))
    for _,v in ipairs({"off","title","new","fast","busy","missing","left","fade","changed","input","guard","error","status","gone","moving","again","empty","exit","edge","inactive","unload","reset","cinematic","noinfo","throw"}) do
        local x,a,b,g,s=original()
        if v=="off"then x.loading=false
        elseif v=="title"then x.state="app.TitleState"
        elseif v=="new"then a.generation=a.generation+1
        elseif v=="fast"then b.last_scene_event="app.PlayerManager.evSceneLoadEnd_FastTravel"
        elseif v=="busy"then b.event_loading=true
        elseif v=="missing"then s=nil
        elseif v=="noinfo"then x.mode=nil end
        if g:setup_ready(a,b,s,x.mode)then
            x.staging=v~="inactive"
            a.count=v=="empty" and 0 or 32
            assert(x.work() and x.calls==0)
            x.staging=false
            if v=="left"then x.loading=false
            elseif v=="fade"then b.last_scene_event="app.CameraManager.onSceneLoadFadeIn"
            elseif v=="changed"then b.selection.generation=99
            elseif v=="input"then x.state="app.IngameState"
            elseif v=="guard"then s.active=function()error("gone")end
            elseif v=="error"then s.capturing=function()error("gone")end
            elseif v=="status"then s.capturing=function()return "pending"end
            elseif v=="gone"then x.idle=true
            elseif v=="moving"then a.count=9
            elseif v=="again"then g:cancel("test");assert(not g:setup_ready(a,b,s,x.mode))
            elseif v=="empty"or v=="inactive"then assert(x.work())
            elseif v=="exit"then g:cancel("uninstall")
            elseif v=="edge"then local i=0;x.read=function() i=i+1;if i==2 then x.loading=false end end
            elseif v=="unload"then a.count=0
            elseif v=="reset"then x.current="unknown";assert(x.work());x.current="gameplay"
            elseif v=="cinematic"then x.current="cinematic"
            elseif v=="throw"then x.mode=function()error("invalid context")end; g.pending.mode=x.mode
            else error("unexpected setup "..v) end
        end
        for _=1,4 do x.work() end
        x.loading=false
        assert(not x.work() and x.calls==0,v)
    end
    -- An SDK callback or external provider may invalidate the active task before it returns.
    for _, step in ipairs({"arm", "arm_during", "provider", "replace", "provider_error", "mode", "capturing", "active", "window","actors", "nested", "unloading"}) do
        local x,a,b,g,s=original()
        local function reenter()
            if step=="arm" then g.generation=g.generation+1
            elseif step=="arm_during" then assert(not g:setup_ready(a,b,s,x.mode))
            elseif step=="nested" then assert(x.work())
            elseif step=="actors"then a.count=2
            else g:cancel("setup_left") end
        end
        if step=="arm" or step=="arm_during"then x.read=reenter end
        local live=s
        local function provider()
            if not x.staging then
                if step=="provider" then reenter()
                elseif step=="provider_error" then error("sks exited")end
            end
            return live
        end
        if g:setup_ready(a,b,s,x.mode,provider)then
            x.read=nil
            x.staging=true
            a.count=4
            assert(x.work())
            x.staging=false
            if step=="replace"then live={}
            elseif step=="mode"then g.pending.mode=function()reenter();return "gameplay" end
            elseif step=="capturing"then s.capturing=function()reenter();return false end
            elseif step=="active" or step=="actors"or step=="nested"then s.active=function()reenter();return true end
            elseif step=="window"then local i=0;x.read=function()i=i+1;if i==2 then reenter()end end
            elseif step=="unloading"then local i=0;x.read=function()i=i+1;if i==2 then b.event_loading=true end end end
            assert(not x.work(),step)
        else assert(step=="arm")end
        assert(x.calls==((step=="nested"or step=="arm_during")and 1 or 0),step)
        assert(not g.pending)
    end
end

-- Title, active play and first world setup must remain distinct even under optional integration.
do
    local bridge=assert(loadfile("src/runtime/Compatibility/Sks.lua"))()
    local e,_,_,engine=fixture()
    companion(e)
    local key="__WMP_SksSceneLifetime_v1"
    local saved=rawget(_G,key)
    rawset(_G,key,e.sks)
    bridge.observe_setup(engine)
    assert(not bridge.loading_first_roster() and e.reads==0)
    assert(bridge.install())
    e.loading=true
    for _,state in ipairs({"app.TitleState","app.IngameState","app.IngameSetupState"})do
        e.state=state
        assert(bridge.loading_first_roster()==(state=="app.IngameSetupState"))
    end
    e.loading=false
    assert(not bridge.loading_first_roster())
    e.loading="waiting"
    assert(not bridge.loading_first_roster())
    e.loading=true
    local mod="ShapeKeySystem_Core.FaceHold"
    local first=package.loaded[mod]
    local second={}
    package.loaded[mod]=second
    assert(bridge.scene_face_hold()==second)
    bridge.set_enabled(false)
    assert(not bridge.loading_first_roster() and not bridge.scene_face_hold())
    bridge.set_enabled(true)
    assert(bridge.loading_first_roster())
    assert(bridge.uninstall() and not bridge.loading_first_roster())
    assert(bridge.install() and not bridge.loading_first_roster())
    assert(bridge.uninstall())
    rawset(_G,key,saved)
    package.loaded[mod]=first
end

print("npc scene reclamation: load proof, WMP and SKS retirement, and once-only shared collection verified")

-- Extra coverage for one-shot loading budget compensation.
do
local checks=0
for _,case in ipairs({"closed","scene","foreign","loading","draining","first_throw","first_nil",
                       "unsupported","running","step_throw","step_nil","step_false","step_true","step_reentrant",
                       "same_task_cancel","other_task_cancel","check_throws","close_read","setup","setup_lost",
                       "travel","travel_lost","ticket","ticket_lost","direct_finalizer", "no_drop", "negative_drop", "tiny_drop", "bad_pre", "bad_post", "huge", "running_after", "no_pre_count", "no_post_count", "step_cancel", "step_amount"}) do
    local env,d,r,s=fixture()
    local setup=case:sub(1,5)=="setup"
    local travel=case:sub(1,6)=="travel"
    local ticket=case:sub(1,6)=="ticket"
    local cancels=0
    local ended=false
    if ticket then
        env.sks={begin=function()return 2 end,cancel=function()cancels=cancels+1 end,
            state=function()return ended and case=="ticket_lost" and "pending" or "drained" end}
    end
    local task
    if setup then
        env.state="app.IngameSetupState"
        assert(env.prepare()==nil)
        env.drain()
        r.last_scene_event="app.PlayerManager.evSceneLoadEnd"
        r.event_loading=false
        d.count=2
        local staged=true
        local hold={capturing=function()return staged end,active=function()return not ended or case~="setup_lost" end}
        assert(s:setup_ready(d,r,hold,function()return "gameplay" end))
        task=s.pending
        assert(env.work())
        staged=false
    else
        task=assert(travel and env.prepare("black_start","app.mcFastTravel.setupLoadingEvent")or env.prepare())
        assert(s:arm(task));env.drain()
        if travel then
            env.loading=false; r.event_loading=true;r.wait_fade=true;r.travel_load_generation=11
        end
    end

    local calls,steps=0,0
    local entered=false
    if case=="direct_finalizer" then
        collectgarbage("stop")
        collectgarbage("generational",1,100)
        setmetatable({}, {__gc=function()
            entered=s.collecting==task and not env.work()
            s:cancel("runtime_closed")
        end})
    end
    s.collect=function(mode,n)
        assert(s.collecting==task and not s.pending and not env.work())
        if mode=="collect" then
            calls=calls+1;ended=true
            if case=="first_throw"then error("first") end
            if case=="first_nil"then return end
            if case=="direct_finalizer" then return collectgarbage("collect") end
            if case=="closed"then s:cancel("runtime_closed") end
            if case=="scene"then s:prepare(d,12,"start","app.EnvironmentManager.evSceneLoadBefore") end
            if case=="foreign"then d.generation=12 end
            if case=="loading"then env.loading=false; r.event_loading=false end
            if case=="travel_lost"then r.wait_fade=false end
            if case=="draining"then d.cleanup={{info={generation=9}}} end
            if case=="same_task_cancel"then s:cancel("closed",task) end
            if case=="other_task_cancel"then s:cancel("stale",{}) end
            if case=="close_read"then env.read=function()s:cancel("closed")end end
            return 0
        elseif mode=="isrunning" then
            if case=="check_throws"then error("probe")end
            return case=="running" or (case=="running_after" and ended) or (case=="unsupported" and true) or false
        else
            if mode=="count" then
                if not ended then
                    if case=="bad_pre" then return 0/0 end
                    if case=="no_pre_count" then error("no count") end
                    if case=="huge" then return 0x100000010 end
                    return 53864.99
                end
                if case=="no_drop" then return 53864.99 end
                if case=="negative_drop" then return 58000 end
                if case=="tiny_drop" then return 53864.10 end
                if case=="bad_post" then return math.huge end
                if case=="no_post_count" then error("no count") end
                return 27482.11
            end
            assert(mode=="step" and n==26382)
            if case=="step_cancel" then s:cancel("stop", task) end
            steps=steps+1
            if case=="step_throw"then error("unknown outcome") end
            if case=="step_nil"then return nil end
            if case=="step_reentrant"then assert(not s:prepare(d,12,"start","app.EnvironmentManager.evSceneLoadBefore"))end
            return case=="step_true"
        end
    end
    assert(not env.work() and not env.work() and not s.pending and not s.collecting)
    assert(calls==1 and cancels==(ticket and 1 or 0),case)
    assert(s.collections==(case=="first_throw"and 0 or 1),case)
    local wanted=case:sub(1,5)=="step_" or case=="other_task_cancel" or case=="travel" or case=="setup" or case=="ticket"
    assert(steps==(wanted and 1 or 0),case..":"..tostring(task.extra_step))
    if case=="direct_finalizer"then assert(entered and task.skip_step)end
    if case=="step_false"or case=="step_true"then assert(task.extra_step=="returned")end
    if case=="step_nil"or case=="step_throw"then assert(task.extra_step=="unknown")end
    if case=="step_amount" then
        assert(s:report().last.budget_step=="returned" and s:report().last.budget_kib==26382)
    end
    checks=checks+1
end
io.stderr:write("guarded scene fixtures passed ",checks,"\n")
end
