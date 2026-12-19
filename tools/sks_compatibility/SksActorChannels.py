"""Adapt upstream actor dispatch and per-source gains without changing its scheduler."""


def actors_and_channels(legacy, source):
    def change(fn, old, new):
        nonlocal source
        start = source.index("local function " + fn + "(")
        end = source.index("\nend\n", start)
        body = source[start:end]
        source = source[:start] + legacy.once(body, old, new) + source[end:]

    # The event-driven actor loop still owns filtering, the idle fast path and
    # its scene checks. Bind the selected element before trusting the call site.
    anchor = "local function policy_actors(d, plan)"
    source = legacy.once(source, anchor, '''local function actor_driver(d, v, tick, name)
    local call = "pcall(@" .. name .. ", "
    if find(d, call .. "@rigs[@i], @options", v, tick, true) then return end
    local loop = find(d, "for @i = #@rigs, 1, -1 do local @subject = @rigs[@i]", v, tick)
    local scope = {first=loop.last + 1, last=d:block(loop.first) - 1}
    find(d, call .. "@subject, @options, @i, @cutscene)", v, scope)
end

''' + anchor)
    for fn, tag in (("policy_actors", "driver"), ("ownership_actors", "drive")):
        change(fn, 'find(d, "pcall(@' + tag + ', @rigs[@i], @options", v, tick)',
               'actor_driver(d, v, tick, "' + tag + '")')
    change("ownership_actors",
           'local ready = find(d, "if not @guard.mesh_ready(@target.mesh) then @target.stable = 0", v, target_scope)',
           '''local ready = find(d, "if not @guard.mesh_ready(@target.mesh) then @target.stable = 0", v, target_scope, true)
    if not ready then
        ready = find(d, "if not @is_ready(@target) then @target.stable = 0", v, target_scope)
        local check = d:func("local function @is_ready(", nil, v)
        params(d, check, v, "checked")
        find(d, [[if @checked.stable >= @guard.STABLE_FRAMES then return @guard.mesh_still_ready(@checked.mesh) end
            return @guard.mesh_ready(@checked.mesh)]], v, check)
    end''')

    # Only the alternate outfit program needs an adapter. Upstream owns the
    # source toggles, the bone/shape gains, preview, and primary performance path.
    change("primary_binding",
           'local returned = find(actors, "return @e, @eyes, @weights end", tv, nil, false, function(hit)',
           '''local split = find(actors, [[@expr.channel_gains(@prog, @e, @eyes.sets, @opts.sources or {}, @weights, @scales)
        return @e, @eyes, @weights, @scales end]], tv, nil, true)
    local returned = split or find(actors, "return @e, @eyes, @weights end", tv, nil, false, function(hit)''')
    change("primary_binding",
           '''    add(plan, api_key, api, "before", scan_call, [[local __wmp_sks_expression, __wmp_sks_eyes = fallback_tuning()
    local __wmp_sks_plan = ]] .. helper .. [[.plan(@api.adapter, @cache.prog.id, __wmp_sks_expression, __wmp_sks_eyes)]], av)''',
           '''    local switches = ""
    if split then
        local sw = find(api, [[local @sw = @sources() @reads.off = @sw.bones and not @sw.bone]], av)
        local gains = find(api, "@expr.channel_gains(@prog, @cfg.expression, @cfg.eyes.sets, @sw, @cache.gains, @cache.scales)", av)
        assert(api:enclosing_function(sw) == api:enclosing_function(gains), "source controls changed scope")
        add(plan, api_key, api, "after", gains,
            helper .. ".refresh_sources(@cache.rigs, @expr.channel_gains, @sw)", av)
        local fn = api:func("local function @sources(", nil, av)
        assert(fn.finish < sw.first and sw.first < scan_call.first, "source switches are out of scope")
        switches = ", @sources()"
    end
    add(plan, api_key, api, "before", scan_call, [[local __wmp_sks_expression, __wmp_sks_eyes = fallback_tuning()
    local __wmp_sks_plan = ]] .. helper .. [[.plan(@api.adapter, @cache.prog.id, __wmp_sks_expression, __wmp_sks_eyes]] .. switches .. ")", av)''')
    change("primary_binding", '@cfg.eyes.full_deg.pitch)", dv, drive)',
           '@cfg.eyes.full_deg.pitch" .. (split and ", @cache.scales)" or ")"), dv, drive)')
    change("primary_binding", '__wmp_sks_eyes.full_deg.pitch)]], dv)',
           '''__wmp_sks_eyes.full_deg.pitch]] ..
        (split and ", __wmp_sks_alt and __wmp_sks_alt.scales or @cache.scales)" or ")"), dv)''')
    for old, new in (
        ("M.plan(adapter, current, expression, eyes)", "M.plan(adapter, current, expression, eyes, sources)"),
        ("local e, eye_settings, gains = tune(program, binding, { expression = expression, eyes = eyes })",
         "local e, eye_settings, gains, scales = tune(program, binding, { expression = expression, eyes = eyes, sources = sources })"),
        ("eyes = eye_settings, gains = gains, smoothing", "eyes = eye_settings, gains = gains, scales = scales, tuning = scales and e, smoothing"),
    ):
        source = legacy.edit_helper(source, "SksOutfitProfiles", old, new)
    return legacy.edit_helper(source, "SksOutfitProfiles", "function M.focus(rigs, primary_parts)", '''-- Called from the native gain update, never from a per-frame or per-mesh loop.
function M.refresh_sources(rigs, channel_gains, sources)
    if not rigs then return end
    for _, rig in ipairs(rigs) do
        local plan = rig.__wmp_sks_outfit_plan
        if plan and plan.tuning and plan.last_sources ~= sources then
            channel_gains(plan.program, plan.tuning, plan.eyes.sets, sources, plan.gains, plan.scales)
            plan.last_sources = sources
        end
    end
end

function M.focus(rigs, primary_parts)''')
