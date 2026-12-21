-- Join WMP's verified native loading window to the author's own scene cleanup.
local function scene_lifetime(get, plan)
    local d, v = get(names.api), {}
    import(d, core .. "Guard", "guard", v)
    import(d, core .. "Scene", "scene", v)
    import(d, core .. "ActorInstances", "actors", v)
    import(d, core .. "Sculpt", "sculpt", v)
    v.drop = "drop_rigs"
    local drop = d:func("local function drop_rigs(")
    find(d, "__wmp_sks.release_streaming_refs(@guard)", v, drop)
    find(d, "@actors.release(", v, drop)
    find(d, "@scene.forget_search()", v, drop)
    -- Preserve the author layout check and order of cleanup.
    if not find(d, "@sculpt.clear_targets()", v, drop, true) then
        find(d, "@sculpt.clear_targets(@ctx.cs_scene_search and @api.adapter.segment_settle)", v, drop)
    end
    find(d, "@ctx.rigs, @ctx.parts, @ctx.instances, @ctx.pending_zero = {}, {}, {}, {}", v, drop)
    local boundary = d:func("local function retire_rig(")
    local shutdown = member(d, "shutdown", v)
    local shutdown_body = { first = shutdown.args_end + 1, last = shutdown.args_end + 1 }
    add(plan, names.api, d, "before", boundary.header, [[
local __wmp_scene_lifetime = require("WMPDependencyCompatibility.SksSceneLifetime").install(_G, {
    active = function()
        return @api.adapter and @api.adapter.id == "mhwilds"
            and rawget(_G, "ShapeKeySystemAPI") == @api.public and @api.public ~= nil
    end,
    can_defer = function()
        local receipt = rawget(_G, "__WMP_SksMechanisms_v1")
        local feature = receipt and receipt.features and receipt.features.cleanup_gc
        return feature and feature.state == "matched" and __wmp_sks.feature("streaming_cleanup")
            and __wmp_sks.prepare_streaming_cleanup(@guard) == true
    end,
    retained = function()
        return next(@ctx.rigs) or next(@ctx.parts) or next(@ctx.instances or {})
            or next(@ctx.pending_zero) or next(@actors.state.instances) or next(@scene.no_targets)
            or next(@sculpt.K.targets) or __wmp_sks.has_scene_registration()
    end,
    retire = function()
        local calls, original = __wmp_sks.scene_cleanup_counts()
        if not calls or not original then return false end
        @drop("WMP scene transition", @guard.SETTLE_FRAMES)
        @ctx.warm = nil
        __wmp_sks.clear_scene_registration()
        local completed, native = __wmp_sks.scene_cleanup_counts()
        return completed == calls + 1 and native == original
    end,
})
]], v)
    add(plan, names.api, d, "before", shutdown_body,
        "if __wmp_scene_lifetime then __wmp_scene_lifetime() end", v)
end

M.features[#M.features + 1] = {
    id = "scene_lifetime",
    modules = {names.api},
    patch = scene_lifetime,
}
