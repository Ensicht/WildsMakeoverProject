-- Exercise the transformed actor-only helper. The shared utility remains owned by SKS.
local original, fragment = ...
local U = assert(load(original, "Util.lua", "t"))()
local env = setmetatable({U=U}, {__index=_G})
local local_read = assert(load(fragment .. "\nreturn __wmp_actor_signature", "ActorInstances.lua", "t", env))()
local count = 0
local function check(value)
    local before = U.signature(value)
    assert(local_read(value) == before)
    count = count + 1
end
math.randomseed(713314)
local function make(depth)
    local r = math.random(14)
    if r <= 3 then return (math.random() - .5) * 10^math.random(-18, 17) end
    if r <= 6 then return r%2 == 0 end
    if r <= 11 and depth < 4 then
        local t = {}
        for i=1,math.random(1,7) do
            local k = math.random(1,10)
            if i%3 == 0 then k = tostring(k)
            elseif i%3 == 1 then k = ("m%d,|="):format(k) end
            t[k] = make(depth+1)
        end
        return t
    end
    return string.char(0,r,80,229,166,134) .. "{}"
end
for i=1,8000 do check(make(0)) end
for _,v in ipairs({0.0,-0.0,1,1/0,-1/0,0/0,true,false,"",{},
                   {[1]="c",["1"]="d",["0"]=0,[-1]=1},{[false]=true},
                   setmetatable({ex=9},{__pairs=function()return next,{one=1,two=2}end})}) do
    check(v)
end
check(nil)
local instance = {profile="test", binding={x=0}, bindings={{uri="root"}}, eyes={}}
for i=1,1200 do
    instance.binding.x = i
    instance.eyes[1] = i%4 == 0 and "open" or nil
    instance.bindings[1].uri = tostring(i%7)
    instance.extra = i%5 == 0 and {[false]=true} or nil
    check(instance)
end
local shared = U.signature
U.signature = function() return "replaced" end
check(instance)
U.signature = shared
check(instance)
print(count)
