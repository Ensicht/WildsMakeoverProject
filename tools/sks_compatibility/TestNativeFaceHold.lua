-- Run with the exact official and transformed FaceHold Lua and its native bridge mock.
local first = ...
local supplied = type(first) == "table" and first
local directory = not supplied and assert(arg[1], "pass the transformed source directory")
local function read(path)
    local file = assert(io.open(path, "rb"))
    local value = file:read("*a")
    file:close()
    return value
end
local original = supplied and supplied.original or read(assert(arg[2], "pass the exact official FaceHold Lua"))
local transformed = supplied and supplied.transformed or read(directory .. "/ShapeKeySystem_Core.FaceHold.lua")
local batch_helper = supplied and supplied.helper or read(directory .. "/WMPDependencyCompatibility.SksAnimatedPoseBatch.lua")
local function vector(x, y, z) return {x=x,y=y,z=z} end
local function quat(w, x, y, z) return {w=w,x=x,y=y,z=z} end
local names = { "Position", "Rotation", "Scale" }
local function clone(row)
    return { vector(row[1].x,row[1].y,row[1].z),
             quat(row[2].w,row[2].x,row[2].y,row[2].z),
             vector(row[3].x,row[3].y,row[3].z) }
end
local function serialize(row)
    local p,q,s = table.unpack(row)
    return string.pack("<ffffffffff",p.x,p.y,p.z,q.x,q.y,q.z,q.w,s.x,s.y,s.z)
end
local function decoded(bytes, index)
    local px,py,pz,qx,qy,qz,qw,sx,sy,sz = string.unpack("<ffffffffff",bytes,index)
    return {vector(px,py,pz),quat(qw,qx,qy,qz),vector(sx,sy,sz)}
end

local function trial(source, fail_capture, neutral_start, rebuild, discard)
    local calls, resumed, line = {frames=0, read=0, write=0}, {}, {}
    local env = setmetatable({}, {__index=_G})
    env.Vector3f,env.Quaternion = {new=vector},{new=quat}
    env._G = env
    env.log = nil
    local neutral = {vector(0,0,0),quat(1,0,0,0),vector(1,1,1)}
    local function joint(id, initial)
        local j = {pose=clone(initial),base=clone(neutral),id=id}
        j.get_address = function(self) return self end
        return j
    end
    local function get_address(self) return self end
    local source_joint = joint(1, {vector(3,0,0),quat(1,.25,0,0),vector(1,2,1)})
    local second = joint(2, {vector(0,3,0),quat(1,0,.375,0),vector(2,1,1)})
    if neutral_start then source_joint.pose, second.pose = clone(neutral), clone(neutral) end
    local target_joint = joint(3, neutral)
    local target_extra = joint(4, neutral)
    local fresh_joint, fresh_extra = joint(5, neutral), joint(6, neutral)
    local lookup = {Jaw=target_joint, Brow=target_extra}
    local face = {get_address=get_address}
    local layer = {rate=1}
    function layer:call(method, value)
        if method == "get_BlendRate" then return self.rate end
        assert(method == "set_BlendRate(System.Single)")
        self.rate = value
    end
    local function named()
        return {{joint=source_joint,name="Jaw"},{joint=second,name="Brow"}}
    end
    local adapter = {expression_joints=named,face_layers=function() return {layer} end}
    local transform = {call=function(_, method, name)
        assert(method=="getJointByName(System.String)"); return lookup[name]
    end}
    local mesh = {call=function() return {call=function() return transform end} end,get_address=get_address}
    local rigs = {{face=face, targets={{mesh=mesh,name="body"}}}}
    local targets = {[face]=rigs[1].targets}
    local types = {}
    for field, label in ipairs(names) do
        types["get_Local"..label] = {call=function(_, obj)
            calls.read = calls.read + 1
            return clone(obj.pose)[field]
        end}
        types["set_Local"..label] = {call=function(_, obj, value)
            calls.write = calls.write + 1
            obj.pose[field] = value
        end}
        types["get_BaseLocal"..label] = {call=function(_, obj) return obj.base[field] end}
    end
    env.sdk = {to_ptr=function(value) return value end,find_type_definition=function()
        return {get_method=function(_, key) return types[key] end}
    end}
    local N = {validate=function() return true end,from_bytes=function(s) return s end,
        equal=function(a,b) return a==b end,
        near=function(a,b,epsilon)
            for i=1,#a,4 do
                if math.abs(string.unpack("<f",a,i)-string.unpack("<f",b,i)) > epsilon then return false end
            end
            return true
        end,
        at=function(data, i)
            local row = decoded(data,(i-1)*40+1)
            local p,q,s = table.unpack(row)
            return p.x,p.y,p.z,q.x,q.y,q.z,q.w,s.x,s.y,s.z
        end,
        capture=function(pointers)
            local rows={}
            for i, j in ipairs(pointers) do rows[i]=serialize(j.pose) end
            if fail_capture and calls.frames==11 then return nil end
            return table.concat(rows)
        end,
        apply=function(pointers, data)
            for i, j in ipairs(pointers) do j.pose=decoded(data,(i-1)*40+1) end
            return true
        end,
    }
    if supplied then
        -- Only these three stand-ins model verified native value constructors and reads.
        env.debug={getinfo=function(fn)
            return {what=(fn==vector or fn==quat or fn==N.at) and "C" or "Lua"}
        end}
    end
    if source ~= original then
        env.sks_void_setter = {bind_animated_pose_batch=function() return N end}
    end
    local batch, read_signals, sample
    env.require = function(name)
        if name == "ShapeKeySystem_Core.I18n" then return {f=string.format} end
        if name == "WMPDependencyCompatibility.SksCompanion" then return {} end
        assert(name=="WMPDependencyCompatibility.SksAnimatedPoseBatch",name)
        if not batch then batch=assert(load(batch_helper,"@native-helper","t",env))() end
        return batch
    end
    local hold = assert(load(source,"@pose-fixture","t",env))()
    hold.watch({"Jaw"})
    if supplied and supplied.readers then
        local get = env.require
        local cache = {["ShapeKeySystem_Core.FaceHold"]=hold}
        env.require=function(name)
            if not cache[name] then cache[name]=get(name) end
            return cache[name]
        end
        -- Use the same module instance as the producer, including its private
        -- scratch storage. A separate require() per module would hide mistakes.
        cache["WMPDependencyCompatibility.SksAnimatedPoseBatch"]=batch
        if batch then
            local original_read = batch.signal_pose
            function batch.signal_pose(holder, addr, name)
                local p, q, s = original_read(holder, addr, name)
                if p and q and s then calls.numeric=(calls.numeric or 0)+1 end
                return p, q, s
            end
        end
        local chosen = source == original and supplied.authored or supplied.readers
        read_signals=assert(load(chosen, "@read-signals", "t", env))()
        sample={addr=face,head=source_joint,list={}}
        for axis=1,3 do
            sample.list[#sample.list+1]={
                key=axis,j=source_joint,rest={0,0,0,1},
                sig={kind="rot",bone="Jaw",axis=axis,rest=.1,sign=1,full=90,deadzone=.01}
            }
            sample.list[#sample.list+1]={
                key=axis+3,j=second,rest={.01,.5,.3},
                chain={{name="Brow",joint=second},{name="Jaw",joint=source_joint}},
                sig={kind="pos",bone="Brow",axis=axis,rest=.1,sign=1,full=24,deadzone=0}
            }
        end
    end
    local retained, previous, scratch = {}, {}, {}
    local function measure(stage)
        if not read_signals or stage~="update" or calls.frames<7 then return end
        local function signal()
            read_signals.read(sample,scratch)
            for i=1,6 do line[#line+1]=string.pack("<d",scratch[i] or -99) end
        end
        if calls.frames==12 then read_signals.off=true;signal();read_signals.off=false end
        local old=hold.pose
        if calls.frames==14 then
            hold.pose=function(addr,name)
                if name=="Jaw" then return vector(.5,.2,.1),quat(.8,.4,.2,.1),vector(2,1,1) end
                return old(addr,name)
            end
        end
        signal()
        hold.pose=old
        -- A public caller can retain and mutate exposed vectors. A later
        -- internal read must observe that same value even after scratch reuse.
        if calls.frames==15 then
            local p=hold.pose(face,"Jaw")
            if p then local x=p.x; p.x=.125; signal(); p.x=x end
        end
        for i,row in ipairs(retained) do assert(serialize(row)==previous[i]) end
        local p,q,s=hold.pose(face,"Jaw")
        if p then
            local p2,q2,s2=hold.pose(face,"Jaw")
            assert(p2==p and q2==q and s2==s)
            retained[#retained+1]={p,q,s}
            previous[#previous+1]=serialize(retained[#retained])
        end
    end
    local function state(stage)
        measure(stage)
        line[#line+1] = stage..serialize(source_joint.pose)..serialize(second.pose)
            ..serialize(target_joint.pose)..serialize(target_extra.pose)
            ..serialize(fresh_joint.pose)..serialize(fresh_extra.pose)..string.pack("<f", layer.rate)
        for _, name in ipairs({"Jaw","Brow"}) do
            local p,q,s = hold.pose(face,name)
            if p then line[#line+1]=serialize({p,q,s}) end
        end
    end
    for i = 1, 20 do
        calls.frames = i
        hold.prepare()
        state("prepare")
        if i==8 then hold.watch({"Brow","Jaw"}) end
        local f = (layer.rate == 0 or (neutral_start and i <= 9)) and 0 or i/4
        source_joint.pose = {vector(f,0,0),quat(1,f/8,0,0),vector(1,1+f,1)}
        second.pose = {vector(0,f,0),quat(1,0,f/8,0),vector(1+f,1,1)}
        local retired
        if rebuild and i==13 then
            target_joint.pose = {vector(15,0,0),quat(1,0,0,0),vector(1,2,1)}
            retired = serialize(target_joint.pose)
            local next_transform = {call=function(_, name, joint_name)
                assert(name=="getJointByName(System.String)")
                return joint_name=="Jaw" and fresh_joint or fresh_extra
            end}
            local next_mesh = {call=function() return {call=function() return next_transform end} end,
                get_address=get_address}
            rigs[1].targets = {{mesh=next_mesh,name="new body"}}
            targets[face] = rigs[1].targets
        end
        hold.update(adapter,{face},targets)
        if retired then assert(serialize(target_joint.pose)==retired, "obsolete target was rewritten after rebuild") end
        state("update")
        source_joint.pose[1] = vector(100,0,0)
        target_joint.pose[3] = vector(2,2,2)
        hold.reapply()
        state("late")
    end
    if discard then
        local source_before, target_before = serialize(source_joint.pose),serialize(fresh_joint.pose)
        hold.forget(face)
        hold.prepare()
        hold.reapply()
        assert(serialize(source_joint.pose)==source_before and serialize(fresh_joint.pose)==target_before
            and hold.pose(face,"Jaw")==nil,"forget reused a discarded FaceHold entry")
    else
        hold.release()
    end
    state("release")
    assert(not hold.active() and layer.rate==1)
    return table.concat(line), calls
end

local a, before = trial(original)
local b, after = trial(transformed)
local recovered = trial(transformed, true)
assert(a==b, "native hold changed the original three-channel output or watched data")
assert(a==recovered, "fallback did not preserve the author state")
assert(after.read < before.read and after.write < before.write, "batch held no frames")
local c, verify_original = trial(original, false, true)
local d, verify_batched = trial(transformed, false, true)
assert(c==d, "neutral re-verification changed the restart or the joint state")
assert(verify_batched.read < verify_original.read, "neutral verification did not use the batch")
print("PASS three-channel neutral verify, later motion and recapture")
print("PASS three-channel restore, hold, reapply, late mutation, dynamic watch, target, release, capture failure")
print("LUA",before.read,before.write,after.read,after.write)

local e=trial(original,false,false,true)
local f=trial(transformed,false,false,true)
assert(e==f,"rebuilding the target changed the restore or reapply state")
local g=trial(original,false,false,true,true)
local h=trial(transformed,false,false,true,true)
assert(g==h,"retiring the rig touched its replacement or retained old watched data")
print("PASS target rebuild, consumed restore, exact forgot-rig ownership")
if supplied and supplied.readers then
    assert((after.numeric or 0)>60)
    print("PASS watched rot + scale chain, public pose, disabled channel and capture renewal", after.numeric)
end
