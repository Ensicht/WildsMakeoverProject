local native = rawget(_G, "WMPStaticSession")
if native and type(native.uninstall_pending) == "function" and native.uninstall_pending() then return end
local backend = assert(loadfile("reframework/autorun/WildsMakeoverProject/SkeletonBackend.lua"))()
if backend.select(_G) ~= "bonesystem" then return end
-- 复用独立补丁的互斥标记，只在 BoneSystem 运行时使用已注册的入口。
local key = "__BoneSystemLookupFixStarted"
if rawget(_G, key) then return end
local bootstrap = native and native.bindings and native.bindings.bonesystem_lookup_bootstrap
if type(bootstrap) ~= "function" then
    log.error("[BoneSystemLookupFix] lookup_bridge_unavailable")
    return
end
rawset(_G, key, true)
local ok, err = pcall(bootstrap)
if not ok then log.error("[BoneSystemLookupFix] " .. tostring(err)) end
