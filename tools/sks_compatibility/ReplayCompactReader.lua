-- Compare the actual patched FaceHold modules and native helper, with deterministic
-- in-process models for the typed SDK and the existing three-channel batch binding.
local before,after,helper,prior=...
local seeded,reused,fresh=0,0,0
local compact,retired,interrupted=0,0,0
local extra=prior~=nil
-- The split signal baseline still holds the source until the next capture.
local untrimmed=select(5,...)=="untrimmed"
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
        emit("w"..j.id..key..":"..string.pack("<ffff",value.x,value.y,value.z,value.w or 0))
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
    function api.validate(a) return case.fault~="decline_new" end
    function api.capture(a)
        if frame_id==1 and case.fault=="expired_start" then return end
        if frame_id==1 and case.fault=="bad_start" then error("no first pose") end
        if frame_id==3 and case.fault=="interrupt" then return end
        if frame_id==3 and case.fault=="throw_new" then error("not ready") end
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
        if frame_id==4 and restore and case.fault=="later_grace" then return end
        if frame_id==4 and not restore then
            sent=sent+1
            if (case.fault=="unready_source" and sent==1)or(case.fault=="unready_target" and sent==2)then return end
        end
        local what=restore and "restore" or "apply"
        if active and case.fault==what then return nil end
        local complete=true
        local function put(j,k,data)
            if not restore then return write(j,k,data) end
            if not pcall(write,j,k,data) then complete=false end
        end
        for i,id in ipairs(ids) do
            local j=joints[id]
            local x,y,z,a,b,c,d,s,t,u=api.at(bytes,i)
            put(j,"p",v(x,y,z));put(j,"r",q(d,a,b,c));put(j,"s",v(s,t,u))
        end
        return complete
    end
    local ctx=setmetatable({Vector3f={new=v},Quaternion={new=q},sdk={
        to_ptr=function(x)return x end,find_type_definition=function()return def end},
        sks_void_setter={bind_animated_pose_batch=function()return api end},
        log={info=function(s) if s:match("audit")then emit(s);got=true end end},
        os={clock=function()return 3 end}},{__index=_G})
    local made={}
    if case.fault=="rebound" then
        local function binder(fn)
            return setmetatable({},{__index=function(_,k)
                if k=="new" then
                    local function wrapper(...)return fn(...)end
                    made[wrapper]=true
                    return wrapper
                end
            end})
        end
        ctx.Vector3f,ctx.Quaternion=binder(v),binder(q)
        assert(ctx.Vector3f.new~=ctx.Vector3f.new and ctx.Quaternion.new~=ctx.Quaternion.new)
    end
    local info=debug.getinfo
    ctx.debug=setmetatable({getinfo=function(f,...)
        if case.fault~="opaque" and (f==v or f==q or f==api.at or made[f]) then return {what="C"} end
        return info(f,...)
    end},{__index=debug})
    ctx._G=ctx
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
    local rigs={{face=face,targets=tg[face.id]or{}}}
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
        local apply=api.apply
        if (case.fault=="missing_apply" and n==1)or(case.fault=="lost_apply"and n==4)then api.apply=nil end
        h.prepare(n,rigs)
        if case.fault=="lost_apply"then api.apply=apply end
        for i=1,count do drive(src[i].joint,n==1 and 4 or n>4 and n or 0) end
        h.update(adapter,{face},tg)
        if case.fault=="missing_apply"then api.apply=apply end
        local e=assert(state[88],h.status)
        emit(e.phase)
        if n==1 then
            local expected=candidate and not case.other and not case.target and not ({
                missing_apply=true,expired_start=true,bad_start=true,opaque=true,decline_new=true})[case.fault]
            assert((not not e.resume.__wmp_initial)==expected,case.fault.." resume "..tostring(expected))
        end
        if n==2 and candidate then
            local use=not case.other and not case.target and case.fault~="decline_new" and case.fault~="opaque"
            assert((e.__wmp_capture~=nil)==use,case.fault.." "..tostring(use).." "..tostring(e.phase))
            if use then compact=compact+1; assert(e.pos==nil) end
        elseif n==3 and candidate and not case.target and not case.other and (case.fault=="interrupt" or case.fault=="throw_new") then
            assert(not e.__wmp_capture and e.pos);interrupted=interrupted+1
        end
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
            local ok=((extra and not untrimmed) or candidate) and not case.other and case.fault~="reject" and case.fault~="later_fail"
            assert((not gone[1])==ok and (e.animated_buf==nil)==ok)
            if ok then
                assert(e.animated==nil and e.__wmp_animated_pose_batch.source.animated)
                assert((e.pos and e.rot and e.scale) or e.__wmp_capture)
                if candidate and e.__wmp_capture then retired=retired+1 end
                pruned=pruned+1
            end
        end
        if e.phase=="hold" then
            local a,b,c=h.pose(88,src[1].name)
            emit("watched"..pack(a,b,c))
            if n==6 then h.audit(rigs,"hold");assert(got and e.pos and e.rot and e.scale and not e.__wmp_capture) end
        end
    end
    if case.fault:find("withdraw") then
        local final=tonumber(case.fault:match("(%d)$"))
        for n=1,final do frame(n) end
        if case.fault:match("blocked") then fail_at=1 end
        h.release()
        if h.active() then h.release() end
        assert(not h.active() and layer.r==1)
        for _,j in ipairs(joints)do emit(pack(j.p,j.r,j.s))end
        return table.concat(events,"\n"),#events,reads,proofs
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
    elseif case.fault~="release" and case.fault~="partial" and not case.fault:find("_now") then frame(7) end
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
    local scenarios={"normal","reject","restore","capture","apply","slots","release","partial","retire","forget","unseen","reapply"}
    if extra then
        for _,name in ipairs({"broken_now","broken_target_now","early_fail","early_error","unready_source","unready_target","later_fail","inplace","copy","target","cleared","release_now","drop_now","decline_new","opaque","interrupt","throw_new","rebound","expired_start","bad_start","later_grace",
            "missing_apply","lost_apply","withdraw1","withdraw2","withdraw3","blocked_withdraw1","blocked_withdraw2","blocked_withdraw3"})do
            scenarios[#scenarios+1]=name
        end
    end
    for _,kind in ipairs(scenarios) do
        for _,other in ipairs({false,true})do
            for _,target in ipairs({false,true})do
                local p={count=count,other=other,target=target,fault=kind}
                local a,n,r1,x=exercise(before,p,false)
                local b,m,r2,y=exercise(after,p,true)
                if extra and kind=='normal' and not other then
                    if untrimmed then
                        local groups=target and 2 or 1
                        assert(r1==3*count*groups and x==groups and r2==0 and y==0)
                    else
                        assert(r1==r2 and x==0 and y==0)
                    end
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
    assert(compact>0 and retired>0 and interrupted==6)
    print("Resume",cases,writes,seeded,reused,fresh,compact,retired,interrupted)
else
    assert(pruned==66)
    print("Snapshot comparison",cases,writes,pruned)
end
