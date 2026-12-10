-- Run from the repository root: lua54 tests/npc_live_menu.lua
table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local expected = {
    zh={saved="已保存",ready="运行正常",live="正在应用外观",failed="部分外观更新失败",
        summary="NPC：排队 1 · 请求已接受 1 · 骨骼/显隐处理 1 · 已完成 1 · 失败 1 · 延后 2 · 未加载 1",
        hunter_summary="联机猎人：排队 0 · 请求已接受 1 · 骨骼/显隐处理 0 · 已完成 0 · 失败 0 · 延后 0 · 未加载 2",
        unloaded="NPC：排队 0 · 请求已接受 0 · 骨骼/显隐处理 0 · 已完成 0 · 失败 0 · 延后 1 · 未加载 1"},
    en={saved="Saved",ready="Working normally",live="Applying appearances",failed="Some appearance updates failed",
        summary="NPCs: queued 1 · accepted 1 · finishing 1 · complete 1 · failed 1 · deferred 2 · not loaded 1",
        hunter_summary="Remote Hunters: queued 0 · accepted 1 · finishing 0 · complete 0 · failed 0 · deferred 0 · not loaded 2",
        unloaded="NPCs: queued 0 · accepted 0 · finishing 0 · complete 0 · failed 0 · deferred 1 · not loaded 1"},
}
local report = {revision=3,instances={
    old={revision=2,status="failed"},
    a={revision=3,status="queued"}, b={revision=3,status="accepted"}, c={revision=3,status="applied"},
    d={revision=3,status="failed",reason="reload_rejected"}, e={revision=3,status="deferred"},
    f={revision=3,status="not_loaded"}, g={revision=3,status="scene_changed"},
    h={revision=3,status="finishing"}, old_finishing={revision=2,status="finishing"},
}}
Vector2f={new=function(x,y) return {x=x,y=y} end}
local orange, white = 0xff46a2ff, 0xffffffff
local function fixture(Menu, language, receipt)
    local printed, tips, last, hover, reports, styles = {}, {}, nil, nil, 0, {}
    local color, overlay
    local imgui={same_line=function() end,tree_pop=function() end,
        calc_text_size=function(value) return {x=#value,y=16} end,
        get_cursor_pos=function() return {x=14,y=20} end,
        set_cursor_pos=function(position)
            assert(position.x == 15 and position.y == 20)
            overlay = true
        end,
        push_style_color=function(index,paint) assert(index==0); color=paint end,
        pop_style_color=function(count) assert(count==1); color=nil end,
        text=function(value)
            if overlay then
                assert(last==value and color == ((styles[value].color & 0xffffff) | 0xc0000000))
                styles[value].passes=styles[value].passes+1
                overlay=false
            else
                printed[#printed+1],last=value,value
                styles[value]={color=color, passes=1}
            end
        end,
        is_item_hovered=function() return last == hover end,
        set_tooltip=function(value) tips[#tips+1]=value end,
        tree_node=function(label) return label:find("##WildsMakeoverProject",1,true)~=nil end}
    local menu=setmetatable({now=function() return 0 end,checkbox=function() end,
        settings=function() end,language=function() end,replacement={draw=function() end}},Menu)
    local main={ready=true,replacement=true,active_npc_mode="static",
        assembly={stage="published",count=349,verified_instances=8,fallback_instances=3,
            report=function() error("menu must not scan publication resources") end},
        store={value={general={language=language,enabled=true},npc={replacement_mode="static"}}}}
    if receipt then
        main.live_reload={revision=receipt.revision,rows=receipt.instances,jobs={},
            variant_rows=receipt.variants, variant_jobs={},
            report=function() reports=reports+1; return receipt end}
    end
    return menu,main,function(hovered)
        printed,tips,hover,styles={}, {}, hovered, {}
        menu:draw(imgui,main)
        return table.concat(printed,"|"),table.concat(tips,"|"),reports,styles
    end
end

for _,provider in ipairs({"bonesystem","ubs","none"}) do
    local Menu=assert(loadfile("src/runtime/Menu.lua"))()
    for language,t in pairs(expected) do
        local menu,main,draw=fixture(Menu,language,report)
        main.skeleton={provider=provider}
        main.live_reload.jobs.a={revision=3}
        local hunter_busy,hunter_reports = true,0
        main.hunters={runtime={
            live_status=function() return hunter_busy,false end,
            live_report=function()
                hunter_reports=hunter_reports+1
                return {counts={accepted=1,not_loaded=2}}
            end}}
        menu:result(true,"reload_queued","rules_saved",{npc=true,hunter=true})
        assert(menu.message == "saved","queued setting did not use the simple save feedback")
        local text,tooltip,calls,styles=draw()
        assert(text:find(t.live,1,true) and text:find(t.saved,1,true))
        assert(styles[t.live].color==orange and styles[t.live].passes==1)
        assert(styles[t.saved].color==orange and styles[t.saved].passes==2)
        assert(not text:find(t.summary,1,true) and tooltip=="" and calls==0 and hunter_reports==0,
            "header drew or requested persistent detailed report without hovering")
        text,tooltip,calls=draw(t.live)
        assert(tooltip:find(t.summary,1,true) and tooltip:find(t.hunter_summary,1,true))
        assert(tooltip:find("reload_rejected",1,true) and calls==1 and hunter_reports==1)
        main.live_reload.jobs.a=nil
        assert(draw():find(t.live,1,true),"remote-only active work was not reflected")
        hunter_busy=false
        text,tooltip,calls,styles=draw()
        assert(text:find(t.failed,1,true),"completed failure was hidden")
        assert(styles[t.failed].color==orange and styles[t.failed].passes==1)

        local _,idle,quiet=fixture(Menu,language,{revision=1,instances={
            unloaded={revision=1,status="not_loaded"}, departed={revision=1,status="scene_changed"}}})
        local scans = 0
        setmetatable(idle.live_reload.rows, {__pairs=function(rows)
            scans=scans+1
            return next,rows,nil
        end})
        text,tooltip,calls,styles=quiet()
        assert(text:find(t.ready,1,true) and tooltip=="" and calls==0)
        assert(styles[t.ready].color==white and styles[t.ready].passes==1)
        local first_scan=scans
        for _=1,5 do assert(quiet():find(t.ready,1,true)) end
        assert(scans==first_scan,"idle status rescanned historical rows every frame")
        text,tooltip,calls=quiet(t.ready)
        assert(tooltip:find(t.unloaded,1,true) and calls==1,
            "not-loaded and off-scene NPCs were counted as pending or hidden")
        idle.hunters={runtime={
            live_status=function() return false,true end,
            live_report=function() return {counts={failed=1},failure={id="H123",reason="hunter_rejected"}} end}}
        text,tooltip=quiet(t.failed)
        assert(text:find(t.failed,1,true) and tooltip:find("hunter_rejected",1,true),
            "remote-only failed refresh did not keep a headline and details")
        idle.hunters={runtime={}}
        assert(quiet():find(t.ready,1,true),"optional hunter diagnostics must not block the menu")
    end

    local menu=fixture(Menu,"zh")
    menu.active_npc_mode="static"
    menu:result(true,"next_load",{npc=true})
    assert(menu.message=="saved","automatic assembly did not permit simple saved feedback")
    menu:result(true,"next_load",{hunter=true})
    assert(menu.message=="saved")
    menu:result(true,"next_game_start",{npc=true})
    assert(menu.message=="restart_saved")
    menu:result(true,"reload_queued",{npc=true,restart=true})
    assert(menu.message=="restart_saved","a mixed reset suppressed the actual restart requirement")
    menu:result(true,"next_load","mode_pending")
    assert(menu.message=="mode_pending")
    menu:result(true,"next_load","mode_current",{npc=true,restart=true})
    assert(menu.message=="saved","returning to current mode still requested a restart")
    menu:result(true,"reported")
    assert(menu.message=="reported")
    menu:result(false,"reload_rejected",{npc=true})
    assert(menu.message=="failed" and menu.error=="reload_rejected")
end

for language, expected_issue in pairs({zh="同时检测到 BS 与 UBS",en="Both BS and UBS are installed"}) do
    local Menu=assert(loadfile("src/runtime/Menu.lua"))()
    local _,main,draw=fixture(Menu,language)
    main.skeleton={provider="none",dependency_issue=function() return "skeleton_backend_conflict" end}
    assert(draw():find(expected_issue,1,true),"unified menu omitted the conflicting prerequisites")
end

do
    local Menu=assert(loadfile("src/runtime/Menu.lua"))()
    local menu,main,draw=fixture(Menu,"zh")
    main.outfit_sources={status="preparing"}
    menu:result(true,"source_preparing")
    local text=draw()
    assert(text:find("正在准备套装来源",1,true) and not text:find("完成后刷新列表和 NPC",1,true))
    main.outfit_sources.status="ready"
    assert(draw():find("已保存",1,true))
    main.outfit_sources.status,main.outfit_sources.reason="failed","config_scan_failed"
    local failing,tip=draw("套装来源准备失败")
    assert(failing:find("套装来源准备失败",1,true) and tip:find("config_scan_failed",1,true))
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

do
    local Menu=require("WildsMakeoverProject.Menu")
    local menu,_,draw=fixture(Menu,"zh")
    local now=0
    menu.now=function() return now end
    for _,action in ipairs({
        {true,"next_game_start"}, {true,"reported"}, {true,"next_load","mode_pending"},
        {true,"source_preparing"}, {false,"reload_rejected"},
    }) do
        menu:result(table.unpack(action))
        local _,_,_,styles=draw()
        local shown
        for _,item in pairs(styles) do
            if item.passes==2 then
                assert(item.color==orange and item.passes==2)
                shown=true
            end
        end
        assert(shown, "temporary feedback must render in bold orange")
    end
    now=3
    draw()
    assert(not menu.message,"temporary feedback must clear after three seconds")
end

do
    local Text=require("WildsMakeoverProject.UI.Text")
    local x, row_y, previous_y, baseline, previous_baseline = 42, 20, 20, 6, 6
    local lines, next_height = {}, 24
    local ui = {
        get_cursor_pos=function() return {x=x,y=row_y} end,
        set_cursor_pos=function(pos) x,row_y=pos.x,pos.y end,
        same_line=function() x,row_y,baseline=72,previous_y,previous_baseline end,
        text=function(value)
            lines[#lines+1]={x=x,y=row_y+baseline,value=value}
            previous_y,previous_baseline,row_y,baseline=row_y,baseline,row_y+next_height,0
        end,
    }
    ui.text("status next to a framed control")
    Text.feedback(ui,"saved",true)
    assert(#lines==3 and lines[1].y==26 and lines[2].y==26 and lines[3].y==26,
        "bold text must inherit the current ImGui baseline on both passes")
    assert(lines[3].x==lines[2].x+1 and row_y==44,"bold text must keep the row height")
    Text.bold(ui,"heading")
    assert(lines[4].y==44 and lines[5].y==44 and row_y==68,"plain rows must not receive a fixed vertical offset")
    ui.item_size=function(origin, far, padding)
        assert(origin.x==far.x and origin.y==far.y and padding==5)
        previous_y,previous_baseline=row_y,padding
    end
    Text.bold(ui,"filter heading before checkbox",nil,5)
    assert(lines[6].y==73 and lines[7].y==73 and row_y==92,
        "a filter heading should align even when the framed control comes after it")
    ui.set_cursor_pos=nil
    Text.bold(ui,"portable text")
    assert(#lines==8 and lines[8].y==92,"unsupported text layout must render normally")
end

do
    local Basic=require("WildsMakeoverProject.BasicRulesMenu")
    local Layout=require("WildsMakeoverProject.ReplacementLayout")
    local original_draw=Basic.draw
    local printed, clicked, configured, notifications
    local noop=function() end
    local imgui={get_window_size=function() return {x=570} end,
        get_cursor_pos=function() return {x=0,y=0} end,
        calc_text_size=function(value) return {x=#value,y=16} end,
        set_cursor_pos=noop, set_next_item_width=noop, same_line=noop, end_table=noop, tree_pop=noop,
        table_next_row=noop, table_headers_row=noop, table_setup_column=noop, table_set_column_index=noop,
        text=function(value) printed[#printed+1]=value end,
        combo=function() return false end, tree_node=function() return true end,
        begin_table=function(name) assert(name=="WMPRuleModes"); return true end,
        checkbox=function(id,value)
            if id==clicked then return true,not value end
            return false
        end}
    -- Isolate the actual options table and the layout before the two editors.
    Basic.draw=function(ui) ui.text("following editor") end
    local main={store={value={general={enabled=true},
        npc={random_enabled=true},hunters={random_enabled=true},
        face_matching={keep_original_for_female={npc=true,hunter=true}}}},
        hunters={runtime={selection={generation=1}}},
        configure=function(self,section,change)
            assert(type(change.random_enabled)=="boolean")
            self.store.value[section].random_enabled=change.random_enabled
            configured[#configured+1]=section
            return true,"immediate"
        end}
    local function options(click)
        printed,clicked={},click
        assert(Layout.draw(imgui,{},main,"zh",{heading="规则",npc="NPC",hunter="联机猎人",
            assigned_only="仅按指定"},nil,nil,nil,function(ok) assert(ok); notifications=notifications+1 end))
        return table.concat(printed,"|")
    end
    configured,notifications={},0
    local initial=options()
    assert(options("##WMPRuleRandomNpc")==initial and options()==initial)
    assert(options("##WMPRuleRandomHunter")==initial and options()==initial)
    assert(options("##WMPRuleRandomNpc")==initial)
    assert(table.concat(configured,",")=="npc,hunters,npc" and notifications==3)
    assert(main.store.value.npc.random_enabled and not main.store.value.hunters.random_enabled)
    Basic.draw=original_draw
end

print("Menu feedback colors, tooltips, timeout and random checkbox layout passed")
