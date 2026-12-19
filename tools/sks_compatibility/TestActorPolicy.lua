-- Run against the transformed Lua produced by replaying a built companion.
local directory = assert(arg[1], "pass the transformed-source directory")
local source_label = arg[2] or "transformed source"
local env = setmetatable({}, {__index=_G})
env._G = env

local counts, output, manual = {}, {}, {}
local function note(name) counts[name] = (counts[name] or 0) + 1 end
local function count(name) return counts[name] or 0 end
local values = {sample={override={name="override", value=0.75}}}
local deps = {
    ["ShapeKeySystem_Core.Scene"]={runtime_signature=function(parent) return parent.signature end},
    ["ShapeKeySystem_Core.Expression"]={
        read=function() note("read") end,
        compute=function(_, rig)
            note("compute")
            rig.W[1], rig.W[2] = 0.55 + count("compute") * 0.05, 0.8
        end,
    },
    ["ShapeKeySystem_Core.Guard"]={STABLE_FRAMES=1, SETTLE_FRAMES=3, mesh_ready=function() return true end,
        mesh_still_ready=function() note("stable");return true end},
    ["ShapeKeySystem_Core.Writer"]={
        write_target=function(_, weights, _, _, _, mix, skip)
            assert(mix == "sculpt-mix" and skip and skip[2])
            output = {weights[1], weights[2]}
            return 1, 0
        end,
        set_weight=function(_, index, weight)
            manual[index] = weight
            return true
        end,
    },
    ["ShapeKeySystem_Core.Sculpt"]={mix="sculpt-mix"},
    ["ShapeKeySystem_Core.Drivers"]={actor_values=values},
}

function env.require(name)
    if name == "WMPDependencyCompatibility.SksNativePolicy" then note("policy_require") end
    if deps[name] then return deps[name] end
    if name == "WMPDependencyCompatibility.SksCompanion" or name == "WMPDependencyCompatibility.SksView"
        or name == "WMPDependencyCompatibility.SksNativePolicy" then
        deps[name] = assert(loadfile(directory .. "/" .. name .. ".lua", "t", env))()
    elseif name == "WMPDependencyCompatibility.SksFaceOwners" then
        deps[name] = {note=function() end}
    else
        deps[name] = {}
    end
    return deps[name]
end

local bridge = {
    schema="wmp.sks.compatibility.v1",
    native_sks_mode=function(rig)
        note("policy")
        return rig.mode
    end,
    allow_sks=function()
        note("legacy_admission")
        return false
    end,
    allow_native_sks_admission=function()
        note("native_admission")
        return true
    end,
}
env.__WMP_SksCompatibility_v1 = bridge
local recorded = {state="original"}
env.__WMP_SksMechanisms_v1 = {features={native_expression_policy=recorded}}
local companion = env.require("WMPDependencyCompatibility.SksCompanion")
assert(not companion.allow_face({}) and not companion.allow_rig({}))
assert(count("legacy_admission") == 2 and count("native_admission") == 0)
recorded.state = "matched"
assert(companion.allow_face({}) and companion.allow_rig({}))
assert(count("legacy_admission") == 2 and count("native_admission") == 2)
bridge.allow_parked_sks = function()
    note("legacy_parked")
    return false
end
companion.park("additional", {{rig={}}})
recorded.state = "original"
assert(not companion.registration_changed("additional") and count("legacy_parked") == 1)
recorded.state = "matched"
assert(companion.registration_changed("additional") and count("native_admission") == 3)

local view = env.require("WMPDependencyCompatibility.SksView")
local actor = assert(loadfile(directory .. "/ShapeKeySystem_Core.ActorInstances.lua", "t", env))()
local scene_active = false
local adapter = {
    primary_scene_face=true, additional_faces=function() error("unexpected actor discovery") end,
    skip_empty_actors=true, rewrite_active_weights=true, instances_ready=function() return true, scene_active end,
    bind=function() note("bind"); return {} end,
}
actor.init(adapter)

local function upvalue(fn, name)
    for i = 1, math.huge do
        local key, value = debug.getupvalue(fn, i)
        assert(key, "transformed fixture no longer has upvalue " .. name)
        if key == name then return i, value end
    end
end

local function override_upvalue(fn, name, value)
    debug.setupvalue(fn, upvalue(fn, name), value)
end

local function new_rig(mode)
    return {mode=mode, actor="sample", parent={signature="root"}, psig="root", face={}, bind_keys={1},
        targets={{mesh={}, stable=1}}, manual={{mesh={}, stable=1, last={}, values={{idx=3, value=0.4}}}},
        prog={n=2, slot_of={override=2}}, P={}, W={}, parts={}, driven={},
        expression={smoothing=0}, eye_settings={full_deg={yaw=10, pitch=10}}}
end

local frame, upstream_paused = 0, true
local options = {enabled=true, expression_enabled=true, expression_interval=1, epsilon=0.001,
    paused=function() note("upstream_view"); return upstream_paused end}
local function step(rig)
    override_upvalue(actor.tick, "rigs", {rig})
    override_upvalue(actor.tick, "next_scan", math.huge)
    frame = frame + 1
    actor.tick(frame, options)
    assert(#actor.state.errors == 0, table.concat(actor.state.errors, "\n"))
end

local stopped = new_rig("stop")
step(stopped)
assert(count("bind") == 0 and count("read") == 0 and count("compute") == 0)
assert(stopped.params == nil and stopped.W[1] == nil and not view.allow_hold(stopped))
assert(output[1] == 0 and output[2] == 0.75 and manual[3] == 0.4,
    "hard stop dropped manual sculpt, user driver or neutral expression")

local paused = new_rig("pause")
step(paused)
local first = paused.W[1]
assert(first and count("bind") == 1 and count("read") == 1 and count("compute") == 1)
assert(not view.allow_hold(paused) and count("upstream_view") == 0)
values.sample.override.value, paused.manual[1].values[1].value = 0.66, 0.42
step(paused)
assert(count("compute") == 1 and count("read") == 1 and paused.W[1] == first)
assert(output[1] == first and output[2] == 0.66 and manual[3] == 0.42,
    "soft pause changed automatic weights or blocked manual updates")

paused.mode = "run"
step(paused)
assert(count("compute") == 2 and count("read") == 2 and paused.W[1] ~= first and view.allow_hold(paused))
assert(count("upstream_view") == 0, "managed running actor was culled again by upstream")
local previous = paused.W[1]
paused.mode = nil
step(paused)
assert(count("upstream_view") == 1 and count("compute") == 2 and previous == paused.W[1])
upstream_paused = false
step(paused)
assert(count("upstream_view") == 2 and count("compute") == 3 and previous ~= paused.W[1])
assert(count("policy_require") == 1, "compatibility helper was resolved again while driving actors")

-- The newer actor loop has an idle fast path and bypasses the gameplay view test in scenes.
if count("stable") > 0 then
    local empty = new_rig(nil)
    adapter.actor_search = {written=function() note("written") end}
    empty.actor, empty.targets, empty.manual = nil, {}, {}
    local p = count("policy")
    step(empty)
    assert(count("policy")==p and count("written")==0 and empty.params==nil)
    upstream_paused, scene_active = true, true
    step(paused)
    assert(count("upstream_view")==2 and count("compute")==4 and count("written")==1)
    upstream_paused, scene_active = false, false
    adapter.actor_search = nil
end

deps["ShapeKeySystem_Core.MotionScan"] = {
    new=function() return {} end,
    each_list=function(_, candidates, visit)
        for _, item in ipairs(candidates) do visit(item) end
    end,
}
deps["ShapeKeySystem_Core.Perf"] = {clock=function() return 0 end, reporter=function() end}
deps["WMPDependencyCompatibility.SksTargetChannelLayouts"] = {register=function() end}
env.sdk = {
    get_native_singleton=function() note("native_scene_scan"); return {} end,
    find_type_definition=function() return {} end,
    call_native_func=function() return {} end,
}
local scene = assert(loadfile(directory .. "/ShapeKeySystem_Core.Scene.lua", "t", env))()
local _, find_faces = upvalue(scene.scan, "find_faces")
local player, registered, named, retired, preview, fallback = {}, {}, {named=true}, {retired=true}, {}, {}
scene.adapter = {
    id="mhwilds", faces=function() return {player} end,
    is_face=function(face)
        if face.retired then error("retired transform") end
        return true
    end,
    primary_scene_face=function(face) return not face.named end,
    scene_face_candidates=function() return {fallback} end,
}
local revision, faces = 1, {player, retired, registered, named}
bridge.native_face_revision = function() return revision end
bridge.native_faces = function() note("registered_list"); return faces end
local policy = deps["WMPDependencyCompatibility.SksNativePolicy"]
assert(policy.wake() and not policy.wake(), "one registered-face revision queued repeated discovery")
local found = find_faces(player, false)
assert(#found == 2 and found[1] == player and found[2] == registered,
    "normal scene missed the registered face or kept duplicate, named or retired input")
assert(count("native_scene_scan") == 0 and count("registered_list") == 1 and not policy.wake())

scene.override = {faces={preview}}
found = find_faces(player, true)
assert(#found == 1 and found[1] == preview and count("registered_list") == 1)
assert(count("native_scene_scan") == 0, "an explicit scene override entered discovery")
scene.override = nil
found = find_faces(player, true)
assert(#found == 2 and found[1] == player and found[2] == fallback)
assert(count("native_scene_scan") == 1 and count("registered_list") == 1, "native full search did not remain independent")

revision, faces = 2, {}
assert(policy.wake() and not policy.wake())
found = find_faces(player, false)
assert(#found == 1 and found[1] == player and count("native_scene_scan") == 1 and not policy.wake())
print("PASS transformed actor drive, FaceHold and registered scene discovery: " .. source_label)
