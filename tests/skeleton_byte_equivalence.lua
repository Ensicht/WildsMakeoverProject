-- Run with lua tests/skeleton_byte_equivalence.lua.
local resource = assert(loadfile("src/runtime/NpcNeckResource.lua"))()
local legs = assert(loadfile("src/runtime/NpcAdultLegResource.lua"))()
package.loaded["WildsMakeoverProject.NpcNeckResource"] = resource
local features = assert(loadfile("src/runtime/NpcSkeletonFeatures.lua"))()
local function reference(bytes)
    local h = 0xcbf29ce484222325
    for i = 1, #bytes do h = (h ~ bytes:byte(i)) * 0x100000001b3 end
    return string.format("%016x", h)
end
local test = ""
for n = 0, 513 do
    assert(resource.key(test)==reference(test))
    assert(features.key(test)==tostring(#test)..":"..reference(test))
    test = test .. string.char((193 * n + 49) & 255)
end
for _,bytes in ipairs({"", "\0", test, string.rep("\0",512)}) do
    assert(not legs.derive(bytes))
    assert(not legs.derive_wyverian(bytes))
    assert(not legs.derive_reach(bytes,{{demand=0.2},{demand=0.2}}))
end
print("unchanged resource key and malformed input handling OK")
