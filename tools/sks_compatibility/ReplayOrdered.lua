-- 封闭环境中模拟签名接口。节点记录来自待测脚本的实际函数体。
local source=assert(io.open(arg[1],'r'))
local block=source:read('a')
source:close()
local assertions=0
for _,mode in ipairs({'actor','child','both'}) do
    local counter=0
    local replies={}
    local root=io.stdout
    local old={reuse=0, key={31,42}}
    local saving={face=7}
    local owner_switch
    local function address(_)return 65 end
    local function lang(node,owner,list,nodes)
        assert(node==root and #list==0)
        counter=counter+1
        if owner then list[1],list[2]=owner.face,65 end
        list[#list+1],list[#list+2]=31,42
        if nodes then nodes[1],nodes[2]=31,42 end
        return 65, list
    end
    local env=setmetatable({__wmp_address=true,__wmp_call=true,__wmp_sig_read=lang,__wmp_addr=address,__wmp_walk_generation=1,
        SIG_FULL_EVERY=6,sig_cache={[65]=old},npc_roots={},sdk={to_ptr=function(x)return x end}}, {__index=_G})
    env._G=env
    local sys={}
    env.sks_void_setter=sys
    local function probe(obj,list,face)
        assert(obj==root)
        if face then
            assert(#list==0 and face==7)
            list[1],list[2],list[3],list[4]=7,65,31,42
        else error("no signature probe without a registered actor") end
        return owner_switch()
    end
    function sys.bind_child_signature()return probe end
    local function read()
        return assert(load(block,'ordered','t',env))()
    end
    local fn=read()
    local function run(owner,forced,node)
        local list={}
        env.npc_roots[root]=owner
        local was=counter
        local id,seen=fn(root,owner,list,node)
        assert(id==65 and seen==list and counter-was==(forced and 1 or 0))
        assert(table.concat(list,',')==(owner and "7,65,31,42" or "31,42"))
        assert(table.concat(old.key,',')=="31,42")
        if not owner and node then assert(node[1]==31 and node[2]==42) end
        assertions=assertions+1
    end
    local function both(forced)
        if mode~="child" then run(saving,forced) end
        if mode~="actor" then run(nil,true,{}) end
    end
    owner_switch=function()return 65 end
    both(false)
    owner_switch=function()return nil end
    both(true)
    owner_switch=function()error("failed")end
    both(true)
    owner_switch=function()env.__wmp_walk_generation=env.__wmp_walk_generation+1;return 65 end
    both(true)
    owner_switch=function()return 65 end
    local old_ptr=env.sdk.to_ptr
    env.sdk.to_ptr=function()end
    both(true)
    env.sdk.to_ptr=old_ptr
    if mode~='actor' then
        run(nil,true)
        old.reuse=6
        run(nil,true,{})
        old.reuse=5
        run(nil,true,{})
        env.sig_cache={}
        run(nil,true,{})
        env.sig_cache={[65]=old}
        owner_switch=function()env.sig_cache[65]=nil;return 65 end
        run(nil,true,{})
        env.sig_cache[65]=old
    end
    sys.bind_child_signature=function()return nil end
    fn=read()
    both(true)
    env.sks_void_setter=nil
    fn=read()
    both(true)
end
print('Invocation paths OK',assertions)
