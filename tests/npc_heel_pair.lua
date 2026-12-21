-- 用相同输入对照逐关节与批量入口。验证两脚同帧提交、重建和部分失败。
local root = "src/runtime/"
local sole = assert(loadfile(root.."NpcAdultSolePose.lua"))()
local ref = assert(loadfile(root.."NpcAdultSoleReference.lua"))().idle
local function q(x,y,z,w) return {x=x,y=y,z=z,w=w} end
local function copy(t) return q(t.x,t.y,t.z,t.w) end
local function packed(v) return string.pack("ffff",v.x,v.y,v.z,v.w) end
local function create(fast)
    local state={reads=0,submitted=0,getters=0,rotations={},mode="normal"}
    local transform={}
    local sides,by_name={},{}
    for i,side in ipairs({"L","R"})do
        local ankle={id=i,value=q(0,0,0,1)}
        local heel={id=2+i,parent=ankle,rest=q(.5,0,.5,.5)}
        function ankle:get_address()return self.id end
        sides[i]={ankle=ankle,heel=heel}
        by_name[side.."_Foot"]=ankle
        by_name["WMP_"..side.."_SoleHeel"]=heel
    end
    local function commit(heel,rotation)
        state.rotations[#state.rotations+1]=heel.id..packed(rotation)
    end
    local function get(obj,m,n)
        if m=="getJointByName(System.String)"then assert(obj==transform);return by_name[n]end
        if m=="get_Parent"then return obj.parent end
        if m=="get_BaseLocalRotation"then return copy(obj.rest)end
        assert(m=="get_Rotation")
        state.getters=state.getters+1
        return copy(obj.value)
    end
    local env={Quaternion={new=function(w,x,y,z)return q(x,y,z,w)end}}
    local module=assert(loadfile(root.."NpcAdultSoleBinding.lua","t",setmetatable(env,{__index=_G})))()
    local sdk={to_ptr=function(i)return i end,find_type_definition=function(name)
        assert(name=="via.Joint")
        return {get_method=function(_,m)
            assert(m=="set_LocalRotation(via.Quaternion)")
            return {call=function(_,heel,v)commit(heel,v)end}
        end}
    end}
    local function check(restoring,shoe)
        if not restoring and state.mode=="stale"then return false,"rebind"end
        if shoe then
            state.missing=shoe.heel.id
            return state.mode~="invalid-right"
        end
        return true
    end
    local api={}
    function api.read_bind(source,spec,input,owner)
        assert(source[1]==sides[1].ankle and source[2]==sides[2].ankle and spec=="RR"and owner==transform and #input==2)
        if fast=="no_reader"then return false end
        if fast=="throws"then error("missing support")end
        source[0]=11
        return true
    end
    function api.read(source,spec,input)
        assert(spec=="RR"and source[0]==11)
        state.reads=state.reads+1
        if state.mode=="rejected"then return false,"type",2 end
        if state.mode=="invalid-right"then return false,"invoke",2 end
        if state.mode=="invalid-left"then return false,"nonfinite",1 end
        for i=1,2 do
            local v=source[i].value
            input[i].x,input[i].y,input[i].z,input[i].w=v.x,v.y,v.z,v.w
        end
        return true
    end
    function api.rotate_bind(out,owner)
        assert(out[1]==sides[1].heel and out[2]==sides[2].heel and owner==transform)
        if fast=="no_writer"then return end
        return function(target,values)
            assert(target==out)
            if state.mode=="fallback"then return false,"preflight"end
            state.submitted=state.submitted+1
            commit(target[1],values[1])
            if state.mode=="partial"then return false,"partial",1 end
            commit(target[2],values[2])
            return true
        end
    end
    state.tick,state.reset=module.new(sdk,get,transform,check,sole,ref,fast and api or nil)
    state.sides=sides
    return state
end
local ordinary,batch=create(false),create(true)
for i=1,1000 do
    for k=1,2 do
        local a=math.sin(i*.009+k*.74)
        local v=q(math.sin(a)*.6,math.sin(a)*.8,0,math.cos(a))
        ordinary.sides[k].ankle.value=v
        batch.sides[k].ankle.value=copy(v)
    end
    assert(batch.tick()=="applied"and ordinary.tick()=="applied")
    for j=i*2-1,i*2 do assert(batch.rotations[j]==ordinary.rotations[j]) end
end
assert(ordinary.getters==2000 and batch.getters==0 and batch.submitted==1000 and batch.reads==1000)
for _,mode in ipairs({"no_reader","no_writer","throws"})do
    local st=create(mode)
    assert(st.tick()=="applied"and st.getters==2 and st.reads==0 and #st.rotations==2)
end
local s=create(true)
s.mode="stale"
assert(s.tick()=="rebind"and s.reads==0)
s.mode="invalid-right"
assert(s.tick()=="rebind"and s.missing==4 and #s.rotations==0)
s.mode="invalid-left"
assert(s.tick()=="pending"and s.missing==3 and #s.rotations==0)
s.mode="rejected"
assert(s.tick()=="applied"and s.getters==2 and #s.rotations==2)
s.mode="fallback"
assert(s.tick()=="applied"and #s.rotations==4)
s.mode="partial"
assert(not pcall(s.tick)and #s.rotations==5)
s.mode="normal"
s.reset()
assert(#s.rotations==7 and s.rotations[6]==3 .. packed(s.sides[1].heel.rest))
print("PASS 1,000 bilateral poses, per-instance inputs, missing capability and interrupted writes")
