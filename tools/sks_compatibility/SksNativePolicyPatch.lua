-- Match the scheduler contract introduced with upstream ActorView, not a version string.
local function native_expression_policy(get, plan)
    local helper = 'local __wmp_native_policy = require("WMPDependencyCompatibility.SksNativePolicy")\n'
    local actors, av = get(names.actors), {}
    local tick = member(actors, "tick", av)
    actor_driver(actors, av, tick, "driver")
    local drive = actors:func("local function @driver(", nil, av)
    params(actors, drive, av, "rig", "options", "index")
    local ready = find(actors, "if not @valid(@rig) then return false end", av, drive)
    local bind = find(actors, "if @rig.params == nil and @rig.bind_keys then", av, drive)
    local scene_guard = ""
    local check = find(actors, "if @update and not @first and @options.paused and @options.paused(@rig) then @update = false end", av, drive, true)
    if not check then
        params(actors, drive, av, "rig", "options", "index", "scene")
        check = find(actors, "if @update and not @first and not @scene and @options.paused and @options.paused(@rig) then @update = false end", av, drive)
        scene_guard = "not @scene and "
    end
    local enabled = find(actors, "if @options.expression_enabled ~= false then", av, drive)
    find(actors, "@writer.write_target(@target, @out, false, @options.epsilon, @target.base,", av, drive)
    assert(ready.last < bind.first and bind.last < check.first and check.last < enabled.first,
        "native actor expression order changed")
    add(plan, names.actors, actors, "before", at(1), helper, av)
    add(plan, names.actors, actors, "after", ready, [[
local __wmp_native_mode = __wmp_native_policy.mode(@rig)
local __wmp_native_expression = @options.expression_enabled ~= false and __wmp_native_mode ~= "stop"
@rig.__wmp_expression_allowed = __wmp_native_expression
@rig.__wmp_expression_paused = __wmp_native_mode == "pause"
]], av)
    add(plan, names.actors, actors, "replace", bind,
        "if __wmp_native_expression and @rig.params == nil and @rig.bind_keys then", av)
    add(plan, names.actors, actors, "replace", check, [[
if @update and not @first and ]] .. scene_guard .. [[__wmp_native_policy.visible_paused(__wmp_native_mode, @options.paused, @rig) then
    @update = false
end]], av)
    add(plan, names.actors, actors, "replace", enabled, "if __wmp_native_expression then", av)

    local api, pv = get(names.api), {}
    import(api, core .. "ActorView", "actor_view", pv)
    find(api, "return @actor_view.paused(", pv)
    find(api, "pcall(@driver, @rig, @i == 1", pv)
    local main_drive = api:func("local function @driver(", nil, pv)
    params(api, main_drive, pv, "rig", "primary", "index")
    local expr = find(api, "local @expr = @settings.expression_enabled ~= false", pv, main_drive)
    local update = find(api, "local @update = @expr and (@interval <= 1 or", pv, main_drive)
    find(api, "local @out, @skip = @rig.W, nil", pv, main_drive)
    find(api, "for @s = 1, @prog.n do @out[@s] = @expr and @old[@s] or 0 end", pv, main_drive)
    assert(expr.last < update.first, "native main rig expression order changed")
    add(plan, names.api, api, "before", at(1), helper, pv)
    add(plan, names.api, api, "replace", expr, [[
local __wmp_native_mode = __wmp_native_policy.mode(@rig)
local @expr = @settings.expression_enabled ~= false and __wmp_native_mode ~= "stop"
@rig.__wmp_expression_allowed = @expr
@rig.__wmp_expression_paused = __wmp_native_mode == "pause"
]], pv)
    add(plan, names.api, api, "replace", update, [[
local @update = @expr and (not @rig.__wmp_expression_paused or @rig.W[1] == nil) and (@interval <= 1 or]], pv)
end

local function registered_npc_faces(get, plan)
    local helper = 'local __wmp_npc_faces = require("WMPDependencyCompatibility.SksNativePolicy")\n'
    local scene, sv = get(names.scene), {}
    local scan = member(scene, "scan", sv)
    find(scene, "local @faces = @opts.faces or @find_faces(", sv, scan)
    local discover = scene:func("local function @find_faces(", nil, sv)
    params(scene, discover, sv, "root", "search")
    local add_face = find(scene, "local function @add_face(@tr, @filter, @actor_face)", sv, discover)
    local override = find(scene, "if @scene.override then", sv, discover)
    local full = find(scene, "if @search and (not @adapter.faces or @adapter.primary_scene_face) then", sv, discover)
    assert(add_face.last < override.first and scene:block(override.first) < full.first,
        "native overrides must bypass the WMP gameplay list")
    add(plan, names.scene, scene, "before", at(1), helper, sv)
    add(plan, names.scene, scene, "before", full, [[
if not @search and @adapter.id == "mhwilds" then
    __wmp_npc_faces.append_faces(@add_face, @adapter.primary_scene_face)
end
]], sv)

    local api, pv = get(names.api), {}
    import(api, core .. "ActorView", "actor_view", pv)
    import(api, core .. "Guard", "guard", pv)
    local schedule = api:func("local function request_rescan(", nil, pv)
    local scan_full = api:func("local function scan_full(", nil, pv)
    import(api, core .. "Scene", "scene", pv)
    find(api, 'scene_search = @copies or @eff("scene_search_always")', pv, scan_full)
    local tick = api:func("local function tick(", nil, pv)
    local gate = find(api, "local @stable, @why, @kind, @stage = @guard.game_stable(", pv, tick)
    find(api, "local @prev_kind = @ctx.prev_kind", pv, tick)
    assert(schedule.header.first < gate.first, "native scan request visibility changed")
    add(plan, names.api, api, "before", at(1), helper, pv)
    add(plan, names.api, api, "before", find(api, "if @stage ~= nil then", pv, tick), [[
if @stable and not @ctx.preview_open and not @scene.override and not @eff("scene_search_always")
    and __wmp_npc_faces.wake() then request_rescan(@guard.SETTLE_FRAMES) end
]], pv)
end

M.features[#M.features + 1] = {
    id = "registered_npc_faces",
    modules = {names.scene, names.api},
    patch = registered_npc_faces,
}

M.features[#M.features + 1] = {
    id = "native_expression_policy",
    modules = {names.actors, names.api},
    patch = native_expression_policy,
}

-- Independent bindings are cached separately. Their native scan keys omit the
-- source switches. Use the existing settings event and recalculate gains only.
local function actor_source_controls(get, plan)
    local actors, av = get(names.actors), {}
    local tick = member(actors, "tick", av)
    actor_driver(actors, av, tick, "driver")
    local fields = find(actors, [[@raw.expression, @raw.eye_settings, @raw.gains, @raw.scales =
        @expression, @eyes, @gains, @scales]], av)
    local tune = find(actors, [[@expr.channel_gains(@program, @expression, @eyes.sets,
        @options.sources or {}, @gains, @scales)]], av)
    assert(tune.last < fields.first and fields.last < tick.header.first, "unexpected tuning order")
    local api, pv = get(names.api), {}
    import(api, core .. "ActorInstances", "actors", pv)
    local toggled = find(api, [[if @arg.key == "expression_shape_enabled" or @arg.key == "expression_bone_enabled" then
        @recompute() @state() end]], pv)
    local compute = find(api, "@recompute()", pv, toggled)
    local setup = api:func("local function @recompute(", nil, pv)
    find(api, [[local @sw = @sources() @reads.off = @sw.bones and not @sw.bone]], pv, setup)
    local update = api:func("local function @sources(", nil, pv)
    assert(update.finish < setup.header.first and setup.finish < compute.first, "source controls changed scope")
    add(plan, names.actors, actors, "before", tick.header, [[
function @api.wmp_update_sources(sources)
    for _, rig in ipairs(@rigs) do
        if rig.scales and rig.expression and rig.eye_settings and rig.prog then
            @expr.channel_gains(rig.prog, rig.expression, rig.eye_settings.sets, sources, rig.gains, rig.scales)
        end
    end
end
]], av)
    add(plan, names.api, api, "after", compute, "@actors.wmp_update_sources(@sources())", pv)
end

M.features[#M.features + 1] = {
    id = "actor_source_controls",
    modules = {names.actors, names.api},
    patch = actor_source_controls,
}
