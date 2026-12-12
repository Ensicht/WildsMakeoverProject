-- Run from the project root. All writes, the cleanup request and the SDK are stand-ins.
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local prefix = "WildsMakeoverProject."
local Main = require(prefix .. "Main")
local Menu = require(prefix .. "Menu")
local Runtime = require(prefix .. "Remote.Runtime")
local Hunters = require(prefix .. "Hunters")
local Queue = require(prefix .. "Remote.ActionQueue")
local Live = require(prefix .. "Remote.LiveReload")
local function noop() end
local function unexpected() error("unwanted side effect") end
Vector2f = {new=function(x,y) return {x=x,y=y} end}

local function fixture(language)
    local counts = {requests=0, resets=0, closes=0, stops=0, writes=0, refreshes=0}
    local function write() counts.writes = counts.writes + 1; return true end
    local waiting = false
    local native = {uninstall_pending=function() return waiting end}
    local frame
    local ui = {
        tree_node=function(text)
            local key = text:match("##(.+)")
            if key == frame.hidden or key == "WMPExpressions" then return false end
            frame.depth = frame.depth + 1
            return true
        end,
        tree_pop=function() frame.depth = frame.depth - 1 end,
        button=function(text)
            frame.buttons[#frame.buttons+1] = text
            return frame.pressed == text:match("##(.+)")
        end,
        text=function(text) frame.lines[#frame.lines+1] = text end,
        get_cursor_pos=function() return {x=1,y=0} end,
        get_window_size=function() return {x=4096} end,
        calc_text_size=function(text) return {x=#text,y=14} end,
        same_line=noop, separator=noop, set_next_item_width=noop, set_cursor_pos=noop,
        checkbox=noop, combo=noop, begin_table=noop,
    }
    local env = {imgui=ui, WMPStaticSession=native, json={dump_file=write}}
    local value = {general={language=language,enabled=true}, npc={replacement_mode="static"},
        skeleton={enabled=true}, compatibility={}}
    local runtime = setmetatable({env={json=env.json,settings_store={save=write}}, ready=true,
        installer={active=true}, api={}, selection={generation=6}, catalog_warmup={stats={}}, now=os.clock}, Runtime)
    runtime.live_reload = Live.new(runtime, Queue.new())
    runtime.live_reload:request({outfits=true})
    local hunters = setmetatable({attempted=true, runtime=runtime, pending_work=true, work=unexpected,
        errors={}, native_cleanup=function() counts.resets = counts.resets + 1 end,
        on_reset=function() counts.closes = counts.closes + 1 end}, Hunters)
    local menu = Menu.new({})
    menu.replacement = {draw=noop,draw_behavior=noop}
    menu.header = noop
    local main = setmetatable({env=env, errors={}, ready=true, closed=false, status="ready",
        menu=menu, store={value=value}, hooks={active=true}, hunters=hunters,
        compatibility={snapshot=function() return {} end}, replacement={configure=unexpected},
        personal_faces={job={},save_selection=write}, outfit_sources={job={}, requested=function() return "saved" end,
            refresh=function() counts.refreshes = counts.refreshes + 1 end}}, Main)
    main.saved_outfits = {watch=function(_, wake) counts.wake = wake end}
    main:watch_saved_outfits()
    main.skeleton = {ready=true,stop_for_uninstall=function()
        assert(waiting and main.closed, "backend stopped before acceptance")
        counts.stops = counts.stops + 1
    end}
    function native.request_uninstall()
        assert(main.ready and main.hooks.active and not main.closed)
        counts.requests = counts.requests + 1
        if counts.mode == "throw" then error("cleanup_error") end
        if counts.mode == "nonboolean" then return 1 end
        if counts.mode ~= "accept" then return nil, "schedule_failed" end
        assert(not main:request_uninstall(), "reentrant request")
        waiting = true
        return true
    end
    local function draw(pressed, hidden, callback)
        frame = {pressed=pressed,hidden=hidden,buttons={},lines={},depth=0}
        if callback then callback() else main:draw() end
        assert(frame.depth == 0, "unbalanced menu")
        return table.concat(frame.lines,"|"), table.concat(frame.buttons,"|")
    end
    return main, counts, draw
end

for _, language in ipairs({"zh","en"}) do
    local main, counts, draw = fixture(language)
    local zh = language == "zh"
    local _, buttons = draw("WMPUninstall")
    assert(buttons:find(zh and "卸载本 Mod" or "Uninstall this Mod",1,true))
    assert(not buttons:find("##WMPConfirmUninstall",1,true))
    local warning, choices = draw()
    for _, word in ipairs(zh and {"配置","缓存","报告","静态文件","无法恢复","管理器"} or
            {"settings","caches","reports","static files","cannot be undone","mod manager"}) do
        assert(warning:find(word,1,true),word)
    end
    assert(choices:find("##WMPCancelUninstall",1,true) and choices:find("##WMPConfirmUninstall",1,true))
    draw("WMPCancelUninstall")
    draw("WMPConfirmUninstall")
    for _, hidden in ipairs({"WildsMakeoverProject","WMPSettings","WMPDiagnostics"}) do
        draw("WMPUninstall"); draw(nil, hidden); draw("WMPConfirmUninstall")
    end
    assert(counts.requests == 0 and counts.stops == 0 and counts.writes == 0 and main.ready)
    local request = main.env.WMPStaticSession.request_uninstall
    main.env.WMPStaticSession.request_uninstall = nil
    draw("WMPUninstall")
    assert(draw("WMPConfirmUninstall"):find("uninstall_unavailable",1,true))
    main.env.WMPStaticSession.request_uninstall = request
    for _, mode in ipairs({"throw","nonboolean","reject"}) do
        counts.mode = mode
        local status = draw("WMPConfirmUninstall")
        assert(status:find(zh and "未能登记" or "Could not schedule",1,true))
        assert(main.ready and not main.closed and main.store.value.general.enabled)
        assert(main.hooks.active and main.hunters.runtime.installer.active and counts.writes==0 and counts.stops==0)
    end
    counts.mode = "accept"
    draw("WMPConfirmUninstall")
    assert(main.uninstall_pending and main.closed and not main.ready and not main.uninstall_incomplete)
    assert(not main.hooks.active and not main.store.value.general.enabled)
    assert(not main.personal_faces.job and not main.outfit_sources.job)
    local runtime = main.hunters.runtime
    assert(not runtime.ready and not runtime.installer.active and not runtime.live_reload.summary.pending)
    assert(not runtime.catalog_warmup and not main.hunters.pending_work)
    draw(nil,"WildsMakeoverProject")
    local notice, no_buttons = draw("WMPConfirmUninstall")
    assert(no_buttons == "" and notice:find(zh and "WMP 已停用" or "WMP is disabled",1,true))
    assert(notice:find(zh and "等清理结束" or "wait for cleanup",1,true))
    counts.wake()
    assert(not main:configure("general", {enabled=true}) and not main:refresh_catalog_index())
    assert(not main:configure_face_sources({}, {}, true) and not main:write_startup_receipt())
    assert(not main:report() and not runtime:report(true) and not runtime:refresh_index() and not runtime:save_settings())
    main:request_uninstall()
    main.hunters:close("script_reset")
    assert(counts.requests==4 and counts.stops==1 and counts.resets==1 and counts.closes==1)
    assert(counts.writes == 0 and counts.refreshes == 0)

    local callback
    main.env.re = {on_draw_ui=function(fn) callback=fn end}
    main.env.json.load_file = function(path)
        assert(path=="WildsMakeoverProject/Settings.json")
        return {general={language=language}}
    end
    local stopped = Main.start(main.env)
    assert(stopped.uninstall_pending and not stopped.ready and not main.env.WildsMakeoverProject)
    local status, controls = draw(nil,nil,callback)
    assert(status==notice and controls=="" and counts.writes==0)
    local early = require(prefix .. "EarlyStaticStartup")
    local native = main.env.WMPStaticSession
    native.peek, native.activate, native.outfit_source = unexpected, unexpected, unexpected
    assert(early.run(main.env).reason == "uninstall_pending")
    local other = setmetatable({WMPStaticSession=native, loadfile=unexpected}, {__index=_G})
    other._G = other
    assert(loadfile("src/runtime/BoneSystemLookupEntry.lua","t",other))()
end

do
    local main, counts = fixture("zh")
    main.hunters:close("script_reset")
    assert(counts.requests==0 and counts.stops==0 and counts.resets==1 and counts.closes==1)
    assert(not main.hunters.runtime.uninstall_pending and main.store.value.general.enabled)
    main, counts = fixture("en")
    counts.mode = "accept"
    main.skeleton.stop_for_uninstall = unexpected
    assert(main:request_uninstall() and main.uninstall_incomplete)
    assert(counts.resets==1 and counts.closes==1 and not main.hunters.runtime.installer.active)
end

-- Run the real skeleton in a private environment with no methods or disk writes.
do
    local updates, writes, enabled = {}, 0, true
    local function record(name, fn) updates[name] = fn end
    local private = setmetatable({Vector3f={new=noop},
        sdk={find_type_definition=noop,typeof=noop,get_native_singleton=noop,
            get_managed_singleton=noop,hook=noop,fix_bone=noop,bind_face=noop},
        fs={glob=function() return {} end,create_directory=noop}, log={info=noop,error=noop,warn=noop},
        json={load_file=noop,dump_file=function() writes=writes+1; return true end},
        re={on_application_entry=record,on_pre_application_entry=record,on_script_reset=noop,on_draw_ui=noop}},
        {__index=_G})
    private._G = private
    function private.loadfile(path,mode,scope)
        return loadfile(path:gsub("^reframework/autorun/WildsMakeoverProject/","src/runtime/"),mode,scope or private)
    end
    local backend={initialize_skeleton=noop,fix_bone=noop,load_data=noop,
        set_instance_enabled=function(value) enabled=value end}
    assert(loadfile("src/runtime/Skeleton.lua","t",private))(backend)
    local native = {uninstall_pending=function() return true end}
    local called, restored, original = 0,0,function() end
    private.package={loadlib=function() return function() return native end end}
    private.WMPNpcExpressions={observe_stock=noop,original_bind_face=original,close=function() restored=restored+1 end}
    private.WMPConfigureCompatibility=function(options) assert(options.operation=="stop"); called=called+1 end
    private.__WMPBoneSystemBridgeAttempted = true
    private.__WMPBoneSystemBridgeReady = true
    private.__WildsMakeoverProjectSkeletonBridge = {dispatch=unexpected}
    local bootstrap=assert(loadfile("src/bootstrap/WMPBoneSystemBridge.lua","t",private))
    local client=require(prefix .. "BoneSystemClient").new({json=private.json})
    client.loader=function() bootstrap({}) end
    local before = writes
    assert(client:stop_for_uninstall() and not enabled and backend.uninstall_pending)
    assert(called==1 and restored==1 and private.sdk.bind_face==original)
    assert(not client:request("report") and not client:request("npc_reload_cancel"))
    updates.UpdateMotion()
    assert(writes==before)
end

do
    local close, reset, native = 0, nil, {scan=noop, make_rig=noop, templates_ready=noop, foot_offsets=noop}
    local env = {re={on_script_reset=function(fn) reset=fn end},ubs_native=native}
    package.loaded[prefix.."UbsExpressions"]={new=function(_,provider)
        provider()
        return {close=function() close=close+1 end}
    end}
    local api=assert(loadfile("src/runtime/UbsSkeleton.lua"))().new(env)
    assert(native.make_rig~=noop and native.foot_offsets~=noop)
    local client=require(prefix.."UbsClient").new({})
    client.api, client.scope = api, {WMPSkeleton={stop_for_uninstall=noop}}
    assert(client:stop_for_uninstall() and not client:request("status"))
    reset()
    assert(close==1 and native.make_rig==noop and native.foot_offsets==noop and native.templates_ready==noop)
    env.ubs_native={scan=noop,make_rig=noop}
    assert(api.dependency_issue()=="uninstall_pending" and env.ubs_native.make_rig==noop)
end
print("PASS bilingual uninstall confirmation, cancellation, rejection, post-acceptance lockdown, ordinary reset and both backends")

-- 卸载时私有桥先收尾。正常关闭仍要发 stop，失败时不可假定已完成。
do
    local provider = assert(loadfile("src/runtime/Compatibility/BoneSystem.lua"))()
    local calls = 0
    local bridge = {request=function() calls=calls+1; return nil, "private_not_available" end}
    assert(not provider.new({}, {skeleton=bridge}):close() and calls==1)
    bridge.uninstall_retired = true
    local client = provider.new({}, {skeleton=bridge})
    assert(client:close() and client.closed and calls==1)
    local other = provider.new({}, {skeleton=bridge, private_request=function()
        calls=calls+1; return {status="disabled",active=false,message="stopped"}
    end})
    assert(other:close() and calls==2)
end
