-- REF 按实例取 .call 等成员时可能临时创建闭包。只复用公开的类方法，
-- 每次仍传入本次对象。没有对应类接口的宿主与脚本代理按原方式调用。
local function managed_method(name)
    if not debug or not debug.getinfo then return end
    local ok, fn = pcall(function()
        -- 骨架服务的私有环境通过 __index 继承同一 Lua 状态下的 REF 接口。
        local api = REManagedObject
        if type(api) ~= "table" then return end
        local method = api[name]
        if type(method) == "function" and debug.getinfo(method, "S").what == "C" then
            return method
        end
    end)
    if ok then return fn end
end

local invoke = managed_method("call")
local address = managed_method("get_address")
local definition = managed_method("get_type_definition")
local function object_type(object)
    if definition and type(object) == "userdata" then return definition(object) end
    return object:get_type_definition()
end
local function managed_read(object, ...)
    if invoke and type(object) == "userdata" then return invoke(object, ...) end
    return object:call(...)
end
local function identity(object)
    if not object then return object end
    if address and type(object) == "userdata" then return math.tointeger(address(object)) end
    return math.tointeger(object:get_address())
end
-- 仅在调用方已知对象是托管实例时使用。值类型和方法描述符沿用自己的接口。
local function object_address(object)
    if address and type(object) == "userdata" then return address(object) end
    return object:get_address()
end
return {call=managed_read, object_type=object_type, address=object_address,
    read_byte=managed_method("read_byte"), write_byte=managed_method("write_byte"),
    identity=identity, has_address=address ~= nil}
