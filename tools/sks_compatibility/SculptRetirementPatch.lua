-- Extra result only at the two known non-ready exits, never for a write failure.
names.sculpt = "ShapeKeySystem_Core.Sculpt"
local function sculpt_single_owner(get,plan)
    local sk,ak=names.sculpt,names.api
    local s,a=get(sk),get(ak)
    local tick=s:func("function S.tick(")
    local active=s:func("local function tick_active(")
    find(s,"if W.adapter.active_sculpt then return tick_active(preview, eps) end",{},tick)
    for _,fn in ipairs({tick,active}) do
        find(s,"for _, t in ipairs(K.targets) do",{},fn)
        local stale=find(s,[=[
elseif not G.mesh_still_ready(t.mesh) then
    return writes, "sculpt mesh no longer ready: " .. t.id
]=],{},fn)
        add(plan,sk,s,"after",stale,", t",{})
    end
    local clear=s:func("function S.clear_targets(")
    find(s,"for _, t in ipairs(K.targets) do if t.addr then warm[t.addr] = t.stable end end",{},clear)
    add(plan,sk,s,"before",clear.header,[=[
function S.__wmp_save_warm(addr, stable)
    warm[addr] = stable
end
]=],{})
    local drop=a:func("local function drop_rigs(")
    find(a,[=[
if rescan_after == QUICK_RESCAN then
    if C.quick_drop_at and C.frame - C.quick_drop_at < Guard.SETTLE_FRAMES then rescan_after = Guard.SETTLE_FRAMES end
    C.quick_drop_at = C.frame
end
]=],{},drop)
    find(a,'if t.addr then C.warm[t.addr] = { stable = t.stable, ready = t.ready } end',{},drop)
    local frame=a:func("local function tick(")
    local call=find(a,'local ok, w, err = pcall(Sculpt.tick, C.edit_mode, C.preview, eff("write_epsilon"))',{},frame)
    local reset=find(a,'drop_rigs("sculpt: " .. tostring(ok and err or w), QUICK_RESCAN)',{},frame)
    local retire=a:func("local function retire_rig(")
    find(a,'__wmp_actor_retirement:retire_rig(C, SKS.adapter, i, Scene, Sculpt, FaceHold, __wmp_sks.forget_actor)',{},retire)
    find(a,'if __wmp_sks.feature("streaming_cleanup") and __wmp_actor_retirement:retire_rig(C, SKS.adapter, i, Scene, Sculpt, FaceHold, __wmp_sks.forget_actor) then Trail.event("retired rig %s", why) request_rescan(Guard.SETTLE_FRAMES) return true end',{},retire)
    assert(retire.last < frame.header.first and reset.first>call.last)
    add(plan,ak,a,"before",frame.header,[=[
local function __wmp_sculpt_owner(target)
    if not target or C.edit_mode or C.menu_event or C.preview_profile
        or not __wmp_sks.feature("streaming_cleanup") then return false end
    local mesh=target.mesh
    if not mesh or not target.addr or target.addr<=0 or mesh:get_address()~=target.addr then return false end
    local member,owner,number
    for _,t in ipairs(Sculpt.K.targets) do
        if rawequal(t, target) then member=true
        elseif t.mesh==mesh or t.addr==target.addr then return false end
    end
    if not member then return false end
    for i,rig in ipairs(C.rigs) do
        for _,part in ipairs(rig.parts or {}) do
            if rawequal(part.mesh, mesh) then
                if owner or rig.actor or rig.primary~=false or not rig.__wmp_actor_root
                    or rig.__wmp_actor_root~=part.__wmp_actor_root or target.id~=part.id
                    or type(rig.label)~="string" or not rig.label:match("^Player_Replica_%d+$") then return false end
                owner,number=rig,i
            end
        end
    end
    if not owner or C.rigs[number]~=owner then return false end
    for _,other in ipairs(C.rigs) do
        if other~=owner and other.__wmp_actor_root==owner.__wmp_actor_root then return false end
    end
    if #owner.targets~=1 or type(Sculpt.__wmp_save_warm)~="function" then return false end
    local item=owner.targets[1]
    if not rawequal(item.mesh, mesh) or item.addr~=target.addr then return false end
    if not __wmp_actor_retirement:retire_rig(C, SKS.adapter, number, Scene, Sculpt, FaceHold, __wmp_sks.forget_actor) then
        return false
    end
    -- Keep only the stock scalar warm state for the affected mesh.
    C.warm=C.warm or {}
    C.warm[item.addr]={stable=item.stable, ready=item.ready}
    Sculpt.__wmp_save_warm(target.addr, target.stable)
    local delay=QUICK_RESCAN
    if C.quick_drop_at and C.frame-C.quick_drop_at<Guard.SETTLE_FRAMES then delay=Guard.SETTLE_FRAMES end
    C.quick_drop_at=C.frame
    Trail.event("retired sculpt %s: %s",owner.label,target.id)
    request_rescan(delay)
    return true
end
]=],{})
    add(plan,ak,a,"replace",call,'local ok, w, err, __wmp_stale = pcall(Sculpt.tick, C.edit_mode, C.preview, eff("write_epsilon"))',{})
    add(plan,ak,a,"before",reset,[=[
local checked,removed = pcall(__wmp_sculpt_owner, ok and __wmp_stale)
if not (checked and removed) then
]=],{})
    add(plan,ak,a,"after",reset,"end",{})
end
M.features[#M.features+1]={id="sculpt_single_owner",after_patches=true,
    modules={names.sculpt,names.api},requires={"same_scene_actor_retirement"},patch=sculpt_single_owner}
