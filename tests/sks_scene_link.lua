table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Bridge = require("WildsMakeoverProject.Compatibility.Sks")
local Manager = require("WildsMakeoverProject.Extensions.Manager")
local Settings = require("WildsMakeoverProject.PerformanceSettings")
local Schema = require("WildsMakeoverProject.Config.Schema")
local Values = require("WildsMakeoverProject.Config.Values")
local function normalize(raw)
    return assert(Schema.normalize(raw, {normalize=function() return {} end}))
end
local base = normalize({compatibility={lifetimeguard_enabled=false,bonesystem_optimization_enabled=true},
    performance={npc_expression_distance=15,disable_npc_sks=false},general={language="en"}})
assert(not base.compatibility.lifetimeguard_enabled and base.performance.npc_expression_distance==15)
local old="sks_optimization_enabled"
for _, v in ipairs({true,false,"nonsense",{}}) do
    local seed = Values.copy(base)
    seed.compatibility[old] = v
    local a = normalize(seed)
    assert(not a.compatibility[old] and Values.same(a,base) and Values.same(normalize(a),base))
end
assert(not Settings.compatibility({bonesystem_optimization_enabled="no"}))

-- A stale registered callback cannot modify objects of a later script state.
local next_ready, first, last, rows
local subscribed, closed = 0, 0
local function write(s) rows=s;return true end
local api = {}
local env = {WMPStaticSession={bindings={wmp_sks_publish_face_owners=write}}}
local opts = {
    coordinate_sks_loading=true, expression_policy={
        native_sks_mode=function(_,face) return face and "run" end, game_context=function() end},
    sks_face_revision=function() return 2 end, sks_faces=function() return {42} end,
}
local function ok() return true end
local hold = {active=ok,capturing=ok}
local lifetime = {begin=ok,state=ok,drain=ok,cancel=ok}
function api.subscribe_scene(owner, callbacks)
    subscribed, last = subscribed+1, callbacks
    return {
        close=function() closed=closed+1;callbacks.closed() end,
        status=function() return {actors=true,expression=true,receivers=true,lifetime=true} end,
        hold=hold, lifetime=lifetime,
    }
end
local c = Bridge.new(env,opts)
assert(c:start() and c:start() and c:snapshot().status=="waiting_sks_normal")
assert(#env.ShapeKeySystemAPI_pending==1 and not Bridge.scene_lifetime())
next_ready=env.ShapeKeySystemAPI_pending[1]
env.ShapeKeySystemAPI_pending=nil
env.ShapeKeySystemAPI=api
next_ready(api)
next_ready(api)
assert(subscribed==1 and c:snapshot().status=="working" and c:snapshot().control=="read_only")
assert(Bridge.scene_lifetime()==lifetime and Bridge.scene_face_hold()==hold)
first=last
assert(first.expression(57)=="run" and first.revision()==2 and first.faces()[1]==42)
first.receivers(21,{[51]=true,[70]=true})
assert(#rows==32)
first.receivers(21,{[64]=true})
assert(rows==string.pack("<I8I8",21,64))
first.receivers(21)
assert(#rows==0)
first.receivers(110,{[301]=true})
assert(c:configure({enabled=false}) and closed==1 and #rows==0 and not Bridge.scene_lifetime())
assert(c:configure({enabled=true}) and subscribed==2)
assert(not first.expression(51) and not first.faces())
first.receivers(51,{[999]=true})
assert(#rows==0)
env.ShapeKeySystemAPI=nil
last.closed()
assert(not Bridge.scene_lifetime() and #env.ShapeKeySystemAPI_pending==1)
env.ShapeKeySystemAPI=api
env.ShapeKeySystemAPI_pending[1](api)
assert(subscribed==3 and c:snapshot().status=="working")
assert(c:close() and not Bridge.scene_face_hold() and closed==2)
assert(not last.expression(57))
-- An unavailable stock gate disables only the ownership publication.
local bare=Bridge.new({ShapeKeySystemAPI=api},opts)
assert(bare:start() and bare:snapshot().status=="sks_partial" and not last.receivers and last.expression(7)=="run")
assert(bare:close())
for _, stub in ipairs({{}, {subscribe_scene=function() error("unavailable") end}, {subscribe_scene=function() return {} end}}) do
    local other=Bridge.new({ShapeKeySystemAPI=stub},opts)
    assert(other:start() and other:snapshot().status=="sks_not_connected")
    assert(not Bridge.scene_lifetime() and other:close())
end
env.ShapeKeySystemAPI=nil
env.ShapeKeySystemAPI_pending={}
local unused=Bridge.new(env,opts)
assert(unused:start() and #env.ShapeKeySystemAPI_pending==1)
assert(unused:close() and #env.ShapeKeySystemAPI_pending==0)
print("PASS scene subscription, two loading orders, teardown, receiver generations and legacy settings")
