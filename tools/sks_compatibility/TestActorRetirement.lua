local Retirement = assert(loadfile(assert(arg[1])))()
local scout = Retirement.new()
local function owner(address)
    return { get_address = function() return address end }
end
local old, remote, live = owner(1), owner(2), owner(3)
local old_mesh, unrigged, remote_mesh, live_mesh = {}, {}, {}, {}
local old_name, remote_name, live_name = owner(11), owner(12), owner(13)
local function rig(root, name, mesh, main)
    return { __wmp_actor_root = root:get_address(), parent = root, face = name, primary = main,
        parts = {{mesh = mesh}}, targets = {{mesh = mesh}} }
end
local function part(root, mesh)
    return { __wmp_actor_root = root:get_address(), mesh = mesh }
end
local attempts, released, forgotten, status = 0, {}, {}, "wait"
local companion_releases = {}
local function forget_actor(root, meshes) companion_releases[root] = meshes end
local scene = { no_targets = {[old] = "old", [remote] = "old", [live] = "live"} }
local sculpt = { forget_meshes = function(meshes) for mesh in pairs(meshes) do released[mesh] = true end end }
local face_hold = { forget = function(address) forgotten[address] = true end }
local adapter = { id = "mhwilds", wmp_remote_rebuild_owner = function(character)
    if character == remote then return { root = 2 }, remote end
end, wmp_remote_rebuild_ready = function()
    attempts = attempts + 1
    return status
end }
local guard = {SETTLE_FRAMES = 10}
local ctx = { last_gate = "stable", frame = 100, prog = {},
    rigs = {rig(old, old_name, old_mesh, false), rig(remote, remote_name, remote_mesh, false),
            rig(live, live_name, live_mesh, true)},
    parts = {part(live, live_mesh)},
    instances = {part(old, old_mesh), part(old, unrigged), part(remote, remote_mesh), part(live, live_mesh)},
    pending_zero = {{mesh=old_mesh}, {mesh=unrigged}, {mesh=live_mesh}},
}

-- An ordinary NPC can occupy first position while the real primary has no rig.
local real_hunter = ctx.rigs[3]
assert(scout:retire_rig(ctx, adapter, 1, scene, sculpt, face_hold, forget_actor))
assert(companion_releases[old][old_mesh] and companion_releases[old][unrigged])
assert(not companion_releases[old][live_mesh] and not companion_releases[live])
assert(#ctx.rigs == 2 and ctx.rigs[2] == real_hunter)
assert(#ctx.instances == 2 and #ctx.pending_zero == 1)
assert(released[old_mesh] and released[unrigged] and not released[live_mesh])
assert(forgotten[11] and not forgotten[13] and scene.no_targets[old] == nil and scene.no_targets[live] == "live")
assert(not scout:retire_rig(ctx, adapter, 2, scene, sculpt, face_hold))

-- Existing global fallback handles ambiguous ownership, rebuilding local
-- actors, preview, and demo. It sees state unchanged.
ctx.instances[#ctx.instances + 1] = part(live, remote_mesh)
assert(scout:rebuild(ctx, adapter, remote, scene, sculpt, face_hold, 10, forget_actor) == nil)
assert(#ctx.rigs == 2 and not forgotten[12] and not companion_releases[remote])
ctx.instances[#ctx.instances] = nil
ctx.preview_open = true
assert(scout:rebuild(ctx, adapter, remote, scene, sculpt, face_hold, 10) == nil)
ctx.preview_open = false
assert(scout:rebuild(ctx, adapter, live, scene, sculpt, face_hold, 10) == nil)

-- A confirmed remote survives until its current mesh is ready. Only the
-- old receiver's data is removed and pending state contains scalar proof.
assert(scout:rebuild(ctx, adapter, remote, scene, sculpt, face_hold, 10, forget_actor) == 1)
assert(companion_releases[remote][remote_mesh] and not companion_releases[remote][live_mesh])
assert(#ctx.rigs == 1 and ctx.rigs[1] == real_hunter and #ctx.instances == 1)
assert(scene.no_targets[remote] == nil and forgotten[12] and not forgotten[13])
assert(scout:waiting()[2] and not scout:step(ctx, adapter, scene, guard, true) and attempts == 0)
ctx.frame = 110
assert(not scout:step(ctx, adapter, scene, guard, true) and attempts == 1)
status, ctx.frame = "ready", 120
assert(scout:step(ctx, adapter, scene, guard, true) and not scout:waiting())
assert(not scout:step(ctx, adapter, scene, guard, true) and attempts == 2)
assert(scout:rebuild(ctx, adapter, remote, scene, sculpt, face_hold, 10) == 0)
status, ctx.frame = "obsolete", 130
assert(not scout:step(ctx, adapter, scene, guard, true) and not scout:waiting())
assert(scout:rebuild(ctx, adapter, remote, scene, sculpt, face_hold, 10) == 0)
status, ctx.frame = "wait", 250
assert(scout:step(ctx, adapter, scene, guard, true) and not scout:waiting())
assert(scout:rebuild(ctx, adapter, remote, scene, sculpt, face_hold, 10) == 0)
assert(not scout:step(ctx, adapter, scene, guard, false) and not scout:waiting())

-- The listener forwards precisely the native receiver. A disabled bridge
-- behaves like the author's post-only hook and creates no managed wrapper.
local pre, post, received, storage, conversions
storage, conversions = {}, 0
local enabled = false
local sdk = {
    find_type_definition = function() return { get_method = function() return 1 end } end,
    hook = function(_, before, after) pre, post = before, after end,
    to_managed_object = function(pointer) conversions = conversions + 1; return pointer end,
}
assert(Retirement.hook_rebuilt(sdk, {get_hook_storage=function() return storage end},
    {rebuilt=function(actor) received = actor end}, function() return enabled end))
pre({nil, remote}); assert(post("retval") == "retval" and not received and conversions == 0)
enabled = true
pre({nil, remote}); assert(post("retval") == "retval" and received == remote and conversions == 1)
assert(next(storage) == nil)
print("PASS targeted actor ownership, first nonprimary, native fallback, ready/coalesced retire, obsolete, and disabled hook")

