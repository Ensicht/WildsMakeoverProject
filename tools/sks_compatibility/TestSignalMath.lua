-- Use the authored public API for binding and for each frame. No game object
-- escapes a run. Include the native flat buffer and loss of that fast path.
local original, candidate = ...
local function replay(source, count, held, flat, stress)
    local positions, rotations, scales, joints = {}, {}, {}, {}
    local good, live, reads, visits, phase, times = true, true, 0, 0, 0, 0
    local points = {Head=1}
    local function build(i)
        positions[i] = {x=.003*i, y=-.013*i, z=.0002*i}
        rotations[i] = {x=0, y=0, z=0, w=1}
        scales[i] = {x=1.05, y=.94, z=.96}
        local n = i == 1 and "Head" or "Eye"..i
        points[n] = i
        joints[i] = {id=i, name=n, get_address=function(self) return self.id end}
    end
    for i=1,5 do build(i) end
    local holder = {
        active=function() return held end,
        watch=function(list) assert(#list>0) end,
        pose=function(address, name)
            assert(address==101)
            visits=visits+1
            local i=points[name]
            if not good or not i or phase%11==8 and i==3 then return end
            return positions[i],rotations[i],live and scales[i] or nil
        end,
    }
    local adapter={}
    local function setup(name,fn)
        adapter["get_"..name]={call=function(_, j)
            reads=reads+1
            return fn(j)
        end}
    end
    local function q(j) return rotations[j.id] end
    local function p(j) return positions[j.id] end
    local function s(j) return scales[j.id] end
    for _,prefix in ipairs({"","Local","BaseLocal"}) do
        setup(prefix.."Position",p)
        setup(prefix.."Rotation",q)
        setup(prefix.."Scale",s)
    end
    setup("Name", function(j) return j.name end)
    setup("Parent", function(j) return joints[j.id-1] end)
    local env=setmetatable({},{__index=_G})
    env._G=env
    env.sdk={find_type_definition=function(t)
        assert(t=="via.Joint")
        return {get_method=function(_, name) return assert(adapter[name]) end}
    end}
    env.require=function(key)
        if key=="ShapeKeySystem_Core.FaceHold" then return holder end
        if key=="WMPDependencyCompatibility.SksAnimatedPoseBatch" then
            return {signal_pose=function(api,...)return api.pose(...) end}
        end
        return {}
    end
    if flat then
        env.sks_native={joint_read=function(ptrs, modes, cache)
            times=times+1
            if flat=="interrupted" and times==27 then return nil end
            local out=cache or {}
            for n,i in ipairs(ptrs) do
                local a=(n-1)*14
                local x,y,z,w=rotations[i].x,rotations[i].y,rotations[i].z,rotations[i].w
                out[a+4],out[a+5],out[a+6],out[a+7]=x,y,z,w
                out[a+8],out[a+9],out[a+10]=positions[i].x,positions[i].y,positions[i].z
                out[a+11],out[a+12],out[a+13],out[a+14]=x,y,z,w
            end
            return out
        end}
    end
    local R = assert(loadfile(source,"t",env))()
    local data,keys={},{}
    for i=1,count do
        local axis=({"x","y","z"})[1+((i-1)//2)%3]
        local row={bone="Eye"..(i%4+2),sign=i%5==0 and -1 or 1,deadzone=(i%4)*.03}
        if i%2==0 then row.axis,row.full_mm=axis,80 else row.rot_axis,row.full_deg=axis,125 end
        data["motion_"..i]=row
        keys[i]=R.BASE+i
    end
    local h=assert(R.bind({get_address=function()return 101 end},keys,assert(R.load(data)),function(_,name)return joints[points[name]] end))
    assert(#h.list==count)
    local values, history={},{}
    local function one(n)
        phase=n
        good, live = n%7~=0,n%5~=1
        for i=1,5 do
            local f=(n+i)*.137
            local a=rotations[i]
            a.x,a.y,a.z,a.w=.44*math.cos(f),.12*math.sin(f),.25*math.cos(f*.5), n%2==0 and -.813 or .813
            positions[i].x=math.sin(f)*.12
            scales[i].z=1+math.cos(f)*.22
        end
        R.read(h,values)
    end
    if stress then
        for n=1,20 do one(n) end
        collectgarbage("collect")
        collectgarbage("stop")
        local b=collectgarbage("count")
        for n=1,256 do one(n) end
        local bytes=4*(collectgarbage("count")-b)
        collectgarbage("restart")
        return bytes,reads,visits,times
    end
    for n=1,84 do
        if n==9 then for _,b in ipairs(h.list)do if b.sig.kind=="pos" then b.rest=nil end end end
        if n==22 then h.list[2].chain=nil end
        R.off=n==12
        one(n)
        for _,k in ipairs(keys) do history[#history+1]=string.pack("d",assert(values[k])) end
    end
    return table.concat(history), reads, visits, times
end
local total=0
for _,count in ipairs({6,19,42}) do
    for _,held in ipairs({true,false}) do
        for _,flat in ipairs({false,true,"interrupted"}) do
            local a,b,c,d=replay(original,count,held,flat)
            local x,y,z,w=replay(candidate,count,held,flat)
            assert(a==x and b==y and c==z and d==w)
            total=total+#x//8
        end
    end
end
for _,held in ipairs({true,false}) do
    local a,b,c,d=replay(original,42,held,false,true)
    local x,y,z,w=replay(candidate,42,held,false,true)
    assert(x<a and b==y and c==z and d==w)
    print("held",held,"bytes / call",a,x)
end
print("PASS",total,"exact signal outputs, identical method and fallback counts")
