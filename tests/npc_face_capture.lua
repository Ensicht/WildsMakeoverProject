local Sources=assert(loadfile("src/runtime/Remote/FaceSources.lua"))()
local donor={}
local host={fixed_face=function() return donor end}
local sources=assert(Sources.new(host,{"preset:17"},42))
local copy={}
local broken_capture=assert(load('return function() error("caught (...) exception",0) end',"@face_capture_callback.lua"))()
local face,reason,detail=sources:choose("npc/NPC102_00_001",true,broken_capture,true)
assert(not face and reason=="face_sources_pending" and detail.source=="preset:17")
assert(detail.error:find("caught (...) exception",1,true))
assert(detail.error:find("stack traceback:",1,true) and detail.error:find("face_capture_callback.lua",1,true),
    "face prebuild failure lost the native caller's Lua stack")
assert(#detail.error<=1024)
face,reason=sources:choose("npc/NPC102_00_001",true,function(_,value)
    assert(value==donor);return copy
end,true)
assert(face==copy and reason=="preset:17")
face,reason,detail=sources:choose("npc/NPC102_00_001",true,broken_capture,true)
assert(not face and reason=="face_sources_pending" and detail.source=="preset:17")
print("PASS face capture failure retains selected source, caller stack and retry behavior")
