-- lua tests/npc_registration.lua [--measure [--stdin]]
-- For a read-only comparison, pipe git show <revision>:src/runtime/Skeleton.lua
-- into the same command with --measure --stdin. No live SDK or game files.
local source = arg[2] == "--stdin" and io.read("a") or nil
local function fixture(count, methods, events)
    local run = {time = 0, wraps = 0, checks = 0, gui = 0, named = 0, typed = 0, faults = 0, child_reads = 0, actor = {}, args = {}}
    local hooks, callbacks = {}, {}
    local function none() end
    local function definition(name)
        return {get_full_name = function() return name end}
    end
    local function node(name)
        local obj = {name = name}
        local transform = {get_GameObject = obj}
        obj.get_Name, obj.get_Transform = name, transform
        function obj:call(key)
            run.named = run.named + 1
            if key == "get_Child" then run.child_reads = run.child_reads + 1 end
            return self[key]
        end
        transform.call = obj.call
        return obj, transform
    end
    local character_type = definition("app.NpcCharacter")
    local function actor(i)
        local id = ("NPC101_00_%03d"):format(i)
        local root, parent = node(id)
        local child, first = node("helper")
        local chest, second = node("native_chest")
        parent.get_Child, first.get_Next = first, second
        local obj = {address = i, root = root, chest = chest}
        function obj:get_address() return self.address end
        function obj:get_reference_count() return 2 end
        function obj:get_type_definition() return character_type end
        function obj:get_field(key) if key == "_NpcID" then return id end end
        function obj:call(key)
            if key == "get_Valid" and events then return not self.waiting end
            if key == "get_GameObject" then return self.root end
            if key == "getParts" then return self.chest end
        end
        root["getComponent(System.Type)"] = obj
        run.actor[i], run.args[i] = obj, {[2] = i}
        return obj
    end
    for i = 1, count do actor(i) end
    local gui = {get_field = function() return {call = function() return true end} end}
    local manager = {call = function(_, key, id)
        assert(key == "getGUI(app.GUIID.ID)" and id == 42)
        run.gui = run.gui + 1
        if run.open then return gui end
    end}
    local scene = {get_address = function() return 10 end}
    local roster = {}
    function roster:call(key,index)
        assert(key=="findNpcInfo_NpcId(app.NpcDef.ID_Fixed)")
        run.lookups=(run.lookups or 0)+1
        if run.present and run.present[index] then
            local info={}
            function info:call(k)
                if k=="get_CharacterValid" then return true end
                if k=="get_NpcAccessor" then return self end
                if k=="get_Character" then return run.actor[index] end
            end
            return info
        end
    end
    local function lookup(name)
        if events and name=="app.NpcDef.ID_Fixed" then
            return {get_fields=function()
                local fields={}
                for i=1,count do
                    fields[i]={get_data=function()return i end,
                        get_name=function()return run.actor[i].root.name end}
                end
                return fields
            end}
        end
        if events and name=="app.NpcCharacter" then
            return {get_method=function(_, key)
                if key=="update" then return key end
                return {key=key,is_static=function()return false end,
                    get_num_params=function()return 0 end,
                    get_declaring_type=function()return character_type end,
                    get_return_type=function()return definition("System.Void")end}
            end}
        end
        if name=="app.GameFlowManager" and events=="with_load" then
            return {get_method=function(_,key)
                if key=="get_Loading" then return {call=function() return run.loading end} end
            end}
        end
        if name == "via.SceneManager" then return {} end
        if name == "app.NpcCharacter" or name == "app.EnvironmentManager" or name == "app.PlayerManager" then
            return {get_method = function(_, key) return key end}
        end
        if name == "app.GUIID.ID" then
            return {get_field = function() return {get_data = function() return 42 end} end}
        end
        if not methods then return end
        local types = {["via.GameObject"] = {get_Name = "System.String", get_Transform = "via.Transform"},
            ["via.Transform"] = {get_GameObject = "via.GameObject", get_Child = "via.Transform", get_Next = "via.Transform"},
            ["app.GUIManager"] = {["getGUI(app.GUIID.ID)"] = "app.GUIBase"}}
        local service = types[name]
        if not service then return end
        return {get_method = function(_, key)
            local result = service[key]
            if not result then return end
            local gui_method = name == "app.GUIManager"
            if gui_method then run.menu_lookups = (run.menu_lookups or 0) + 1 end
            return {
                is_static = function() return methods == "incompatible" end,
                get_num_params = function() return gui_method and 1 or 0 end,
                get_param_types = function() return gui_method and {definition(methods == "bad_gui_parameter" and "System.String" or "app.GUIID.ID")} or {} end,
                get_declaring_type = function()
                    return definition(methods == "inherited" and ("parent." .. name) or name)
                end,
                get_return_type = function() return definition(result) end,
                call = function(_, obj, id)
                    run.typed = run.typed + 1
                    if gui_method then
                        run.gui_typed = (run.gui_typed or 0) + 1
                        if methods == "lost_gui" then error("stale interface") end
                        return manager:call(key, id)
                    end
                    if key == "get_Child" then
                        if methods == "fault" then run.faults = run.faults + 1; error("lost getter") end
                        run.child_reads = run.child_reads + 1
                    end
                    return obj[key]
                end,
            }
        end}
    end
    local env = setmetatable({
        os = {clock = function() return run.time end, date = os.date},
        package = {loadlib = none}, Vector3f = {new = function(x,y,z) return {x=x,y=y,z=z} end},
        sdk = {
            find_type_definition = lookup, typeof = function(name) return name end, get_native_singleton = function() return scene end,
            call_native_func = function() return scene end,
            get_managed_singleton = function(name)
                if name == "app.GUIManager" then return manager end
                if events=="with_load" and name=="app.GameFlowManager" then return run end
                if events and name=="app.NpcManager" then return roster end
            end,
            to_ptr = events and function(obj) return obj.address end or nil,
            hook = function(key, callback, post)
                if type(key)=="table" then key=key.key end
                if events=="no_start" and key=="doStartBegin()" then return false end
                hooks[key]=post or callback
            end,
            to_int64 = function(x) return x end,
            to_managed_object = function(i) run.wraps = run.wraps + 1; return run.actor[i] end,
            is_managed_object = function(obj) run.checks = run.checks + 1; return not obj.invalid end,
        },
        fs = {glob = function() return {} end, create_directory = none},
        json = {load_file = function(path)
            if path:find("Skeleton/Config.json", 1, true) then
                return {inspect_interval = run.interval or 1, registered_entry_ttl = 3}
            end
        end, dump_file = none},
        log = {info = none, warn = none, error = none},
        re = {on_application_entry = function(name, callback) callbacks[name] = callback end}
    }, {__index = _G})
    env._G = env
    env.loadfile = function(path, mode, target)
        path = path:gsub("^reframework/autorun/WildsMakeoverProject/", "src/runtime/")
        return loadfile(path, mode, target or env)
    end
    local backend = {initialize_skeleton = none, fix_bone = none, load_data = none, outfit_profile = none}
    local path = "src/runtime/Skeleton.lua"
    local loader = source and assert(load(source, "@" .. path, "t", env)) or assert(loadfile(path, "t", env))
    loader(backend)
    local update, args = hooks.update, run.args
    if events==true or events=="with_load" then
        assert(not update and backend.npc_lifetimes)
        function run.start(i) hooks["doStartBegin()"](args[i]) end
        function run.destroy(i) hooks["doOnDestroy()"](args[i]) end
    else assert(update) end
    function run.observe()
        for i = 1, count do update(args[i]) end
    end
    run.motion = assert(callbacks.UpdateMotion)
    function run.tick(time, absent)
        run.time = time
        if not absent then run.observe() end
        run.motion()
    end
    run.sdk, run.source_env = env.sdk, env
    run.service, run.backend, run.replace = env.WMPSkeleton, backend, actor
    run.scene, run.scene_end = hooks["evSceneLoadBefore()"], hooks["evSceneLoadEnd()"]
    return run
end

-- REF 可能在每次读取时创建新的包装。空胸甲的未命中不能泄漏到新角色。
if not source then
    for _, events in ipairs({false,true}) do
        local f = fixture(1, true, events)
        local actor = f.actor[1]
        local address, sequence = 8100, 0
        local function location() return address end
        local function wrapper()
            sequence = sequence + 1
            local name = "wrapper-" .. sequence
            return function() return name end
        end
        local function empty(character)
            character.chest = nil
            local root = character.root
            function character:rewrap()
                self.root = setmetatable({get_address=location}, {__index=root,__tostring=wrapper()})
            end
            character:rewrap()
        end
        empty(actor)
        local entries = f.backend.npc_update_entries
        if events then f.start(1) end
        local function cycle(i)
            actor:rewrap()
            f.tick(i * 1.1, events)
            return f.service.performance.fallback_scans
        end
        cycle(0)
        local first = assert(entries[1])
        first.wmp_owned_family = true
        for i=1,100 do cycle(i) end
        assert(f.service.performance.fallback_scans == 3 and first.match_status == "unmatched_session_cache")
        address = address + 1
        assert(cycle(101)==4 and cycle(102)==5 and cycle(103)==6 and cycle(104)==6)
        local visible = {name="ch03_123_0002"}
        function visible:call(k) if k=="get_Name" then return self.name end end
        actor.chest = visible
        assert(cycle(105)==7 and first.chest_name==visible.name)
        visible.name = "ch03_035_0002"
        assert(cycle(106)==8 and first.chest_name==visible.name)
        actor.chest = nil
        assert(cycle(107)==9 and cycle(108)==10 and cycle(109)==11 and cycle(110)==11)
        if events then f.destroy(1) else actor.invalid=true end
        f.tick(123,true)
        assert(not entries[1])
        actor=f.replace(1)
        empty(actor)
        if events then f.start(1) end
        assert(cycle(115)==12 and entries[1]~=first)
        entries[1].wmp_owned_family = true
        assert(cycle(116)==13 and cycle(117)==14 and cycle(118)==14)
    end
end

-- 开始事件比模型早一帧、读档时已有角色和换场同址复用都必须得到同一个现役条目。
if not source then
    local f = fixture(4, true, true)
    local entries = f.backend.npc_update_entries
    f.present = {[2]=true}
    f.start(1)
    f.actor[3].waiting = true
    f.start(3)
    f.tick(0, true)
    assert(entries[1] and entries[2] and not entries[3] and not entries[4])
    f.actor[3].waiting = false
    f.tick(1/60, true)
    assert(entries[3])
    local before = f.lookups
    local a, b = entries[1], entries[2]
    local timer = f.backend.npc_lifetimes
    f.tick(2/60, true)
    assert(timer.due and timer.due > 0.9)
    local at = timer.at
    f.tick(3/60, true)
    assert(timer.at == at)
    for i=4,360 do f.tick(i/60, true) end
    assert(entries[1]==a and entries[2]==b and entries[3] and f.wraps==2 and f.lookups==before)
    f.destroy(1)
    assert(not timer.due)
    f.start(4)
    f.destroy(4)
    f.tick(6.1, true)
    assert(not entries[1] and not entries[4] and a.registration_retiring)
    f.destroy(2)
    local replacement=f.replace(2)
    f.start(2)
    f.tick(6.2, true)
    assert(entries[2] and entries[2]~=b and entries[2].character==replacement and b.registration_retiring)
    f.actor[3].invalid=true
    f.tick(7.3, true)
    assert(not entries[3])
    f.open=true
    f.tick(7.4,true)
    f.start(4)
    f.tick(7.5,true)
    assert(not entries[4])
    f.open=false
    for i=1,10 do f.tick(7.6+i*.25,true) end
    assert(entries[4])
    local old_scene = timer.at
    f.scene()
    assert(timer.due == nil)
    f.tick(11,true)
    f.start(1)
    f.scene_end()
    for i=1,8 do f.tick(11+i/64,true) end
    entries=f.backend.npc_update_entries
    assert(entries[1] and entries[2] and not entries[3] and not entries[4])
    assert(timer.at > old_scene and f.lookups==before*2)
    f.start(4)
    f.service.stop_for_uninstall()
    f.tick(12,true)
    assert(next(f.backend.npc_update_entries)==nil)
    local fallback=fixture(1,true,"no_start")
    fallback.tick(0)
    assert(fallback.backend.npc_update_entries[1] and not fallback.backend.npc_lifetimes)
    print("PASS NPC lifetime events, pending start, removal, pointer reuse, menu, scene, cleanup, fallback")
end

if not source then
    -- 重新开启 UBS 的 NPC 接管时，已在场的角色不会再触发创建事件。
    -- 没进管理器的同样要恢复，已销毁、同址替换和真实切场分开处理。
    local f = fixture(4, true, true)
    local enabled = true
    f.backend.npc_bones_enabled = function() return enabled end
    local entries = f.backend.npc_update_entries
    f.present = {[2]=true}
    f.start(1)
    f.start(3)
    f.tick(0, true)
    local first, second, late = assert(entries[1]), assert(entries[2]), assert(entries[3])
    local lookups, wraps = f.lookups, f.wraps
    f.destroy(3)
    enabled = false
    f.tick(0.05, true)
    assert(f.backend.npc_bones_paused and first.registration_retiring and second.registration_retiring)
    assert(entries[1] and entries[2] and not entries[3], "lost live actors on disable")
    local paused1, paused2 = entries[1], entries[2]
    f.tick(2, true)
    assert(paused1 == entries[1] and paused2 == entries[2] and not entries[3])
    f.start(4)
    f.destroy(2)
    local other = f.replace(2)
    f.start(2)
    enabled = true
    f.tick(2.1, true)
    assert(not f.backend.npc_bones_paused and paused1.registration_retiring and paused2.registration_retiring)
    assert(entries[1] and entries[1] ~= paused1 and entries[2].character == other and entries[4])
    assert(not entries[3] and f.lookups == lookups and f.wraps == wraps+2)
    assert(entries[1].last_inspect==2.1)
    print("PASS policy toggle re-admits current NPCs without an update hook or manager rescan")
end

-- Normal and event actors use separate registries. Never reuse a previous
-- owner across character loss, root change, event input swap or retirement.
if not source then
    local f=fixture(1,false)
    f.tick(0)
    local api,entry=f.backend,f.backend.npc_update_entries[1]
    local c=f.actor[1]
    local old=c.call
    function c:call(key)
        if key=="get_Valid" then return not self.stale end
        return old(self,key)
    end
    local root=c.root
    root.get_address=function() return 190 end
    local scope=assert(api.expression_scope(entry,root))
    entry.applied=false
    assert(not scope.resolve(false) and scope.resolve(true)==root)
    entry.applied=true
    assert(scope.resolve(false)==root)
    c.stale=true
    assert(not scope.resolve(true))
    c.stale=nil
    c.root={get_address=function() return 191 end}
    assert(not scope.resolve(false))
    c.root=root
    assert(scope.resolve(false)==root)
    local retired=0
    scope.subscribe_retirement(function() retired=retired+1 end)
    local newer=assert(api.expression_scope(entry,root))
    assert(retired==1 and not scope.resolve(true) and newer.resolve(false)==root)
    local input={get_address=function() return 192 end}
    local controller={get_address=function() return 193 end,
        get_field=function(_,key) if key=="_VisualSetting" then return input end end}
    function c:get_field(key) if key=="_VisualController" then return controller end end
    local e={character=c,applied=true,event_face_key="preview",controller_id="193",input_id="192"}
    api.event_face_entries.preview=e
    local event=assert(api.expression_scope(e,root))
    assert(event.event and event.resolve(false)==root)
    input={get_address=function() return 194 end}
    assert(not event.resolve(true) and newer.resolve(false)==root)
    api.retire_event_face("preview")
    assert(not event.resolve(true))
    f.scene()
    assert(not newer.resolve(false) and retired==1)
end

-- A GUI method may be inherited. Registering actors still uses the exact
-- declaring types, and a stale method reverts to the existing by-name path.
if not source then
    for _, mode in ipairs({"inherited", "bad_gui_parameter", "lost_gui", "incompatible", false}) do
        local f = fixture(2, mode)
        for i=0,31 do
            f.open = i % 4 >= 2
            f.tick(i/64)
        end
        assert(f.menu_lookups == (mode and 1 or nil))
        assert(f.gui == (mode == "lost_gui" and 31 or 32))
        assert((f.gui_typed or 0) == (mode == "inherited" and 32 or mode == "lost_gui" and 1 or 0))
        if mode == "inherited" then assert(f.typed == 32 and f.named > 0) end
    end
end

-- Fractional times are exact multiples of 1/64 to test both sides of the
-- original inspection (>= interval) and expiration (> TTL) boundaries.
for _, mode in ipairs({false, true, "incompatible", "fault"}) do
    local f = fixture(84, mode)
    f.tick(0)
    local entries = f.backend.npc_update_entries
    local p = f.service.performance
    assert(f.wraps == 84 and f.checks == 84 and p.fallback_scans == 84)
    for i = 1, 63 do f.tick(i / 64) end
    assert(f.wraps == 84 and f.checks == 84 and f.gui == 64)
    for i = 1, 84 do
        assert(entries[i].last_seen == 63 / 64 and entries[i].npc_id == f.actor[i].root.name)
    end
    assert(f.child_reads == 84 * 3, "incomplete ordinary subtree inspection")
    if mode == "incompatible" or not mode then
        assert(f.typed == 0)
    elseif not source then
        assert(f.typed > 64)
        if mode == "fault" then assert(f.faults == 1) end
    end
    f.tick(1)
    assert(f.checks == 168 and entries[84].last_inspect == 1)
    local previous = entries[84]
    f.open = true
    f.tick(1.25)
    f.tick(7)
    f.open = false
    f.tick(9)
    assert(entries[84] == previous and previous.last_seen == 1.25 and f.checks == 168)
    f.interval = 0.5
    f.service.load_config()
    f.tick(9.25)
    assert(entries[84].last_inspect == 1.5 and f.checks == 252)
    f.actor[84].invalid = true
    f.tick(9.75, true)
    assert(entries[84] == nil)
    local next_owner = f.replace(84)
    f.tick(10)
    assert(entries[84] ~= previous and entries[84].character == next_owner)
    f.tick(13, true)
    assert(entries[84])
    f.tick(13 + 1 / 64, true)
    assert(next(entries) == nil)
    f.tick(14)
    local wraps = f.wraps
    f.scene()
    f.tick(15)
    assert(f.wraps == wraps and next(entries) == nil and next(f.backend.npc_update_entries) == nil)
    assert(p.scene_registration_suppressed == 84)
    local returned = f.replace(84)
    f.scene_end()
    for step = 1, 8 do f.tick(15 + step / 64) end
    assert(not f.service.is_scene_transition_active() and next(entries) == nil)
    assert(f.backend.npc_update_entries[84].character == returned and f.wraps == wraps + 84)
end
print("PASS 84 NPC heartbeat owners, menu pause, changed interval, address reuse, TTL and scene quarantine")

do
    local f = fixture(2, true)
    local first, second = f.actor[1], f.actor[2]
    first.root.get_Name, second.root.get_Name = "unknown", "unknown"
    first.get_field = function(_, key) if key == "_NpcId" then return "NPC222_01_057" end end
    second.get_field = function() end
    local call = second.call
    second.call = function(self, key)
        if key == "get_NPCId" then return "NPC221_01_056" end
        return call(self, key)
    end
    f.tick(0)
    local entries = f.backend.npc_update_entries
    assert(entries[1].npc_id == "NPC222_01_057" and entries[2].npc_id == "NPC221_01_056")
    local before, profile = entries[1], {FbxPath="same", Enable=true}
    f.backend.outfit_profile_changed(first.root, first.chest, profile, profile)
    f.tick(0.125)
    assert(entries[1] == before and before.last_inspect == 0.125 and entries[2].last_inspect == 0)
    f.backend.outfit_profile_changed(first.root, first.chest, profile, {FbxPath="changed", Enable=true})
    assert(not entries[1])
    f.tick(0.25)
    assert(entries[1] ~= before and entries[1].last_inspect == 0.25 and f.wraps == 3)
end
print("PASS late ID aliases and same/change UBS profile wakeup before inspection is due")

-- A nested update during expression teardown cannot publish the retiring
-- pointer a second time, even before the replacement entry is installed.
if not source then
    local f = fixture(1)
    f.tick(0)
    local actor, entries = f.actor[1], f.backend.npc_update_entries
    entries[1].expression_retirement = {callbacks = {f.observe}}
    f.backend.outfit_profile_changed(actor.root, actor.chest, nil, nil)
    assert(f.wraps == 2 and not entries[1])
    f.tick(0.125)
    assert(f.wraps == 3 and entries[1].last_inspect == 0.125)
    print("PASS reentrant update during replacement retirement")
end

if not source then
do
    -- 两只脚共用 IK 的唤醒时点，头控、手指和人类辅助骨各自保留更早的检查。
    local function plan(at) return { generation = -5, checks = 0, next_check = at } end
    local f = fixture(3, true, true)
    f.start(1)
    f.start(2)
    f.tick(0, true)
    local entries, timer = f.backend.npc_update_entries, f.backend.npc_lifetimes
    local entry, other = entries[1], entries[2]
    local ik, toe, finger = plan(0.75), plan(0), plan(0.25)
    entry.nonhuman_ik_pending, entry.nonhuman_forefoot_pending = ik, toe
    other.nonhuman_fingers_pending = finger
    entry.registration_idle, other.registration_idle, timer.due = nil, nil, nil
    f.tick(0.0625, true)
    assert(timer.due == 0.25, tostring(timer.due))
    f.tick(0.125, true)
    assert(timer.at == 0.0625 and finger.checks == 0 and toe.checks == 0)
    f.tick(0.25, true)
    assert(finger.checks == 1 and timer.due == 0.75 and toe.checks == 0)
    f.start(3)
    f.tick(0.5, true)
    assert(entries[3] and timer.at == 0.5 and timer.due == 0.75)
    f.tick(0.75, true)
    assert(ik.checks == 1 and toe.checks == 1 and not entry.nonhuman_ik_pending and not entry.nonhuman_forefoot_pending)
    assert(timer.due == 1)
    entry.adult_head_pending = plan(1.5)
    entry.registration_idle, timer.due = nil, nil
    f.tick(0.875, true)
    assert(timer.due == 1, 'a scheduled inspection was lost')
    f.tick(1, true)
    assert(timer.at == 1 and entry.last_inspect == 1)
    f.destroy(1)
    f.tick(1.125, true)
    assert(not entries[1] and entry.registration_retiring)
    local aux = plan(1.375)
    other.registration_idle, other.human_aux_pending, timer.due = nil, aux, nil
    f.tick(1.1875, true)
    assert(timer.due == 1.375)
    f.tick(1.25, true)
    assert(aux.checks == 0 and timer.at == 1.1875)
    f.tick(1.375, true)
    assert(aux.checks == 1 and not other.human_aux_pending)
    -- 脚掌单独等待时也按它自己的时间走。更早的例行检查和角色销毁均不能被推迟。
    local foot = plan(1.875)
    other.nonhuman_forefoot_pending, other.registration_idle, timer.due = foot, nil, nil
    f.tick(1.4375, true)
    assert(timer.due == 1.5) -- 第三个角色更早到达原先的检查时间。
    f.tick(1.5, true)
    assert(timer.due == 1.875 and foot.checks == 0)
    f.tick(1.875, true)
    assert(foot.checks == 1 and not other.nonhuman_forefoot_pending)
end
print("PASS independent skeletal wake-ups, no early forefoot retry and prompt creation/retirement")
end

-- LateUpdateBehavior queues both small and adult rebinds after UpdateMotion
-- has marked the registration idle. Exercise the real finish and update paths
-- with an intentionally stale epoch, so the next check stops before any write.
do
    local function upvalue(fn, key)
        for index = 1, 255 do
            local name, value = debug.getupvalue(fn, index)
            if name == key then return value end
            if not name then break end
        end
        error("missing test upvalue: " .. key)
    end
    local lifecycle = assert(loadfile("src/runtime/NpcSmallLinkedRuntime.lua"))()
    local f = fixture(1)
    f.tick(0)
    local entry = f.backend.npc_update_entries[1]
    local forefoot = upvalue(upvalue(f.motion, "update_registered"), "nonhuman_forefoot")
    local plan = {checks = 0, next_check = 0, generation = entry.scene_generation - 1}
    local stats = {}
    local runtime = lifecycle.new(function()
        return function() return "rebind" end
    end, function() return true end, stats)
    assert(runtime.register(entry, f.actor[1].root, nil, nil, nil, nil, function()
        forefoot.finish(plan, true, entry)
    end, {}))
    runtime.update(false, 0)
    assert(stats.rebinds == 1 and entry.nonhuman_forefoot_pending == plan)
    f.tick(1 / 64)
    assert(plan.checks == 1, "late rebind waited for scheduled inspection")
    assert(entry.nonhuman_forefoot_pending == nil and entry.nonhuman_forefoot.status == "skipped")
    assert(entry.last_inspect == 0 and f.checks == 2)
end
print("PASS late linked rebind runs on the next UpdateMotion without moving inspection")

-- 本次脚本内复用的只有类型。运行中的角色、组件和加载失败必须按当前查询处理。
if not source then
    local function obtain(fn, name, seen)
        seen = seen or {}
        if seen[fn] then return end
        seen[fn] = true
        for i=1,100 do
            local key, item = debug.getupvalue(fn, i)
            if not key then return end
            if key==name then return item end
            if type(item)=="function" then
                local hit=obtain(item,name,seen)
                if hit then return hit end
            end
        end
    end
    local function check()
        local f=fixture(1,true,true)
        local get=assert(obtain(f.motion,"get_component"))
        local id, late, fallback= {},{},{}
        local visible, resolves, calls, direct, byname=nil,0,0,0,0
        local original=f.sdk.find_type_definition
        local lookup=f.sdk.typeof
        f.sdk.find_type_definition=function(name)
            if name=="test.Managed" then
                return {get_runtime_type=function()
                    resolves=resolves+1
                    if resolves==1 then error("not published") end
                    return id
                end}
            end
            return original(name)
        end
        f.sdk.typeof=function(name)
            if name=="test.Managed" then return nil end
            if name=="test.Late" then
                byname=byname+1
                if byname<2 then return nil end
                return late
            end
            return lookup(name)
        end
        local actor={
            call=function(self,name,rt)
                calls=calls+1
                assert(name=="getComponent(System.Type)" and (rt==id or rt==late))
                if visible=="error" then error("unavailable") end
                return visible
            end,
            getComponent=function(self,rt)
                direct=direct+1
                return rt==late and fallback or nil
            end,
        }
        assert(get(actor,"test.Managed")==nil and resolves==1 and calls==0)
        for i=1,12 do
            visible={epoch=i}
            assert(get(actor,"test.Managed")==visible)
        end
        visible=nil
        assert(not get(actor,"test.Managed") and calls==13 and resolves==2 and direct==1)
        assert(not get(actor,"test.Late") and byname==1)
        assert(get(actor,"test.Late")==fallback and byname==2)
        visible="error"
        assert(get(actor,"test.Late")==fallback and byname==2 and calls==15 and direct==3)
        visible={current=true}
        assert(get(actor,"test.Late")==visible and calls==16 and byname==2)
        return id
    end
    assert(check()~=check())
    print("PASS runtime type recovery, isolated states and live component replacement")
end


if not source then
    local f=fixture(9,true,"with_load")
    local active=f.service.is_scene_transition_active
    f.start(1)
    f.tick(0,true)
    assert(f.backend.npc_update_entries[1])
    local queries=f.lookups
    f.loading=true
    f.scene()
    f.start(2)
    f.tick(0.1,true)
    f.scene_end()
    f.tick(0.2,true)
    assert(active() and not next(f.backend.npc_update_entries))
    f.actor[3].waiting=true
    f.start(3)
    f.start(4)
    f.destroy(4)
    f.tick(0.3,true)
    assert(active() and f.lookups==queries)
    for i=5,7 do f.start(i) end
    local function count()
        local k=0
        for _ in pairs(f.backend.npc_update_entries) do k=k+1 end
        return k
    end
    for i=1,3 do
        f.tick(0.3+i*0.01,true)
        assert(not active() and f.backend.npc_lifetimes.warming)
        assert(count()==i and f.lookups==queries)
    end
    f.tick(4.4,true)
    f.actor[3].waiting=false
    f.tick(4.6,true)
    assert(f.backend.npc_update_entries[3] and count()==4)
    f.destroy(5)
    f.present={[8]=true}
    f.loading=false
    f.tick(4.7,true)
    local t=f.backend.npc_update_entries
    assert(not t[1] and t[2] and t[3] and not t[4] and not t[5] and t[6] and t[7] and t[8])
    assert(f.lookups==queries+9 and not f.backend.npc_lifetimes.warming)
    f.loading=true;f.scene();f.scene_end();f.start(1);f.tick(5,true)
    assert(f.backend.npc_lifetimes.warming)
    f.scene();f.tick(5.1,true)
    assert(active() and not f.backend.npc_lifetimes.warming and not next(f.backend.npc_update_entries))
    f.loading=false;f.scene_end();f.tick(5.2,true)
    assert(f.backend.npc_update_entries[8] and count()==1)
    print("PASS fresh generation-only dispatch, destroyed, delayed, old roster, reentry and fallback")
end


if not source then
    local f=fixture(12,true,"with_load")
    f.tick(0,true)
    f.loading=true; f.scene(); f.tick(0.01,true); f.scene_end()
    for i=1,12 do f.start(i) end
    for i=1,12 do f.tick(0.02+i*.03,true) end
    local life,entries=f.backend.npc_lifetimes,f.backend.npc_update_entries
    assert(life.warming and not life.rejoin and type(life.arrival_sources)=="table")
    local different=false
    for k=2,12 do
        assert(entries[k].registration_idle)
        if entries[k].next_lifetime_check~=entries[1].next_lifetime_check then different=true end
    end
    assert(different)
    f.destroy(4)
    f.loading=false;f.tick(0.5,true)
    assert(not life.warming and not life.rejoin and not life.arrival_sources and entries[4]==nil)
    for i=1,12 do
        if i~=4 then assert(entries[i].next_lifetime_check==entries[1].next_lifetime_check) end
    end
    local checks=f.checks
    f.tick(.58,true);f.tick(.78,true)
    assert(checks==f.checks)
    f.destroy(7);f.tick(.88,true);assert(not entries[7])
    f.tick(1.51,true);assert(f.checks>checks)
    print("PASS sleeping between checks after preload, immediate retirement, no delayed due items")
end

if not source then
    local f=fixture(20,true,"with_load")
    f.tick(0,true)
    f.loading=true
    f.scene()
    f.tick(.01,true)
    f.scene_end()
    for i=1,20 do f.start(i) end
    for i=1,20 do f.tick(.02+i*.02,true) end
    f.loading=false
    f.tick(.50,true)
    local entries,life=f.backend.npc_update_entries,f.backend.npc_lifetimes
    assert(life.cohort==1.5 and not life.rejoin)
    for i=1,20 do
        local e=assert(entries[i])
        -- 复放空槽晚于名册就绪，已确认的缓存按原代码检查。
        local missing={}
        e.empty_chest,e.session_unmatched_key=missing,missing
        e.session_unmatched_generation=e.dictionary_generation
        e.last_inspect=.5+i*.01
        e.next_lifetime_check=e.last_inspect+1
    end
    entries[19].outfit_refresh_task={}
    entries[20].session_unmatched_key=nil
    -- 有自己的重试时间的条目不能提前进入检查。
    f.tick(1.5,true)
    for i=1,18 do assert(entries[i].last_inspect==1.5 and entries[i].next_lifetime_check==2.5) end
    assert(entries[19].last_inspect<1.5 and entries[20].last_inspect<1.5)
    entries[19].outfit_refresh_task=nil
    for i=19,20 do f.destroy(i) end
    f.tick(1.55,true)
    local checks=f.checks
    for i=1,58 do f.tick(1.55+i/64,true) end
    assert(f.checks==checks)
    f.tick(2.50,true)
    assert(f.checks>checks and not entries[19] and not entries[20])
    f.scene()
    assert(not life.cohort and not life.arrival_sources)
    -- 读同一路径时仍核对内容，坏配置或被删除的文件不返回早先的结果。
    local previous_read, previous_json = f.source_env.fs, f.source_env.json
    local reads, loads, raw, docs = 0,0,{},{}
    f.source_env.fs = {read=function(k) reads=reads+1;return raw[k] end}
    f.source_env.json = {load_string=function(s)
        loads=loads+1
        if s=="broken" then error("parse") end
        if s=="not a table" then return 7 end
        return {value=s}
    end}
    local read = f.backend.read_arrival_source
    local key="group"
    raw[key]="left"
    local a=assert(read(key,docs))
    for i=1,40 do assert(read(key,docs)==a) end
    assert(reads==41 and loads==1)
    raw[key]="left "
    local changed=read(key,docs)
    assert(changed~=a and changed.value=="left ")
    raw[key]=nil
    assert(not read(key,docs))
    raw[key]=""
    assert(not read(key,docs))
    raw[key]="broken"
    assert(not pcall(read,key,docs))
    raw[key]="not a table"
    assert(not read(key,docs))
    raw[key]="right"
    assert(read(key,docs).value=="right")
    assert(read(key,docs)~=read(key,{}) and read(key)~=read(key))
    raw.other="right"
    assert(read("other",docs)~=read(key,docs))
    f.source_env.fs,f.source_env.json=previous_read,previous_json
    print("PASS arrival decoder keeps current bytes, fresh failures and per-batch isolation")

    print("PASS late empty slots rejoin, requests retain individual deadlines, retire on destruction and scene")
end
if arg[1] ~= "--measure" then return end
local function measure(phase, callback, iterations)
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    local t = os.clock()
    for i = 1, iterations do callback(i) end
    local dt, bytes = os.clock() - t, (collectgarbage("count") - before) * 1024
    collectgarbage("restart")
    print(("%s: %.3f us/frame, %.1f bytes/frame"):format(phase, dt * 1e6 / iterations, bytes / iterations))
end
local f = fixture(84, true)
f.tick(0)
f.tick(0.5)
measure("84 cached NPC callbacks", f.observe, 20000)
measure("84 idle UpdateMotion", f.motion, 20000)
assert(f.wraps == 84 and f.checks == 84)
-- Keep 11 changing chest names on the periodic fallback path and 73 stable
-- cached misses. This is a synthetic workload, not an in-game timing claim.
for i = 1, 11 do f.backend.npc_update_entries[i].wmp_owned_family = true end
local names = {}
for i = 1, 128 do names[i] = "native_chest_" .. i end
measure("84 NPCs with inspection at 1 s", function(i)
    if i % 64 == 32 then
        local new_name = names[1 + i // 64]
        for j = 1, 11 do f.actor[j].chest.get_Name = new_name end
    end
    f.tick(0.5 + i / 64)
end, 8192)
assert(f.checks == 84 * 129 and f.service.performance.fallback_scans == 84 + 11 * 128)
print(("checks=%d fallback_scans=%d typed=%d named=%d"):format(
    f.checks, f.service.performance.fallback_scans, f.typed, f.named))
