-- Match the existing Wilds lifecycle and SCAN contracts. All three edits are
-- atomic as one matching feature so an unsupported adapter uses stock SKS.
local function same_scene_actor_retirement(get, plan)
    local module = 'require("WMPDependencyCompatibility.SksActorRetirement")'
    local enabled = '__wmp_sks.feature("streaming_cleanup")'

    local adapter_key = "ShapeKeySystem_Games.Wilds.Adapter"
    local adapter, wv = get(adapter_key), {}
    local init = member(adapter, "init", wv)
    params(adapter, init, wv, "events")
    local hook = find(adapter, '@hook_post("app.HunterCharacter", "onEquipBuildEnd", @events.rebuilt)', wv, init)
    local gate = member(adapter, "gate", wv)
    find(adapter, 'local @demo = sdk.get_managed_singleton("app.DemoMediator")', wv, gate)
    find(adapter, 'if @busy or @loading then', wv, gate)
    find(adapter, 'local @busy = @demo and @call(@demo_busy, @demo) or false', wv, gate)
    find(adapter, 'local @loading = @demo and @call(@demo_load, @demo) or false', wv, gate)
    find(adapter, 'return true, nil, nil, @frame % 5 == 0 and @stage() or nil', wv, gate)
    find(adapter, '@scene_kind = @setup and "stable" or "setup"', wv, gate)
    find(adapter, 'function @api.is_part(', wv)
    local mesh = adapter:func("local function mesh_of(", nil, wv)
    local name = adapter:func("local function go_name(", nil, wv)
    local stage = adapter:func("local function " .. wv.stage .. "(", nil, wv)
    assert(mesh.header.first < hook.first and name.header.first < hook.first
        and stage.header.first < hook.first, "native owner helpers not in scope")
    local helper = "local __wmp_actor_retirement = " .. module
    add(plan, adapter_key, adapter, "before", at(1), helper, wv)
    add(plan, adapter_key, adapter, "replace", hook, [[
__wmp_actor_retirement.attach_remote(@api, sdk, function()
    if @scene_kind ~= "stable" then return nil end
    local flow = sdk.get_managed_singleton("app.GameFlowManager")
    if not flow or flow:call("get_Loading()") ~= false then return nil end
    local game_state = flow:get_field("_CurrentGameState")
    if not game_state or game_state:get_type_definition():get_full_name() ~= "app.IngameState" then
        return nil
    end
    local demo = sdk.get_managed_singleton("app.DemoMediator")
    if not demo or @call(@demo_busy, demo) ~= false or @call(@demo_load, demo) ~= false then return nil end
    local mission = sdk.get_managed_singleton("app.MissionManager")
    if not mission then return nil end
    return @stage(), mission:call("get_IsPlayingQuest()")
end, @api.is_part, mesh_of, go_name)
local __wmp_hook_ok, __wmp_hook_installed =
    pcall(__wmp_actor_retirement.hook_rebuilt, sdk, thread, @events,
        function() return ]] .. enabled .. [[ end)
if not __wmp_hook_ok or not __wmp_hook_installed then
    @hook_post("app.HunterCharacter", "onEquipBuildEnd", @events.rebuilt)
end
]], wv)

    local scene, sv = get(names.scene), {}
    local scan = member(scene, "scan", sv)
    params(scene, scan, sv, "options")
    local parent = find(scene, "if @parent then local @prior = @by_parent[@parent]", sv, scan)
    local loop = find(scene, "for @i, @parent in ipairs(@order) do", sv, scan)
    find(scene, "local @rigs, @by_id, @part_list, @instances, @primary_parts =", sv, scan)
    local append = find(scene, "@instances[#@instances + 1] = @part", sv, scan)
    local rig = find(scene, "parent = @parent, psig = @psig or @sig,", sv, scan)
    add(plan, names.scene, scene, "before", at(1), helper, sv)
    add(plan, names.scene, scene, "before", parent, [[
local __wmp_pending_actor = @options.__wmp_pending_actor
    and __wmp_actor_retirement.address(@parent)
]], sv)
    add(plan, names.scene, scene, "replace", at(parent.first + 1), [[
@parent and (not __wmp_pending_actor or not @options.__wmp_pending_actor[__wmp_pending_actor])
]], sv)
    add(plan, names.scene, scene, "before", loop,
        "local __wmp_stamp_owners = " .. enabled, sv)
    add(plan, names.scene, scene, "after", loop, [[
local __wmp_actor_root = __wmp_stamp_owners and __wmp_actor_retirement.address(@parent) or nil
]], sv)
    add(plan, names.scene, scene, "before", append,
        "@part.__wmp_actor_root = __wmp_actor_root", sv)
    add(plan, names.scene, scene, "after", rig, "__wmp_actor_root = __wmp_actor_root,", sv)

    local api, av = get(names.api), {}
    import(api, core .. "Scene", "scene", av)
    import(api, core .. "Sculpt", "sculpt", av)
    import(api, core .. "FaceHold", "face_hold", av)
    import(api, core .. "Guard", "guard", av)
    import(api, core .. "Trail", "trail", av)
    local drop = drop_rigs(api, av)
    local retire = api:func("local function retire_rig(", nil, av)
    params(api, retire, av, "index", "why")
    find(api, "local @rig = @ctx.rigs[@index]", av, retire)
    find(api, "table.remove(@ctx.rigs, @index)", av, retire)
    find(api, "@sculpt.forget_meshes(@meshes)", av, retire)
    local rebuilt = member(api, "on_rebuilt", av)
    assert(rebuilt.args_end == rebuilt.header.last + 1, "unknown rebuild receiver contract")
    find(api, 'drop_rigs("equipment rebuilt", @guard.SETTLE_FRAMES)', av, rebuilt)
    local full = api:func("local function scan_full(", nil, av)
    local full_options = find(api, "@scene.scan({", av, full)
    local tick = api:func("local function tick(", nil, av)
    local signatures = find(api, "local @current = (@frame % 5 == 0 and #@ctx.rigs > 0)", av, tick)
    local stall = find(api, "local function request_rescan(", av)
    assert(stall.first < retire.header.first and stall.first < signatures.first, "rescan not in scope")
    add(plan, names.api, api, "before", at(1), helper .. ".new()", av)
    add(plan, names.api, api, "after", at(drop.args_end), "__wmp_actor_retirement:clear()", av)
    add(plan, names.api, api, "after", at(retire.args_end), [[
if ]] .. enabled .. [[ and __wmp_actor_retirement:retire_rig(
        @ctx, @api.adapter, @index, @scene, @sculpt, @face_hold, __wmp_sks.forget_actor) then
    @trail.event("retired rig %s", @why)
    request_rescan(@guard.SETTLE_FRAMES)
    return true
end
]], av)
    add(plan, names.api, api, "after", full_options,
        "__wmp_pending_actor = __wmp_actor_retirement:waiting(),", av)
    add(plan, names.api, api, "before", signatures, [[
if __wmp_actor_retirement:waiting() and __wmp_actor_retirement:step(
        @ctx, @api.adapter, @scene, @guard, ]] .. enabled .. [[) then
    request_rescan(1)
end
]], av)
    add(plan, names.api, api, "replace", at(rebuilt.args_end), "__wmp_rebuilt_actor)", av)
    add(plan, names.api, api, "after", at(rebuilt.args_end), [[
if ]] .. enabled .. [[ then
    local __wmp_retired = __wmp_actor_retirement:rebuild(
        @ctx, @api.adapter, __wmp_rebuilt_actor, @scene, @sculpt, @face_hold, @guard.SETTLE_FRAMES,
        __wmp_sks.forget_actor)
    if __wmp_retired ~= nil then
        @trail.event("actor equipment rebuilt (%d old rigs)", __wmp_retired)
        return
    end
end
]], av)
end

M.features[#M.features + 1] = {
    id = "same_scene_actor_retirement",
    modules = {names.api, names.scene, "ShapeKeySystem_Games.Wilds.Adapter"},
    patch = same_scene_actor_retirement,
}

