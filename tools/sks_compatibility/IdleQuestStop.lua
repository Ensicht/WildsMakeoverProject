-- A mediator can report a duplicate stop long after a cutscene has retired.
-- Do not clear a live hunt's expression owners on such a notice. All real
-- segment/skip/unload notifications continue through the upstream handler.
do
    local function stable_stop(get,plan)
        local wk,ak=names.wilds_adapter,names.api
        local w,p=get(wk),get(ak)
        assert(not w.occurrences.__wmp_quest_idle and not p.occurrences.__wmp_idle_stop)
        local gate=member(w,"gate",{})
        local hook=w:func("local function hook_cutscene(")
        find(w,'local dm = sdk.get_managed_singleton("app.DemoMediator")',{},gate)
        find(w,"local busy = dm and call(M_DEMO_BUSY, dm) or false",{},gate)
        find(w,"local load = dm and call(M_DEMO_LOAD, dm) or false",{},gate)
        find(w,'actor_scene_kind = setup and "stable" or "setup"',{},gate)
        find(w,'return true, nil, nil, frame % 5 == 0 and current_stage() or nil',{},gate)
        find(w,'if not ok or released ~= false then MotionScan.reset(cutscene_motions) end',{},hook)
        find(w,'M_DEMO_BUSY = T_DEMO and T_DEMO:get_method("get_IsBusy")',{})
        find(w,'M_DEMO_LOAD = T_DEMO and T_DEMO:get_method("get_IsBusyLoad")',{})
        local f=member(p,"on_release",{})
        local place=find(p,[=[
if reason ~= "unload" and C.last_gate == "stable" then
    local all_primary = true
    for _, r in ipairs(C.rigs) do if not r.primary then all_primary = false end end
    if all_primary then return false end
end
]=],{},f)
        local at_primary=find(p,"if all_primary then return false end",{},place)
        local zero=find(p,"zero_ready_targets(reason)",{},f)
        local drop=find(p,'drop_rigs("cutscene " .. tostring(reason), nil)',{},f)
        find(p,"CS.released, CS.released_at = true, C.frame",{},f)
        find(p,"CS.active, CS.seg_t0, CS.scanned = false, nil, false",{})
        find(p,"if not CS.active then request_rescan(Guard.SETTLE_FRAMES * 4) end",{},f)
        assert(place.last<zero.first and zero.last<drop.first)
        add(plan,wk,w,"before",gate.header,[=[
function A.__wmp_quest_idle(stage)
    if actor_scene_kind ~= "stable" or stage == nil or stage ~= current_stage() then return false end
    local demo = sdk.get_managed_singleton("app.DemoMediator")
    if not demo or call(M_DEMO_BUSY, demo) ~= false or call(M_DEMO_LOAD, demo) ~= false then return false end
    local flow = sdk.get_managed_singleton("app.GameFlowManager")
    if not flow or flow:call("get_Loading()") ~= false then return false end
    local mission = sdk.get_managed_singleton("app.MissionManager")
    return mission ~= nil and mission:call("get_IsPlayingQuest()") == true
end
]=],{})
        add(plan,ak,p,"after",at_primary,[=[
if reason == "requestStop" and CS.active == false and CS.released == true
    and not (CS.seg_t0 or CS.skipping or C.menu or C.preview_open or C.cs_scene_search or Scene.override)
    and SKS.adapter and SKS.adapter.__wmp_quest_idle then
    local ok, __wmp_idle_stop = pcall(SKS.adapter.__wmp_quest_idle, C.stage)
    if ok and __wmp_idle_stop == true then return false end
end
]=],{})
    end
    M.features[#M.features+1]={id="idle_quest_stop",modules={names.api,names.wilds_adapter},
        after_patches=true,patch=stable_stop}
end
