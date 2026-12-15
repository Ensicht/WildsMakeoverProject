-- Only scans requested exclusively by the existing per-actor retirement
-- path may use the existing exact comparison for a closed expression view.
-- The scan, discovery, receiver checks, setting revisions and events still run.
do
    local function apply(get, plan)
        local key, v = names.api, {}
        local d = get(key)
        assert(not d.occurrences.__wmp_actor_scan and not d.occurrences.__wmp_actor_list_only)
        local request = d:func("local function request_rescan(")
        local drop = d:func("local function drop_rigs(")
        local retire = d:func("local function retire_rig(")
        local tick = d:func("local function tick(")
        local run = d:func("local function do_scan(")
        local force = find(d,"@c.scan_force = true",v,request)
        local all = find(d,"@c.scan_force = true",v,drop)
        local fail = find(d,"@c.scan_force = true",v,run)
        local remove = find(d,"__wmp_actor_retirement:retire_rig(",v,retire)
        local assigned = find(d,'__wmp_sks.forget_actor) then @trail.event("retired rig %s", @why) request_rescan(@g.SETTLE_FRAMES) return true',v,retire)
        local activation = find(d,'__wmp_actor_retirement:step(@c,@a.adapter,@scene,@g,__wmp_sks.feature("streaming_cleanup")) then request_rescan(1) end',v,tick)
        local retired = find(d,"request_rescan(@g.SETTLE_FRAMES)",v,assigned)
        local ready = find(d,"request_rescan(1)",v,activation)
        local capture = find(d,"local __wmp_sks_periodic_view = not @c.scan_force",v,run)
        local release = find(d,"@c.scan_force = false",v,run)
        assert(request.finish < retire.first and request.finish < tick.first and remove.first < assigned.first)
        assert(release.first==capture.last+1 and fail.first>release.last)
        for _,i in ipairs(d.occurrences.scan_force) do
            local t=d.tokens[i+1]
            if t and t.value=="=" then
                assert(i==force.first+2 or i==all.first+2 or i==fail.first+2 or i==release.first+2)
            end
        end
        add(plan,key,d,"before",request.header,"local __wmp_actor_list_only",v)
        local clear="__wmp_actor_list_only=nil"
        for _,where in ipairs({force,all,fail}) do add(plan,key,d,"before",where,clear,v) end
        add(plan,key,d,"after",at(request.finish),[=[
local function __wmp_actor_scan(delay)
    local only=not @c.scan_force or __wmp_actor_list_only
    request_rescan(delay)
    __wmp_actor_list_only=only
end
]=],v)
        add(plan,key,d,"replace",at(ready.first),"__wmp_actor_scan",v)
        add(plan,key,d,"replace",at(retired.first),"__wmp_actor_scan",v)
        add(plan,key,d,"replace",capture,[=[
local __wmp_sks_periodic_view=not @c.scan_force or (__wmp_actor_list_only
    and @a.adapter and @a.adapter.id=="mhwilds" and @c.last_gate=="stable"
    and not @c.menu and not @c.menu_event and not @c.preview_open
    and not @c.cs_scene_search and not @scene.override)
__wmp_actor_list_only=nil
]=],v)
    end
    M.features[#M.features+1]={id="actor_expression_view_reuse",after_patches=true,
        modules={names.api},requires={"periodic_expression_view_reuse","same_scene_actor_retirement"},patch=apply}
end
