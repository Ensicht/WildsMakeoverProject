-- One run uses the original detector, one the proposal. Actual Lua signature bodies.
local ref,cur=...
local function trial(block,mode)
    local count,hits,declines=0,0,0
    local fields,roots={},{}
    local a={}
    local fn
    local function obj(addr,name)
        local u=assert(io.open(arg[0],'rb'));u:close()
        debug.setmetatable(u,{__index=function(_,k)if k=='call'then return fn end end})
        fields[u]={id=addr,name=name}
        return u
    end
    local function addr(u)return fields[u].id end
    local names={}
    local function lookup(u)
        local name=fields[u].name; names[#names+1]=name
        return name
    end
    fn=function(u,method)
        local row=fields[u]
        if method=="get_Child"then return row.child end
        if method=="get_Next"then return row.next end
        if method=="get_GameObject"then return u end
        assert(method=="getComponent(System.Type)"or method=="get_BlendShapeChannelNum")
    end
    local function root(k)
        local t=obj(8000+k,"Root"..k)
        local row={root=t}
        for j=1,7 do
            local c=obj(9*k+j,"ch03_"..j)
            row[j]=c
            fields[c].child=obj(9000+k*10+j,"Inner")
        end
        row[8]=obj(50000+k,"Player_Face")
        roots[k]=row
    end
    local function chain(row,n)
        fields[row.root].child=n>0 and row[1]or nil
        for j=1,n do fields[row[j]].next=j<n and row[j+1]or nil end
    end
    for k=1,23 do root(k);chain(roots[k],8)end
    local env=setmetatable({A=a,npc_roots={},npc_face_name=function()return false end,
        go_name=lookup,mesh_of=function()end,
        sdk={to_ptr=addr,typeof=function()return "mesh"end},
        REManagedObject={call=fn,get_address=addr},debug={getinfo=function()return{what="C"}end},
        sks_void_setter={}}, {__index=_G})
    env._G=env
    local fail,seen,cross,drop,inner,swapped
    local function direct(u,list,id)
        count=count+1
        assert(id==addr(u))
        local i=1
        local kid=fields[u].child
        local ok=true
        while kid do
            if list[i]~=addr(kid)then ok=false;break end
            kid=fields[kid].next
            i=i+1
        end
        if fail then error("getter unavailable")end
        if cross and not inner then inner=true; a.signature(roots[20].root);inner=nil end
        if drop then return nil end
        if ok and #list==i-1 then hits=hits+1;return true end
        declines=declines+1
    end
    if mode~="none"then env.sks_void_setter.bind_direct_signature=function()
        if mode=="missing"then error("missing") end
        return direct
    end end
    local getcache=assert(load(block.."\nreturn function()return sig_cache end","@fixture","t",env))()
    local result={}
    local original=a.is_part
    for n=1,2500 do
        local row=roots[1+math.floor(n/102)%17]
        local j=n%102
        if j==22 or j==38 then
            row[2],row[4]=row[4],row[2];chain(row,8)
        elseif j==65 then chain(row,0)
        elseif j==83 then chain(row,7)
        elseif j==93 then chain(row,8) end
        if j==27 or j==70 then fields[row[5]].name="ch03_"..n end
        if j==91 then fields[row[7]].child=roots[21][2] end
        fail=j%13==3;drop=j%15==8;cross=mode=="reenter" and j%19==15
        if mode=="reenter" and cross then a.signature(roots[20].root) end
        env.sdk.to_ptr=j%31==17 and type or addr
        a.is_part=j%28==5 and function(k)return original(k)end or original
        if j>=40 and j<=63 then env.npc_roots[row.root]={face=addr(row[3])}else env.npc_roots[row.root]=nil end
        names={}
        local sig=a.signature(row.root)
        local cache=getcache()
        local e=cache[addr(row.root)]
        assert(e and e.reuse<=6)
        result[#result+1]=table.concat({sig,tostring(e.reuse),table.concat(e.key,","),table.concat(names,":")},"\t")
    end
    return result,count,hits,declines
end
for _,k in ipairs{"ok","none","missing","reenter"}do
    local x=trial(ref,k);local y,n,h,d=trial(cur,k)
    for i=1,#x do assert(x[i]==y[i],k.."/"..i..":"..x[i].."/"..y[i])end
    if k=="ok" or k=="reenter"then assert(n>1 and h>1 and d>0)else assert(n==0)end
    print(k,#x,n,h,d)
end
