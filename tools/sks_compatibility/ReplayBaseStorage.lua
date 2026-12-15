local prior, proposed = ...
local function make(src)
    local f=assert(load("local C,Sculpt=...\n"..src.."\nreturn refresh_base","=base read","t"))
    return function(C,Sculpt) return f(C,Sculpt) end
end
local function read(v)
    if v==nil then return "*" end
    if type(v)=="number" then return string.pack(math.type(v)=="integer"and "<i8"or "<d",v)..math.type(v)end
    return tostring(v)
end
local function bytes(base)
    if not base then return "-"end
    local a={}
    for k=1,#base do a[k]=read(base[k]) end
    return "v"..table.concat(a,"|")
end
local function inputs(seed,t,w)
    local a,b,c={}, {}, (seed//11)%3==0
    for k=1,t do
        local j=(k*11+7*seed)%32
        a[k]=w and {value=w, index=k}
            or {index=k, value=j<6 and 0 or j<11 and -0.0 or j<21 and 0.0 or j<23 and -0.92 or j<24 and -7 or j<25 and 1.2 or j<26 and 0/0 or j<28 and -math.huge or j<30 and math.huge or k}
        if c then b[k]=seed+k end
        if (seed+k)%5==2 then a[k]=false end
    end
    return {name="part"..seed,count=t,base_keys=a,base=c and b or nil}
end
local function test(gen)
    local S={version=10};local C={preview=true}
    local f=gen(C,S)
    local data={}
    local calls,hidden,fault,depth=0,0,0,0
    local function check(t,no,depth)
        local a=t.base
        local status,v=pcall(f,t)
        data[#data+1]=table.concat({no,depth,tostring(status),tostring(a~=nil and rawequal(a,t.base)),read(t.base_ver),bytes(t.base),bytes(a)},":")
        if status then assert(v==nil)else assert(tostring(v):match("failed_on_purpose"))end
    end
    local guards={}
    function S.base_value(key,name,preview)
        assert(preview==C.preview)
        calls=calls+1
        if depth==0 and hidden~=0 and key.index==hidden then
            depth=1
            check(inputs(calls%512,7,1),calls,depth)
            depth=0
        end
        if depth==0 and fault~=0 and key.index==fault then
            error("failed_on_purpose")
        end
        return key.value
    end
    for i=1,4096 do
        local count=(i*19)%116
        local t=inputs(i,count, i%6==0 and -0.2 or i%7==0 and 0.0 or i%9==0 and 0 or nil)
        C.preview=i%5==0
        hidden=i%3==0 and 4 or 0
        fault=i%8==0 and 9 or 0
        S.version=S.version+1
        check(t,i,0)
        if t.base then
            if i%32==19 then guards[#guards+1]={t=t,proof=bytes(t.base)}end
        end
    end
    for _,u in ipairs(guards)do assert(u.proof==bytes(u.t.base))end
    return data,calls
end

local reference=make(prior)
local candidate=make(proposed)
local a,b=test(reference)
local d,e=test(candidate)
assert(b==e and #d==#a)
for i=1,#d do assert(a[i]==d[i],"different base or write at "..i)end
-- An old table handed out by the author may still be visible to another reader.
-- Even if its values become all zero, it is ineligible for reuse.
local S={version=4,base_value=function(k)return k.v end}
local f=candidate({},S)
local old={99,88,77}
local row={base=old,count=2,base_keys={false,false}}
f(row)
assert(not row.base and old[1]==0 and old[2]==0 and old[3]==77)
f{count=100,base_keys={}}
f{count=5,base_keys={}}
row.base_keys[2]={v=0.5}
f(row)
assert(row.base and row.base[2]==0.5 and #row.base==2 and row.base~=old and old[2]==0)
local observer=setmetatable({},{__mode="v"})
do
    local r={count=2,base_keys={{v=0},{v=-0.0}},name={}}
    observer[1]=r;observer[2]=r.base_keys;observer[3]=r.name
    f(r)
    assert(r.base==nil)
end
collectgarbage("collect")
collectgarbage("collect")
assert(not next(observer))
print(#d)
