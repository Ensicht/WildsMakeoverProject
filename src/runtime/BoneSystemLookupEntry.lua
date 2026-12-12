local native = rawget(_G, "WMPStaticSession")
if native and type(native.uninstall_pending) == "function" and native.uninstall_pending() then return end
local backend = assert(loadfile("reframework/autorun/WildsMakeoverProject/SkeletonBackend.lua"))()
if backend.select(_G) ~= "bonesystem" then return end
return assert(loadfile("reframework/autorun/WildsMakeoverProject/Compatibility/BoneSystemLookupEntry.lua"))()
