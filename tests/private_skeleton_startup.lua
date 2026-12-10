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

-- Keep the actual private startup/Host/Bridge, replacing only the asynchronous
-- bone worker so this regression exercises command delivery and receipt identity.
local files, calls, phase = {}, 0, "queued"
env.json = {
    load_file=function(path) return files[path] end,
    dump_file=function(path, value) files[path]=value; return true end,
}
local Bridge = assert(env.loadfile("reframework/autorun/WildsMakeoverProject/SkeletonBridge.lua"))()
local bridge = Bridge.start(env)
local request = {npc_id="NPC102_00_001",root="250516bc50",input="24cc5a7740",
    outfit="ch03_034_0012",revision=1}
local function receipt(value)
    local result = {}
    for _, key in ipairs({"npc_id","root","input","outfit","revision","variant_only"}) do result[key]=value[key] end
    result.status, result.reason, result.path = phase, phase, "WMPSkeleton/test.fbxskel"
    return result
end
env.WMPSkeleton.npc_reload = function(value)
    calls=calls+1
    assert(value~=request and value.npc_id==request.npc_id and value.extra==nil)
    return true, phase, receipt(value)
end
env.WMPSkeleton.npc_reload_status = function(value)
    calls=calls+1
    local result=receipt(value)
    if phase=="stale" then result.input="previous-input"; result.status="ready" end
    return phase~="failed" and phase~="superseded", phase, result
end
local modules = {}
local main = setmetatable({}, {__index=_G})
main._G = main
main.require = function(name)
    if modules[name] then return modules[name] end
    local path="src/runtime/" .. assert(name:match("^WildsMakeoverProject%.(.+)$")):gsub("%.","/") .. ".lua"
    local value=assert(native_loadfile(path,"t",main))()
    modules[name]=value
    return value
end
local stale_id = false
local transport = {json=env.json,package={loadlib=function()
    return function()
        bridge:dispatch()
        if stale_id then files[Bridge.RESPONSE].id="previous-command" end
    end
end}}
local Client=assert(native_loadfile("src/runtime/BoneSystemClient.lua","t",main))()
local client=Client.new(transport)
request.extra={unserialized_owner=true}
local response=assert(client:request("npc_reload",request))
assert(response.ok and response.npc_reload.status=="queued" and response.npc_reload.input==request.input)
assert(response.npc_reload.extra==nil and calls==1)
local count=calls
assert(bridge:dispatch(files[Bridge.COMMAND]) and calls==count,"duplicate command reran bone worker")
for _, status in ipairs({"bone_pending","restore_pending","ready","native_restored","native_unmodified"}) do
    phase=status
    response=assert(client:request("npc_reload_status",request))
    assert(response.ok and response.npc_reload.status==status and response.npc_reload.revision==request.revision)
end
for _, status in ipairs({"failed","superseded"}) do
    phase=status
    response=assert(client:request("npc_reload_status",request))
    assert(not response.ok and response.npc_reload.status==status and response.npc_reload.root==request.root)
end
phase="stale"
response=assert(client:request("npc_reload_status",request))
assert(not response.ok and response.reason=="npc_reload_receipt_mismatch" and response.npc_reload==nil,
    "old input receipt completed the new request")
stale_id=true
local missing, reason=client:request("npc_reload_status",request)
assert(missing==nil and reason:find("skeleton_response_missing",1,true),"old command response accepted")
stale_id=false
print("PASS private NPC reload delivery, state receipts, failures and stale request rejection")

-- UBS uses the same Host contract in-process; it must not bypass receipt checks.
modules["WildsMakeoverProject.Config.FileStorage"]={}
modules["WildsMakeoverProject.UbsSkeleton"]={}
modules["WildsMakeoverProject.ReplacementRules"]={}
modules["WildsMakeoverProject.SkeletonBridge"]=Bridge
local UbsClient=assert(native_loadfile("src/runtime/UbsClient.lua","t",main))()
local ubs=UbsClient.new({})
ubs.host, ubs.api=bridge.host,{snapshot=function() return {provider="ubs"} end}
phase="ready"
response=assert(ubs:request("npc_reload",request))
assert(response.ok and response.npc_reload.input==request.input and response.npc_reload.status=="ready")
phase="stale"
response=assert(ubs:request("npc_reload_status",request))
assert(not response.ok and response.reason=="npc_reload_receipt_mismatch")

local absent={WMPStaticSession={skeleton_installed=function() return false end}}
for _, missing_client in ipairs({Client.new(absent),UbsClient.new(absent)}) do
    for _, operation in ipairs({"npc_reload","npc_reload_status"}) do
        response=assert(missing_client:request(operation,request))
        assert(response.ok and response.npc_reload.status=="native_unmodified"
            and response.npc_reload.revision==request.revision and response.npc_reload.outfit==request.outfit)
    end
end
request.variant_only = true
phase = "variant_pending"
for _, available in ipairs({client,ubs}) do
    response=assert(available:request("npc_reload",request))
    assert(response.ok and response.npc_reload.variant_only and response.npc_reload.status==phase)
    response=assert(available:request("npc_reload_status",request))
    assert(response.ok and response.npc_reload.variant_only)
end
assert(Client.new(absent):request("npc_reload",request)==nil)
print("PASS UBS shared reload identity and missing optional backend completion")
