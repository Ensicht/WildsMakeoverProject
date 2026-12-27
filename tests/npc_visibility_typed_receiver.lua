-- Run in the source tree. Test the transaction boundaries without a game process.
local f=assert(io.open("src/runtime/NpcVisibilityNative.lua","rb"))
local text=f:read("*a"); f:close()
local function read(methods, count, fault, budget, cap)
    local Adapter,limit=assert(load((text:gsub("return Native%s*$","return Adapter, LIMIT"))))()
    local seen,tc={},0
    local A=setmetatable({defs={},method_owners={},arrays={},sdk={is_managed_object=function(a)return a and not a.dead end},shared={identity=function(o)return o end}}, Adapter)
    local tx={calls=4096-budget,components={}}
    local function object(name,parent)
        local v={class=name}
        local td={is_a=function(_,n) tc=tc+1 return n==name or parent and n==parent end}
        v.get_type_definition=function(o)return td end
        return v
    end
    local root=object('via.GameObject')
    local arr=object('via.Component[]','System.Array')
    local elements={}
    for i=1,count do elements[i]=object('via.Component') end
    local function method(k,n,fn)
        A.defs[n]=n
        local m={call=function(self,v,i)seen[#seen+1]=k..(i or '');return fn(v,i)end}
        A.method_owners[m]=n
        return m
    end
    A.components=method('C','via.GameObject',function()return arr end)
    A.go_valid=method('G','via.GameObject',function()return fault~='root' end)
    A.length=method('N','System.Array',function()return count end)
    A.arrays['via.Component[]']=method('I','via.Component[]',function(t,i)
        if i==1 then
            if fault=='null' then return nil end
            if fault=='class' then return object('via.GameObject')end
            if fault=='lost_array' then arr.dead=true end
        end
        return elements[i+1]
    end)
    A.comp_valid=method('V','via.Component',function(v)
        if v==elements[2] and fault=='lost_object' then v.dead=true end
        return v~=elements[2] or fault~='invalid'
    end)
    A.comp_go=method('R','via.Component',function(v)
        return fault=='other' and v==elements[2] and object('via.GameObject') or root
    end)
    if not methods then
        -- The same objects can be read through another compatible method owner.
        for _,v in pairs(elements) do
            local o=v.get_type_definition()
            local f=o.is_a
            o.is_a=function(t,n) return n=='alternate' or f(t,n) end
        end
        A.method_owners[A.comp_go]='alternate'
        local o=arr.get_type_definition()
        local f=o.is_a
        o.is_a=function(t,n)return n=='otherArray' or f(t,n)end
        A.method_owners[A.arrays['via.Component[]']]='otherArray'
    end
    local ok,values=pcall(A._components,A,tx,root,cap)
    if ok then
        assert(values.count==count and values.object==root and tx.components[root]==values)
        for i=1,count do assert(values[i]==elements[i]) end
        local c=tx.calls
        assert(A:_components(tx,root,cap)==values and c==tx.calls)
    else assert(not tx.components[root]) end
    return ok,table.concat(seen,','),tx.calls,tc
end
local tests=0
for _,n in ipairs({0,1,2,4,7,31,32,33,80,128,129}) do
 for _,kind in ipairs({'ok','root','null','class','lost_array','lost_object','other','invalid'})do
  for _,remaining in ipairs({1,3,4,5,6,8,10,13,15,64,128,4096}) do
   local cap=n>=80 and 128 or 32
   local a,b,c,d=read(false,n,kind,remaining,cap)
   local x,y,z,w=read(true,n,kind,remaining,cap)
   assert(a==x and b==y and c==z)
   local safe=kind=='ok' or (kind~='root' and n<2) or (kind=='lost_array' and n==2)
   assert(x==(safe and n<=cap and remaining>=3+3*n))
   if x and n>0 then assert(w<d) end
   tests=tests+1
  end
 end
end
print("component scope, order, ownership and budget OK", tests)
