-- 比较坐稳后的原始、已提交和交还姿态、换代及部分写入。
local data=assert(loadfile("src/runtime/NpcSmallGroundSitData.lua"))()
local st=assert(loadfile("src/runtime/NpcSmallGroundSit.lua","t",setmetatable({loadfile=function() return function()return data end end},{__index=_G})))()
local left=assert(loadfile("src/runtime/NpcSmallLinkedPose.lua"))()
local layer={MotionBankID=1020,MotionID=1,Frame=49}
local track=st.bind({},function(o,k) if k=="getLayer(System.UInt32)"then return layer end return o[k:sub(5)]end,{},true)
local sample=assert(track())
local clip=data.clips.loop
assert(clip==sample.clip and sample.kind=="loop")
local function q(x,y,z,w) return {x=x or 0,y=y or 0,z=z or 0,w=w or 1}end
local function copy(out,a)
 out.x,out.y,out.z,out.w=a.x,a.y,a.z,a.w
 return out
end
local function same(a,b) return not a and not b or a and b and a.x==b.x and a.y==b.y and a.z==b.z and a.w==b.w end
local function agreed(a,b)assert(same(a,b),"read or calculation changed")end
local function float(a)
 local x,y,z,w=string.unpack("ffff",string.pack("ffff",a.x,a.y,a.z,a.w))
 return q(x,y,z,w)
end
local parent,root=joint(10),joint(0)
local function build(n,mask,arms)
 local rows={arm_slots=arms,world_slots=mask,handles={hold={}},targets={}}
 local input,fields,vals,output=rows.handles,{},{},{}
 local function add(id,flag)
    input[#input+1]=id
    input.hold[#input]=id
    fields[#fields+1]=flag
    vals[#vals+1]=q()
    return vals[#vals]
 end
 status(0)
 for i=1,n do
    local b=i%8/3000
    local j=joint(14+i,0,0,0,b,-b,b,math.sqrt(1-3*b*b),0,0,0)
    local branch=(i~=1 and i%5==0)
    local a={slot=i,index=10+i,base=q(b,0,0,math.sqrt(1-b*b)),ancestor=rows[i-1],direct_parent=i>1 and not branch,
        sampled=add(j,"r"),last_rotation={},saved_original={}}
    output[i]=j
    if i==1 then a.sampled_parent=add(parent,"R")
    elseif branch then
        a.sampled_parent=add(parent,"R")
        a.sampled_before=add(output[i-1],"R")
    end
    rows[i]=a
 end
 rows.hip=rows[1]
 local verified,read=wmp_joint_read_bind(input,table.concat(fields),vals,root)
 assert(verified and type(read)=="function")
 local submit=assert(wmp_joint_rotation_bind(output,root))
 local sample_pose=st.prepare_seated_rows(rows,{seated_sample=measure_sample,seated_loop=wmp_seated_loop_bind})
 local route=assert(rows.bind_loop(root,.9999995))
 local function normal(frame,heading,fail)
    status(0,false,false,false,false,false,true)
    assert(read())
    local world,angles=sample_pose(frame,heading)
    assert(world)
    local targets=rows.targets
    for i=1,#rows do
        local row=rows[i]
        local current,prior=row.sampled,row.written
        local x,y,z,w=current.x,current.y,current.z,current.w
        local dot=prior and (x*prior.x+y*prior.y+z*prior.z+w*prior.w)
        if not(dot and (dot>.9999995 or dot<-.9999995))then
            row.original=copy(row.saved_original,current)
        end
        targets[i]=angles[i]
    end
    if arms then
        for i=1,#rows do if (arms & (1 << (i-1)))~=0 then targets[i]=heading end end
    elseif #rows>=5 then targets[5]=heading end
    status(fail or 0,false,false,false,false,false,true)
    local done,reason,count=submit(output,targets)
    if fail then assert(done==false and reason=="partial"and count==fail-1)else assert(done==true);count=n end
    for i=1,count do local row=rows[i];row.written=copy(row.last_rotation,targets[i])end
    return targets,world[1],world,rows.hip.sampled_parent
 end
 local function fast(frame,heading,fail)
    status(0,false,false,false,false,false,true)
    local r,h,w,p=route.step(frame,heading);assert(r)
    if arms then
        for i=1,#rows do if (arms & (1 << (i-1)))~=0 then r[i]=heading end end
    elseif #rows>=5 then r[5]=heading end
    status(fail or 0,false,false,false,false,false,true)
    if fail then
        local ok,reason=pcall(route.commit,r)
        assert(not ok and tostring(reason):find("Invoke threw an exception",1,true))
    else assert(route.commit(r))end
    return r,h,w,p
 end
 return rows,normal,fast,route
end
local function capture(n)
 local vals={}
 for i=1,n do local _,a,b,c,x,y,z,w=joint(i+14);vals[i]=q(x,y,z,w)end
 return vals
end
local seed=0
local function check(n,mask,arms)
 local a,normal=build(n,mask,arms)
 local b,_,swift,ctl=build(n,mask,arms)
 local h=q(.2,.3,.1,math.sqrt(.86))
 for day=0,1 do
    for i=1,139 do
        local first=i*17%(#clip.frames-1)
        sample.first=first
        sample.mix=(i%4)/4
        joint(10,0,0,0,h.z,h.x,h.y,h.w,0,0,0)
        if i%13==5 then
            status(-2)
            assert(ctl.step(sample,h)==false)
            ctl.leave()
        end
        if i%11==3 then
            status(0,true)
            assert(not ctl.step(sample,h))
            ctl.leave()
        end
        if i%49==0 then
           local original=st.rotation_components;st.rotation_components=false
           assert(not ctl.step(sample,h));st.rotation_components=original;ctl.leave()
        end
        local fail=(i%41==0) and ((i+3*day)%n+1)or nil
        local prior=capture(n)
        local x,y,z,p=normal(sample,h,fail)
        local old=capture(n)
        -- 将模拟角色重置为完全相同的输入。
        restore_input(prior)
        local u,v,w,t=swift(sample,h,fail)
        agreed(y,v);agreed(p,t)
        local live=capture(n)
        for j=1,n do
            if mask & (1 << (j-1))~=0 then agreed(z[j],w[j])end
            if fail or (arms or mask) & (1 << (j-1))~=0 then agreed(x[j],u[j]) end
            agreed(old[j],live[j])
            if not fail or j<fail then agreed(float(x[j]),live[j]) end
            seed=seed+1
        end
        if fail or day==0 or i%17==0 or i==139 then
            ctl.leave()
            for j=1,n do
                agreed(a[j].original,b[j].original)
                agreed(a[j].written,b[j].written)
            end
        end
    end
 end
 local bad={kind="loop",clip=data.clips.loop,first=0,mix=0/0}
 assert(not ctl.step(bad,h))
 -- 读完就换代，首次写入前必须能交还完整求解值。
 status(0)
 local r=assert(ctl.step(sample,h))

 local rotated=copy(q(),r[1])
 status(0,true)
 assert(ctl.commit(r)==false and status()==0)
 if ((arms or mask) & 1) ~= 0 then agreed(rotated,r[1]) end
 status(0)
end
check(1,1)
check(5,17)
check(17,0x5fff)
check(41,0x15555)
check(41,(1 << 41)-1)
-- 手部写回范围可为空、仅一侧或两侧。仍比较每个关节的实际写入、退出恢复和失败交还。
check(1,1,0)
check(5,31,16)
check(17,0x5fff,0x7e0)
check(17,0x5fff,0x70)
check(41,0x15555,0x150)
check(41,(1 << 41)-1,0x7e)
check(41,0x0f00078f,0x0e000700)
print("PASS original and written rotations, restored owner, timeline and partial submission",seed)
