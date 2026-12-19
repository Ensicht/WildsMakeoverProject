-- Public-lobby replay with actual rewritten Scene / Wilds.Adapter / Names /
-- MotionScan, original discovery order and synthetic managed objects.
local base,trial,helper,require_hit=...
local Retirement=assert(load(helper,'=ReadyHelper','t'))()
local prefix,core='WMPDependencyCompatibility.','ShapeKeySystem_Core.'
local function noop() end
local function eq(a,b,where)
    if type(a)~='table' or type(b)~='table' then
        assert(a==b,where..' expected '..tostring(a)..' got '..tostring(b))
        return
    end
    for k,v in pairs(a) do eq(v,b[k],where..'.'..k) end
    for k in pairs(b) do assert(a[k]~=nil,where..' extra '..k) end
end
local function world(modules,use_hint)
    local w={objects={},roots={},stats={},visits=0,inspected=0}
    -- Calls made while inside the measured Scene.scan only. No timers are compared.
    local counters={get_Child='child',get_Next='next',get_Name='name',get_GameObject='gameobject',
        ['getComponent(System.Type)']='component',get_BlendShapeChannelNum='sig_count'}
    local function count(key)
        if key then w.stats[key]=(w.stats[key] or 0)+1 end
    end
    local serial=0
    local function object(name,key)
        serial=serial+1
        local o={name=name,addr=key or 1000+serial,generation=serial,valid=true}
        w.objects[o.addr]=o
        function o:get_address() return self.addr end
        function o:call(m,a,b)
            count(counters[m])
            if m=='get_GameObject' or m=='get_Transform' or m=='get_Object' then return self end
            if m=='get_Child' then return self.child end
            if m=='get_Parent' then return self.parent end
            if m=='get_Next' then return self.sibling end
            if m=='get_Name' then return self.name end
            if m=='get_Valid' or m=='get_Valid()' then return self.valid end
            if m=='getComponent(System.Type)' then
                if self.late_mesh then self.late_mesh=nil; return nil end
                return self.mesh
            end
            if m=='get_BlendShapeChannelNum' then
                if self.late_count then self.late_count=nil; return nil end
                return #self.names
            end
            if m=='get_MeshReady' or m=='get_MeshReady()' then return self.ready~=false end
            if m=='getMesh' or m=='getMesh()' then return self.holder end
            if m=='get_ResourcePath' then return self.path end
            if m=='getJointByName(System.String)' then return self.joints and self.joints[a] end
            error('unhandled SDK method '..tostring(m))
        end
        return o
    end
    local function replace_resource(mesh,names,resource)
        local h=object('holder')
        h.path='art/'..resource..'.mesh'
        function h:get_object_size() return 0x38 end
        function h:get_type_definition() return {get_full_name=function()return 'via.render.MeshResourceHolder'end} end
        function h:read_qword(offset) assert(offset==0x10);return resource*8 end
        mesh.names,mesh.holder=names,h
    end
    local function mesh(names,resource,addr)
        local m=object('mesh',addr)
        replace_resource(m,names,resource)
        return m
    end
    local function face(root,name,addr)
        local f=object(name or 'Player_Face',addr)
        f.parent=root
        f.joints={fcParam_001=object('joint'),L_EyeJ_LOD02=object('L'),R_EyeJ_LOD02=object('R')}
        return f
    end
    local function part(root,name,names,res)
        local p=object(name)
        p.parent,p.mesh=root,mesh(names,res)
        return p
    end
    local function relink(root)
        local prior
        root.child=nil
        for _,list in ipairs({root.faces,root.parts}) do
            for _,child in ipairs(list) do
                if prior then prior.sibling=child else root.child=child end
                child.sibling=nil; prior=child
            end
        end
    end
    local labels={'Face.eyeBlinkLeft_LOD01','Face.jawOpen','Head.eyeBlinkRight'}
    local reverse={labels[3],labels[2],labels[1]}
    function w.add(name,kind)
        local root=object(name)
        root.faces={face(root)}
        root.parts={}
        if kind~='empty' then
            root.parts[1]=part(root,'ch03_027_3012',kind=='zero' and {} or labels,kind=='zero' and 51 or 34)
        end
        relink(root)
        w.roots[#w.roots+1]=root
        return root
    end
    w.master=w.add('Player')
    w.target=w.add('Player_Replica_45')
    w.peer=w.add('Player_Replica_41')
    w.extra=w.add('Player_Replica_67')
    w.late=w.add('Player_Replica_35','empty')
    w.cold=w.add('Player_Replica_09','zero')
    w.part,w.face,w.mesh,w.link,w.resource=part,face,mesh,relink,replace_resource
    w.labels,w.reverse=labels,reverse

    local env=setmetatable({},{__index=_G})
    env._G=env
    env.log={info=function(line) w.last_log=line end}
    local function typedef(name)
        local function method(_,key)
            return {get_num_params=function() return 0 end,is_static=function() return false end,
                get_return_type=function() return typedef('via.render.MeshResourceHolder') end,
                call=function(_,o,...) return o:call(key,...) end}
        end
        return {get_method=method,get_full_name=function()return name end,is_a=function()return true end}
    end
    env.reframework={get_game_name=function() return 'mhwilds' end}
    env.sdk={typeof=function(t)return t end,find_type_definition=typedef,
        get_managed_singleton=function(key)
            assert(key=='app.PlayerManager')
            return {call=function(_,n)assert(n=='getMasterPlayer');return w.master end}
        end,
        get_native_singleton=function()return {}end,
        call_native_func=function()return {}end,
        create_managed_string=function() return {get_address=function()return 1 end} end,
        to_managed_object=function(a) return w.objects[a] end}
    env.sks_native={now=os.clock,motion_joints=function()
        local all={}
        for _,r in ipairs(w.roots) do
            if not r.gone then
                for _,f in ipairs(r.faces) do all[#all+1]=f.addr end
            end
        end
        return all
    end}
    local loaded={
        [core..'Perf']={clock=os.clock,reporter=noop,record=noop},
        [core..'Writer']={MESH_TYPE='via.render.Mesh',write_target=noop,
            M_CN={call=function(_,m)count('part_count'); return #m.names end},
            M_CNAME={call=function(_,m,i)w.inspected=w.inspected+1;return m.names[i+1] end}},
        [core..'Guard']={hold=noop,mesh_ready=function(m)return m.ready~=false end,SETTLE_FRAMES=15},
        [prefix..'SksNativePolicy']={append_faces=noop},
        [prefix..'SksOutfitProgramCache']={register_names=noop},
        ['ShapeKeySystem_Games.FaceMirror']={new=function(opt)return opt end}
    }
    function env.require(k)
        if loaded[k] then return loaded[k] end
        if modules[k] then
            loaded[k]=assert(load(modules[k],'='..k,'t',env))()
        else loaded[k]={} end
        return loaded[k]
    end
    local companion=env.require(prefix..'SksCompanion')
    companion.feature=function()return true end
    companion.allow_face=function(f,master) return not f.denied end
    local register=companion.register
    companion.register=function(p,f,main,parts,actor)
        w.visits=w.visits+1
        return register(p,f,main,parts,actor)
    end
    local A=env.require('ShapeKeySystem_Games.Wilds.Adapter')
    local N=env.require(core..'Names')
    local scene=env.require(core..'Scene')
    local guard=env.require(core..'Guard')
    scene.adapter=A
    w.scene,w.adapter=scene,A
    local index=N.build_index({'eyeBlinkLeft','jawOpen','eyeBlinkRight'})
    w.index=index
    local c={frame=500,stage=502,prog={id='scope'},last_gate='stable',menu=false,
        preview_open=false,scan_at={},scan_force=false,pending_zero={},index=index}
    w.ctx=c
    local retire=Retirement.new()
    local function owner(root)
        return {root=root.addr,actor=root.addr+10000,holder=root.addr+20000,hunter=root.addr+30000,
            slot=root.addr,lobby=1,quest=false,remote_stage=c.stage,stage=c.stage},root
    end
    A.wmp_remote_rebuild_owner=owner
    A.wmp_remote_rebuild_ready=function(proof,_,live)
        local obj=w.objects[proof.root]
        if not obj or obj.gone then return 'obsolete' end
        if live then return 'ready',obj end
        return 'ready'
    end
    local function forget() end
    local sculpt,hold={forget_meshes=forget},{forget=forget}
    function w.withdraw(root)
        local count=retire:rebuild(c,A,root,scene,sculpt,hold,15,companion.forget_actor)
        return assert(count,'ownership rejected')
    end
    function w.advance()
        c.frame=c.frame+15
        assert(retire:step(c,A,scene,guard,true))
        c.frame=c.frame+1
        c.scan_force=false
        return nil
    end
    function w.scan(root)
        local opts={index=index,scene_search=true,min_hits=3,wmp_outfit_plan=function()return nil end}
        if w.fire then opts.__wmp_fr=c.frame end
        if use_hint and not w.unscoped then
            opts.__wmp_existing_rigs=c.rigs
            opts.__wmp_existing_parts=c.instances
            opts.__wmp_state=c
            opts.__wmp_ready_root=root
        end
        opts.__wmp_pending_actor=retire:waiting()
        w.stats={}
        local result=scene.scan(opts)
        c.rigs,c.instances,c.parts,c.sig,c.primary_parts=result.rigs,result.instances,result.primary_parts,result.sig,result.primary_parts
        return result
    end
    return w
end

local function id(o)
    return o and o.generation
end
local function parts(list)
    local a={}
    for i,p in ipairs(list) do
        a[i]={p.id,id(p.mesh),p.n,p.fingerprint,p.layout,p.has_writable,p.__wmp_actor_root,
              table.concat(p.names,'|'),metadata=p.metadata~=nil}
    end
    return a
end
local function snapshot(s)
    local r={sig=s.sig,faces=s.faces,skipped=s.skipped,parents=s.parents,main=parts(s.primary_parts),
             parts=parts(s.parts),instances=parts(s.instances),names=s.mesh_name_of,rigs={}}
    for i,rig in ipairs(s.rigs) do
        local t={}
        for j,target in ipairs(rig.targets) do
            assert(target.mesh and target.addr==target.mesh.addr)
            t[j]={mesh=id(target.mesh),name=target.name,slots=table.concat(target.slots,','),
                idxs=table.concat(target.idxs,','),distinct=target.distinct,count=target.count,
                channels=target.channels,layout=target.layout,names=table.concat(target.names,'|'),
                ready=target.ready,stable=target.stable,last=target.last}
        end
        r.rigs[i]={label=rig.label,parent=id(rig.parent),face=id(rig.face),primary=rig.primary,
            psig=rig.psig,owner=rig.__wmp_actor_root,parts=parts(rig.parts),targets=t,
            eyes={id(rig.eyes.L),id(rig.eyes.R)}}
    end
    return r
end
local function find(s,root)
    for _,rig in ipairs(s.rigs) do if rig.parent==root then return rig end end
end
local function check(s,w,label)
    local first=find(s,w.master)
    assert(first and first.primary and first==s.rigs[1],label..' primary')
    assert(find(s,w.target),label..' replacement root missing')
    local seen={}
    for _,rig in ipairs(s.rigs) do
        assert(not seen[rig.parent] and not rig.parent.gone,label..' stale/duplicate root')
        seen[rig.parent]=true
        local face=rig.parent.faces[1]
        for _,f in ipairs(rig.parent.faces) do
            if w.adapter.face_rank(f)>w.adapter.face_rank(face) then face=f end
        end
        assert(rig.face==face,label..' stale face on '..rig.label)
        for _,target in ipairs(rig.targets) do
            local found=false
            for _,p in ipairs(rig.parent.parts) do
                if p.mesh==target.mesh then found=true end
            end
            assert(found,label..' stale mesh '..rig.label)
        end
    end
end
local function newface(w,old)
    local f=w.face(w.peer,old.name)
    w.peer.faces={f}; w.link(w.peer)
end
local function loadpeer(w)
    local p=w.peer.parts[1]
    p.mesh=w.mesh(w.reverse,45)
end
local function late(w)
    w.late.parts[1]=w.part(w.late,'ch03_010_0002',w.labels,34)
    w.link(w.late)
end
local function top(w)
    local low=w.face(w.peer,'ch00_face')
    local high=w.face(w.peer,'Player_Face_New')
    w.peer.faces={low,high,w.peer.faces[1]}
    w.link(w.peer)
end
local cases={
    {'steady',function()end},
    {'late_mesh',function(w)w.unscoped=true;w.peer.parts[1].late_mesh=true end},
    {'late_count',function(w)w.unscoped=true;w.peer.parts[1].mesh.late_count=true end},
    {'ordinary_unscoped',function(w)w.unscoped=true end},
    {'ordinary_many_players',function(w)w.unscoped=true end},
    {'many_players_late',late},
    {'many_players_reload',function(w)
        w.unscoped=true; w.extra.gone=true; top(w);loadpeer(w);late(w)
    end},
    {'many_players_multi_part',function(w)
        w.unscoped=true
        w.peer.parts[2]=w.part(w.peer,'ch02_009_0001',w.labels,34)
        w.peer.parts[3]=w.part(w.peer,'ch03_003_0002',{},99)
        w.peer.parts[4]=w.part(w.peer,'ch03_018_0002',w.reverse,101)
        w.link(w.peer)
    end},
    {'many_players_missing_mesh',function(w)
        w.unscoped=true;w.peer.parts[1].mesh=nil
    end},
    {'many_players_zero_shape',function(w)
        w.unscoped=true;w.resource(w.peer.parts[1].mesh,{},62)
    end},
    {'many_players_peer_unsupported',function(w)
        w.unscoped=true;w.peer.parts[1].name='unrelated_child';w.link(w.peer)
    end},
    {'many_players_none_ready',function(w)
        w.unscoped=true;w.peer.parts[1].mesh.ready=false
    end},
    {'many_players_shared_mesh',function(w)
        w.unscoped=true;w.peer.parts[1].mesh=w.extra.parts[1].mesh
    end},
    {'zero_old_login',function()end},
    {'zero_after_known',function()end},
    {'late_empty_parts',late},
    {'late_scene_login',function(w)w.other=w.add('Player_Replica_58')end},
    {'concurrent_leave',function(w)w.extra.gone=true end},
    {'concurrent_leave_and_late',function(w)w.extra.gone=true;late(w)end},
    {'rank_and_tie',top},
    {'face_replaced',function(w)newface(w,w.peer.faces[1])end},
    {'face_wrapper_same_addr',function(w)
        local f=w.peer.faces[1];w.peer.faces={w.face(w.peer,f.name,f.addr)};w.link(w.peer)
    end},
    {'mesh_replaced',loadpeer},
    {'mesh_wrapper_same_addr',function(w)
        local p=w.peer.parts[1];p.mesh=w.mesh(w.reverse,45,p.mesh.addr)
    end},
    {'same_mesh_new_resource',function(w)w.resource(w.peer.parts[1].mesh,w.reverse,45)end},
    {'same_root_new_clothes',function(w)
        w.peer.parts={w.part(w.peer,'ch03_066_0012',w.reverse,56)}; w.link(w.peer)
    end},
    {'same_root_more_parts',function(w)
        w.peer.parts[2]=w.part(w.peer,'ch02_103_0001',w.labels,34);w.link(w.peer)
    end},
    {'new_ready_clothes',function(w)
        w.target.parts={w.part(w.target,'ch03_100_0012',w.reverse,46)}
        w.target.faces={w.face(w.target)};w.link(w.target)
    end},
    {'primary_reload',function(w)w.master.parts[1].mesh=w.mesh(w.reverse,45)end},
    {'same_label_new_root',function(w)
        w.extra.gone=true;w.other=w.add(w.extra.name)
    end},
    {'same_child_zero_to_ready',function(w)
        w.resource(w.cold.parts[1].mesh,w.labels,34)
    end},
    {'peer_no_channels',function(w)w.resource(w.peer.parts[1].mesh,{},58)end},
    {'peer_unmapped_channels',function(w)w.resource(w.peer.parts[1].mesh,{'f.A','f.B','f.C'},59)end},
    {'peer_denied',function(w)w.peer.faces[1].denied=true end},
    {'new_index',function(w)
        w.index.eyeblinkleft,w.index.jawopen=2,1
    end},
    {'reordered_actors',function(w)w.roots[2],w.roots[4]=w.roots[4],w.roots[2] end},
}
local function run_case(spec,modules,hint)
    local name,mutate=spec[1],spec[2]
    local w=world(modules,hint)
    if name=='zero_old_login' then w.target.gone=true end
    local crowded=name:find('many_players',1,true)~=nil
    if crowded then
        -- The Wilds signature cache is capped at 16 registered roots. Also
        -- exercise scenes containing hunters without a matching target.
        for i=1,20 do w.add('Player_Replica_'..(100+i),i%4==0 and 'empty' or nil) end
    end
    local initial=w.scan()
    assert(initial.faces==#w.roots-(w.target.gone and 1 or 0),name..' discovery')
    assert(#initial.rigs==(w.target.gone and 3 or 4)+(crowded and 15 or 0),name..' initial assembly')
    assert(not find(initial,w.late) and not find(initial,w.cold))
    assert(w.scene.no_targets[w.late] and w.scene.no_targets[w.cold])
    local root=w.target
    local zero=name=='zero_old_login'
    root.gone=false
    assert(w.withdraw(root)==(zero and 0 or 1),name..' prior count')
    assert(not find(initial,root),name..' withdrawal')
    for _,p in ipairs(initial.instances) do assert(p.__wmp_actor_root~=root.addr) end
    if name=='zero_after_known' then
        assert(w.withdraw(root)==0)
        w.ctx.frame=w.ctx.frame+1; assert(w.withdraw(root)==0)
    end
    mutate(w)
    local live=w.advance()
    w.fire=true
    local result=w.scan(live)
    local q=w.scene.__wmp_focus_stats or {}
    local calls=w.stats
    check(result,w,name)
    if zero then
        assert(result.faces==#w.roots and #result.rigs==4 and find(result,w.peer)
            and find(result,w.extra) and find(result,w.target).targets[1].mesh==w.target.parts[1].mesh,
            'first login did not complete a full discovery')
        if w.last_log and q.mode then
            assert(w.last_log:find('ticket=0',1,true))
            print('LOGIN',name,w.last_log)
        end
    end
    if name=='late_empty_parts' or name=='concurrent_leave_and_late'
        or name=='many_players_late' or name=='many_players_reload' then
        assert(find(result,w.late),name..' missed late mesh')
    end
    if w.other then assert(find(result,w.other),name..' missed new player') end
    if name=='concurrent_leave' or name=='concurrent_leave_and_late' then assert(not find(result,w.extra)) end
    if name=='peer_denied' or name=='peer_no_channels' or name=='peer_unmapped_channels'
        or name=='many_players_missing_mesh' or name=='many_players_zero_shape'
        or name=='many_players_peer_unsupported' then
        assert(not find(result,w.peer),name..' should no longer have a peer target')
    end
    local snapshots={snapshot(result)}
    -- The actual Wilds signature keeps child identities for up to six uses.
    -- Retest a same-child late channel through the normal signature refresh.
    if name=='same_child_zero_to_ready' then
        for _=1,7 do
            assert(w.withdraw(root)==1)
            result=w.scan(w.advance())
            snapshots[#snapshots+1]=snapshot(result)
        end
        assert(find(result,w.cold),'lost eventual discovery after a zero-channel mesh becomes ready')
    end
    if name=='ordinary_many_players' then
        local modes={q.mode}
        local counts={q.hit or 0}
        for i=2,4 do
            w.ctx.frame=w.ctx.frame+40
            local snapshot0=w.scan()
            check(snapshot0,w,name)
            snapshots[#snapshots+1]=snapshot(snapshot0)
            local counter=w.scene.__wmp_focus_stats or {}
            modes[i]=counter.mode
            counts[i]=counter.hit or 0
        end
        if q.mode then
            eq({1,0,0,1},modes,'ABBA')
            assert(counts[2]==0 and counts[3]==0)
            if require_hit then assert(counts[1]>0 and counts[4]>0) end
            print('ROUND',name,table.concat(modes,','),'hits',table.concat(counts,','),w.last_log)
        end
    end
    return snapshots,q,calls
end

local total={hit=0,fallback=0,reused=0,drift=0}
local failures={}
local reduced=0
for _,spec in ipairs(cases) do
    local name=spec[1]
    local ok,err=pcall(function()
        local old,_,before=run_case(spec,base,false)
        local candidate,q,after=run_case(spec,trial,true)
        eq(old,candidate,name)
        for key,value in pairs(total) do total[key]=value+(q[key] or 0) end
        local function accesses(v)
            return (v.component or 0)+(v.sig_count or 0)+(v.part_count or 0)
        end
        if accesses(after)<accesses(before) then reduced=reduced+1 end
        print('PASS',name,q.hit or 0,q.fallback or 0,q.reused or 0,q.drift or 0,
              'component',before.component or 0,after.component or 0,
              'count',(before.sig_count or 0)+(before.part_count or 0),
                      (after.sig_count or 0)+(after.part_count or 0))
    end)
    if not ok then
        failures[#failures+1]=name..' '..tostring(err)
        print('FAIL',name,tostring(err))
    end
end
assert(#failures==0,table.concat(failures,'\n'))
if require_hit then assert((total.hit>0 and total.reused>0) or reduced>0,
    'equivalent fallback only: no focus hit or component/count call reduction') end
print('TOTAL',#cases,'hit',total.hit,'fallback',total.fallback,'reused',total.reused,'drift',total.drift,'fewer_calls',reduced)
