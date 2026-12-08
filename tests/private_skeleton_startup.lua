-- Run from the repository root: lua54 tests/private_skeleton_startup.lua
-- BoneSystem's private VM has no autorun module search path.
package.path, package.cpath = "", ""
local native_loadfile = loadfile
local callbacks, hooks = {}, {}
local env = setmetatable({}, {__index=_G})
env._G = env
env.require = require
env.Vector3f = {new=function(x,y,z) return {x=x,y=y,z=z} end}
env.sdk = {
    find_type_definition=function() return nil end,
    typeof=function() return nil end,
    get_native_singleton=function() return nil end,
    get_managed_singleton=function() return nil end,
    hook=function(method) hooks[#hooks+1]=method end,
}
env.json = {load_file=function() return nil end, dump_file=function() return true end}
env.fs = {glob=function() return {} end,create_directory=function() end}
env.log = {info=function() end,error=function() end,warn=function() end}
env.re = setmetatable({}, {__index=function(_,name)
    return function(...)
        local callback=select(select("#",...),...)
        assert(type(callback)=="function", "callback missing: " .. name)
        callbacks[name]=callback
    end
end})
env.loadfile = function(path,mode,child)
    path = path:gsub("^reframework/autorun/WildsMakeoverProject/", "src/runtime/")
    return native_loadfile(path,mode,child or env)
end
local initialized = false
local backend = {initialize_skeleton=function() initialized=true end,
    fix_bone=function() end,load_data=function() end}
local script = assert(native_loadfile("src/runtime/Skeleton.lua", "t", env))
script(backend)
assert(initialized, "backend not initialized")
assert(rawget(env,"WMPSkeleton"), "private skeleton service not exposed")
assert(callbacks.on_application_entry, "private application callback not installed")
print("PASS full private Skeleton startup without autorun module search paths")
