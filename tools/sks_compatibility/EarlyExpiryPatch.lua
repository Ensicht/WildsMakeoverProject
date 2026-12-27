-- Atomic only after test8 has matched the witnessed source-expiry contract.
local function early_expiry(get, plan)
    local hk,ak=names.hold,names.api
    local h,a=get(hk),get(ak)
    local prep=h:func("function H.prepare(")
    assert(prep.header.last+1==prep.args_end)
    local start=h:func("local function start(")
    local owner=find(h,'e.__wmp_wilds = adapter.id == "mhwilds"',{},start)
    local seen=find(h,'if __wmp_expired(e) then',{},prep)
    local marker=find(h,'faces[addr], pre[addr] = {phase="wmp_check_new_joints"}, nil',{},prep)
    assert(marker.first==seen.last+1 and start.header.first<prep.header.first)
    find(h,'if checked and gone then return true end',{},h:func("local function __wmp_expired("))
    find(h,'local __wmp_recheck = e and e.phase == "wmp_check_new_joints" and e',{},h:func("local function update_face("))
    add(plan,hk,h,"before",at(start.header.first),[=[
-- Never keep a native wrapper, a rig or a mesh alive across retirement.
local __wmp_bound = setmetatable({}, {__mode="kv"})
local __wmp_face = setmetatable({}, {__mode="kv"})
local __wmp_part = setmetatable({}, {__mode="kv"})
local function __wmp_tag(marker, old, list, frame)
    if #old.joints ~= 158 or type(frame) ~= "number" or not list then return end
    local face, match = __wmp_bound[old]
    if not face then return end
    for _, r in ipairs(list) do
        if rawequal(r.face,face) then
            if match then return end
            match=r
        end
    end
    if not match or match.primary ~= false or not match.targets or #match.targets ~= 1 then return end
    __wmp_bound[marker],__wmp_part[marker]=match,match.targets[1]
    __wmp_face[marker]=face
    marker.__wmp_due=frame+1
    H.__wmp_due=frame+1
end
function H.__wmp_live_marker(rig, frame, addr)
    local marker=faces[addr]
    return H.__wmp_due == frame and marker and marker.phase=="wmp_check_new_joints"
        and marker.__wmp_due==frame and __wmp_bound[marker]==rig
        and rawequal(__wmp_face[marker],rig.face) and __wmp_part[marker]==rig.targets[1] and marker or nil
end
]=],{})
    add(plan,hk,h,"after",owner,"if e.__wmp_wilds then __wmp_bound[e]=face end",{})
    add(plan,hk,h,"before",at(prep.args_end),"__wmp_frame, __wmp_list",{})
    add(plan,hk,h,"after",at(prep.args_end),"H.__wmp_due=nil",{})
    add(plan,hk,h,"after",marker,"pcall(__wmp_tag,faces[addr],e,__wmp_list,__wmp_frame)",{})
    local pre=a:func("function SKS.prepare_motion(")
    local call=find(a,"FaceHold.prepare()",{},pre)
    add(plan,ak,a,"before",at(call.last),"C.frame, C.rigs",{})
    local tick=a:func("local function tick(")
    find(a,"C.frame = C.frame + 1",{},tick)
    find(a,'pcall(drive, rig, i == 1 and (rig.primary or C.primary_parts == nil), i)',{},tick)
    find(a,'if not ok or err then if retire_rig(i, string.format("%s: %s", rig.label, tostring(err))) then',{},tick)
    local drive=a:func("local function drive(")
    local read=find(a,'X.read(rig, P, C.inv_full, primary and C.want_signals and state.runtime.ui_open, __wmp_sks_eyes, rig.use_eyes)',{},drive)
    find(a,'local P = __wmp_sks_alt and rig.__wmp_sks_pose or primary and C.P or C.Pbuf',{},drive)
    find(a,'if not __wmp_sks_alt then Playback.apply(rig, P, C.inv_full, cfg.eyes) end',{},drive)
    find(a,'if Guard.mesh_still_ready(t.mesh) then',{},drive)
    local bad=find(a,'bad = "mesh no longer ready: " .. t.name',{},drive)
    assert(read.first<bad.first)
    add(plan,ak,a,"before",at(drive.header.first),[=[
local function __wmp_early(rig,primary,index,pose)
    if primary or rig.primary~=false or rig.actor or rig.__wmp_sks_retired then return nil,"primary_or_actor" end
    if not rig.__wmp_sks_outfit_plan or not pose or pose~=rig.__wmp_sks_pose or pose==C.Pbuf or pose==C.P
        or rig.__wmp_expression_paused or C.gaze_hold then return nil,"not_private" end
    if C.rigs[index]~=rig or C.last_gate~="stable" or C.menu or C.menu_event or C.preview_open
        or C.preview_profile or C.cs_scene_search or Scene.override or SKS.adapter.id~="mhwilds"
        or not __wmp_sks.feature("streaming_cleanup") then return nil,"context" end
    if type(rig.label)~="string" or not rig.label:match("^Player_Replica_%d+$") then return nil,"not_replica" end
    local t,face,frame=rig.targets[1],rig.face,C.frame
    if #rig.targets~=1 or not t or not t.mesh or type(t.name)~="string" then return nil,"targets" end
    if not (t.stable>=Guard.STABLE_FRAMES) then return nil,"warming" end
    local addr=face:get_address()
    local marker=addr and FaceHold.__wmp_live_marker(rig, frame, addr)
    if not marker then return nil,"no_current_marker" end
    local root,mesh,key=rig.parent,t.mesh,rig.__wmp_actor_root
    if not key or key<=0 or root:get_address()~=key or not t.addr or t.addr<=0 or mesh:get_address()~=t.addr then
        return nil,"identity"
    end
    local own
    for _,part in ipairs(rig.parts) do
        if rawequal(part.mesh,mesh) then
            if own or part.__wmp_actor_root~=key or part.id~=t.name then return nil,"part" end
            own=part
        end
    end
    if not own then return nil,"part" end
    for _,other in ipairs(C.rigs) do
        if other~=rig then
            if other.__wmp_actor_root==key or other.face==face then return nil,"shared" end
            for _,ot in ipairs(other.targets) do
                if ot.mesh==mesh or ot.addr==t.addr then return nil,"shared" end
            end
            for _,part in ipairs(other.parts or {}) do if part.mesh==mesh then return nil,"shared" end end
        end
    end
    local verdict=Guard.mesh_still_ready(mesh)
    if verdict~=false then return nil,verdict==true and "ready" or "unknown" end
    -- The stock helper also returns false when a getter is unreadable.
    local ready=mesh:call("get_MeshReady")
    if ready~=false and not (ready==true and mesh:call("get_BlendShapeReleasedBuffers")==true) then
        return nil,"not_confirmed"
    end
    if C.frame~=frame or C.rigs[index]~=rig or rig.primary~=false or rig.__wmp_sks_retired
        or not rawequal(root,rig.parent) or not rawequal(face,rig.face)
        or rig.targets[1]~=t or #rig.targets~=1 or not (t.stable>=Guard.STABLE_FRAMES)
        or rig.__wmp_sks_pose~=pose or not rawequal(t.mesh,mesh) or not rawequal(own.mesh,mesh)
        or FaceHold.__wmp_live_marker(rig,frame,addr)~=marker then return nil,"changed" end
    return "mesh no longer ready: "..t.name,"expired"
end

]=],{})
    add(plan,ak,a,"before",read,[=[
if FaceHold.__wmp_due == C.frame then
    local ok,reason,why=pcall(__wmp_early,rig,primary,index,P)
    --! 检查异常时保留原有读取与写入。
    if ok and reason then
        --! 只退出当前驱动，由原调用点清理并重新扫描。
        return reason
    end
end
]=],{})
    --! 不改变附加角色、Guard 或原生读取器。
end
M.features[#M.features+1]={id="early_expired_replica",after_patches=true,
    modules={names.hold,names.api},requires={"expired_source_joints","same_scene_actor_retirement"},
    patch=early_expiry}
