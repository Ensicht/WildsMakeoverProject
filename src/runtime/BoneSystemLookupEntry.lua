local backend = assert(loadfile("reframework/autorun/WildsMakeoverProject/SkeletonBackend.lua"))()
if backend.select(_G) ~= "bonesystem" then return end
return assert(loadfile("reframework/autorun/WildsMakeoverProject/Compatibility/BoneSystemLookupEntry.lua"))()
