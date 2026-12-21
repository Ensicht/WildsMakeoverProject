-- Only mock the native values and synchronous SDK calls. Use both exact
-- transformed helper bodies, public pose, binding closure and B.evaluate.
local function fixture(mods, enabled, expected_blocks)
    local env = setmetatable({}, {__index=_G})
    env._G,env.pre_fixture = env,{}
    local counts = {vectors=0,quats=0,at=0,apply=0,capture=0,read=0,alloc=0}
    local vc,qc={},{}
    local function vector(x,y,z)
        counts.vectors=counts.vectors+1
        return setmetatable({x=x,y=y,z=z},vc)
    end
    local function quat(w,x,y,z)
        counts.quats=counts.quats+1
        return setmetatable({w=w,x=x,y=y,z=z},qc)
    end
    local tick=0
    local native = {
        validate=function() return true end,
        from_bytes=function(data) counts.alloc=counts.alloc+1; return {bytes=data} end,
        equal=function() return true end,
        capture=function(joints,scratch)
            counts.capture=counts.capture+1
            if not scratch then counts.alloc=counts.alloc+1 end
            local data=scratch or {}
            data.step=tick
            return data
        end,
        apply=function() counts.apply=counts.apply+1; return true end,
        at=function(data,i)
            counts.at=counts.at+1
            local v=(data.step%32+1)*0.0009765625
            return v,i*v,-v, 3*v,2*v,-v,0.875, 1,1+v,1-v
        end,
    }
    local packed = 0
    if expected_blocks == 3 and enabled then
        function native.pack_joints(pointers, list)
            assert(#pointers == #list)
            for i, item in ipairs(list) do assert(pointers[i] == item.joint:get_address()) end
            packed = packed + 1
            return {owner = list, values = pointers}
        end
        local capture, apply = native.capture, native.apply
        function native.capture(list, buffer)
            assert(list.owner and #list.owner == #list.values)
            return capture(list.values, buffer)
        end
        function native.apply(list, ...)
            assert(list.owner and #list.owner == #list.values)
            return apply(list.values, ...)
        end
    end
    env.sks_void_setter={bind_animated_pose_batch=function() return native end}
    env.sdk={to_ptr=function(p) return p end}
    env.Vector3f,env.Quaternion={new=vector},{new=quat}
    env.debug={getinfo=function(fn)
        return {what=enabled and (fn==vector or fn==quat or fn==native.at) and "C" or "Lua"}
    end}
    local batch,hold
    env.require=function(key)
        if key=="WMPDependencyCompatibility.SksCompanion" then return {} end
        if key=="WMPDependencyCompatibility.SksAnimatedPoseBatch" then return batch end
        if key=="ShapeKeySystem_Core.I18n" then return {f=string.format} end
        if key=="ShapeKeySystem_Core.Names" then return {ARKIT52={}} end
        error(key)
    end
    batch=assert(load(mods[":WMPSKSCompatibility/WMPDependencyCompatibility.SksAnimatedPoseBatch"],"=helper","t",env))()
    -- Inject only the fixture's private backing store; the public getter is unmodified.
    local source=mods["ShapeKeySystem_Core.FaceHold"]
    local flag=source:find('"scalar"',1,true) and "scalar" or true
    if batch.measure_watched then assert(flag=="scalar") end
    local raw,n=source:gsub("local watched, pre = {}, {}","local watched, pre = {}, pre_fixture")
    assert(n==1)
    hold=assert(load(raw,"=hold","t",env))()
    env.FaceHold=hold
    local b=assert(load(mods["ShapeKeySystem_Core.BoneSignals"],"=signals","t",env))()
    local code=mods["ShapeKeySystem_Games.Wilds.Adapter"]:gsub("\r\n","\n")
    local body=assert(code:match("(local function bind_bones%(.-)\nfunction A.bind"))
    env.__wmp_scalar_pose=batch
    local joints,rules,keys,raw_of={},{},{},{}
    local watched={}
    for i=1,5 do
        local name="j"..i
        joints[name]={kind=i<4 and "rot" or "pos", axis={1,0,0}, neutral={0,0,0,0,0,0,1},bone=name}
        rules[i]={key=name,joint=name,lo=0,hi=25,gain=1}
        keys[i],raw_of[name],watched[name]=i,i,true
    end
    env.bones={calibration={joints=joints,rules=rules},raw_of=raw_of}
    local function address(obj) return obj.id end
    env.jbn=function(face,name) return {id=face.id*10+tonumber(name:sub(2)),get_address=address} end
    env.M_LPOS={call=function() return vector(0,0,0) end}
    env.M_LROT={call=function() return quat(1,0,0,0) end}
    local bind=assert(load(body.."\nreturn bind_bones","=bind","t",env))()
    local function snapshot(entry) return entry.pos,entry.rot,entry.scale end
    local function make(id)
        local face={id=id,get_address=address}
        local entry={phase="hold",joints={},pos={},rot={},scale={}}
        for i=1,5 do
            local name="j"..i
            entry.joints[i]={joint=env.jbn(face,name),name=name}
            entry.pos[i],entry.rot[i],entry.scale[i]=vector(0,0,0),quat(1,0,0,0),vector(1,1,1)
        end
        return {handle=bind(face,keys),entry=entry,id=id,buffers={{},{},{}}}
    end
    local function update(actor)
        assert(batch.hold(actor.entry,actor.id,env.pre_fixture,watched,1,snapshot,nil,1e-5,flag))
    end
    local function read(actor)
        local handler=actor.handle
        local values=b.evaluate(handler.calibration,handler.sample,nil,nil,actor.buffers)
        counts.read=counts.read+1
        return values.j1+values.j2+values.j3+values.j4+values.j5
    end
    local actors={}
    for i=1,12 do actors[i]=make(i) end
    local function advance()
        tick=tick+1
        local total=0
        for _,actor in ipairs(actors) do
            assert(batch.restore(actor.entry,false,false)~=false)
            update(actor)
            assert(batch.reapply(actor.entry))
            total=total+read(actor)
        end
        return total
    end
    for i=1,12 do advance() end
    assert(packed == (native.pack_joints and #actors or 0), "unexpected joint list processing")
    local blocks = expected_blocks or 4
    assert(counts.alloc == blocks * #actors, "unexpected number of pose buffers")
    local a=actors[1]
    local p,q,s=hold.pose(1,"j1")
    assert(getmetatable(p)==vc and getmetatable(q)==qc and getmetatable(s)==vc)
    assert(hold.pose(1,"j1")==p and select(2,a.handle.sample("j1"))==q)
    assert(select(1,a.handle.sample("j5"))==hold.pose(1,"j5"))
    local before=read(a)
    local px, sx=p.x,s.y
    q.x=0.75
    assert(read(a)~=before, "public mutation lost")
    advance()
    assert(q.x==0.75 and p.x==px and s.y==sx and p~=hold.pose(1,"j1"),"old public values mutated")
    local function wrap(module,key,validate)
        advance()
        local original=module[key]
        local seen=0
        module[key]=function(...)
            seen=seen+1
            if validate then validate(...) end
            return original(...)
        end
        read(a)
        assert(seen==5,key.." replacement ignored")
        module[key]=original
    end
    wrap(hold,"pose")
    wrap(a.handle,"sample")
    wrap(b,"measure",function(spec,p,q)
        if spec.kind=="pos" then assert(getmetatable(p)==vc) else assert(getmetatable(q)==qc) end
    end)
    advance()
    local cached=read(a)
    a.handle.flat={}
    for i=1,70 do a.handle.flat[i]=0 end
    assert(read(a)~=cached, "prefetched author data ignored")
    a.handle.flat=nil
    assert(read(a)==cached, "stale scalar data")
    local weak=setmetatable({}, {__mode="v"})
    do
        local other=make(72)
        weak[1]=other.handle
        update(other)
        read(other)
        hold.forget(72)
        assert(not hold.pose(72,"j2"))
    end
    collectgarbage()
    collectgarbage()
    assert(not weak[1],"retired binding leaked")
    for i=1,4 do advance() end
    return function(n)
        local total=0
        for k in pairs(counts) do counts[k]=0 end
        collectgarbage()
        collectgarbage("stop")
        local initial=collectgarbage("count")
        local start=os.clock()
        for i=1,n do total=total+advance() end
        local elapsed=os.clock()-start
        local bytes=math.floor((collectgarbage("count")-initial)*1024)
        collectgarbage("restart")
        assert(counts.read==n*12 and counts.at==n*60 and counts.apply==n*36 and counts.capture==n*12)
        assert(counts.alloc==0, "stable hold allocated new pose buffers")
        assert(packed == (native.pack_joints and #actors+1 or 0), "repeated joint list packing")
        return bytes,counts.vectors+counts.quats,total,math.floor(1000*elapsed+0.5)
    end
end
local base,scalar,stock=fixture(previous,true),fixture(raw,true,num_buffers),fixture(raw,false,num_buffers)
local oc,onc,ov=stock(60)
local bc,bnc,bv=base(60)
local ac,anc,av=scalar(60)
assert(ov==bv and ov==av and onc==bnc and bnc==60*180 and anc==0)
assert(ac<bc/5)
print("CHECK",bc,ac,oc,bnc,anc,onc,ov)
local function sample(pair,label,fn)
    local bytes,n,score,ms=fn(140)
    print("sample",pair,label,bytes,n,string.format("%.17g",score),ms)
    return score
end
for i=1,6 do
    if i%2==1 then assert(sample(i,"test4",base)==sample(i,"test5",scalar))
    else assert(sample(i,"test5",scalar)==sample(i,"test4",base)) end
end
