-- Exercise the transformed periodic scan. One settled WMP change is acknowledged
-- by a successful full pass. A disabled, unavailable or failing bridge stays inert.
local source = ...
local counter, revision, fail, full, reads = 0, 10, false, true, 0
local c = {prog=true, rigs={{}}, scan_root_addr=15, sig="root", last_gate="stable", frame=0}
local scene = {primary_root=function() return 15 end, children_signature=function() return c.sig end}
local bridge = {schema="wmp.sks.compatibility.v1", native_face_revision=function()
    reads = reads + 1
    return revision
end}
local env = setmetatable({
    SKS={adapter={id="mhwilds",inspect_before_scan=true,inspect_gameplay_only=true}},
    C=c, Scene=scene, cfg={enabled=true}, ActorInstances={refresh_soon=function()end},
    Presets={begin_batch=function()end,end_batch=function()end},
    clock=os.clock, max=math.max, root_address=function(v) return v end,
    eff=function(k) if k=="scene_search_always" then return full end return 5 end,
    __wmp_take_arrival=function()end, __WMP_SksCompatibility_v1=bridge,
    scan_full=function() if fail then error("test: failed scan") end;counter=counter+1 end
}, {__index=_G})
env._G=env
local run=assert(load(source, "scan", "t",env))()
local function poll()
    c.frame=c.frame+300
    run()
end
c.scan_force=true
poll()
assert(counter==1)
for i=1,12 do poll() end
assert(counter==1)
revision=revision+18
poll()
poll()
assert(counter==2,"one NPC update must defeat an unchanged player signature once")
bridge.native_face_revision=function() error("offline bridge") end
poll()
env.__WMP_SksCompatibility_v1=nil
poll()
assert(counter==2)
bridge.native_face_revision=function() return revision end
env.__WMP_SksCompatibility_v1=bridge
revision=revision+1
full=false
poll()
assert(counter==2)
full=true
fail=true
assert(not pcall(poll) and c.scan_force)
fail=false
poll()
poll()
assert(counter==3)
c.menu=true
poll()
assert(counter==4)
c.menu=false
env.SKS.adapter.id="other"
revision=revision+1
poll()
assert(counter==4)
print("PASS one optional refresh per changed roster at SKS scan time")
