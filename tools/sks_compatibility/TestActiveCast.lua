-- The actual patched Lua functions, with mock managed objects. Never load game or file data.
local function signature(path)
    local file=assert(io.open(path,"rb"))
    local source=file:read("a")
    file:close()
    return assert(source:match("(function A%.is_part%(.-)\nfunction A%.eye_joints%("))
end
local first,current=signature(arg[1]),signature(arg[2])
local function boot(block)
    local fields = setmetatable({}, {__mode="k"})
    local stats={full=0}
    local function address(o) return fields[o].id end
    local function call(o,key)
        if key=="get_Child" then return fields[o].child end
        if key=="get_Next" then return fields[o].next end
        if key=="get_GameObject" then return o end
        assert(key=="getComponent(System.Type)" or key=="get_BlendShapeChannelNum")
    end
    local function object(id,name)
        local x=assert(io.open(arg[0],"rb"))
        x:close()
        debug.setmetatable(x,{__index={call=call,get_address=address}})
        fields[x]={id=id,name=name}
        return x
    end
    local rigs={}
    local function add(i)
        local root=object(i,"root")
        fields[root].child=object(10000+i,"ch03_"..i)
        rigs[i]={primary=false,parent=root}
        return root
    end
    local function direct(x,key,id)
        return address(x)==id and address(fields[x].child)==key[1] and #key==1
    end
    local a={}
    local env=setmetatable({A=a,npc_roots=setmetatable({}, {__mode="k"}),npc_face_name=function()return false end,
        go_name=function(x)stats.full=stats.full+1;return fields[x].name end,mesh_of=function()end,
        sdk={to_ptr=address,typeof=function()return "mesh"end},REManagedObject={call=call,get_address=address},
        debug={getinfo=function()return{what="C"}end},sks_void_setter={bind_direct_signature=function()return direct end}},
        {__index=_G})
    env._G=env
    local cache=assert(load(block.."\nreturn function()return sig_cache end","=active","t",env))()
    return a,rigs,add,fields,stats,cache,env
end
local function grouped(block,size)
    local a,rigs,add,_,stats=boot(block)
    for k=1,size do add(k) end
    for round=1,84 do
        if a.__wmp_note_cast then a.__wmp_note_cast(rigs) end
        for i=1,size do assert(a.signature(rigs[i].parent)=="ch03_"..i) end
    end
    return stats.full
end
for _,size in ipairs({1,4,15,16,17,29,34,70,109}) do
    local old,new=grouped(first,size),grouped(current,size)
    assert(new==12*size and new<=old)
    if size<=16 then assert(old==new) else assert(new<old) end
end
-- The four special actor roots do not belong to C.rigs. They must still share
-- the original transient cache without flushing each other on every call.
do
    local a,rigs,add,objects,stats,cache,env=boot(current)
    local cast={}
    for i=1,34 do
        local root=add(i)
        if i<=29 then cast[i]=rigs[i] end
        if i>=31 then env.npc_roots[root]={face=10000+i} end
    end
    local warm=0
    for n=1,210 do
        if n%10==1 then
            a.__wmp_note_cast(cast)
            for i=1,29 do assert(a.signature(cast[i].parent)=="ch03_"..i) end
        end
        for i=31,34 do
            local parent=rigs[i].parent
            assert(a.signature(parent)=="face@"..(i+10000))
            if cache()[i].reuse>0 then warm=warm+1 end
        end
        a.signature(rigs[30].parent)
    end
    assert(warm==4*180,"non-cast slots continually evicted: "..warm)
    -- A stream of other roots must not make the table unbounded.
    for i=35,366 do a.signature(add(i)) end
    local count=0
    for id in pairs(cache())do count=count+1 end
    assert(count<=45)
    a.__wmp_note_cast(nil)
    assert(not cache()[1])
end
local a,rigs,add,fields,s,cache,env=boot(current)
for i=1,52 do add(i) end
a.__wmp_note_cast(rigs)
for i=1,52 do a.signature(rigs[i].parent) end
local old=rigs[1].parent
local child=fields[old].child
fields[child].name="ch03_changed"
for n=1,6 do assert(a.signature(old)=="ch03_1" and cache()[1].reuse==n) end
assert(a.signature(old)=="ch03_changed")
fields[child].name="ch03_new_slot"
fields[child].id=50001
assert(a.signature(old)=="ch03_new_slot")
-- Same addresses on a new instance must invalidate a promoted record.
local new=add(1)
fields[fields[new].child].name="ch03_replacement"
fields[fields[new].child].id=50001
assert(a.signature(new)=="ch03_replacement")
a.__wmp_note_cast(rigs)
env.npc_roots[new]={face=50001}
assert(a.signature(new)=="face@50001")
env.npc_roots[new]={face=1}
assert(a.signature(new)=="face@1")
env.npc_roots[new]=nil
assert(a.signature(new)=="ch03_replacement")
-- A removed actor can still be strongly referenced by the caller, without staying protected.
local held=rigs[12].parent
table.remove(rigs,12)
a.__wmp_note_cast(rigs)
for i=53,72 do a.signature(add(i)) end
assert(not cache()[12])
a.__wmp_note_cast(nil)
assert(not cache()[4])
local ref=setmetatable({}, {__mode="v"})
local function clear_batch()
    for i=1,80 do add(i) end
    a.__wmp_note_cast(rigs)
    for i=1,80 do ref[i]=rigs[i].parent;a.signature(ref[i]);rigs[i]=nil end
end
clear_batch()
collectgarbage("collect")
collectgarbage("collect")
assert(not next(ref),"previous actor still referenced")
a.signature(add(90))
local n=0
for k in pairs(cache())do n=n+1 end
assert(n<=16)
print("PASS: 9 cast sizes both sides; refresh at 6; replacement; managed address reuse; 80 weak roots retired")
