-- Run with lua -E tests/expression_managed_calls.lua from the project root.
-- Model REF's class dispatch with two opaque userdata. Do not open or write files.
local dir="src/runtime/"
local native=assert(loadfile(dir.."ExpressionNative.lua"))()
local a,b=io.stdout,io.stderr
local count,fail=0,false
local seen={}
local class={}
function class.call(o,name,...)
    count=count+1
    assert(o==a or o==b)
    seen[count]={o,name,select("#",...),...}
    if fail then error("stale owner") end
    return o==b,name,select("#",...)
end
function class.get_address(o)
    if o==a then return 18 end
    if o==b then return 44 end
    error("unexpected receiver")
end
local c_methods={[class.call]=true,[class.get_address]=true}
local function fixture(api,private)
    local host=setmetatable({REManagedObject=api},{__index=_G})
    local env=private and setmetatable({},{__index=host}) or host
    env._G=env
    env.debug=setmetatable({getinfo=function(f,filter)
        if c_methods[f] then return {what="C"} end
        if type(f)=="number" then f=f+1 end
        local info=debug.getinfo(f,filter)
        return info
    end},{__index=debug})
    return assert(loadfile(dir.."ExpressionNative.lua","t",env))()
end
-- The embedded skeleton service inherits the REF classes from its host.
local inherited=fixture(class,true)
assert(inherited.identity(a)==18 and inherited.identity(b)==44)
local x=fixture(class)
assert(x.identity(a)==18 and x.identity(b)==44 and x.identity(nil)==nil)
local ok,name,n=x.managed_read(a,"getComponent",nil,19,nil)
assert(ok==false and name=="getComponent" and n==3)
assert(seen[1][1]==a and seen[1][3]==3 and seen[1][5]==19)
assert(x.managed_read(b,"get_Valid")==true)
fail=true
assert(not pcall(x.managed_read,b,"expired") and count==3)
fail=false
assert(x.managed_read(b,"get_Valid")==true and count==4)
local proxy={get_address=function()return 17 end,call=function(self,k,other)return self,k,other end}
local function check_proxy(m)
    local obj,name,v=m.managed_read(proxy,"test",38)
    assert(obj==proxy and name=="test" and v==38 and m.identity(proxy)==17)
end
check_proxy(native)
check_proxy(x)
check_proxy(fixture(false))
check_proxy(fixture({call=false}))
check_proxy(fixture(setmetatable({},{__index=function()error("missing")end})))
-- Unknown script wrappers must not be assumed to be REF C methods.
local custom=fixture({call=function()return true end})
assert(not pcall(custom.managed_read,a,"test"))
assert(count==4)
print("PASS expression dispatch preserves local object, false results, trailing nils, faults and fallback")
