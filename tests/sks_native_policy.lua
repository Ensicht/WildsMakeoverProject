local root = arg[1] or "src/runtime"
table.insert(package.searchers, 1, function(name)
    local rel = name:match("^WildsMakeoverProject%.(.+)$")
    if rel then return assert(loadfile(root .. "/" .. rel:gsub("%.", "/") .. ".lua")) end
end)
local Policy = require("WildsMakeoverProject.ExpressionPolicy")
local Bridge = require("WildsMakeoverProject.Compatibility.Sks")
local Helper = dofile("tools/sks_compatibility/SksNativePolicy.lua")

local now, task, mode, recital, in_view = 1, false, "gameplay", nil, true
local origin_reads, position_reads, view_reads = 0, 0, 0
local ordinary = {kind="npc", id="ordinary", x=30}
local important = {kind="npc", id="important", x=30}
local support = {kind="npc", id="support", x=30}
local primary = {kind="player", primary=true}
local stranger = {}
local policy = Policy.new({
    settings={npc_expression_distance=20, npc_quest_expression_optimization=true, npc_expression_view_optimization=true},
    now=function() return now end,
    context=function() return mode, 0, 0 end,
    quest_state=function() return task end,
    priority_lookup=function(id)
        local priority = id=="important"
        return priority, priority, id=="support"
    end,
    quest_member=function(actor) return actor==support and actor.member==true end,
    classify=function(actor)
        return actor.kind, actor.kind=="npc" and actor, actor.id
    end,
    origin=function() origin_reads=origin_reads+1; return 0,0,0 end,
    position=function(actor) position_reads=position_reads+1; return actor.x,0,0 end,
    view={reset=function() end, allow=function() view_reads=view_reads+1; return in_view end},
    recital_target=function() return recital end,
})
assert(Bridge.install())
Bridge.set_npc_policy(policy)

assert(Helper.mode(primary)==nil and Helper.mode(stranger)==nil)
assert(not Bridge.allow_sks(ordinary), "legacy admission still owns its distance parking")
assert(Bridge.allow_native_sks_admission(ordinary), "native admission must retain a distant rig")
assert(Helper.mode(ordinary)=="pause" and view_reads==0, "distance runs before screen projection")
assert(Helper.mode(important)=="run")

local native_checks = 0
local function native_paused(rig)
    assert(rig == stranger)
    native_checks = native_checks + 1
    return true
end
assert(Helper.visible_paused("pause", native_paused, ordinary))
assert(not Helper.visible_paused("run", native_paused, ordinary))
assert(Helper.visible_paused(nil, native_paused, stranger) and native_checks==1)

ordinary.x, now, in_view = 5, 2, false
assert(Helper.mode(ordinary)=="pause" and view_reads==2)
now, in_view = 3, true
assert(Helper.mode(ordinary)=="run", "returning actor resumes without a fresh admission")

task, in_view = true, false
local checks, views = position_reads, view_reads
assert(Helper.mode(ordinary)=="stop", "quest policy wins even for a nearby actor")
assert(Helper.mode(important)=="run", "task priority bypasses WMP distance and screen")
assert(position_reads==checks and view_reads==views)
assert(Helper.mode(support)=="stop")
support.member=true
assert(Helper.mode(support)=="run", "an actual support member is a priority")

recital=ordinary
assert(Helper.mode(ordinary)=="run" and Helper.mode(important)=="stop")
recital=nil
mode="cinematic"
assert(Helper.mode(ordinary)==nil and Helper.mode(important)==nil)
mode, task="gameplay",false
policy:configure({disable_npc_sks=true},true)
Bridge.set_optimization_enabled(false)
assert(Helper.mode(ordinary)=="stop", "explicit policy remains independent of optional optimizations")
assert(Helper.mode(primary)==nil)
Bridge.set_optimization_enabled(true)
local revision, lists = 1, 0
Bridge.bind_faces(function() return revision end, function()
    lists = lists + 1
    return {ordinary, important, support}
end)
assert(Helper.wake() and not Helper.wake() and lists==0)
revision = 2
assert(not Helper.wake(), "multiple actor arrivals only schedule one scan")
local added = {}
Helper.append_faces(function(face, filter)
    if face==important then error("retired before native read") end
    assert(filter==true)
    added[#added+1] = face
end,true)
assert(#added==2 and added[1]==ordinary and added[2]==support)
assert(not Helper.wake() and lists==1, "steady scheduling never rereads the face list")
revision = 3
assert(Helper.wake(), "retiring a registered face wakes SKS on the existing schedule")
Bridge.uninstall()
assert(Helper.mode(ordinary)==nil)

print("SKS native selector passes role, distance/visibility, retained rig, task, recital, and native fallback")
