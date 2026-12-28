local root = arg[1] or "src/runtime"
table.insert(package.searchers, 1, function(name)
    local rel = name:match("^WildsMakeoverProject%.(.+)$")
    if rel then return assert(loadfile(root .. "/" .. rel:gsub("%.", "/") .. ".lua")) end
end)
local Policy = require("WildsMakeoverProject.ExpressionPolicy")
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
local function mode_for(face)
    return policy:native_sks_mode(face,true)
end

assert(mode_for(primary)==nil and mode_for(stranger)==nil)
assert(mode_for(ordinary)=="pause" and view_reads==0, "distance runs before screen projection")
assert(mode_for(important)=="run")

ordinary.x, now, in_view = 5, 2, false
assert(mode_for(ordinary)=="pause" and view_reads==2)
now, in_view = 3, true
assert(mode_for(ordinary)=="run", "returning actor resumes without a fresh admission")

task, in_view = true, false
local checks, views = position_reads, view_reads
assert(mode_for(ordinary)=="stop", "quest policy wins even for a nearby actor")
assert(mode_for(important)=="run", "task priority bypasses WMP distance and screen")
assert(position_reads==checks and view_reads==views)
assert(mode_for(support)=="stop")
support.member=true
assert(mode_for(support)=="run", "an actual support member is a priority")

recital=ordinary
assert(mode_for(ordinary)=="cinematic" and mode_for(important)=="stop")
assert(mode_for(primary)==nil and mode_for(stranger)==nil)
policy:configure({disable_npc_sks=true},true)
assert(mode_for(ordinary)=="stop", "a shot cannot enable a prohibited subject")
recital=important
assert(mode_for(important)=="cinematic" and mode_for(ordinary)=="stop")
recital=nil
mode="cinematic"
assert(mode_for(ordinary)==nil and mode_for(important)==nil)
mode, task="gameplay",false
policy:configure({disable_npc_sks=true},true)
assert(mode_for(ordinary)=="stop" and not mode_for(primary))
print("PASS native selector: role, visibility, distance, task, recital and unassigned actors")
