-- Run from the repository root: lua54 tests/npc_live_menu.lua
table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local nata,alma = "NPC101_00_004","NPC102_00_001"
local expected = {
    zh={queued="已保存，当前场景 NPC 正在即时应用；联机猎人重载后生效",live="自动装配（含即时覆盖）",
        count="即时覆盖目标：2 个 NPC",
        summary="即时应用：排队 1 · 请求已接受 1 · 骨骼/显隐处理 1 · 已完成 1 · 失败 1 · 延后 2 · 未加载 1",
        unloaded="即时应用：排队 0 · 请求已接受 0 · 骨骼/显隐处理 0 · 已完成 0 · 失败 0 · 延后 0 · 未加载 1",
        accepted="即时应用：排队 0 · 请求已接受 1 · 骨骼/显隐处理 0 · 已完成 0 · 失败 0 · 延后 0 · 未加载 0",
        finishing="即时应用：排队 0 · 请求已接受 0 · 骨骼/显隐处理 1 · 已完成 0 · 失败 0 · 延后 0 · 未加载 0",
        complete="即时应用：排队 0 · 请求已接受 0 · 骨骼/显隐处理 0 · 已完成 1 · 失败 0 · 延后 0 · 未加载 0"},
    en={queued="Saved. Current-scene NPC updates queued; remote hunters update on reload.",live="Automatic assembly with live overrides",
        count="Live overrides: 2 NPCs",
        summary="Live update: queued 1 · accepted 1 · finishing 1 · complete 1 · failed 1 · deferred 2 · not loaded 1",
        unloaded="Live update: queued 0 · accepted 0 · finishing 0 · complete 0 · failed 0 · deferred 0 · not loaded 1",
        accepted="Live update: queued 0 · accepted 1 · finishing 0 · complete 0 · failed 0 · deferred 0 · not loaded 0",
        finishing="Live update: queued 0 · accepted 0 · finishing 1 · complete 0 · failed 0 · deferred 0 · not loaded 0",
        complete="Live update: queued 0 · accepted 0 · finishing 0 · complete 1 · failed 0 · deferred 0 · not loaded 0"},
}
local report = {revision=3,pending=true,static_overrides={[nata]={},[alma]={}},instances={
    old={revision=2,status="failed"},
    a={revision=3,status="queued"}, b={revision=3,status="accepted"}, c={revision=3,status="applied"},
    d={revision=3,status="failed",reason="reload_rejected"}, e={revision=3,status="deferred"},
    f={revision=3,status="not_loaded"}, g={revision=3,status="scene_changed"},
    h={revision=3,status="finishing",model_ready=true}, old_finishing={revision=2,status="finishing",model_ready=true},
}}
local function fixture(Menu, language, receipt)
    local printed,calls = {},0
    local imgui={same_line=function() end,tree_pop=function() end,
        text=function(value) printed[#printed+1]=value end,
        tree_node=function(label) return label:find("##WildsMakeoverProject",1,true)~=nil end}
    local menu=setmetatable({now=function() return 0 end,checkbox=function() end,
        settings=function() end,language=function() end,replacement={draw=function() end}},Menu)
    local main={ready=true,replacement=true,active_npc_mode="static",
        assembly={stage="published",count=349,verified_instances=8,fallback_instances=3,
            report=function() error("menu must not scan publication resources") end},
        store={value={general={language=language,enabled=true},npc={replacement_mode="static"}}}}
    if receipt then main.live_reload={report=function() calls=calls+1; return receipt end} end
    return menu,main,function()
        printed={}
        menu:draw(imgui,main)
        return table.concat(printed,"|"),calls
    end
end

for _,provider in ipairs({"bonesystem","ubs","none"}) do
    local path="src/runtime/Menu.lua"
    local Menu=assert(loadfile(path))()
    for language,t in pairs(expected) do
        local menu,main,draw=fixture(Menu,language,report)
        main.skeleton={provider=provider}
        menu:result(true,"reload_queued",{npc=true,hunter=true,restart=true})
        assert(menu.message == "reload_queued","static restart feedback hid queued status")
        local text,calls=draw()
        for _,value in ipairs({t.queued,t.live,t.count,t.summary}) do
            assert(text:find(value,1,true),path.." missing "..language.." feedback: "..value)
        end
        assert(calls==1,"header requested more than one in-memory report")
        menu:result(true,"reload_queued","rules_saved",{npc=true})
        assert(menu.message == "reload_queued","rule success text hid queued status")
        assert(draw():find(t.queued,1,true))

        local _,_,unloaded=fixture(Menu,language,{revision=1,instances={[nata]={revision=1,status="not_loaded"}}})
        assert(unloaded():find(t.unloaded,1,true),"unloaded NPC was counted as failure")
        local _,_,accepted=fixture(Menu,language,{revision=1,instances={[nata]={revision=1,status="accepted"}}})
        assert(accepted():find(t.accepted,1,true),"accepted request was counted as complete")
        local _,_,finishing=fixture(Menu,language,{revision=1,instances={[nata]={revision=1,status="finishing",model_ready=true}}})
        assert(finishing():find(t.finishing,1,true),"model-ready finishing NPC was omitted or counted as complete")
        local _,_,complete=fixture(Menu,language,{revision=1,instances={[nata]={revision=1,status="applied",model_ready=true}}})
        assert(complete():find(t.complete,1,true),"completed NPC was counted as still finishing")
    end

    -- Unqueued legacy/saved-source feedback retains the existing meanings.
    local menu=fixture(Menu,"zh")
    menu.active_npc_mode="static"
    menu:result(true,"next_load",{npc=true})
    assert(menu.message=="npc_saved_static")
    menu.active_npc_mode="dynamic"
    menu:result(true,"next_load",{npc=true})
    assert(menu.message=="npc_saved_dynamic")
    menu:result(true,"next_load",{hunter=true})
    assert(menu.message=="hunter_saved")
    menu:result(true,"next_game_start")
    assert(menu.message=="restart_saved")
    menu:result(true,"next_game_start","mode_pending")
    assert(menu.message=="mode_pending")
    menu:result(false,"reload_queued",{npc=true})
    assert(menu.message=="failed")
end

for language, expected_issue in pairs({zh="同时检测到 BS 与 UBS",en="Both BS and UBS are installed"}) do
    local Menu=assert(loadfile("src/runtime/Menu.lua"))()
    local _,main,draw=fixture(Menu,language)
    main.skeleton={provider="none",dependency_issue=function() return "skeleton_backend_conflict" end}
    assert(draw():find(expected_issue,1,true),"unified menu omitted the conflicting prerequisites")
end

do
    local Menu=assert(loadfile("src/runtime/Menu.lua"))()
    local ReplacementMenu=require("WildsMakeoverProject.ReplacementMenu")
    local advanced, controls, printed = false, {}, {}
    local imgui={same_line=function() end,new_line=function() end,tree_pop=function() end,separator=function() end,
        set_next_item_width=function() end,button=function() return false end,begin_table=function() return false end,
        text=function(value) printed[value]=true end,
        get_cursor_pos=function() return {x=0} end,get_window_size=function() return {x=100} end,
        calc_text_size=function(value) return {x=#value,y=16} end,
        combo=function(id) controls[id]=true; return false end,
        checkbox=function(id)
            local force=id:find("##WMPForceRuntimeAssembly",1,true)
            if force then controls.force=true; return true,true end
            return false
        end,
        tree_node=function(label)
            return label:find("##WildsMakeoverProject",1,true) or label:find("##WMPSettings",1,true)
                or advanced and label:find("##WMPDiagnostics",1,true)
        end}
    local menu=setmetatable({now=function() return 0 end,language=function() end,
        replacement={draw=function() end,draw_behavior=ReplacementMenu.draw_behavior}},Menu)
    local main={ready=true,replacement=true,active_npc_mode="static",
        assembly={stage="frozen",reason="encounter_runtime"},
        compatibility={snapshot=function() return {} end},
        store={value={general={language="zh",enabled=true},npc={replacement_mode="static"},
            skeleton={},compatibility={},replacement={random_mode="load"}}},
        configure=function(self, section, value)
            assert(section=="npc" and value.replacement_mode=="dynamic")
            self.store.value.npc.replacement_mode=value.replacement_mode
            return true,"next_game_start"
        end}
    menu:draw(imgui,main)
    assert(controls["##WMPReplacementRandom"] and not controls["##WMPNpcMode"] and not controls.force,
        "ordinary settings expose draw timing without an assembly mode selector")
    assert(printed["运行正常"],"encounter-only startup must show a ready status")
    advanced=true
    menu:draw(imgui,main)
    assert(controls.force and main.store.value.npc.replacement_mode=="dynamic" and menu.message=="mode_pending",
        "advanced diagnostics can request the existing runtime-only mode for next startup")
end

print("NPC live reload menu feedback passed for BoneSystem and UBS in Chinese and English")
