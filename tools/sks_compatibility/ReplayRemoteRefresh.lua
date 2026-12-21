local function tests(source,list)
local shell=[======[
-- Exercise a ready handover, extra arrivals, expiry and changed mesh/profile states.
local id,main,old,head,oldroot,face,handle,discrete="helm",{},{},{},{},{},{},{}
local parent={get_address=function()return 5 end}
local key={name="A"}
function face:call(name)assert(name=="get_Parent");return parent end
local function target(m)
 return {mesh=m,addr=m==main and 8 or 9,count=2,names={"A","B"},idxs={1,2},slots={1,2},channels=2,layout="Z",base_keys={key,key}}
end
local function receiver(m)
 local instance={mesh=m,id=id,layout="Z"}
 local r={__wmp_actor_root=m==main and 5 or 6,parent=m==main and parent or oldroot,face=m==main and face or head,targets={target(m)},parts={instance}}
 return {mesh_name_of={},instances={instance},rigs={r},sig="yes"}
end
local Sculpt={K={by_name={A=key},targets={{copy=true,id=id,addr=9,mesh=old,layout="Z",dyn_by_norm={},items={{key=key,idx={1,2}}}}}}}
local C={mesh_name_of={},instances={},rigs=receiver(old).rigs,sig="yes",last_gate="stable",scan_at={},frame=10,next_periodic=14,prog={id=1}}
local state={runtime={},playback={status="stopped"},scene={}}
local ready="ready"
local faces={face}
function head:call(name)return oldroot end
function oldroot:get_address()return 6 end
local SKS={adapter={id="mhwilds",faces=function(root)assert(root==parent);return faces end,is_face=function(f)return f==face end,primary_scene_face=function(f)return f==face end,
    wmp_remote_rebuild_ready=function(_,_,live)return ready,live and parent end}}
local current
local Scene={scan=function(opts)assert(opts.faces[1]==face and opts.__wmp_local_arrival);return current end}
Scene.__wmp_public_scan=Scene.scan
local Guard,Writer={},{M_CNAME=true}
local hit
local barrier
local function refresh_rig_params(_,rig)assert(#rig==1);hit=rig[1];if barrier then barrier()end end
local batch={}
local __wmp_actor_retirement={waiting=function()return batch end,step=function()return true end}
local pings,fires,bumps=0,0,0
function C.fire(ev)assert(ev=="scan");fires=fires+1 end
local function bump(ev)assert(ev=="scene");bumps=bumps+1 end
local function part_display(s)return s end
local __wmp_sks={register=function(p,f,primary,parts,named)
    assert(p==parent and f==face and primary==false and not named and #parts==1);pings=pings+1
end,feature=function()return true end}
local function __wmp_actor_scan(n)assert(n==1)end
local __wmp_arrival,__wmp_actor_list_only=nil,true
local function fallback_tuning()end
local function eff(a)return a=="scene_search_always" end
local __wmp_outfit_module={plan=function()return {}end}

]======]
local prober=[======[
local proof={root=5,due=10,expiry=80}
for mode=0,25 do
 current=receiver(main)
 local v=current.rigs[1]
 Sculpt.K.__wmp_refresh_catalog=nil;state.playback.status="stopped";SKS.adapter.capture_layout=nil;C.warm=nil;C.rigs=receiver(old).rigs;ready="ready";batch={}
 state.runtime.ui_open=nil;SKS.adapter.active_sculpt=nil;faces={face};hit=nil
 if mode==1 then ready="wait"
 elseif mode==2 then C.warm=true
 elseif mode==3 then v.targets[1].idxs[2]=3
 elseif mode==4 then v.targets[1].names[1]="diff"
 elseif mode==5 then v.targets[1].addr=9
 elseif mode==6 then v.primary=true
 elseif mode==7 then current.sig=""
 elseif mode==8 then v.parts[1].id="new"
 elseif mode==9 then v.targets[2]={}
 elseif mode==10 then v.parts[1].layout=nil
 elseif mode==11 then C.rigs[1].face=face
 elseif mode==12 then faces={head}
 elseif mode==13 then faces={face,face}
 elseif mode==14 then state.runtime.ui_open=true
 elseif mode==15 then SKS.adapter.active_sculpt=true
 elseif mode==16 then batch[5]=proof
 elseif mode==17 then v.__wmp_actor_root=6
 elseif mode==18 then v.targets[1].channels=4
 elseif mode==19 then state.playback.status="playing"
 elseif mode==20 then current.mesh_name_of.A="not-known"
 elseif mode==21 then SKS.adapter.capture_layout=true
 elseif mode==22 then Sculpt.K.__wmp_refresh_catalog=true
 elseif mode==23 then v.targets[1].addr=0
 elseif mode==24 then v.parts[1].mesh=head
 elseif mode==25 then v.parts[1].id="else" end
 local r,x=__wmp_try_scoped(proof)
 if mode==0 then assert(r==current and x.mesh==main and hit==v and x.items[1]~=Sculpt.K.targets[1].items[1])else assert(not r and not hit,tostring(mode))end
end
for step=0,6 do
 C.frame=10;C.next_periodic=14;C.scan_at={};C.scan_force=false;__wmp_actor_list_only=true
 batch={[5]=proof}
 if step==1 then batch[6]={due=10,expiry=80}
 elseif step==2 then C.scan_at={16}
 elseif step==3 then C.scan_force=true
 elseif step==4 then C.next_periodic=11
 elseif step==5 then __wmp_actor_list_only=false end
 __wmp_queue_arrival()
 C.frame=step==6 and 12 or 11
 assert((__wmp_take_arrival()==proof)==(step==0));assert(not __wmp_take_arrival())
end

C.scan_force=false
C.next_periodic=30
for i=1,113 do
 for kind=0,6 do
   local other=receiver(old)
   local previous=other.rigs[1]
   local otherpart=other.instances[1]
   local basis=Sculpt.K.targets[1]
   C.rigs=other.rigs;C.instances=other.instances
   current=receiver(main)
   local r=current.rigs[1]
   local set,current_face=current.instances[1],r.face
   local touched=pings
   C.frame=12
   C.scan_force=false;batch={};barrier=nil;Sculpt.K.__wmp_refresh_catalog=nil
   state.runtime.ui_open=false;C.sig="yes"
   if kind==1 then barrier=function()C.frame=13 end
   elseif kind==2 then barrier=function()C.scan_force=true end
   elseif kind==3 then barrier=function()C.sig="new" end
   elseif kind==4 then barrier=function()Sculpt.K.__wmp_refresh_catalog=true end
   elseif kind==5 then barrier=function()batch[5]=proof end
   elseif kind==6 then state.runtime.ui_open=true end
   local ok=__wmp_commit_arrival(proof)
   if kind==0 then
      assert(ok and #C.rigs==2 and C.rigs[2]==r and #C.instances==2 and C.instances[2]==set)
      assert(Sculpt.K.targets[2].copy and #state.scene.rigs==2)
      assert(pings==touched+1 and fires==pings and bumps==pings)
      local u=Sculpt.K.targets[2]
      assert(u.last~=basis.last and u.items[1]~=basis.items[1] and u.items[1].key==key)
      assert(u.mesh==main and u.addr==8 and u.dirty and u.stable==0 and r.face==current_face)
      table.remove(Sculpt.K.targets,2)
   else
      assert(not ok and #C.rigs==1 and #C.instances==1 and pings==touched and #Sculpt.K.targets==1)
   end
   assert(C.rigs[1]==previous and C.instances[1]==otherpart and Sculpt.K.targets[1]==basis)
 end
end
assert(fires==113)
return 26+7+7*113
]======]
return assert(load(shell..list.."\n"..source.."\n"..prober,"=scope","t"))()
end
print(tests(...))