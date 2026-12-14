-- Compare the actual patched FaceHold modules and native helper, with deterministic
-- in-process models for the typed SDK and the existing three-channel batch binding.
local before,after,helper=...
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
            return copy(j[key])
        end
        return {call=invoke,is_static=function()return false end,get_num_params=function()return 0 end,
            get_return_type=function()return {get_full_name=function()return "System.Boolean"end}end}
    end
    local api={}
    function api.pack_joints(a) return a end
    function api.from_bytes(data) return data end
    function api.capture(a)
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
    function api.equal(a,b) return case.fault~="reject" and a==b end
    function api.near(a,b) return a==b end
    function api.apply(ids,bytes,_,restore)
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
    local batch=assert(load(helper,"helper","t",ctx))()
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
        h.prepare(n,rigs)
        for i=1,count do drive(src[i].joint,n==1 and 4 or n>4 and n or 0) end
        h.update(adapter,{face},tg)
        local e=assert(state[88],h.status)
        emit(e.phase)
        if n==4 then
            assert(e.phase=="hold" and e.animated_buf and e.animated==e.animated_buf,h.status)
            gone[1]=e.animated_buf
        end
        if n==6 then
            collectgarbage("collect")
            local ok=candidate and not case.other and case.fault~="reject"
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
    for n=1,6 do frame(n) end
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
    elseif case.fault~="release" and case.fault~="partial" then frame(7) end
    if case.fault=="partial" then fail_at=1 end
    h.release()
    if h.active()then h.release(true) end
    assert(not h.active() and layer.r==1)
    for i,j in ipairs(joints)do emit(pack(j.p,j.r,j.s))end
    return table.concat(events,"\n"),#events
end
before,after,helper=source(before),source(after),source(helper)
for _,count in ipairs({1,3,158})do
    for _,kind in ipairs({"normal","reject","restore","capture","apply","slots","release","partial","retire","forget","unseen","reapply"}) do
        for _,other in ipairs({false,true})do
            for _,target in ipairs({false,true})do
                local p={count=count,other=other,target=target,fault=kind}
                local a,n=exercise(before,p,false)
                local b,m=exercise(after,p,true)
                assert(n==m and a==b,kind)
                cases,writes=cases+1,writes+n
            end
        end
    end
end
assert(pruned==66)
print("Snapshot comparison",cases,writes,pruned)
