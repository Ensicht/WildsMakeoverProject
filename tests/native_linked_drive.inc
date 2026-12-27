-- 由 native_linked_drive.cpp 执行。只接受本地构建的插件与模拟的 REF SDK。
local owner,root,motion=joint(0),joint(1),joint(2)
local ok,_,x,y,z=wmp_pose_owner(root,motion,3,owner)
assert(ok and x==.75 and y==.75 and z==.75)
assert(wmp_pose_owner(root,motion,3,nil))
local function denied(reason,...)
    local yes,why=wmp_pose_owner(...)
    assert(yes==false and why==reason)
end
denied("rebind",root,motion,4,owner)
status(0,false,true)
denied("retired",root,motion,3,nil)
status(0,false,false,true)
denied("rebind",root,motion,3,owner)
status(0,false,false,false,true)
denied("retired",root,motion,3,owner)
assert(wmp_pose_owner(root,motion,3,nil))
assert(wmp_pose_owner(owner,motion,3,nil)==nil)
assert(wmp_pose_owner(root,motion,-1,owner)==nil)
status(0)
local source,target={},{}
for i=1,11 do source[i]=joint(3+i) end
for i=1,12 do target[i]=joint(14+i) end

local function rig(thigh)
    local data={}
    local function append(...)
        for i=1,select("#",...) do data[#data+1]=select(i,...) end
    end
    for _,sign in ipairs({1,-1}) do
        append(.11*sign,-.03,0, 0,0,0,1)
        append(0,-thigh,0, 0,0,0,1)
        append(0,-.12,0, 0,0,0,1)
        append(0,thigh-.48,0, 0,0,0,1)
        append(0,-.03,.09, 0,0,0,1)
        append(0,-.01,.10, 0,0,0,1)
        for _=1,3 do append(1,0,0) end
        append(0,-1,0, 0,-1,0, 0,-.04/math.sqrt(.0377),.19/math.sqrt(.0377))
        append(0,thigh-.60,0, 0,-.04,.19, 0,0,0,1)
        append(.06,thigh,.60-thigh,math.sqrt(.0377))
    end
    return data
end
local function rounded(n) return (string.unpack("f",string.pack("f",n))) end
local function frame(i,lift)
    local params={}
    local function add(k,x,y,z)
        local a=math.sin(i*.017+k)*.12
        local rx,rw=math.sin(a),math.cos(a)
        joint(3+k,x,y,z,rx,0,0,rw,0,.68,0)
        params[#params+1]={x=rounded(x),y=rounded(y),z=rounded(z)}
        params[#params+1]={x=rounded(rx),y=0,z=0,w=rounded(rw)}
    end
    add(1,0,.68,.01*math.cos(i*.08))
    if lift then params[#params+1]={x=0,y=rounded(.68),z=0} end
    for n=0,1 do
        local x=(1-2*n)*.11
        for j=1,5 do
            add(1+5*n+j,x,.66-.1*(j==5 and 6 or j),.02*j+.024*math.sin(i*.14+n))
        end
    end
    return params
end
local rows={{},{}}
for _,leg in ipairs(rows) do for i=1,6 do leg[i]={p={},q={}} end end
local function equal(p,q,x,y,z,a,b,c,d)
    local f="fffffff"
    return string.pack(f,p.x,p.y,p.z,q.x,q.y,q.z,q.w)==string.pack(f,x,y,z,a,b,c,d)
end
local count=0
-- 原调用与绑定排列两条入口必须逐项一致，失败后不能重试已提交前缀。
local function walk_cases(prepared)
    for _,thigh in ipairs({.18,.27,.36}) do
        for _,mode in ipairs({0,1,2}) do
            local ankle,lift=mode~=0,mode==2
            local value=rig(thigh)
            local step,commit,_,ordered=wmp_linked_drive(target,owner,source,value,ankle,lift)
            local reference=wmp_linked_walk(value,ankle)
            assert(step and commit and reference and ordered == true)
            local driven,receivers=prepared or source,prepared or target
            local valid=0
            for i=1,500 do
                local values=frame(i,lift)
                local k=.89+i%53*.005
                local offset=lift and (i%5)*.004 or 0
                local old={x=0,y=rounded(.68),z=0}
                if i%3==1 then old=nil elseif i%3==2 then old.x=.01 end
                local expected=reference(values,k,i%3==0 and offset or 0,rows)
                status(0)
                local height,px,py,pz=step(driven,k,old,offset)
                assert(height==expected)
                if height then
                    if lift then assert(px==0 and py==rounded(.68) and pz==0) else assert(not px) end
                    assert(commit(receivers,rows))
                    local writes,reads=status()
                    assert(writes==24 and reads==(lift and 23 or 22))
                    for j=1,12 do
                        local row=rows[(j-1)//6+1][(j-1)%6+1]
                        assert(equal(row.p,row.q,select(2,joint(14+j))))
                    end
                    valid=valid+1
                    assert(not pcall(commit,receivers,rows))
                end
            end
            assert(valid>=300,tostring(valid))
            count=count+valid
            status(0)
            frame(2,lift)
            assert(step(driven,1,nil,0))
            status(0,false,false,false,false,true)
            assert(commit(receivers,rows)==false and status()==0)
            status(3)
            assert(step(driven,1,nil,0))
            assert(not pcall(commit,receivers,rows) and status()==3)
            assert(not pcall(commit,receivers,rows) and status()==3)
            status(-3)
            assert(not step(driven,1,nil,0) and status()==0)
            status(0,true)
            assert(not step(driven,1,nil,0) and status()==0)
            status(0)
            assert(not wmp_linked_drive(target,joint(3),source,value,ankle,lift))
        end
    end
end
walk_cases(false)
local initial_count=count
walk_cases(true)
assert(count==2*initial_count)
print("PASS",count,"same double lift, exact float outputs on both sides, 24 ordered writes, reference loss, epoch and partial failures")
-- 验证前后两侧的读取次序。仅在父级与髋关节归属正确时走成对读写。
do
    status(0,false,false,false,false,false,false,true)
    local step,apply,lift=wmp_linked_drive(target,owner,source,rig(.27),true,true,(joint(27)))
    assert(step and apply and lift)
    local function begin(i)
        status(0,false,false,false,false,false,false,true)
        frame(i,true)
        return step(source,1,nil,0)
    end
    assert(not lift(0,.68,0,.01))
    local raised=0
    for i=1,2000 do
        local rx,ry,rz,rw=rounded(math.sin(i*.15)*.6),rounded(math.sin(i*.15)*.8),0,rounded(math.cos(i*.15))
        joint(27,0,0,0,rx,ry,rz,rw,0,0,0)
        local height=begin(i)
        if height then
            local base=math.cos(i*.24)*.8
            local k=(i%64+1)*.000625
            local a,b,c=(rz*k)*2,0,(-rx*k)*2
            local x,y,z=lift(base,.68,-base,k)
            local p=base+(a*rw+(-ry*c+rz*b))
            local q=.68+(k+(b*rw+(-rz*a+rx*c)))
            local r=-base+(c*rw+(-rx*b+ry*a))
            assert(x==p and y==q and z==r)
            local _,u,v,w=joint(4)
            assert(u==rounded(p) and v==rounded(q) and w==rounded(r))
            local written,n=status()
            assert(written==1 and n==24)
            assert(not lift(base,.68,-base,k) and status()==1)
            status(0)
            assert(apply(target,rows) and status()==24)
            raised=raised+1
        end
    end
    assert(raised>=1300)
    assert(begin(2))
    status(1,false,false,false,false,false,false,true)
    assert(not pcall(lift,0,.68,0,.01) and status()==1)
    assert(not pcall(apply,target,rows) and status()==1)
    assert(begin(2))
    status(0,true,false,false,false,false,false,true)
    assert(not lift(0,.68,0,.01) and status()==0)
    assert(begin(2))
    assert(not lift(0,.68,0,0) and not lift(0,.68,0,0/0) and status()==0)
    local _,_,invalid=wmp_linked_drive(target,owner,source,rig(.27),true,true,root)
    assert(not invalid)
    status(0)
    print(raised,"paired hip writes and ordered proxy commits")
end

local reference=assert(loadfile("src/runtime/NpcAdultSoleReference.lua"))().idle
local math_heel=assert(loadfile("src/runtime/NpcAdultSolePose.lua"))()
local heels={target[1],target[2]}
local ankles={source[1],source[2]}
local update=assert(wmp_heel_drive(heels,owner,ankles))
local function set_ankle(i,angle)
    local v={x=rounded(.6*math.sin(angle)),y=rounded(.8*math.sin(angle)),z=0.,w=rounded(math.cos(angle))}
    joint(3+i,0,0,0,v.x,v.y,v.z,v.w,0,0,0)
    return v
end
local r1,r2=reference.L.foot, reference.R.foot
local function compare_heel(index,ref,driven)
    local q=math_heel.local_heel(ref,driven)
    local _,_,_,_,a,b,c,d=joint(index)
    assert(string.pack("ffff",q.x,q.y,q.z,q.w)==string.pack("ffff",a,b,c,d))
end
for i=1,5000 do
    status(0,false,false,false,false,false,true)
    local a,b=set_ankle(1,(i-2500)*.002),set_ankle(2,i*.013)
    assert(update(heels,ankles,r1,r2))
    local writes,reads=status()
    assert(writes==2 and reads==2)
    compare_heel(15,r1,a)
    compare_heel(16,r2,b)
    if i%3==0 then r1,r2=r2,r1 end
end
status(-2)
local result,index=update(heels,ankles,r1,r2)
assert(result==false and index==2 and status()==0)
status(0,true)
assert(update(heels,ankles,r1,r2)==nil and status()==0)
status(0)
assert(update(heels,ankles,r1,{x=0,y=0,z=0,w=1})==nil and status()==0)
status(2,false,false,false,false,false,true)
assert(not pcall(update,heels,ankles,r1,r2) and status()==2)
print("PASS",5000,"heel pairs match both float rotations, including live reference changes and partial failure")
-- 同一个原生调用中仍按每帧所属角色、动作建构次数和最新两脚参考值检查。
do
    status(0)
    local checked, armed=wmp_heel_drive(heels,owner,ankles,root,motion,3)
    assert(armed==true and type(checked)=="function")
    assert(not wmp_heel_drive(heels,owner,ankles,root,motion,-1))
    for i=1,5000 do
        status(0,false,false,false,false,false,true)
        local a,b=set_ankle(1,(i-2500)*.002),set_ankle(2,i*.013)
        assert(checked(r1,r2))
        local writes,reads=status()
        assert(writes==2 and reads==2)
        compare_heel(15,r1,a)
        compare_heel(16,r2,b)
        if i%3==0 then r1,r2=r2,r1 end
    end
    local function reject(fn,reason)
        local ok,side=fn(r1,r2)
        local w,r=status()
        assert(ok==false and side==reason and w==0 and r==0)
    end
    status(0,false,true)
    reject(checked,"retired")
    status(0,false,false,true)
    reject(checked,"rebind")
    status(0)
    reject(assert(wmp_heel_drive(heels,owner,ankles,root,motion,4)),"rebind")
    status(-2)
    local ok,missing=checked(r1,r2)
    assert(ok==false and missing==2 and status()==0)
    status(0,true)
    assert(checked(r1,r2)==nil and status()==0)
    status(0)
    assert(checked(r1,{x=0,y=0,z=0,w=1})==nil and status()==0)
    status(2,false,false,false,false,false,true)
    assert(not pcall(checked,r1,r2)and status()==2)
    status(0)
    print("PASS",5000,"owned heel pairs, root, epoch, TDB, stance failure and partial commit")
end


-- Only a matching live receiver may use the fast policy inspection.
do
    local hash=3471977595
    status(0)
    local q=wmp_npc_receiver_current
    local root,driver,source,mesh,secondary=face_check(0)
    assert(q(root,hash,driver) and q(root,hash,driver,source,mesh))
    assert(not q(root,hash,driver+1) and not q(root,hash+1,driver))
    assert(not q(root,hash,driver,source+1,mesh) and not q(root,hash,driver,source,mesh+1))
    assert(not q(root,hash,driver,source) and not q(root,hash,0))
    for i=1,8 do
        face_check(i)
        assert(not q(root,hash,driver,source,mesh))
        if i==5 then assert(q(root,hash,secondary,source,mesh)) end
        if i==6 then assert(q(root,hash,driver)) end
    end
    for i=1,7 do
        face_check(0,i)
        assert(not q(root,hash,driver,source,mesh))
    end
    face_check(0)
    status(0,true,true);assert(not q(root,hash,driver))
    status(0,true)
    for i=1,3000 do
        assert(q(root,hash,driver))
        assert(q(root,hash,driver,source,mesh))
    end
    face_check(0)
    status(0)
    print("PASS live face, unchanged slots, owner switch, missing component, failure, balanced references")
end

-- 两手独立权重和身体的局部旋转。实际动作回放之外再核对双侧失败时的提交语义。
do
    local solve=assert(loadfile("src/runtime/NpcSmallLinkedPose.lua"))().seated_hand
    local layout={0,1,2, 1,2,3, 2,3,4, 0,1,5, 4,5,6, 5,6,7, 1,2,3,4,5,6}
    local step=assert(wmp_seated_hands(layout))
    local function xyz(x,y,z) return {x=x,y=y,z=z} end
    local function turn(x,y,z,w) return {x=x,y=y,z=z,w=w} end
    local function inv(q) return turn(-q.x,-q.y,-q.z,q.w) end
    local function mul(a,b)
        return turn((a.x*b.w+b.x*a.w)+(a.y*b.z-a.z*b.y),
            (a.y*b.w+b.y*a.w)+(a.z*b.x-a.x*b.z),
            (a.z*b.w+b.z*a.w)+(a.x*b.y-a.y*b.x),
            a.w*b.w-(a.x*b.x+a.y*b.y+a.z*b.z))
    end
    local function same(a,b)
        for _,k in ipairs({"x","y","z","w"}) do assert(math.abs(a[k]-b[k])<1e-10) end
    end
    local current,world,rotations,output={},{},{},{}
    local identity=turn(0.,0.,0.,1.)
    current[1]=xyz(0.,0.,0.)
    for i=1,7 do current[-i],world[i],rotations[i]=identity,identity,identity end
    for i=1,6 do output[i]={} end
    local params={current,world,rotations,current[1],false,false,false,false,false,false,false,output}
    local function pose(i)return {p=current[i],q=identity}end
    for i=1,2500 do
        local t=i*.011
        params[5]=turn(0.,math.sin(t*.5),0.,math.cos(t*.5))
        local expected={}
        for side=0,1 do
            local sign,j=1-2*side,side*3
            current[j+2]=xyz(.125*sign,.375,0.)
            current[j+3]=xyz(.25*sign,.25,.125)
            current[j+4]=xyz(.25*sign,.125,.25)
            local knee=xyz(.22*sign,.032+.11*math.sin(t+.26*side),.267)
            local offset=xyz(.025*sign,.090,.15*math.cos(t))
            local weight=.51+.49*math.sin(t+sign)
            params[j+6],params[j+7],params[j+8]=knee,offset,weight
            local u,f=solve(pose(j+2),pose(j+3),pose(j+4),knee,offset,params[5],weight)
            assert(u and f)
            expected[j+1],expected[j+2],expected[j+3]=u,mul(inv(u),f),inv(f)
        end
        assert(step(table.unpack(params)))
        for k=1,6 do same(output[k],expected[k]) end
    end
    local function refuse(index,value)
        local before=params[index]
        params[index]=value
        output[1].w=-3
        assert(not step(table.unpack(params,1,12)) and output[1].w==-3)
        params[index]=before
    end
    refuse(8,0);refuse(11,0/0);refuse(11,1.1);refuse(5,{});refuse(1,nil)
    current[7]=current[6]
    assert(not step(table.unpack(params)))
    for _,i in ipairs({1,2,3,19,24}) do
        local old=layout[i]
        layout[i]=99;assert(not wmp_seated_hands(layout))
        layout[i]=old
    end
    print("PASS both arms 2500 active poses, degenerate links, malformed bindings and weights")
end

-- 每轮使用当前 Transform，原对象换位、切换类型库、异常都不能留下引用。
do
    local point = wmp_expression_position
    for i=1,2000 do
        local alternate=i%2==0
        status(0,i%3==0,false,false,alternate)
        joint(alternate and 3 or 0, i*.375, -i*.125, i%11, 0,0,0,1, 0,0,0)
        local x,y,z=point(root)
        assert(x==i*.375 and y==-i*.125 and z==i%11)
    end
    status(0,false,true)
    assert(not point(root))
    status(0)
    for i=1,3 do
        face_check(0,i)
        assert(not point(root))
    end
    face_check(0)
    assert(not point(motion) and not point(nil) and not point(root,root))
    print("PASS 2000 expression position samples, replacements, TDB refresh, failed reads and balanced leases")
end

-- 在同一个根上替换运动、骨架、腿部求解器、重定向与构建次数。每次必须重新核对。
do
    local r,m,s,ik,rig=rig_check()
    local current=wmp_rig_current
    for i=1,2000 do
        status(0,i%7==0)
        assert(current(r,m,i%2==0 and s or nil,i%3==0 and ik or nil,i%5==0 and rig or nil,i%11==0 and 3 or nil))
        assert(not current(r,m,s,ik,rig,i%7+10))
    end
    for i=1,4 do
        rig_check(i)
        assert(not current(r,m,s,ik,rig,3))
        rig_check(0,0,i)
        assert(not current(r,m,s,ik,rig,3))
    end
    for i=1,5 do
        rig_check(0,i)
        assert(not current(r,m,s,ik,rig,3))
    end
    rig_check()
    assert(current(r,m,s,ik,rig,3))
    assert(not current(motion,m,s,ik,rig,3))
    assert(not current(r,nil,s,ik,rig,3))
    assert(not current(r,m,s,ik,false,3))
    assert(not current(r,m,s,ik,rig,-1) and not current(r,m,s,ik,rig,2^40))
    assert(not current(r,m,s,ik,rig))
    rig_check()
    print("PASS 2000 current rig checks, epoch, replacements, empty slots, failed reads and balanced leases")
end

-- 弱引用只提供本次核对所需的包装。场景、角色根和生成代次不能靠缓存推断。
do
    local test=wmp_actor_root_current
    local actor,r,expected=actor_check()
    for n=1,2100 do
        status(0,n%2==0)
        assert(test(actor,r,expected))
        assert(not test(actor,r,expected+1))
    end
    for n=1,2 do
        actor_check(0,n)
        assert(not test(actor,r,expected))
    end
    for n=1,4 do
        actor_check(n,0)
        assert(not test(actor,r,expected))
    end
    actor_check()
    status(0,false,true)
    assert(not test(actor,r,expected))
    status(0)
    assert(not test(r,actor,expected))
    assert(not test(actor,r,nil))
    assert(not test(owner,r,expected))
    assert(test(actor,r,expected))
    actor_check()
    print("PASS 2100 actor root reviews, zero refs, rebind, failed getter, TDB change and ownership")
end
do
    local sample=wmp_ground_animation
    local function empty(f,...)
        assert(select("#",f(...))==0)
    end
    for turn=1,2400 do
        local seated=turn%3~=1
        local bank=seated and 1020 or turn
        if bank==1020 then seated=true end
        motion_case(bank,turn,turn*.125,0,turn%2)
        local key,id,clock=sample(motion,1020)
        assert(key==bank)
        if seated then assert(id==turn and clock==turn*.125)
        else assert(id==nil and clock==nil) end
        local n=motion_case(1020,1,0)
        assert(n==(seated and 4 or 2))
    end
    for fault=1,4 do
        motion_case(1020,1,10,fault)
        empty(sample,motion,1020)
    end
    motion_case(1020,1,10,0,2)
    empty(sample,motion,1020)
    motion_case(1020,1,10,0,3)
    empty(sample,motion,1020)
    motion_case(1020,1,10)
    empty(sample,motion)
    empty(sample,owner,1020)
    empty(sample,motion,-3)
    empty(sample,motion,0x1ffffffff)
    empty(sample,motion,"1020")
    assert(select(3,sample(motion,1020))==10)
    motion_case(0,1,0)
    print("PASS 2400 ground clocks, different layers, released layers, missing motion, getter failures and balanced leases")
    -- 提升后的低四字节可能全是 0。必须验证实际时间，不只验证是否进入了地坐动作。
    for turn=1,512 do
        local source=turn*.03125 + math.sin(turn)*.0125
        local expected=string.unpack("f",string.pack("f",source))
        motion_case(1020,turn,source)
        local key,id,clock=sample(motion,1020)
        assert(key==1020 and id==turn and clock==expected)
    end
    for _,source in ipairs({0.0,-0.0,0.125,-5.5,1.0,87.25,math.huge,-math.huge,0/0}) do
        motion_case(1020,1,source)
        local _,_,clock=sample(motion,1020)
        if source~=source then assert(clock~=clock)
        else
            assert(clock==source)
            if source==0 then assert(1/clock==1/source) end
        end
    end
    print("PASS 521 promoted frame times, low zero word, precision and nonfinite input")
end

do
    local read=assert(wmp_seated_origin)
    local function empty(...) assert(select("#",read(...))==0) end
    local function f(x)return (string.unpack("f",string.pack("f",x)))end
    for i=1,2000 do
        local id=i%2==1 and 0 or 3
        local t=i/31
        local tr=joint(id,t,0.25,-t,0,math.sin(t),0,math.cos(t),0,0,0)
        status(0,i%7==0)
        local x,y,z,a,b,c,d=read(tr)
        assert(x==f(t) and y==.25 and z==f(-t))
        assert(a==0 and b==f(math.sin(t)) and c==0 and d==f(math.cos(t)))
        assert(status()==0)
    end
    for i=1,2 do motion_case(0,0,0,i);empty(owner) end
    motion_case(0,0,0,0)
    empty(root);empty(motion);empty();empty(owner,owner)
    joint(0,math.huge,2,3,0,0,0,1,0,0,0);empty(owner)
    joint(0,1,2,3,0,0,0,0/0,0,0,0);empty(owner)
    joint(0,1,2,3,0,0,0,1,0,0,0)
    assert(select("#",read(owner))==7)
    print("PASS 2000 seated root pairs, owner and type changes, both getter failures, no writes")
end

-- 位置和旋转共用同一批表键。覆盖全长、混排、非有限输入及读取中断。
do
    local function make(n)
        local subjects, output, fmt = {}, {}, {}
        for i=1,n do
            local j=4+(i%10)
            subjects[i]=joint(j,j,-j,2*j,0,.5,-.25,.75,j+5,j+6,j+7)
            fmt[i]=("PRpr"):sub((i-1)%4+1,(i-1)%4+1)
            output[i]={x=999,y=999,z=999,w=999,extra=777}
        end
        local spec=table.concat(fmt)
        return subjects,spec,output
    end
    local count=0
    for n=1,128 do
        local subjects,spec,out=make(n)
        status(0)
        assert(wmp_joint_read_bind(subjects,spec,out,owner))
        assert(wmp_joint_read_batch(subjects,spec,out))
        for i,row in ipairs(out) do
            local p=4+(i%10)
            local _,a,b,c,d,e,f,g=joint(p)
            assert(row.extra==777)
            if i%4==1 then assert(row.x==p and row.y==-p and row.z==2*p and row.w==999)
            elseif i%4==2 then assert(row.x==0 and row.y==.5 and row.z==-.25 and row.w==.75)
            elseif i%4==3 then assert(row.x==a and row.y==b and row.z==c and row.w==999)
            else assert(row.x==d and row.y==e and row.z==f and row.w==g) end
            count=count+1
        end
        local writes,reads=status()
        assert(writes==0 and reads==n)
    end
    local q,s,v=make(128)
    assert(wmp_joint_read_bind(q,s,v,owner))
    for i=2,#q do
        status(-i)
        assert(not wmp_joint_read_batch(q,s,v))
        for _,row in ipairs(v) do assert(row.x==999 and row.w==999) end
    end
    status(0,true)
    assert(not wmp_joint_read_batch(q,s,v))
    status(0)
    assert(not wmp_joint_read_batch(q,'',v))
    assert(not wmp_joint_read_batch(q,'!'..s:sub(2),v))
    setmetatable(v[64],{})
    assert(not wmp_joint_read_batch(q,s,v))
    setmetatable(v[64],nil)
    joint(5,math.huge,0,1,0,0,0,1,0,0,0)
    assert(not wmp_joint_read_batch(q,s,v))
    assert(v[1].x==999 and v[128].x==999)
    print('PASS joint batch fields',count,'mixed outputs and 127 interrupted rounds')
    -- 私有批次只保存上下文，改动作后必须重读。无包装持有表的旧调用返回原结果。
    local function prepared(q,s,rows)
        q.hold={table.unpack(q)}
        local ok,method=wmp_joint_read_bind(q,s,rows,owner)
        assert(ok and type(method)=="function")
        return method
    end
    local total=0
    for n=1,128 do
        local q,s,expected=make(n)
        local _,_,values=make(n)
        status(0)
        assert(select("#",wmp_joint_read_bind(q,s,expected,owner))==1)
        local method=prepared(q,s,values)
        for round=1,2 do
            if round==2 then
                for i=4,13 do joint(i,-i,i,0,.125,.5,-.25,.75,i+10,i+11,i+12) end
            end
            status(0)
            assert(method())
            assert(wmp_joint_read_batch(q,s,expected))
            local writes,reads=status()
            assert(writes==0 and reads==2*n)
            for i=1,n do
                for _,k in ipairs({"x","y","z","w","extra"})do
                    assert(expected[i][k]==values[i][k])
                end
                total=total+1
            end
        end
    end
    local weak=setmetatable({}, {__mode="v"})
    local function standby()
        local q,s,values=make(128)
        status(0)
        local reader=prepared(q,s,values)
        weak[1],weak[2],weak[3]=q,q.hold,values[128]
        for i=2,#q do
            status(-i)
            assert(not reader())
            for _,v in ipairs(values) do assert(v.x==999 and v.w==999) end
        end
        status(0,true)
        assert(not reader())
        status(0)
        assert(not reader(true))
        local object=q[128];q[128]=nil
        assert(not reader())
        q[128]=object
        setmetatable(values[1],{})
        assert(not reader())
        setmetatable(values[1],nil)
        joint(5,math.huge,0,1,0,0,0,1,0,0,0)
        assert(not reader() and values[1].x==999 and values[128].x==999)
        joint(5,1,0,1,0,0,0,1,0,0,0)
        assert(reader())
        return reader
    end
    local reader=standby()
    collectgarbage("collect")
    assert(weak[1] and weak[2] and weak[3] and reader())
    reader=nil
    collectgarbage("collect")
    assert(not weak[1] and not weak[2] and not weak[3])
    print("PASS prepared joint reads",total,"fresh values, interrupted reads and binding release")
end

dofile("tests/native_ground_review.inc")
dofile("tests/native_seated_loop.inc")
