-- Compare the actual patched FaceHold modules and native helper, with deterministic
-- in-process models for the typed SDK and the existing three-channel batch binding.
local before,after,helper,prior=...
local seeded,reused,fresh=0,0,0
local extra=true
local wake,manual,skipped=0,0,0
local function camera()
    local m={[0]={x=1,w=0},{x=0,w=0},{x=0,w=1},{x=0,w=0}}
    return {call=function()return setmetatable(m,{__mul=function(x,y)return y end}) end}
end
local function source(path)
    local file=assert(io.open(path,"rb"))
    local text=file:read("*a")
    file:close()
    return text
end
local cases,writes,pruned=0,0,0
local function exercise(code,case,candidate)
    local function v(x,y,z) return {x=x,y=y,z=z} end
    local function q(w,x,y,z) return {x=x,y=y,z=z,w=w} end
    local function copy(value) return {x=value.x,y=value.y,z=value.z,w=value.w} end
    local function pack(p,r,s)
        return string.pack("<ffffffffff",p.x,p.y,p.z,r.x,r.y,r.z,r.w,s.x,s.y,s.z)
    end
    local events={}
    local frame_id,reads,proofs,sent=0,0,0,0
local behind,stop
    local function emit(k) events[#events+1]=k end
    local function ptr(self) return self.id end
    local joints={}
    local function drive(j,n)
        local x=n/32
        j.p,j.r,j.s=v(x,0,0),q(1,0,x,0),v(1,1+x,1)
    end
    local function joint(id)
        local j={id=id,get_address=ptr};drive(j,0);joints[id]=j;return j
    end
    local count=case.count
    local src,dst={},{}
    for i=1,count do
        local name=i==1 and "C_Jaw_LOD02" or ("Joint_"..i)
        src[i]={joint=joint(i),name=name}
        if case.target then dst[name]=joint(i+count) end
    end
    local layer={r=1,call=function(self,name,x)
        if x then self.r=x end
        return self.r
    end}
    local mesh={get_address=ptr,id=91}
    function mesh:call(name,key)
        if key then return dst[key] end
        return self
    end
    local active,fail_at,got=false,nil,false
    local function write(j,key,value)
        if not (case.visible and frame_id>6) then emit("w"..j.id..key..":"..string.pack("<ffff",value.x,value.y,value.z,value.w or 0)) end
        if fail_at==j.id and key=="r" then fail_at=nil;error("blocked") end
        j[key]=copy(value)
    end
    local def={}
    function def:get_method(name)
        local key=name:match("Position$") and "p" or name:match("Rotation$") and "r" or "s"
        local function invoke(_,j,x)
            if name=="get_Valid" then return j.valid~=false end
            if name:match("^set_") then return write(j,key,x) end
            if name:match("^get_Base") then
                if key=="p" then return v(0,0,0) end
                if key=="s" then return v(1,1,1) end
                return q(1,0,0,0)
            end
            if frame_id==5 then reads=reads+1 end
            return copy(j[key])
        end
        return {call=invoke,is_static=function()return false end,get_num_params=function()return 0 end,
            get_return_type=function()return {get_full_name=function()return "System.Boolean"end}end}
    end
    local api={}
    function api.pack_joints(a) return a end
    function api.from_bytes(data) return data end
    function api.capture(a)
        if frame_id==4 and case.fault=="early_fail" then return end
        if frame_id==5 and case.fault=="later_fail" then return end
        if frame_id==4 and case.fault=="early_error" then error("not ready") end
        if active and case.fault=="capture" then return end
        local rows={}
        for i,id in ipairs(a)do
            local j=joints[id]
            rows[i]=pack(j.p,j.r,j.s)
        end
        return table.concat(rows)
    end
    function api.at(data,i)
        local x,y,z,a,b,c,d,s,t,u=string.unpack("<ffffffffff",data,1+40*(i-1))
        return x,y,z,a,b,c,d,s,t,u
    end
    function api.equal(a,b)
        if frame_id==5 then proofs=proofs+1 end
        return case.fault~="reject" and a==b
    end
    if extra then
        function api.from_vectors(n,p,r,s)
            local rows={}
            for i=1,n do rows[i]=pack(p[i],r[i],s[i]) end
            return table.concat(rows)
        end
    end
    function api.near(a,b) return a==b end
    function api.apply(ids,bytes,_,restore)
        if frame_id==4 then
            sent=sent+1
            if (case.fault=="unready_source" and sent==1)or(case.fault=="unready_target" and sent==2)then return end
        end
        local what=restore and "restore" or "apply"
        if active and case.fault==what then return nil end
        for i,id in ipairs(ids) do
            local j=joints[id]
            local x,y,z,a,b,c,d,s,t,u=api.at(bytes,i)
            write(j,"p",v(x,y,z));write(j,"r",q(d,a,b,c));write(j,"s",v(s,t,u))
        end
        return true
    end
    local ctx=setmetatable({Vector3f={new=v},Quaternion={new=q},sdk={
        to_ptr=function(x)return x end,find_type_definition=function()return def end},
        sks_void_setter={bind_animated_pose_batch=function()return api end},
        log={info=function(s) if s:match("audit")then emit(s);got=true end end},
        os={clock=function()return 3 end}},{__index=_G})
    ctx._G=ctx
ctx.sdk.get_primary_camera=camera
ctx.__WMP_SksCompatibility_v1={can_queue_player_weights=function()return true end}
src[1].joint.call=function(j,name)
    assert(name=="get_Position")
    return {x=0,y=0,z=behind and -4 or 3}
end
    local batch=assert(load(not candidate and prior or helper,"helper","t",ctx))()
    ctx.require=function(name)
        if name:match("AnimatedPoseBatch") then return batch end
        return {f=string.format}
    end
    local h=assert(load(code,"hold","t",ctx))()
    local state
    for i=1,100 do
        local k,val=debug.getupvalue(h.update,i)
        if k=="faces" then state=val;break end
    end
    assert(state)
    local face={id=88,get_address=ptr}
    local adapter={id=case.other and "other" or "mhwilds",
        expression_joints=function()return src end,face_layers=function()return {layer} end}
    local tg=case.target and {[face.id]={{mesh=mesh}}}or{}
    local rigs={{face=face,targets=tg[face.id]or{},label="Player_Replica_5",primary=false}}
    h.watch({src[1].name})
    local gone=setmetatable({},{__mode="v"})
    local function frame(n)
        frame_id=n
        if n==5 and extra then
            local e=state[88]
            if case.fault=="inplace" then
                src[count].joint=joint(#joints+1)
            elseif case.fault=="copy" then
                e.joints={table.unpack(src)}
            elseif case.fault=="target" and e.tpose then
                local tail=e.tpose.joints[#e.tpose.joints]
                if tail then tail.joint=joint(#joints+1) end
            elseif case.fault=="cleared" then
                e.__wmp_reference=nil
            end
        end
        if extra and n==4 then
            if case.fault=="broken_now" then fail_at=1 end
            if case.fault=="broken_target_now" and case.target then fail_at=count+1 end
        end
        h.prepare(n,rigs)
if case.visible and n>7 then
    for _,r in ipairs(src) do
        assert(r.joint.p.x==(n-1)/32)
        emit("restored"..pack(r.joint.p,r.joint.r,r.joint.s))
    end
end
        for i=1,count do drive(src[i].joint,n==1 and 4 or n>4 and n or 0) end
        local function refresh(late)
if not case.visible then
    if candidate then h.__wmp_defer(rigs,false,late) end
    return
end
stop=false
-- Keep the original rapid sequence. Add extended, uninterrupted offscreen runs with turns and forced wake.
        behind=n>=36 or n>5 and ((n%5)==1 or (n%5)==2 or (n%5)==3 or (n%5)==4)
if late then
    if n%10==8 then behind=false end
    if n%10==3 then stop=true end
end
if candidate then h.__wmp_defer(rigs,not stop,late) end
end
refresh(false)
h.update(adapter,{face},tg)
if case.visible and n>=7 then
    local e=assert(state[88])
    local deferred=e.__wmp_deferred
    if n%10==4 then assert(not deferred,"first frame after menu must be live") end
    refresh(true)
    assert(not e.__wmp_outside,"admission leaked from motion")
    local late=e.__wmp_late and deferred
    h.reapply()
    assert(e.__wmp_deferred==nil)
    if late then
        assert(behind and not stop and candidate and not case.other and not case.target)
        assert(joints[1].p.x==n/32)
        skipped=skipped+1
    else
        assert(joints[1].p.x==0)
        if deferred and stop then manual=manual+1 end
        if deferred and not behind then wake=wake+1 end
    end
    if not (behind and not stop and not case.other and not case.target) then
        for _,j in ipairs(joints)do emit("check"..pack(j.p,j.r,j.s))end
    end
    local a,b,c=h.pose(88,src[1].name)
    assert(a.x==n/32)
end
        local e=assert(state[88],h.status)
        emit(e.phase)
        if n==4 and extra and (case.fault=="broken_now" or case.fault=="broken_target_now" and e.tpose) then
            assert(e.phase=="failed" and not e.__wmp_reference and not e.__wmp_animated_pose_batch)
            return
        end
        if n==4 then
            assert(e.phase=="hold" and e.animated_buf and e.animated==e.animated_buf,h.status)
            gone[1]=e.animated_buf
            if extra and candidate and e.__wmp_reference then
                assert(not case.other and case.fault~='reject' and not e.__wmp_animated_pose_batch)
                seeded=seeded+1
            end
        end
        if extra and n==5 then
            assert(not e.__wmp_reference)
            if candidate and not case.other and (case.fault=="inplace" or case.fault=="copy") then
                assert(proofs>0)
                fresh=fresh+1
            end
        end
        if n==6 then
            collectgarbage("collect")
            local ok=(extra or candidate) and not case.other and case.fault~="reject" and case.fault~="later_fail"
            assert((not gone[1])==ok and (e.animated_buf==nil)==ok)
            if ok then
                assert(e.animated==nil and e.__wmp_animated_pose_batch.source.animated)
                assert(e.pos and e.rot and e.scale)
                pruned=pruned+1
            end
        end
        if e.phase=="hold" then
            local a,b,c=h.pose(88,src[1].name)
            emit("watched"..pack(a,b,c))
            if n==6 then h.audit(rigs,"hold");assert(got) end
        end
    end
    for n=1,4 do frame(n) end
    if case.fault=="release_now" or case.fault=="broken_now" or case.fault=="broken_target_now" then
        h.release()
    elseif case.fault=="drop_now" then
        h.forget(88)
    else
        frame(5)
        frame(6)
    end
    if case.visible then for n=7,95 do frame(n)end end
    active=true
    if case.fault=="slots" then
        local nextlist={}
        for i,v in ipairs(src)do nextlist[i]=v end
        state[88].joints=nextlist
    elseif case.fault=="reapply" then
        local ready=api.apply
        api.apply=function()return nil end
        h.reapply()
        api.apply=ready
    elseif case.fault=="retire" then
        if not case.other then
            h.prepare(7,rigs)
            for i=1,count do src[i].joint.valid=false end
            h.prepare(8,rigs)
        end
    elseif case.fault=="unseen" then
        h.update(adapter,{},tg)
    elseif case.fault=="forget" then
        h.forget(88)
    elseif case.fault~="release" and case.fault~="partial" and not case.fault:find("_now") and not case.visible then frame(7) end
    if case.fault=="partial" then fail_at=1 end
    h.release()
    if h.active()then h.release(true) end
    assert(not h.active() and layer.r==1)
    for i,j in ipairs(joints)do emit(pack(j.p,j.r,j.s))end
    return table.concat(events,"\n"),#events,reads,proofs
end
before,after,helper=source(before),source(after),source(helper)
if prior then prior=source(prior) end
for _,count in ipairs({1,3,158})do
    local scenarios={"visible","normal","reject","restore","capture","apply","slots","release","partial","retire","forget","unseen","reapply"}
    if extra then
        for _,name in ipairs({"broken_now","broken_target_now","early_fail","early_error","unready_source","unready_target","later_fail","inplace","copy","target","cleared","release_now","drop_now"})do
            scenarios[#scenarios+1]=name
        end
    end
    for _,kind in ipairs(scenarios) do
        for _,other in ipairs({false,true})do
            for _,target in ipairs({false,true})do
                local p={visible=kind=="visible",count=count,other=other,target=target,fault=kind}
                local a,n,r1,x=exercise(before,p,false)
                local b,m,r2,y=exercise(after,p,true)
                if extra and kind=='normal' and not other then
                    assert(r1==r2 and x==y)
                    reused=reused+1
                end
                assert(n==m and a==b,kind)
                cases,writes=cases+1,writes+n
            end
        end
    end
end
if extra then
    assert(seeded>0 and reused==6 and fresh==12)
assert(wake>0 and manual>0 and skipped>0)
print("Turns",wake,manual,skipped)
    print("Reference",cases,writes,seeded,reused,fresh)
else
    assert(pruned==66)
    print("Snapshot comparison",cases,writes,pruned)
end
