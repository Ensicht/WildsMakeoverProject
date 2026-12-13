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
    local counts = {requests=0, begins=0, polls=0, resets=0, closes=0, stops=0, writes=0, refreshes=0}
    local function write() counts.writes = counts.writes + 1; return true end
    local waiting = false
    local native = {uninstall_pending=function() return waiting end}
    local frame
    local list = {}
    function list:add_line(a, b, color, width)
        assert(self == list and b[1] > a[1] and a[2] == b[2] and color and width > 0)
        frame.bars[#frame.bars + 1] = b[1] - a[1]
    end
    local ui = {
        get_window_draw_list=function() return list end,
        get_cursor_screen_pos=function() return {x=100,y=75} end,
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
        counts.progress = {state="stopping",percent=0,files=0,folders=0,failed=0}
        return true
    end
    function native.begin_uninstall()
        assert(waiting and main.closed and not main.ready and not main.hooks.active)
        assert(counts.resets == 1 and counts.closes == 1 and runtime.uninstall_pending,
            "cleanup must follow all script shutdown callbacks")
        counts.begins = counts.begins + 1
        counts.progress = {state="stopping",percent=0,files=0,folders=0,failed=0}
        if counts.begin_mode == "throw" then error("worker_error") end
        if counts.begin_mode == "nonboolean" then return 1 end
        if counts.begin_mode == "reject" then return nil, "worker_unavailable" end
        return true
    end
    function native.uninstall_progress()
        counts.polls = counts.polls + 1
        return counts.progress
    end
    local function draw(pressed, hidden, callback)
        frame = {pressed=pressed,hidden=hidden,buttons={},lines={},bars={},depth=0}
        if callback then callback() else main:draw() end
        assert(frame.depth == 0, "unbalanced menu")
        return table.concat(frame.lines,"|"), table.concat(frame.buttons,"|"), frame.bars
    end
    return main, counts, draw
end

for _, language in ipairs({"zh","en"}) do
    local main, counts, draw = fixture(language)
    local zh = language == "zh"
    local done, manager = zh and "清理完成" or "Cleanup complete", zh and "管理器" or "mod manager"
    local _, buttons = draw("WMPUninstall")
    assert(buttons:find(zh and "卸载本 Mod" or "Uninstall this Mod",1,true))
    assert(not buttons:find("##WMPConfirmUninstall",1,true))
    local warning, choices = draw()
    for _, word in ipairs(zh and {"游戏内","配置","缓存","报告","静态文件","无法恢复","管理器"} or
            {"while the game is running","settings","caches","reports","static files","cannot be undone","mod manager"}) do
        assert(warning:find(word,1,true),word)
    end
    assert(choices:find("##WMPCancelUninstall",1,true) and choices:find("##WMPConfirmUninstall",1,true))
    draw("WMPCancelUninstall")
    draw("WMPConfirmUninstall")
    for _, hidden in ipairs({"WildsMakeoverProject","WMPSettings","WMPDiagnostics"}) do
        draw("WMPUninstall"); draw(nil, hidden); draw("WMPConfirmUninstall")
    end
    assert(counts.requests == 0 and counts.stops == 0 and counts.writes == 0 and main.ready)
    local native = main.env.WMPStaticSession
    draw("WMPUninstall")
    for _, name in ipairs({"request_uninstall","uninstall_pending","begin_uninstall","uninstall_progress"}) do
        local fn = native[name]
        native[name] = nil
        assert(draw("WMPConfirmUninstall"):find("uninstall_unavailable",1,true))
        assert(main.ready and counts.requests == 0)
        native[name] = fn
    end
    for _, mode in ipairs({"throw","nonboolean","reject"}) do
        counts.mode = mode
        local status = draw("WMPConfirmUninstall")
        assert(status:find(zh and "未能登记" or "Could not schedule",1,true))
        assert(main.ready and not main.closed and main.store.value.general.enabled)
        assert(main.hooks.active and main.hunters.runtime.installer.active and counts.writes==0 and counts.stops==0)
    end
    assert(counts.polls == 0 and counts.begins == 0 and not main:begin_uninstall())
    counts.mode = "accept"
    local stopping, _, initial = draw("WMPConfirmUninstall")
    assert(stopping:find("0%",1,true) and #initial == 1 and counts.begins == 1 and counts.polls == 1)
    assert(main.uninstall_pending and main.closed and not main.ready and not main.uninstall_incomplete)
    assert(not main.hooks.active and not main.store.value.general.enabled)
    assert(not main.personal_faces.job and not main.outfit_sources.job)
    local runtime = main.hunters.runtime
    assert(not runtime.ready and not runtime.installer.active and not runtime.live_reload.summary.pending)
    assert(not runtime.catalog_warmup and not main.hunters.pending_work)
    draw(nil,"WildsMakeoverProject")
    assert(counts.polls == 1, "hidden menu polled progress")
    counts.progress = {state="cleaning",percent=37,files=15,folders=2,failed=0}
    local notice, no_buttons, bars = draw("WMPConfirmUninstall")
    assert(no_buttons == "" and notice:find(zh and "WMP 已停用" or "WMP is disabled",1,true))
    assert(notice:find("37%",1,true) and #bars == 2 and math.abs(bars[2]/bars[1] - 0.37) < 0.0001)
    assert(notice:find(zh and "文件 15 · 文件夹 2" or "Files 15 · Folders 2",1,true))
    assert(not notice:find(done,1,true) and not notice:find(manager,1,true))
    counts.wake()
    assert(not main:configure("general", {enabled=true}) and not main:refresh_catalog_index())
    assert(not main:configure_face_sources({}, {}, true) and not main:write_startup_receipt())
    assert(not main:report() and not runtime:report(true) and not runtime:refresh_index() and not runtime:save_settings())
    main:request_uninstall()
    main.hunters:close("script_reset")
    assert(counts.requests==4 and counts.stops==1 and counts.resets==1 and counts.closes==1 and counts.begins==1)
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
    assert(status==notice and controls=="" and counts.writes==0 and not stopped.store)

    -- 进度走到 100% 仍须检查最终状态。重载后仅允许手动重试清理。
    counts.progress = {state="failed",percent=100,files=49,folders=6,failed=3}
    local failure, retry = draw(nil,nil,callback)
    assert(failure:find(zh and "失败 3" or "Failed 3",1,true) and retry:find("##WMPRetryUninstall",1,true))
    assert(not failure:find(done,1,true) and not failure:find(manager,1,true) and counts.begins == 1)

    -- 报告可选。仅本次原生写入成功时展示路径，缺失、字段异常或重试后不保留旧提示。
    local report_label = zh and "失败报告（相对于游戏目录）" or "Failure report (relative to the game folder)"
    local path = "reframework/WMP-Uninstall-37193-134401212341212.txt"
    assert(not failure:find(report_label,1,true) and not failure:find(path,1,true))
    counts.progress.report = path
    local reported, again, failed_bar = draw(nil,nil,callback)
    assert(reported:find(report_label,1,true) and reported:find(path,1,true))
    assert(reported:find("100%",1,true) and #failed_bar == 2 and again == retry and counts.writes == 0)
    for _, invalid in ipairs({"", "   ", false, {}, 123, path .. "\nextra"}) do
        counts.progress.report = invalid
        local message, button = draw(nil,nil,callback)
        assert(message == failure and button == retry)
    end
    counts.progress.report = path
    draw("WMPRetryUninstall",nil,callback)
    assert(counts.begins == 2 and counts.requests == 4 and counts.stops == 1 and counts.closes == 1)
    counts.progress = {state="cleaning",percent=25,files=1,folders=0,failed=0,report=path}
    local cleaning = draw(nil,nil,callback)
    assert(cleaning:find("25%",1,true) and not cleaning:find(path,1,true) and not cleaning:find(report_label,1,true))
    counts.progress = {state="done",percent=100,files=52,folders=6,failed=0,report=path}
    local finished, idle, full = draw("WMPRetryUninstall",nil,callback)
    assert(not finished:find(path,1,true) and not finished:find(report_label,1,true))
    assert(finished:find(done,1,true) and finished:find(manager,1,true) and finished:find("100%",1,true))
    assert(finished:find(zh and "完全退出游戏" or "exit the game completely",1,true))
    assert(idle == "" and #full == 2 and full[1] == full[2] and counts.begins == 2)
    main.env.json.load_file = noop
    assert(not Main.start(main.env).store)
    local fallback = require(prefix .. "Config.DefaultLanguage") == "zh" and "清理完成" or "Cleanup complete"
    assert(draw(nil,nil,callback):find(fallback,1,true) and counts.writes == 0)
    local early = require(prefix .. "EarlyStaticStartup")
    native.peek, native.activate, native.outfit_source = unexpected, unexpected, unexpected
    assert(early.run(main.env).reason == "uninstall_pending")
    local other = setmetatable({WMPStaticSession=native, loadfile=unexpected}, {__index=_G})
    other._G = other
    assert(loadfile("src/runtime/BoneSystemLookupEntry.lua","t",other))()
end

-- 启动失败不回到正常菜单，也不自动重试。重试不能重跑脚本停用操作。
for _, mode in ipairs({"reject","throw","nonboolean"}) do
    local main, counts, draw = fixture("en")
    counts.mode, counts.begin_mode = "accept", mode
    assert(main:request_uninstall() and main.closed and main.uninstall_begin_error)
    local message, retry = draw()
    assert(message:find("Cleanup failed",1,true) and retry:find("##WMPRetryUninstall",1,true))
    assert(counts.begins == 1)
    counts.begin_mode = nil
    draw("WMPRetryUninstall")
    assert(counts.requests == 1 and counts.begins == 2 and counts.stops == 1 and counts.resets == 1)
    assert(not main.uninstall_begin_error and counts.writes == 0)
end

-- 接口缺失、异常、快照字段自相矛盾时，不能显示完成或引导卸载安装包。
do
    local main, counts, draw = fixture("zh")
    counts.mode = "accept"
    assert(main:request_uninstall())
    local native = main.env.WMPStaticSession
    local function unknown()
        local message, controls = draw()
        assert(message:find("无法读取清理进度",1,true) and controls == "")
        assert(not message:find("清理完成",1,true) and not message:find("管理器",1,true))
    end
    for _, progress in ipairs({{}, {state="done",percent=100,files=10,folders=2,failed=1},
            {state="done",percent=75,files=10,folders=2,failed=0}, {state="other",percent=100,files=10,folders=2,failed=0}}) do
        counts.progress = progress
        unknown()
    end
    counts.progress = {state="cleaning",percent=50,files=10,folders=2,failed=0}
    main.env.imgui.get_window_draw_list = nil
    assert(draw():find("50% [##########----------]",1,true))
    native.uninstall_progress = unexpected
    unknown()
    native.uninstall_progress = nil
    unknown()
    assert(counts.requests == 1 and counts.begins == 1 and counts.writes == 0)
end

do
    local main, counts = fixture("zh")
    main.hunters:close("script_reset")
    assert(counts.requests==0 and counts.stops==0 and counts.resets==1 and counts.closes==1)
    assert(not main.hunters.runtime.uninstall_pending and main.store.value.general.enabled)
end

-- 停用失败前后即使读到了错误的成功快照，也不能显示清理完成或提示卸载安装包。
for _, language in ipairs({"zh","en"}) do
    local main, counts, draw = fixture(language)
    local stop = main.skeleton.stop_for_uninstall
    counts.mode = "accept"
    main.skeleton.stop_for_uninstall = unexpected
    draw("WMPUninstall")
    local first = draw("WMPConfirmUninstall")
    assert(main.uninstall_incomplete and not main:begin_uninstall())
    assert(counts.resets==1 and counts.closes==1 and counts.begins==0 and not main.hunters.runtime.installer.active)
    counts.progress = {state="done",percent=100,files=1,folders=1,failed=0}
    local message, controls = draw()
    assert(message:find(language == "zh" and "尚未开始清理" or "Cleanup has not started",1,true))
    assert(controls:find("##WMPRetryShutdown",1,true) and not controls:find("##WMPRetryUninstall",1,true))
    for _, word in ipairs({"清理完成","管理器","Cleanup complete","mod manager"}) do
        assert(not first:find(word,1,true) and not message:find(word,1,true))
    end
    draw("WMPRetryShutdown")
    assert(main.uninstall_incomplete and counts.begins==0 and counts.polls==0)
    main.skeleton.stop_for_uninstall = stop
    draw("WMPRetryShutdown")
    assert(not main.uninstall_incomplete and counts.begins==1 and counts.requests==1)
    assert(counts.stops==1 and counts.resets==1 and counts.closes==1 and counts.writes==0)
end

-- 联机客户端及共享监听器中的失败项独立重试，不重跑已完成的停用步骤。
do
    local main, counts, draw = fixture("en")
    counts.mode = "accept"
    local target, calls = {}, 0
    function target:close(id, empty, generation)
        assert(id == "scene" and empty == nil and generation == 6)
        calls = calls + 1
        if calls == 1 then return nil, "scene_busy" end
    end
    main.hunters.on_reset = function(_, generation)
        counts.closes = counts.closes + 1
        main:stop_uninstall_item(target, "close", "scene", nil, generation)
    end
    local attempts = 0
    main.hunters.native_cleanup = function()
        attempts = attempts + 1
        if attempts < 3 then return false, "busy" end
        counts.resets = counts.resets + 1
    end
    assert(main:request_uninstall() and main.uninstall_incomplete)
    assert(counts.begins==0 and attempts==1 and calls==1)
    draw("WMPRetryShutdown")
    assert(counts.begins==0 and attempts==2 and calls==2)
    draw("WMPRetryShutdown")
    assert(not main.uninstall_incomplete and counts.begins==1 and attempts==3 and calls==2)
    assert(counts.requests==1 and counts.closes==1 and counts.resets==1 and counts.stops==1)
end

-- 停用卡住时，旧状态不可另开入口。重载到无旧实例的状态后才允许手动继续。
do
    local main, counts, draw = fixture("en")
    counts.mode = "accept"
    main.skeleton.stop_for_uninstall = unexpected
    assert(main:request_uninstall() and main.uninstall_incomplete)
    local callback
    main.env.re = {on_draw_ui=function(fn) callback=fn end}
    main.env.WildsMakeoverProject = {}
    Main.start(main.env)
    draw("WMPContinueUninstall",nil,callback)
    assert(counts.begins == 0)
    main.env.WildsMakeoverProject = nil
    assert(not Main.start(main.env).store)
    local _, controls = draw(nil,nil,callback)
    assert(controls:find("##WMPContinueUninstall",1,true) and counts.begins == 0)
    draw("WMPContinueUninstall",nil,callback)
    draw("WMPContinueUninstall",nil,callback)
    assert(counts.begins == 1 and counts.requests == 1 and counts.writes == 0)
end

-- 客户端已锁住新命令并不等于停用已成功。
do
    local bs = require(prefix .. "BoneSystemClient").new({})
    local wakes = 0
    bs.loader = function()
        wakes = wakes + 1
        if wakes == 1 then error("private_busy") end
    end
    assert(not bs:stop_for_uninstall() and not bs.uninstall_retired and not bs:request("status"))
    assert(bs:stop_for_uninstall() and bs:stop_for_uninstall() and wakes == 2 and bs.uninstall_retired)
    local ubs = require(prefix .. "UbsClient").new({})
    local stops, releases = 0, 0
    ubs.scope = {WMPSkeleton={stop_for_uninstall=function()
        stops = stops + 1
        if stops == 1 then return false end
    end}}
    ubs.api = {stop_for_uninstall=function() releases = releases + 1 end}
    assert(not ubs:stop_for_uninstall() and not ubs:request("status"))
    assert(ubs:stop_for_uninstall() and ubs:stop_for_uninstall() and stops == 2 and releases == 1)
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
print("PASS bilingual cleanup progress, failure report, retry, reload, cancellation, rejection, lockdown, ordinary reset and both backends")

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
