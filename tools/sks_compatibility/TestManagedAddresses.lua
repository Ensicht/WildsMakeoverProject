-- The public function accepts the current object on each call. The helper must
-- not retain any face/mesh and must leave tables or unavailable APIs alone.
local function helper(path)
    local file=assert(io.open(path,"rb"))
    local body=file:read("*a")
    file:close()
    local block=assert(body:match("local helper = %[%[(.-)%]%]"))
    return block.."\nreturn __wmp_read_object_address"
end
local source=helper(arg[1])
local checked=0
local function scenario(kind)
    local typed,fallback,calls=0,0,0
    local library={}
    local function read(o)
        typed=typed+1
        assert(type(o)=="userdata")
        return o:seek()
    end
    if kind~='missing' then library.get_address=read end
    local env=setmetatable({REManagedObject=library,debug={getinfo=function(fn)
        calls=calls+1
        if kind=="unsupported" then error("no inspector") end
        return {what=(kind=="direct" and fn==read) and "C" or "Lua"}
    end}},{__index=_G})
    if kind=="limited" then env.debug=false end
    if kind=="absent" then env.REManagedObject=false end
    local resolve=assert(load(source,"address-test","t",env))()
    local function test(obj,n)
        assert(resolve(obj)==n)
        checked=checked+1
    end
    local x,y=assert(io.open(arg[1],"rb")),assert(io.open(arg[1],"rb"))
    local methods=assert(debug.getmetatable(x).__index)
    local prior=methods.get_address
    methods.get_address=function(o)fallback=fallback+1;return o:seek()end
    for f=1,128 do
        assert(x:seek("set",f)==f and y:seek("set",500-f)==500-f)
        test(x,f);test(y,500-f)
        test({get_address=function()return f+2 end},f+2)
        test(setmetatable({},{__index={get_address=function()return f+3 end}}),f+3)
        assert(not pcall(resolve,{get_address=function() error("retired") end}))
    end
    assert(calls<=1)
    assert(typed==(kind=="direct" and 256 or 0) and typed+fallback==256)
    methods.get_address=prior
    local weak=setmetatable({x,y},{__mode="v"})
    x:close();y:close()
    x,y=nil,nil
    collectgarbage("collect");collectgarbage("collect")
    assert(not next(weak))
end
for _,mode in ipairs({'direct','missing','limited','unsupported','absent','custom'})do scenario(mode)end
print("PASS current face and mesh",checked)
