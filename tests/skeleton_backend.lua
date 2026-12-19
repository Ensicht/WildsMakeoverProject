local Backend = assert(loadfile("src/runtime/SkeletonBackend.lua"))()
local function environment(bs, ubs)
    return {WMPStaticSession={skeleton_installed=function(name)
        assert(name == "bonesystem" or name == "ubs")
        return name == "bonesystem" and bs or name == "ubs" and ubs
    end}}
end

for _, case in ipairs({
    {true,false,"bonesystem"}, {false,true,"ubs"}, {false,false,"none"},
    {true,true,false,"skeleton_backend_conflict"},
}) do
    local env = environment(case[1],case[2])
    local provider, reason = Backend.select(env)
    assert(provider == (case[3] or nil) and reason == case[4])
    local calls, initial = {}, {}
    local scope
    scope = setmetatable({require=function(name)
        local suffix = assert(name:match("^WildsMakeoverProject%.(.+)$"))
        if suffix == "SkeletonBackend" then return Backend end
        if suffix == "SkeletonHost" then return {} end
        if suffix == "OptionalSkeleton" then return assert(loadfile("src/runtime/OptionalSkeleton.lua","t",scope))() end
        assert(suffix == "BoneSystemClient" or suffix == "UbsClient", suffix)
        calls[#calls+1] = suffix
        return {new=function(found, settings)
            assert(found == env and settings == initial)
            return {detached_hair=suffix=="UbsClient", handles_lbs=suffix=="UbsClient"}
        end}
    end}, {__index=_G})
    local Client = assert(loadfile("src/runtime/SkeletonClient.lua","t",scope))()
    local instance = Client.new(env, initial)
    assert(instance.provider == (provider or "none"))
    local count = (provider == "bonesystem" or provider == "ubs") and 1 or 0
    assert(#calls == count)
    if provider == "bonesystem" then assert(calls[1] == "BoneSystemClient" and not instance.detached_hair)
    elseif provider == "ubs" then assert(calls[1] == "UbsClient" and instance.detached_hair and instance.handles_lbs)
    elseif reason then assert(instance:dependency_issue() == reason)
    else assert(instance.response.backend.available == false) end
end
assert(select(2,Backend.select({})) == "skeleton_detection_unavailable")

-- A missing binding is different from an installation with no optional skeleton.
do
    local calls = 0
    local visibility = {session_status=function() calls=calls+1;return "session_file_busy",32 end}
    local scope = setmetatable({require=function(name)
        if name=="WildsMakeoverProject.SkeletonBackend" then return Backend end
        if name=="WildsMakeoverProject.OptionalSkeleton" then
            return {new=function() return {response={backend={}}} end}
        end
        error(name)
    end},{__index=_G})
    local C=assert(loadfile("src/runtime/SkeletonClient.lua","t",scope))()
    local busy=C.new({wmp_visibility_predicate_v1=visibility})
    assert(busy.response.reason=="skeleton_detection_unavailable" and busy.response.backend.win32==32)
    assert(busy:dependency_issue()=="session_file_busy" and busy:dependency_issue()=="session_file_busy" and calls==1)
    local optional=environment(false,false)
    optional.wmp_visibility_predicate_v1=visibility
    assert(C.new(optional).provider=="none" and calls==1)
    assert(C.new({}):dependency_issue()=="skeleton_detection_unavailable")
end

local definitions = assert(loadfile("src/runtime/Extensions/Registry.lua"))()
local Manager = assert(loadfile("src/runtime/Extensions/Manager.lua","t",setmetatable({
    require=function(name)
        assert(name == "WildsMakeoverProject.Extensions.Registry")
        return definitions
    end,
},{__index=_G})))()
for _, provider in ipairs({"bonesystem","ubs","none"}) do
    local loaded, modules, closed = {}, {}, {}
    for _, definition in ipairs(definitions) do
        local key = definition.name
        modules[key] = {new=function()
            loaded[key] = true
            return {configure=function() return true end, start=function() return true end,
                close=function() closed[key]=true; return true end}
        end}
    end
    local manager = Manager.new({}, {skeleton={provider=provider},modules=modules})
    assert(manager:configure({},true))
    assert(loaded.avm_discovery and loaded.lifetimeguard and loaded.sks)
    assert((loaded.bonesystem == true) == (provider == "bonesystem"))
    assert((manager:snapshot().bonesystem ~= nil) == (provider == "bonesystem"))
    assert(manager:close())
    for key in pairs(loaded) do assert(closed[key]) end
end

-- The bundled standalone entry must not invoke the BS private VM for UBS,
-- missing prerequisites or a conflicting installation.
for _, case in ipairs({{true,false,1},{false,true,0},{false,false,0},{true,true,0}}) do
    local env, invoked = environment(case[1],case[2]), 0
    env._G = env
    env.loadfile = function(path)
        if path:match("/SkeletonBackend.lua$") then return function() return Backend end end
        error("unexpected script " .. tostring(path))
    end
    env.WMPStaticSession.bindings = {bonesystem_lookup_bootstrap = function() invoked = invoked + 1 end}
    setmetatable(env,{__index=_G})
    assert(loadfile("src/runtime/BoneSystemLookupEntry.lua","t",env))()
    assert(invoked == case[3])
end
print("PASS unified backend selection, exclusive client loading and BS lookup startup isolation")
