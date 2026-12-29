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


-- Camera scratch is per view. Verify loss/recovery, yaw, facing and warm steady-state.
do
    local View=assert(loadfile("src/runtime/ExpressionView.lua"))()
    local matrix={[0]={x=1,y=0,w=0},[1]={x=0,y=1,w=0},[2]={x=0,y=0,w=1},[3]={x=0,y=0,w=0}}
    local bad,px,ex,sign=false,9,0,-1
    local function camera()
        if bad then error("camera retired") end
        return matrix,ex,0,0
    end
    local function head()return px,0,3 end
    local function normal()return 0,0,sign end
    local v,other=View.new(camera,head,normal),View.new(camera,head,normal)
    local actor={}
    assert(v:allow(actor,"a",0))
    assert(not v:allow(actor,"a",0.125))
    assert(other:allow(actor,"a",0.125))
    matrix[2].w,matrix[0].w=0,1
    assert(v:allow(actor,"a",0.25))
    assert(v.stats.camera_turns==1 and other.stats.camera_turns==0)
    assert(v:allow(actor,"a",0.31))
    bad=true
    assert(v:allow(actor,"a",0.35) and v.last_frustum==nil)
    bad=false;px=0;matrix[0].w,matrix[2].w=0,1
    sign=1
    assert(v:allow(actor,"a",0.55))
    assert(not v:allow(actor,"a",0.81))
    ex=0/0
    assert(v:allow(actor,"a",1.0))
    matrix[2].w=math.huge
    assert(v:allow(actor,"a",1.2)and v.last_frustum==nil)
    v:reset()
    matrix[2].w,sign,ex=1,-1,0
    for i=1,2048 do assert(v:allow(actor,"b",i*0.125)) end
    assert(other.last_frustum.nz==1)
    print("PASS expression camera transition, invalid input, no stale facing or cross-view state")
end

-- Check a head crossing the camera plane at a distance, then a true close-up.
do
    local View = assert(loadfile("src/runtime/ExpressionView.lua"))()
    for _,scale in ipairs({0.125, 1, 4}) do
        local matrix = {[0]={x=scale,y=0,w=0}, [1]={x=0,y=2*scale,w=0},
                        [2]={x=0,y=0,w=scale}, [3]={x=0,y=0,w=0}}
        for _,pos in ipairs({{9,0},{-9,0},{0,9},{0,-9}}) do
            local x,y,z = pos[1],pos[2],2
            local v = View.new(function() return matrix end, function() return x,y,z end)
            local actor = {}
            assert(v:allow(actor,"p",0))
            for i,depth in ipairs({2,0.45,0.2,0,-0.2,-0.45,-2,-0.25,0,0.4,2}) do
                z = depth
                assert(not v:allow(actor,"p",i*0.125), "off-screen head resumed at "..depth)
            end
            x,y = 0.2,0.1
            for i,depth in ipairs({0,-0.25,0.25,3}) do
                z = depth
                assert(v:allow(actor,"p",2+i*0.125), "close-up must stay live")
            end
            assert(v.stats.pausing==1 and v.stats.resuming==1)
        end
    end
    print("PASS one pause and one resume for both sides, vertical pan and close-ups")
end
