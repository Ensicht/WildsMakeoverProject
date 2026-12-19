-- Delay only the write history of targets constructed for the verified
-- main scan. The public scan and build_target keep eager initialisation.
do
    local function late_weights(get,plan)
        local s,a=names.scene,names.api
        local d,u=get(s),get(a)
        assert(not d.occurrences.__wmp_defer_history and not u.occurrences.__wmp_defer_history)
        local build=assert(d:func("local function build_target("))
        local main=assert(d:func("function S.scan("))
        local full=assert(u:func("local function scan_full("))
        find(d,"function S.scan(opts)",{})
        find(d,"local function build_target(part,index,min_hits,mesh_name_of)",{})
        find(d,"S.build_target = build_target",{})
        find(u,'local Scene = require("ShapeKeySystem_Core.Scene")',{})
        local mk=find(d,[=[
    local last = {}
    for k = 1, count do last[k] = -1 end
]=],{},build)
        local tail=find(d,[=[
    local ok, addr = pcall(part.mesh.get_address, part.mesh)
    return { mesh = part.mesh, addr = ok and addr or nil, name = part.id, slots = slots, idxs = idxs,
             last = last, count = count, channels = part.n, names = part.names, layout = part.layout,
             distinct = hits, ready = false, stable = 0 }
]=],{},build)
        assert(tail.first==mk.last+1 and tail.last==build.last)
        local create=find(d,[=[
local t = build_target(part,
            __wmp_sks_outfit_plan and __wmp_sks_outfit_plan.index or opts.index,
            opts.min_hits or 3, __wmp_sks_outfit_plan and __wmp_sks_outfit_plan.names or mesh_name_of)
]=],{},main)
        local passed=find(d,"if t then targets[#targets + 1] = t end",{},main)
        assert(passed.first==create.last+1)
        local start=find(u,"local res = Scene.scan({",{},full)
        local handoff=find(u,[=[
    if cfg.enabled and SKS.adapter.prepare_parts then SKS.adapter.prepare_parts(res.instances or res.parts) end
    local rebuild_start = timer()
    Perf.record("scan_parts", res.parts_s or 0)
    Perf.record("scan_layout", res.layout_s or 0)
    Perf.record("scan_other", max(0, res.ms / 1000 - (res.parts_s or 0) - (res.layout_s or 0)))
    local old, warm = {}, C.warm or {}
    for _, r in ipairs(C.rigs) do
        for _, t in ipairs(r.targets) do if t.addr then old[t.addr] = t end end
    end
    for _, r in ipairs(res.rigs) do
        for _, t in ipairs(r.targets) do
            local o = t.addr and (old[t.addr] or warm[t.addr])
            if o then
                t.stable, t.ready = o.stable, o.ready
                if o.count == t.count and o.layout == t.layout then t.last = o.last end
            end
        end
    end
    old, C.warm = nil, nil
]=],{},full)
        local endcall=find(u,"known = (not Writer.M_CNAME or SKS.adapter.hash_names) and known_names() or nil })",{},full)
        assert(endcall.last+1==handoff.first)
        -- Only the module-local main entry can mark its private options.
        -- Extra caller arguments to either public function are ignored.
        add(plan,s,d,"before",build.header,[=[
local __wmp_history_key={}
]=],{})
        add(plan,s,d,"before",at(build.args_end),", __wmp_defer_history",{})
        add(plan,s,d,"replace",mk,[=[
local last
if not rawequal(__wmp_defer_history,__wmp_history_key) then
    last={}
    for k=1,count do last[k]=-1 end
end
]=],{})
        add(plan,s,d,"after",at(main.args_end),[=[
local __wmp_defer_history=type(opts)=="table" and rawget(opts,__wmp_history_key)
]=],{})
        add(plan,s,d,"before",at(create.last),", __wmp_defer_history",{})
        add(plan,s,d,"replace",find(d,"S.build_target = build_target",{}),[=[
function S.build_target(part,index,min_hits,mesh_name_of)
    return build_target(part,index,min_hits,mesh_name_of)
end
local __wmp_public_scan=S.scan
S.__wmp_public_scan=__wmp_public_scan
function S.__wmp_main_weight_scan(opts)
    opts[__wmp_history_key]=__wmp_history_key
    return __wmp_public_scan(opts)
end
]=],{})
        add(plan,a,u,"replace",start,[=[
local __wmp_scan_entry=Scene.scan
local __wmp_defer_history=type(SKS.adapter)=="table" and getmetatable(SKS.adapter)==nil
    and rawget(SKS.adapter,"id")=="mhwilds" and rawget(SKS.adapter,"prepare_parts")==nil
    and rawequal(__wmp_scan_entry,Scene.__wmp_public_scan) and Scene.__wmp_main_weight_scan
local res = (__wmp_defer_history or __wmp_scan_entry)({
]=],{})
        local prepare=find(u,"if cfg.enabled and SKS.adapter.prepare_parts then",{},full)
        add(plan,a,u,"after",prepare,[=[
-- If preparation appeared during discovery, make every array concrete
-- before invoking it. This also keeps its original pre-merge view.
if __wmp_defer_history then
    for _,r in ipairs(res.rigs) do
        for _,t in ipairs(r.targets) do
            local last={}
            for k=1,t.count do last[k]=-1 end
            t.last=last
        end
    end
    __wmp_defer_history=false
end
]=],{})
        local keep=find(u,[=[
if o then
    t.stable, t.ready = o.stable, o.ready
    if o.count == t.count and o.layout == t.layout then t.last = o.last end
end
]=],{},full)
        add(plan,a,u,"replace",keep,[=[
local __wmp_need_history=__wmp_defer_history
if o then
    t.stable, t.ready = o.stable, o.ready
    if o.count == t.count and o.layout == t.layout then
        t.last=o.last
        __wmp_need_history=false
    end
end
if __wmp_need_history then
    local last={}
    for k=1,t.count do last[k]=-1 end
    t.last=last
end
]=],{})
    end
    M.features[#M.features+1]={id="late_target_weights",requires={"scene_stream_digest","rig_refresh_scratch"},
        after_patches=true,modules={names.scene,names.api},patch=late_weights}
end
