-- Exercise the transformed module directly. No game files or object pointers needed.
local stream=assert(io.open(arg[1],"rb"))
local text=stream:read("a")
stream:close()
local prefix=text:match("(local function __wmp_owner_mesh%(.-)local __wmp_ordered_probe")
local extra=text:match("(local __wmp_live_methods.-)function A%.signature%(")
assert(prefix and extra,"owner code missing")
local function instance(missing,broken)
    local keymap=setmetatable({},{__mode="k"})
    local trace={}
    local function note(msg)
        trace[#trace+1]=msg
    end
    local function dispatch(obj,name)
        local row=assert(keymap[obj])
        note(tostring(row.id)..name)
        return row[name]
    end
    local function point(o)
        note("at"..keymap[o].id)
        return keymap[o].id
    end
    local function object(name)
        local o=assert(io.open(arg[0],"rb"));o:close()
        debug.setmetatable(o,{__index={call=dispatch,get_address=point}})
        keymap[o]={id=name};return o
    end
    local function method(_,key)
        if missing and missing==key then return end
        return {call=function(_,o,...)
            if broken==key then error("temporarily unavailable")end
            return dispatch(o,key,...)
        end}
    end
    local env=setmetatable({
        __wmp_call=dispatch,__wmp_address=point,__wmp_link=dispatch,__wmp_addr=point,
        mesh_path=function(o)
            local res=dispatch(o,"getMesh")
            return res and dispatch(res,"get_ResourcePath")
        end,
        sdk={find_type_definition=function()return {get_method=method}end,typeof=function()return "render"end}
    },{__index=_G})
    local pair=assert(load(prefix..extra.."\nreturn {old=__wmp_owner_parts,cur=__wmp_live_parts,cache=__wmp_live_rows}","=read","t",env))()
    local nodes,mesh,res,objects={},{},{},{}
    local function add(i)
        local x=object(i)
        local game=object(100+i)
        local m,r=object(200+i),object(300+i)
        keymap[x].get_GameObject=game
        keymap[game]["getComponent(System.Type)"]=m
        keymap[m].get_BlendShapeChannelNum=i%3
        keymap[m].getMesh=r
        keymap[r].get_ResourcePath="model-"..i
        nodes[i],mesh[i],res[i],objects[i]=x,m,r,game
    end
    for i=1,20 do add(i) end
    for i=1,10 do
        keymap[nodes[i]].get_Child=nodes[2*i]
        keymap[nodes[2*i]].get_Next=nodes[2*i+1]
    end
    local function run(fn,owner)
        local results={"preserve"};trace={}
        local advanced=fn(nodes[1],owner,results)
        return table.concat(results,"|"),table.concat(trace,","),advanced
    end
    local owner={face=8}
    for i=1,360 do
        local old,steps=run(pair.old,owner)
        local new,seen,active=run(pair.cur,owner)
        assert(old==new and ((missing or broken) or seen==steps))
        assert(active==not(missing or broken))
        local id=1+(i*7)%20
        local r=keymap[res[id]]
        r.get_ResourcePath=i%5==0 and ""or "model-"..tostring(i)
        keymap[mesh[id]].get_BlendShapeChannelNum=i%4
        keymap[mesh[id]].id=5000+i
        keymap[nodes[1]].get_Child=i%9==0 and nodes[4] or nodes[2]
        keymap[objects[id]]["getComponent(System.Type)"]=i%6~=0 and mesh[id]or nil
        owner.face=1+i%20
        if i%29==0 then owner={face=8} end
    end
    owner=nil;collectgarbage("collect")
    assert(next(pair.cache)==nil)
end
instance()
for _,k in ipairs({"get_Child","get_Next","get_GameObject","getComponent(System.Type)","get_BlendShapeChannelNum"})do
    instance(k);instance(nil,k)
end
print("PASS 3960 owner snapshots, change and fallback, call order and release")
