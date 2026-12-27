-- Exercise the generated module, not a second implementation of its readers.
-- A pair of opaque Lua handles have no I/O here. They stand for reusable
-- buffers with a stable identity and a changing generation of numeric rows.
local function run(path, deferred, cases, partial)
    local data,count,epoch,mode,rows = {},0,0,nil,{}
    local buffer1,buffer2 = io.stdout,io.stderr
    local function position(x,y,z) return {x=x,y=y,z=z} end
    local function orientation(w,x,y,z) return {x=x,y=y,z=z,w=w} end
    local e={joints={},pos={},rot={},scale={},phase="hold",__wmp_wilds=true}
    local watch,pre={},{}
    for i=1,28 do
        local name="item"..i
        e.joints[i]={name=name,joint={get_address=function() return i end}}
        watch[name]=true
        e.pos[i],e.rot[i],e.scale[i]=position(0,0,0),orientation(1,0,0,0),position(1,1,1)
    end
    local native={}
    function native.pack_joints(x)return x end
    function native.from_vectors(n,a)
        if a==e.pos then return "neutral" end
        data[buffer2]=epoch
        return buffer2
    end
    function native.capture(joints, spare)
        local result=spare or buffer1
        data[result]=epoch -- even failed captures may have touched the spare
        if mode=="unavailable" then return end
        return result
    end
    function native.equal(x,y)return data[x]==data[y]end
    function native.at(v,i)
        count=count+1
        local base=assert(data[v])*128+i
        return base,base+1,base+2,base+3,base+4,base+5,base+6,base+7,base+8,base+9
    end
    function native.apply(_,_,_,_,_)if mode=="declined"then return end return true end
    local env=setmetatable({
        Vector3f={new=position},Quaternion={new=orientation},
        sks_void_setter={bind_animated_pose_batch=function()return native end},
        sdk={to_ptr=function(x)return x end},
        debug={getinfo=function(f,opt)
            if f==position or f==orientation or f==native.at then return {what="C"}end
            return debug.getinfo(f,opt)
        end},
    },{__index=_G})
    env._G=env
    local M=assert(loadfile(path,"t",env))()
    local function pose(addr,name)
        local row=pre[addr] and pre[addr][name]
        if row then M.materialize(row);return row[1],row[2],row[3] end
    end
    local h={pose=pose}
    M.record_pose_reader(pose,function(addr,name)return pre[addr] and pre[addr][name]end)
    local function sensor()error("measured signal must consume its current row")end
    local spec={kind="pos",bone="item3"}
    local specs={S=spec}
    local subject={sample=sensor}
    M.record_pose_sample(subject,13,specs,h)
    local function snapshot() return {},{},{} end
    local function hold(i)
        epoch=i
        return M.hold(e,13,pre,watch,i<5 and 1 or 2,snapshot,nil,.00001,"scalar")
    end
    local snapshots,reads={},{}
    local function observe(i,refresh)
        local p,q,s=M.signal_pose(h,13,"item1")
        local t,u,v=pose(13,"item1")
        assert(t.x==p.x and u.w==q.w and v.z==s.z)
        assert(rawequal(t,pose(13,"item1")))
        snapshots[#snapshots+1]={t,u,v}
        local ok,value=M.measure_watched(function(_,k)return k.z end,spec,sensor,"S")
        assert(ok and value==128*i+5)
        if refresh then
            local a,b,c=pose(13,"item17")
            assert(a.x==128*4+17 and b.w==128*4+23 and c.z==128*4+26)
        end
        reads[#reads+1]=string.pack("<dddd",p.x,q.y,s.z,value)
    end
    for i=1,cases do
        if i==5 then watch.item17=nil end
        local before=count
        assert(hold(i))
        if deferred and i~=5 then assert(before==count) end
        if i%3==1 or i==cases then observe(i,i>5) end
        if i%7==0 then assert(M.restore(e,false,false));assert(M.reapply(e)) end
    end
    local before=count
    mode=partial
    if partial=="unavailable" then
        assert(not hold(cases+1))
        local p,q,s=pose(13,"item23")
        assert(p.z==128*cases+25 and q.x==128*cases+26 and s.y==128*cases+31)
    else
        assert(not hold(cases+1))
        local p,q,s=pose(13,"item24")
        assert(p.x==128*(cases+1)+24 and q.y==p.x+4 and s.z==p.x+9)
    end
    -- The upstream fallback replaces all three public fields directly.
    local row=pre[13].item25
    row[1],row[2],row[3]=position(-8,2,0),orientation(1,0,0,0),position(1,1,1)
    assert(pose(13,"item25").x==-8 and M.signal_pose(h,13,"item25").x==-8)
    for _,v in ipairs(snapshots) do
        assert(v[2].w==v[1].x+6 and v[3].x==v[1].x+7)
        reads[#reads+1]=string.pack("<ddd",v[1].x,v[2].y,v[3].z)
    end
    return table.concat(reads),before
end
local old,new=...
for _,fault in ipairs({"unavailable","declined"}) do
    local a,i=run(old,false,1202,fault)
    local b,k=run(new,true,1202,fault)
    assert(a==b and k*10<i)
    print("PASS",fault,"100% equal public and private pose channels",i,k)
end
