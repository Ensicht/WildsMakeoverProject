"""Keep the author's actor-scoped leases and verified segment rebuilds intact."""


def support_scoped_expressions(legacy, source):
    # Keep the original suffix, including the per-actor lease check. Only the
    # global external overrides need filtering for a different outfit program.
    source = legacy.once(source,
        '    local overlay = find(api, "@cond_on or @touch_on or @ext.any() then", dv, drive)',
        '''    local suffix = " then"
    local pattern = "@cond_on or @touch_on or @ext.any()"
    local overlay = find(api, pattern .. suffix, dv, drive, true)
    if not overlay then
        suffix = " or @scoped then"
        find(api, "local @scoped = @rig.primary and @instances.expression_leases[@actors.selected]", dv, drive)
        overlay = find(api, pattern .. suffix, dv, drive)
    end''')
    source = legacy.once(source,
        '"@cond_on or @touch_on or not __wmp_sks_alt and @ext.any() then", dv)',
        '"@cond_on or @touch_on or not __wmp_sks_alt and @ext.any()" .. suffix, dv)')
    marker = '    find(aliases, "for @slot, @name in ipairs(@channels) do @index[@util.norm(@name)] = @slot end", n, index)'
    source = legacy.once(source, marker, '''    if not find(aliases, "for @slot, @name in ipairs(@channels) do @index[@util.norm(@name)] = @slot end", n, index, true) then
        -- Exact names are case-sensitive. Keep the index built by SKS unchanged.
        find(aliases, [[
for @slot, @name in ipairs(@channels) do
    if @entries and @entries[@slot] and @entries[@slot].exact == true then
        @meta.exact = @meta.exact or {}
        @meta.exact[@name] = @slot
    else
        @index[@util.norm(@name)] = @slot
    end
end
]], n, index)
    end''')
    # The list API only consumes slots by value, so sharing the immutable channel
    # layout remains safe. Any additional unknown reader still disables sharing.
    marker = "    target_fields(a, seen, 1, #a.tokens, false)"
    return legacy.once(source, marker, '''    local list = find(a, [[
for @unused, @slot in ipairs(@target.slots) do
    local @name = @prog.names[@slot]
    if @name then
        if not @allowed[@name] then
            @allowed[@name] = {name = @name, parts = {}}
            @list[#@list+1] = @allowed[@name]
        end
        local @parts = @allowed[@name].parts
        @parts[#@parts+1] = @target.name
    end
end
]], {}, nil, true)
    if list then target_fields(a, seen, list.first, list.last, true) end
''' + marker)


def verify_actor_contracts(legacy, code, modules, decisions):
    """A changed read site can disallow an optimization without blocking SKS."""
    from copy import copy
    api = "ShapeKeySystem_Core/API.lua"
    names = "ShapeKeySystem_Core/Names.lua"
    tests = [
        (api, b"or scoped then", b"or scoped or extra then", "primary_binding"),
        (api, b"for _, slot in ipairs(target.slots) do",
            b"target.slots[1] = 0; for _, slot in ipairs(target.slots) do", "target_channel_layouts"),
        (api, b"Sculpt.clear_targets(C.cs_scene_search and SKS.adapter.segment_settle)",
            b"Sculpt.clear_targets(foo())", "scene_lifetime"),
        (names, b"entries[slot].exact == true", b"entries[slot].other == true", "outfit_program_cache"),
    ]
    results = {}
    for path, needle, replacement, feature in tests:
        if modules[path].count(needle) != 1 or decisions[feature]["state"] != "matched":
            raise ValueError("unexpected actor fixture: " + feature)
        alternate = copy(modules)
        alternate[path] = modules[path].replace(needle, replacement)
        status = legacy.decisions(code, alternate, "changed actor layout")
        if status[feature]["state"] != "original":
            raise ValueError("unverified access: " + feature)
        for active in ("npc_admission", "registered_npc_faces", "native_expression_policy"):
            if status[active]["state"] != decisions[active]["state"]:
                raise ValueError("unrelated actor behavior changed: " + active)
        results[feature] = status[feature]
    return results


def preserve_segment_cleanup(legacy, code):
    return legacy.once(code, '    find(d, "@sculpt.clear_targets()", v, drop)', '''    -- Preserve the author layout check and order of cleanup.
    if not find(d, "@sculpt.clear_targets()", v, drop, true) then
        find(d, "@sculpt.clear_targets(@ctx.cs_scene_search and @api.adapter.segment_settle)", v, drop)
    end''')
