-- One settled remote enters an already known outfit, with no simultaneous scan request.
do
    local function apply(get,plan)
        local api,scene=names.api,names.scene
        local d,s=get(api),get(scene)
        local v={}
        assert(not d.occurrences.__wmp_arrival and not s.occurrences.__wmp_local_arrival)
        local refresh=d:func("local function refresh_rig_params(")
        params(d,refresh,v,"keep")
        local foreach=find(d,"for _, rig in ipairs(C.rigs) do",v,refresh)
        local rigset=find(d,"C.rigs",v,foreach)
        local schedule=d:func("local function request_rescan(")
        local drop=d:func("local function drop_rigs(")
        local run=d:func("local function do_scan(")
        local tick=d:func("local function tick(")
        local settle=find(d,[=[
if __wmp_actor_retirement:waiting() and __wmp_actor_retirement:step(
        C, SKS.adapter, Scene, Guard, __wmp_sks.feature("streaming_cleanup")) then
    __wmp_actor_scan(1)
end
]=],{},tick)
        local force=find(d,"__wmp_actor_list_only=nil C.scan_force=true",{},schedule)
        local reset=find(d,"__wmp_actor_list_only=nil C.scan_force=true",{},drop)
        local capture=find(d,"local released=C.scan_force",{},run)
        local fn=find(d,"local ok,err=pcall(scan_full,__wmp_sks_periodic_view)",{},run)
        local park=find(s,'__wmp_sks.park(opts.faces and "additional" or "main", __wmp_sks_deferred)',{})
        find(d,"local __wmp_sks_expression, __wmp_sks_eyes = fallback_tuning()",{})
        find(d,"index=C.index,scene_search=scan_copies or eff(\"scene_search_always\"),min_hits=min_hits,",{})
        find(d,"known=(not Writer.M_CNAME or SKS.adapter.hash_names)and known_names()or nil",{})
        find(d,"local min_hits = Scene.override and SKS.adapter.primary_scene_face and 1 or 3",{})
        assert(refresh.first<run.header.first and schedule.first<run.header.first and run.finish<tick.first)
        add(plan,api,d,"before",at(refresh.args_end),", __wmp_subset",{})
        add(plan,api,d,"replace",rigset,"__wmp_subset or C.rigs",{})
        add(plan,api,d,"before",schedule.header,"local __wmp_arrival",{})
        for _,m in ipairs({force,reset}) do add(plan,api,d,"before",m,"__wmp_arrival=nil",{}) end
        add(plan,api,d,"replace",settle,"if __wmp_actor_retirement:waiting() then __wmp_queue_arrival() end",{})
        add(plan,api,d,"before",run.header,[==[
-- Author code still owns scanning the changed mesh and binding its profile. Only an
-- additional instance of a layout already in use can bypass a full sculpt rebuild.
local function __wmp_copy_receiver(res)
    -- Forgetting a master changes the shared sculpt catalogue. Let the normal scan rebuild it.
    if Sculpt.K.__wmp_refresh_catalog then return nil,"catalog" end
    local r=res.rigs[1]
    if not r or res.rigs[2] or r.primary or not r.__wmp_actor_root then return nil,"receiver" end
    if #r.targets~=1 or #r.parts~=1 or #res.instances~=1 or r.parts[1]~=res.instances[1] then return nil,"parts" end
    local x,part=r.targets[1],r.parts[1]
    if not x.addr or x.addr==0 or part.mesh~=x.mesh or not part.layout or x.layout~=part.layout then return nil,"unready" end
    local source
    for _,t in ipairs(Sculpt.K.targets) do
        if t.mesh==x.mesh or t.addr==x.addr then return nil,"busy" end
        if t.copy and t.id==part.id and t.layout==part.layout and t.dyn_by_norm then source=t end
    end
    if not source then return nil,"new-layout" end
    local y
    for _,old in ipairs(C.rigs) do
        if old.face==r.face or old.parent==r.parent or old.__wmp_actor_root==r.__wmp_actor_root then return nil,"duplicate" end
        for _,t in ipairs(old.targets) do
            if t.mesh==source.mesh then y=t end
        end
    end
    if not x.names or not y or not y.names or x.count~=y.count or not y.base_keys or x.channels~=y.channels or #x.names~=#y.names then return nil,"channels" end
    for i=1,#x.names do if x.names[i]~=y.names[i] then return nil,"keys" end end
    local base={}
    for i=1,x.count do
        if x.idxs[i]~=y.idxs[i] or x.slots[i]~=y.slots[i] then return nil,"mapping" end
        local link=y.base_keys[i]
        if link and link~=Sculpt.K.by_name[link.name] then return nil,"base" end
        base[i]=link
    end
    local items={}
    for j,it in ipairs(source.items)do
        if it.key~=Sculpt.K.by_name[it.key.name] then return nil,"owner" end
        items[j]={key=it.key,idx=it.idx}
    end
    x.base_keys=base
    return {mesh=x.mesh, addr=x.addr, id=part.id, layout=part.layout, items=items, copy=true, last={},
        dirty=true,stable=0,dyn_by_norm=source.dyn_by_norm,dyn_prev={}}
end
-- The ready check looked up this same actor in the native roster. Never retain its root.
local function __wmp_face_from_owner(a,root,proof)
    if not root or root:get_address()~=proof.root or not (a.faces and a.is_face) then return end
    local candidates=a.faces(root)
    local face=candidates and candidates[1]
    if not face or candidates[2] or not rawequal(root,face:call("get_Parent")) then return end
    if a.is_face(face) and a.primary_scene_face(face) then return face end
end
local function __wmp_build_receiver(proof,options)
    local a=SKS.adapter
    if not (options.scene_search and Scene.scan==Scene.__wmp_public_scan
        and not Sculpt.K.__wmp_refresh_catalog and a and a.id=="mhwilds" and a.faces
        and a.primary_scene_face and not a.active_sculpt and not a.prepare_parts and not a.capture_layout
        and C.last_gate=="stable" and not C.menu and not C.menu_event and not C.cs_scene_search
        and not C.preview_profile and not C.preview_open and not C.edit_mode and not state.runtime.ui_open
        and state.playback and state.playback.status=="stopped" and not Scene.override and not C.warm) then return nil,"context" end
    if options.__wmp_pending_actor and options.__wmp_pending_actor[proof.root] then return nil,"newer" end
    local status,root=a.wmp_remote_rebuild_ready(proof,Guard.mesh_ready,true)
    if status~="ready" then return nil,"gone" end
    local face=__wmp_face_from_owner(a,root,proof)
    if not face then return nil,"face" end
    local temp={faces={face},__wmp_local_arrival=true,index=options.index,known=options.known,
        min_hits=options.min_hits,wmp_outfit_plan=options.wmp_outfit_plan}
    local res=Scene.scan(temp)
    if res.sig~=C.sig or not res.rigs[1]or res.rigs[1].__wmp_actor_root~=proof.root then return nil,"changed" end
    for k,v in pairs(res.mesh_name_of) do
        if C.mesh_name_of[k]~=v then return nil,"names" end
    end
    local fresh,why=__wmp_copy_receiver(res)
    if not fresh then return nil,why end
    refresh_rig_params(nil,res.rigs)
    return res,fresh
end
local function __wmp_try_scoped(proof)
    local tuning,eyes=fallback_tuning()
    return __wmp_build_receiver(proof,{
        index=C.index,scene_search=eff("scene_search_always"),min_hits=3,
        __wmp_pending_actor=__wmp_actor_retirement:waiting(),
        wmp_outfit_plan=__wmp_outfit_module.plan(SKS.adapter,C.prog.id,tuning,eyes),
        known=(not Writer.M_CNAME or SKS.adapter.hash_names)and known_names()or nil})
end

local function __wmp_queue_arrival()
    local batch=__wmp_actor_retirement:waiting()
    local eligible=not C.scan_force and #C.scan_at==0 and not C.scan_after_frame
    local item
    if eligible then
        for _,receipt in pairs(batch) do
            if C.frame>=receipt.due then
                if item or C.frame>=receipt.expiry then item=nil;break end
                item=receipt
            end
        end
    end
    if __wmp_actor_retirement:step(C,SKS.adapter,Scene,Guard,__wmp_sks.feature("streaming_cleanup")) then
        __wmp_actor_scan(1)
        if item then __wmp_arrival={proof=item,frame=C.frame+1} end
    end
end
local function __wmp_take_arrival()
    local slot=__wmp_arrival
    __wmp_arrival=nil
    if not slot or C.frame~=slot.frame or not __wmp_actor_list_only or #C.scan_at>0 then return end
    if SKS.adapter.inspect_before_scan then
        if clock()>=(C.next_periodic_at or 0) then return end
    elseif C.frame>=C.next_periodic then return end
    return slot.proof
end
local function __wmp_commit_arrival(proof)
    local frame=C.frame
    local res,sculpt=__wmp_try_scoped(proof)
    if not res then return false end
    local rig,part=res.rigs[1],res.instances[1]
    -- Prepare the read-only menu rows before mutating any live owner list.
    local view={table.unpack(C.rigs)}
    view[#view+1]=rig
    local rows=__wmp_rig_list(view)
    -- A second owner event issued during enumeration supersedes this partial result.
    if C.scan_force or C.frame~=frame or C.sig~=res.sig
        or Sculpt.K.__wmp_refresh_catalog or (__wmp_actor_retirement:waiting() or {})[proof.root] then return false end
    __wmp_sks.register(rig.parent,rig.face,false,rig.parts,false)
    C.rigs[#C.rigs+1]=rig
    C.instances[#C.instances+1]=part
    local targets=Sculpt.K.targets
    targets[#targets+1]=sculpt
    state.scene.rigs=rows
    bump("scene")
    C.fire("scan")
    return true
end
]==],{})
        add(plan,api,d,"after",capture,"local __wmp_focus=__wmp_take_arrival()",{})
        add(plan,api,d,"before",fn,[==[
if __wmp_focus then
    local ok,applied=pcall(__wmp_commit_arrival,__wmp_focus)
    if ok and applied then
        Presets.end_batch()
        return
    end
end
]==],{})
        -- Keep one rendering of a rig row for full scans and single arrivals.
        local full=d:func("local function scan_full(")
        local summary=find(d,[=[
    local rigs = {}
    for i, r in ipairs(res.rigs) do
        local ts = {}
        for j, t in ipairs(r.targets) do
            ts[j] = { name = t.name, display = part_display(t.name), channels = t.distinct, writes = t.count }
        end
        rigs[i] = { label = r.label, primary = r.primary,
profile = r.__wmp_sks_outfit_plan and r.__wmp_sks_outfit_plan.program.id or C.prog.id,
 targets = ts, reads = r.n_reads }
    end
    sc.rigs = rigs
]=],{},full)
        add(plan,api,d,"before",full.header,[=[
local function __wmp_rig_list(rows)
    local rigs={}
    for i,r in ipairs(rows) do
        local ts={}
        for j,t in ipairs(r.targets) do
            ts[j]={name=t.name,display=part_display(t.name),channels=t.distinct,writes=t.count}
        end
        rigs[i]={label=r.label,primary=r.primary,
            profile=r.__wmp_sks_outfit_plan and r.__wmp_sks_outfit_plan.program.id or C.prog.id,
            targets=ts,reads=r.n_reads}
    end
    return rigs
end
]=],{})
        add(plan,api,d,"replace",summary,"local rigs=__wmp_rig_list(res.rigs) sc.rigs=rigs",{})
        local key=names.sculpt
        local k=get(key)
        local a=find(k,"K.keys, K.by_name, K.targets = keys, by_name, targets",{})
        local b=find(k,"if meshes[K.targets[i].mesh] then table.remove(K.targets, i) end",{})
        add(plan,key,k,"after",a,"K.__wmp_refresh_catalog=nil",{})
        add(plan,key,k,"before",b,[=[
if not K.targets[i].copy and meshes[K.targets[i].mesh] then
    K.__wmp_refresh_catalog=true
end
]=],{})
        local register=find(s,'__wmp_sks.register(parent, face, primary, parts, __wmp_named)',{})
        local negative=find(s,'if #parts==0 and psig then S.no_targets[parent]=psig end',{})
        for _,where in ipairs({register,negative})do
            add(plan,scene,s,"before",where,"if not opts.__wmp_local_arrival then",{})
            add(plan,scene,s,"after",where,"end",{})
        end
        add(plan,scene,s,"before",park,"if not opts.__wmp_local_arrival then",{})
        add(plan,scene,s,"after",park,"end",{})
    end
    M.features[#M.features+1]={id="remote_refresh_scope",after_patches=true,
        modules={names.api,names.scene,names.sculpt},requires={"actor_expression_view_reuse","sculpt_copy_rows"},patch=apply}
end