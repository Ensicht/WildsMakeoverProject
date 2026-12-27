    local function obj(n)return {get_address=function()return n end} end
    local mesh=obj(611)
    local queries,reads,writes,retired,rescan,drops=0,0,0,0,0,0
    function mesh:call(name)
        if mode=="unknownmesh" then return nil end
        if mode=="getterthrows" then error("mesh getter")end
        if name=="get_MeshReady" then return mode=="released" or mode=="live" end
        return mode=="released"
    end
    local t={mesh=mesh,name="ch03_027_3012",stable=30,addr=611}
    local part={mesh=mesh,id=t.name,__wmp_actor_root=77}
    local rig={face=current,parent=obj(77),__wmp_actor_root=77,label="Player_Replica_91",
        targets={t},parts={part},primary=false,__wmp_sks_pose={},params={},W={},V={},angles={},
        __wmp_sks_outfit_plan={program={n=34},eyes={full_deg={yaw=1,pitch=1}},smoothing=0}}
    local peer={primary=false,face=other,targets={},parts={},label="peer"}
    local idx=mode=="first" and 1 or 2
    local rigs=idx==1 and {rig,peer} or {peer,rig}
    if mode=="tenth" then
        for n=2,9 do table.insert(rigs,n,{face=obj(n+300),parts={},targets={},primary=false}) end
        idx=10
    end
    local initial=#rigs
    local C={frame=99,rigs=rigs,last_gate="stable",Pbuf={},P={},primary_parts={},parts={},
        instances={part},pending_zero={t},inv_full=1,prog={n=34}}
    env.C=C;env.FaceHold=h
    env.SKS={adapter=adapter};env.cfg={enabled=true,hold_face_bones=true,expression_enabled=true,
        expression={smoothing=0},eyes=rig.__wmp_sks_outfit_plan.eyes}
    env.Guard={STABLE_FRAMES=30,SETTLE_FRAMES=15,mesh_still_ready=function(m)
        queries=queries+1
        if mode=="guardthrows" and queries==1 then error("guard")end
        if mode=="guardnil" and queries==1 then return nil end
        return mode=="live" or mode=="warm"
    end,mesh_ready=function()return false end}
    env.Trail={event=function(fmt,...)
        local line=string.format(fmt,...)
        if line:find("^retired rig ") then
            assert(line=="retired rig "..rig.label..": mesh no longer ready: "..t.name,line)
            retired=retired+1
        end
    end}
    env.__wmp_actor_retirement=assert(load(supplied.retire,"=owner","t",env))().new()
    local visited=0
    env.__wmp_sks={allow_rig=function(x)
        if x==peer then visited=visited+1 end
        return x==rig
    end,feature=function()return true end}
    local function noop() end
    local function no()return false end
    env.__wmp_native_policy={mode=noop};env.Playback={apply=noop};env.Proc={apply_gaze=noop}
    env.Touch={any=no};env.Ext={any=no};env.CondExpr={any=no}
    env.Writer={write_target=function()writes=writes+1;return 1,0 end}
    env.__wmp_face_owners={note=noop}
    env.Scene={no_targets={}};env.Sculpt={forget_meshes=noop};env.timer=os.clock;env.min=math.min
    env.X={read=function()reads=reads+1 end,compute=noop}
    env.prof={read=0,compute=0,write=0,writes=0,skipped=0};env.eff=noop
    env.drop_rigs=function()drops=drops+1 end
    env.request_rescan=function()rescan=rescan+1 end
    local tick=assert(load(supplied.flow,"=drive","t",env))()
    for _,r in ipairs(current.list) do r.joint.valid=false end
    if mode=="partial" then current.list[155].joint.valid=true end
    if mode=="unknown" then current.list[1].joint.probe="unknown" end
    if mode=="short" then table.remove(current.list) end
    env.SKS.prepare_motion()
    if mode=="renew" then current=face(101) end
    h.update(adapter,{current,other},targets)
    h.reapply()
    C.frame=100
    if mode=="differentface" then rig.face=face(101) end
    if mode=="stale" then C.frame=101 end
    if mode=="forget" then h.forget(101) end
    if mode=="replaced" then
        local clone={}
        for k,v in pairs(rig)do clone[k]=v end
        rig=clone;C.rigs[idx]=clone
    end
    if mode=="differenttarget" then rig.targets={{name=t.name,mesh=mesh,addr=611,stable=30}} end
    if mode=="no_pose" then rig.__wmp_sks_outfit_plan=nil end
    if mode=="warm" then t.stable=7 end
    if mode=="menu" then C.menu=true end
    if mode=="primary" then rig.primary=true;rig.playback_epoch=nil end
    if mode=="shared" then peer.targets={t} end
    if mode=="duplicate" then peer.__wmp_actor_root=77;peer.parent=rig.parent end
    if mode=="other" then rig.label="NPC100" end
    if mode=="skip" then rig.__wmp_expression_paused=true;env.__wmp_native_policy.mode=function()return "pause" end;rig.W[1]=1 end
    -- A fresh replacement may be capturing. In that case stock skips the main drive.
    local capturing=h.capturing()
    tick()
    local early=mode=="tenth" or mode=="first" or mode=="normal" or mode=="released"
    local function check(x)assert(x,mode.." reads="..reads.." writes="..writes.." drops="..drops.." retired="..retired.." queries="..queries)end
    if not capturing then check(reads==((early or mode=="skip") and 0 or 1)) end
    if early then check(retired==1 and rescan==1 and drops==0 and visited==1 and #C.rigs==initial-1 and C.rigs[1]==peer and not h.pose(101,"J1")) end
    if mode=="live" then check(writes==1 and retired==0)end
    if mode=="renew" then check(h.__wmp_live_marker(rig,100,101)==nil and reads==0 and retired==0)end
    if early then check(h.pose(202,"J1") and other.layer.rate==.75 and count.reads==0 and count.writes==0)end
    return "passed"
end
for _,case in ipairs(supplied.cases) do
    assert(run(supplied.transformed,case)=="passed")
end
print("PASS early expiry: "..#supplied.cases.." cases")
