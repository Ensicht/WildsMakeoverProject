-- Exercise the actual preloaded FaceHold and batch helper. Only game handles and
-- the C entry points are stand-ins. No measurement here is an in-game timing.
local supplied, size = ...
local function run(code, mode)
    local count = {valid=0, reads=0, writes=0, retired=0, batched=0}
    local env = setmetatable({}, {__index=_G})
    env._G=env;env.__wmp_sks={}
    env.log={info=function(s)
        if s:find("[WMP HoldProbe]",1,true) then count.diag=(count.diag or "")..s.."\n" end
    end}
    local function vec(x,y,z) return {x=x,y=y,z=z} end
    local function quat(w,x,y,z) return {w=w,x=x,y=y,z=z} end
    env.Vector3f, env.Quaternion = {new=vec},{new=quat}
    local neutral={vec(0,0,0),quat(1,0,0,0),vec(1,1,1)}
    local row=string.pack("<ffffffffff",0,0,0,0,0,0,1,1,1,1)
    local function key(self) return self end
    local function joint() return {valid=true,get_address=key} end
    local function face(id)
        local x={id=id,get_address=function(self) return self.id end,list={}}
        for i=1,size do x.list[i]={joint=joint(),name="J"..i} end
        x.layer={rate=.75, call=function(self,m,v)
            if m=="get_BlendRate" then return self.rate end
            assert(m=="set_BlendRate(System.Single)")
            self.rate=v
        end}
        return x
    end
    local current=face(101)
    local layer=current.layer
    local other=face(202)
    local adapter={id=mode=="other" and "other" or "mhwilds",
        expression_joints=function(f)
            if f.id==101 then count.scans=(count.scans or 0)+1 end
            return f.list
        end,
        face_layers=function(f) return {f.layer} end}
    local target=joint()
    local target_mesh={get_address=function() return 303 end}
    function target_mesh:call(m,name)
        if m=="get_GameObject" or m=="get_Transform" then return self end
        if m=="getJointByName(System.String)" and name=="J1" then return target end
    end
    local targets=mode=="target" and {[101]={{mesh=target_mesh,name="body"}}} or nil
    local methods={}
    local function get(j)
        if not j.valid then count.reads=count.reads+1;error("stale getter") end
    end
    local function set(j)
        if not j.valid then count.writes=count.writes+1;error("stale setter") end
        if j.written then j.written=j.written+1 end; if j==target then count.target=(count.target or 0)+1 end
    end
    for k,name in ipairs({"Position","Rotation","Scale"}) do
        methods["get_Local"..name]={call=function(_,j) get(j); return neutral[k] end}
        methods["get_BaseLocal"..name]={call=function(_,j) get(j); return neutral[k] end}
        methods["set_Local"..name]={call=function(_,j) set(j) end}
    end
    if mode~="missing" then
        methods.get_Valid={
            is_static=function() return false end, get_num_params=function() return 0 end,
            get_return_type=function() return {get_full_name=function() return "System.Boolean" end} end,
            call=function(_,j)
                count.valid=count.valid+1
                if j.probe=="throws" then error("transient SDK failure") end
                if j.probe=="unknown" then return nil end
                return j.valid
            end}
    end
    env.sdk={to_ptr=function(j)return j end,
        find_type_definition=function(name)
            assert(name=="via.Joint")
            return {get_method=function(_,s)return methods[s]end}
        end}
    local native={
        validate=function() return true end,from_bytes=function(s)return s end,
        near=function(a,b) return a==b end, equal=function(a,b) return a==b end,
        at=function(s,i) return string.unpack("<ffffffffff",s,(i-1)*40+1) end,
        capture=function(p) for _,j in ipairs(p) do get(j) end;return row:rep(#p) end,
        apply=function(p,_,_,restore,check)
            count.batched=count.batched+1
            local ok=true
            for _,j in ipairs(p) do
                for k=1,3 do
                    if check and not pcall(get,j) then
                        local sent=pcall(set,j)
                        if not sent then ok=false; if not restore then return false end end
                    end
                end
            end
            return ok
        end,
    }
    env.sks_void_setter={bind_animated_pose_batch=function()return native end}
    env.require=function(name)
        if name=="ShapeKeySystem_Core.I18n" then return {f=string.format} end
        if name=="WMPDependencyCompatibility.SksCompanion" then return env.__wmp_sks end
        assert(name=="WMPDependencyCompatibility.SksAnimatedPoseBatch",name)
        return assert(load(supplied.helper,"=batch","t",env))()
    end
    local h=assert(load(code,"=face","t",env))()
    h.watch({"J1"})
    local master_mesh = {get_address=function()return 440 end}
    function master_mesh:call(_) return nil end
    local remote_mesh = {get_address=function()return 771 end}
    local friend = face(303)
    local function rig(f,primary,mesh,label)
        return {primary=primary,face=f,label=label,targets={{mesh=mesh,stable=100,name="outfit"}},parts={{mesh=mesh}}}
    end
    local host=rig(other,true,master_mesh,"host")
    local remote=rig(current,false,remote_mesh,"second")
    local keep=rig(friend,false,{},"third")
    local C={last_gate="stable",frame=200,held_frame=200,rigs={host,remote,keep},
         instances={{mesh=master_mesh},{mesh=remote_mesh}},pending_zero={{mesh=remote_mesh},{mesh=master_mesh}}}
    local retired,scan,drop,calls=0,0,0,{}
    env.C=C
    env.SKS={adapter=adapter}
    env.Sculpt={forget_meshes=function(mask)
        assert(mask[remote_mesh] and not mask[master_mesh],"shared mesh discarded")
        retired=retired+1
    end}
    env.Trail={event=function()end}
    env.__wmp_sks.allow_rig=function()return true end
    env.__wmp_sks.feature=function()return false end
    env.__wmp_sks_view={allow_hold=function()return true end}
    env.state={settings={}}
    env.cfg={enabled=true,hold_face_bones=true}
    env.build_settings_state=function()end
    env.request_rescan=function()scan=scan+1 end
    env.drop_rigs=function()drop=drop+1 end
    env.FaceHold=h
    env.timer=os.clock
    env.Perf={record=function()end}
    env.Guard={STABLE_FRAMES=4,SETTLE_FRAMES=6}
    env.drive=function(item)
        calls[item.label]=(calls[item.label] or 0)+1
    end
    local actor=assert(load(supplied.actor,'=named','t',env))()
    env.adapter=adapter
    local function bind_params(f)
        local params={}
        for i,row in ipairs(f.list) do
            params[2*i-1]=i
            params[2*i]=row.joint
        end
        return params
    end
    local extra={face=face(404)}
    extra.params=bind_params(extra.face)
    remote.params=bind_params(current)
    host.params=bind_params(other)
    assert(actor(remote) and actor(host) and actor(extra))
    for i,row in ipairs(extra.face.list) do row.joint.valid=false end
    assert(actor(extra)==(mode=="missing"))
    extra.params=bind_params(extra.face)
    assert(actor(extra),"new params inherited evidence from a stale group")
    extra.params=bind_params(face(404))
    assert(actor(extra),"new actor failed to bind")
    local read=assert(load(supplied.flow,"=api","t",env))()
    local function play()
        C.frame=C.frame+1;C.held_frame=C.frame
        env.SKS.prepare_motion()
        env.SKS.update_motion()
        h.reapply()
        read()
    end
    for i=1,12 do play() end
    assert(h.pose(101,"J1") and h.pose(202,"J1") and h.pose(303,"J1") and count.batched>0)
    local n=#current.list
    local checks=count.valid
    play()
    assert(count.valid-checks<=9,"normal frame read an entire list")
    if mode=="churn" then
        -- Repeatedly put eight new faces at the same eight addresses. Verify
        -- the real SKS loops do not skip adjacent entries or pin dead wrappers.
        local left=setmetatable({}, {__mode="v"})
        local renders=0
        env.Sculpt.forget_meshes=function(mask)
            assert(not mask[master_mesh] and not mask[remote_mesh])
            retired=retired+1
        end
        for generation=1,16 do
            local old={}
            for index=1,8 do
                local member=face(500+index)
                local current_rig=rig(member,false,{},"temp"..index)
                current_rig.params=bind_params(member)
                old[index]=current_rig
                left[index]=member
                table.insert(C.rigs,2,current_rig)
                assert(actor(current_rig))
            end
            for i=1,8 do play() end
            for index,member in ipairs(old) do
                assert(h.pose(500+index,"J1"))
                for _,j in ipairs(member.face.list) do j.joint.valid=false end
                assert(not actor(member))
                renders=renders+(calls[member.label] or 0)
            end
            calls={}
            play()
            assert(#C.rigs==3 and retired==generation*8 and drop==0)
            assert(calls.host==1 and calls.second==1 and calls.third==1)
            assert(not h.__wmp_detached and count.writes==0 and count.reads==0)
            old=nil
            collectgarbage("collect")
            assert(not next(left),"retired wrapper kept alive")
        end
        assert(renders>0 and retired==128)
        h.release(true)
        return count
    end
    local function detach()
        if mode=="steady" then return end
        if mode=="shared" then keep.targets[2]={mesh=remote_mesh,stable=0} end
        if mode=="first" then C.rigs[2],C.rigs[1]=host,remote end
        if mode=="menu" then C.menu=true end
        if mode=="primary" then remote.primary=true end
        for i,r in ipairs(current.list) do
            local live=mode=="partial" and i==n or mode=="middle" and i~=n//2
            r.joint.valid=live
            r.joint.written=0
        end
        if mode=="unknown" then current.list[n].joint.probe="unknown" end
        if mode=="throws" then current.list[n].joint.probe="throws" end
    end
    if mode~="update" and mode~="reapply" then detach() end
    calls={}
    env.SKS.prepare_motion()
    if mode=="update" then detach() end
    env.SKS.update_motion()
    if mode=="reapply" then detach() end
    h.reapply()
    if mode=="gone" or mode=="update" or mode=="reapply" then
        assert(not actor(remote) and actor(host) and actor(keep))
        assert(actor(rig(face(101),false,{},"replacement")),"reused address misclassified")
    elseif mode=="middle" or mode=="partial" or mode=="unknown" or mode=="throws" or mode=="missing" then
        assert(actor(remote),"unproven actor loss")
    end
    read()
    assert(h.pose(202,"J1") and h.pose(303,"J1") and calls.host==1 and calls.third==1)
    assert(other.layer.rate==.75 and friend.layer.rate==.75 and drop==0)
    if mode=="gone" or mode=="update" or mode=="reapply" then
        assert(not calls.second and not h.pose(101,"J1") and retired==1 and scan==1 and #C.rigs==2)
        assert(count.reads==0 and count.writes==0,"retired handle was used")
        assert(#C.instances==1 and C.instances[1].mesh==master_mesh)
        assert(#C.pending_zero==1 and C.pending_zero[1].mesh==master_mesh)
        current=face(101)
        table.insert(C.rigs,2,rig(current,false,{},"new"))
        for i=1,10 do play() end
        assert(h.pose(101,"J1") and calls.new and retired==1 and scan==1)
    elseif mode=="partial" or mode=="middle" then
        assert(count.reads<=1 and count.writes<=1 and not h.pose(101,"J1"),"partial retries")
        for _,r in ipairs(current.list) do
            if r.joint.valid then assert(r.joint.written==3,"lost surviving channels") end
        end
        local nscan=count.scans
        for i=1,15 do play() end
        assert(count.scans<=nscan+1 and not h.pose(101,"J1"),"kept rescanning")
        current=face(101)
        remote.face=current
        for i=1,45 do play() end
        assert(h.pose(101,"J1") and retired==0 and scan==0,"live face didn't recover")
    elseif mode=="steady" then
        assert(h.pose(101,"J1") and calls.second==1 and count.reads==0 and count.writes==0)
    elseif mode=="shared" or mode=="menu" or mode=="first" then
        assert(not calls.second and count.writes==0 and count.reads==0)
        play()
        assert(not calls.second and count.writes==0)
    elseif mode=="primary" then
        assert(retired==0)
    else
        assert(calls.second==1 and count.writes>0,"unverified source was discarded")
    end
    if mode~="gone" and mode~="reapply" and mode~="update" then
        assert(retired==0 and scan==0,"unexpected retirement")
    end
    h.release(true)
    assert(not h.active() and not h.__wmp_detached)
    return count
end
for _,mode in ipairs({"churn","steady","gone","update","reapply","middle","partial","first","primary","menu","shared","unknown","throws","missing"}) do
    local stats=run(supplied.transformed,mode)
    print("PASS",mode,stats.reads,stats.writes)
end
