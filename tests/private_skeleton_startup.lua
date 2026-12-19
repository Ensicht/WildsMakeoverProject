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
local transport = {json=env.json,WMPStaticSession={bindings={wmp_bonesystem_bootstrap=function()
    bridge:dispatch()
    if stale_id then files[Bridge.RESPONSE].id="previous-command" end
end}}}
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

-- Exercise both sides of the new transport without making the JSON assets writable.
do
    local old_json,old_session=env.json,env.WMPStaticSession
    local cache, pending, reply={},nil,nil
    local function forbidden() error("unexpected disk handshake") end
    local count=0
    env.json={dump_file=forbidden,load_file=forbidden,
        dump_string=function(value)
            count=count+1
            local key=tostring(count)
            cache[key]=value
            return key
        end,
        load_string=function(key) return cache[key] end}
    env.WMPStaticSession={
        skeleton_command=function() return pending end,
        skeleton_response=function(raw) assert(not reply);reply=raw;return true end,
    }
    local function exchange(raw)
        pending,reply=raw,nil
        if count==1 then
            local cmd, send=Bridge.read_command(env)
            bridge:dispatch(cmd,send)
        else
            bridge:dispatch()
        end
        pending=nil
        return reply
    end
    local session={bindings={wmp_bonesystem_bootstrap=forbidden,wmp_bonesystem_exchange=exchange}}
    local c=Client.new({json=env.json,WMPStaticSession=session})
    phase="queued"
    local old_calls=calls
    local first=assert(c:request("npc_reload",request))
    assert(first.npc_reload.status=="queued" and c.transport=="memory" and calls==old_calls+1)
    assert(cache[exchange("1")].id==first.id and calls==old_calls+1)
    phase="ready"
    local next_reply=assert(c:request("npc_reload_status",request))
    assert(next_reply.id~=first.id and next_reply.npc_reload.status=="ready")
    phase="stale"
    local bad=assert(c:request("npc_reload_status",request))
    assert(not bad.ok and bad.reason=="npc_reload_receipt_mismatch")
    env.json,env.WMPStaticSession=old_json,old_session
end
print("PASS embedded bootstrap and private command exchange without disk IO")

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

-- 同一回执经 CBS 文件桥和 UBS 进程内入口，实际使用同一份 Host 协议。
-- 远处演员可在外观就绪后等原生动作恢复，队列不应把它视作失败。
for _, available in ipairs({client,ubs}) do
    for _, status in ipairs({"queued","bone_pending","restore_pending","variant_pending",
            "ready","native_restored","native_unmodified","motion_deferred"}) do
        phase=status
        response=assert(available:request("npc_reload_status",request))
        assert(response.ok and response.npc_reload.status==status
            and response.npc_reload.revision==request.revision, tostring(response.reason))
    end
    phase="bad_status"
    response=assert(available:request("npc_reload_status",request))
    assert(not response.ok and response.reason=="npc_reload_receipt_invalid" and not response.npc_reload)
end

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


-- The UBS setup lives in the main Lua heap, where one coordinated collection
-- may sweep its quarantined old actor and original skeleton references.
local function upvalue(callback, name)
    for index = 1, math.huge do
        local found, value = debug.getupvalue(callback, index)
        if found == name then return value, index end
        assert(found, "missing lifecycle state: " .. name)
    end
end

local cold_ubs = UbsClient.new({})
assert(not cold_ubs:has_scene_references() and cold_ubs:retire_loading_scene())
assert(cold_ubs.api == nil and cold_ubs.scope == nil, "retirement unexpectedly started UBS")
assert(client.retire_loading_scene == nil, "private VM has a main collector route")

ubs.scope = env
local runtime = env.WMPSkeleton
local transition = upvalue(runtime.retire_loading_scene, "scene_transition")
local native_loading = false
local loading_reads = 0
env.sdk.find_type_definition = function(name)
    if name ~= "app.GameFlowManager" then return end
    return {get_method=function() return {call=function()
        loading_reads = loading_reads + 1
        return native_loading
    end} end}
end
env.sdk.get_managed_singleton = function(name)
    if name == "app.GameFlowManager" then return {} end
end

local weak = setmetatable({}, {__mode="v"})
do
    local actor, gui, original = {}, {}, {}
    local registered = upvalue(runtime.has_scene_references, "registered")
    registered.old_actor = {character=actor}
    local _, gui_slot = upvalue(runtime.has_scene_references, "normal_runtime_gui_manager")
    debug.setupvalue(runtime.has_scene_references, gui_slot, gui)
    local api = upvalue(runtime.retire_loading_scene, "API")
    local originals = upvalue(api.has_npc_reload_originals, "originals")
    originals.old_actor = {backend={bone={holder=original}}}
    weak.actor, weak.gui, weak.original = actor, gui, original
end

assert(ubs:has_scene_references() and not ubs:retire_loading_scene() and loading_reads == 0)
assert(transition.mark_start("test_scene_loading", false))
assert(ubs:has_scene_references() and not ubs:retire_loading_scene() and loading_reads == 0,
    "native load-before marker released references before UpdateMotion")
native_loading = true
assert(transition.update())
collectgarbage("collect")
assert(weak.actor and weak.gui and weak.original, "quarantine did not hold previous wrappers")
native_loading = false
assert(not ubs:retire_loading_scene(), "quarantine released outside Loading")
native_loading = true
assert(ubs:retire_loading_scene() and not ubs:has_scene_references())
assert(runtime.is_scene_transition_active(), "retirement prematurely resumed skeleton work")
collectgarbage("collect")
assert(not weak.actor and not weak.gui and not weak.original, "old phase retained wrappers")
assert(ubs:retire_loading_scene() and runtime.performance.scene_loading_quarantine_releases == 1,
    "loading retirement was not idempotent")
local _, context_slot = upvalue(transition.update, "read_scene_context_key")
debug.setupvalue(transition.update, context_slot, function() return "test_destination" end)
assert(transition.mark_end("test_scene_loaded"))
native_loading = false
assert(not transition.update() and not runtime.is_scene_transition_active())
assert(runtime.performance.scene_transition_resumes == 1)
assert(runtime.performance.scene_quarantine_releases == 1, "stable resume repeated retirement")
print("PASS UBS scene quarantine waits for Loading, releases old actors and baselines once, and resumes separately")

-- 游戏允许快速移动不设置通用 Loading。只有该次移动的原生窗口才可释放旧骨架。
do
    local registered=upvalue(runtime.has_scene_references,"registered")
    registered.previous={character={}}
    assert(transition.mark_start("app.mcFastTravel.setupLoadingEvent",true))
    assert(not ubs:retire_loading_scene("fast_travel"))
    assert(transition.update())
    assert(not ubs:retire_loading_scene())
    assert(ubs:retire_loading_scene("fast_travel") and runtime.is_scene_transition_active())
    assert(not transition.mark_end("app.PlayerManager.evSceneLoadEnd_FastTravel()"))
    assert(not ubs:retire_loading_scene("fast_travel"))
    assert(transition.mark_end("app.CameraManager.onSceneLoadFadeIn",true))
    assert(not transition.update() and not runtime.is_scene_transition_active())
    assert(runtime.performance.scene_loading_quarantine_releases==2)
end
