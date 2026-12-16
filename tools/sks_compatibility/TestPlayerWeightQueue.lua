-- Compare real transformed Writer modules. All game primitives are local test doubles.
local function run(folder, kind)
    local env = setmetatable({}, {__index=_G})
    env._G = env
    local function read(name)
        return assert(loadfile(folder.."/"..name..".lua", "t", env))()
    end
    local committed, setters, attempts, policy_calls, channels = {}, 0, 0, 0, 0
    local function put(i,v)
        committed[#committed+1] = string.pack("<id", i, v)
    end
    local function native(mesh,idx,val,n)
        assert(mesh == 123 and n>0)
        attempts=attempts+1
        if kind=="native_error" then error("expired") end
        if kind=="native_reject" then return false end
        for i=1,n do put(idx[i],val[i]) end
        return true
    end
    env.debug={getinfo=function(f,mode)
        if f==native and kind~="custom_native" then return {what="C"} end
        return debug.getinfo(f,mode)
    end}
    local mesh={get_address=function()return 123 end}
    env.sdk={typeof=function(t)return t end, find_type_definition=function()
        return {get_method=function(_,name)
            if name:match("^setBlend") then return {call=function(_,m,i,v)
                assert(m==mesh)
                setters=setters+1
                put(i,v)
            end} end
            return {call=function()return 16 end}
        end}
    end}
    if kind~="no_native" then env.sks_native={write_weights=native} end
    local function admission()
        policy_calls=policy_calls+1
        if kind=="deny" or (kind=="late_deny" and policy_calls==4) then return false end
        return true
    end
    local bridge={schema="wmp.sks.compatibility.v1",allow_native_sks_admission=admission,allow_sks=admission}
    if kind~="legacy" then
        bridge.can_queue_player_weights=function(owner)
            return owner.face.kind=="player"
        end
    end
    if arg[3]=="npc" and kind=="npc" then
        bridge.can_queue_batch_weights=function(owner) return owner.face.kind=="npc" end
    end
    if kind~="standalone" then env.__WMP_SksCompatibility_v1=bridge end
    env.__WMP_SksMechanisms_v1={features={native_expression_policy={state=kind=="mismatch" and "original" or "matched"}}}
    local deps={}
    env.require=function(n)return assert(deps[n],n)end
    local C=read("WMPDependencyCompatibility.SksCompanion")
    deps["WMPDependencyCompatibility.SksCompanion"]=C
    deps["WMPDependencyCompatibility.SksWeightBuffers"]=read("WMPDependencyCompatibility.SksWeightBuffers")
    local W=read("ShapeKeySystem_Core.Writer")
    W.adapter={native_write=true}
    local target={ready=true,mesh=mesh,channels=5,count=5,idxs={4,1,0,2,3},slots={1,2,3,4,5},last={0,1,0,1,0},names={"a","b","c","d","e"}}
    local values={.121,-.32,.456,.54,.66}
    local face={kind=(kind=="npc" or kind=="late_deny") and "npc" or "player"}
    if kind~="unknown" then C.register({},face,kind=="primary",{target},kind=="named") end
    if kind=="strict" then W.adapter.strict_bounds=true;W.adapter.channel_writable=function(name,m,i)return i%2==0 end end
    if kind=="context" then W.adapter.write_context=function()return {} end end
    if kind=="channel_callback" then W.adapter.channel_writable=function()error("unexpected") end end
    if kind=="custom_policy" then local allow=C.allow_mesh;C.allow_mesh=function(m)return allow(m)end end
    if kind=="custom_rig" then local allow=C.allow_rig;C.allow_rig=function(o)return allow(o)end end
    if kind=="custom_writer" then local set=W.set_weight;W.set_weight=function(...)channels=channels+1;return set(...)end end
    if kind=="custom_flush" then local f=W.flush;W.flush=function(batch)return f(batch)end end
    if kind=="custom_begin" then local f=W.begin_batch;W.begin_batch=function(...)return f(...)end end
    if kind=="values_proxy" then values=setmetatable({},{__index=values}) end
    if kind=="last_proxy" then setmetatable(target.last,{}) end
    if kind=="names_proxy" then setmetatable(target.names,{}) end
    if kind=="adapter_proxy" then setmetatable(W.adapter,{}) end
    local fields={}
    for iteration=1,3 do
        if iteration==2 and kind=="handoff" then C.register({},{kind="npc"},false,{target},false) end
        if iteration==3 and kind=="handoff" then C.register({},face,false,{target},false) end
        local result,skipped
        if kind=="public" then
            local batch=W.begin_batch(mesh)
            for i=1,5 do assert(W.set_weight(mesh,i,values[i],target.names[i],batch)) end
            W.flush(batch);result,skipped=5,0
        else
            result,skipped=W.write_target(target,values,kind=="force",1e-7,
                kind=="mix" and {1,1,1,1,1} or nil,function(b,v)return b-v end)
        end
        fields[#fields+1]=string.pack("<iiddddd",result,skipped,table.unpack(target.last))
        if kind~="values_proxy" then values[1]=values[1]+.01 end
    end
    return table.concat(committed)..table.concat(fields)..string.pack("<iii",attempts,setters,channels),policy_calls
end
local fast={player=true,native_error=true,native_reject=true,handoff=true}
if arg[3]=="npc" then fast.npc=true end
local count=0
for name in ("player npc deny late_deny primary named standalone legacy no_native unknown mismatch custom_policy custom_rig custom_writer custom_flush custom_begin custom_native strict context channel_callback values_proxy last_proxy names_proxy adapter_proxy force mix native_reject native_error public handoff"):gmatch("%S+") do
    local a,n=run(assert(arg[1]),name)
    local b,m=run(assert(arg[2]),name)
    assert(a==b,name.." output")
    if fast[name] then assert(n>m,name.." did not batch")
    else assert(n==m,name.." policy changed "..n.." vs "..m) end
    count=count+1
end
print("PASS",count,"paths, 3 consecutive batches each")
