-- Exercise the original event handler after compatibility preloading. A single
-- remote equipment notification must not clear all actors in a stable scene.
local directory, original = assert(arg[1]), assert(arg[2])
local function handler(path)
    local file=assert(io.open(path,"rb"))
    local data=file:read("*a"):gsub("\r\n","\n")
    file:close()
    local first=assert(data:find("function SKS.on_rebuilt(other_root)",1,true))
    local _,last=data:find("\nend\n",first,true)
    return data:sub(first,assert(last))
end
local body=handler(directory .. "/ShapeKeySystem_Core.API.lua")
assert(body==handler(original),"the native equipment handler was replaced")
local function setup()
    local events={}
    local function count(key)
        return function() events[key]=(events[key] or 0)+1 end
    end
    local active={frame=47,last_gate="stable",rigs={}}
    local function add(parent,primary)
        active.rigs[#active.rigs+1]={label="dummy",primary=primary,parent=parent}
    end
    add(13,true);add(22,false);add(33,false);add(22,false)
    local SKS={adapter={actor_search={changed=count("changed"),rebuilt=count("rebuilt")}}}
    local scope=setmetatable({C=active,SKS=SKS,Guard={SETTLE_FRAMES=3},Scene={},
        root_address=function(root) return root end, Actors={clear=count("clear")},
        ActorInstances={release=count("release")},Trail={event=function()end},
        drop_rigs=count("drop"),request_rescan=count("rescan"),
        retire_rig=function(i)
            table.remove(active.rigs,i)
            return true
        end},{__index=_G})
    assert(load(body,"@native-rebuild","t",scope))()
    return SKS.on_rebuilt,active,events
end
local rebuild,ctx,events=setup()
rebuild(22)
assert(#ctx.rigs==2 and ctx.rigs[1].primary and ctx.rigs[2].parent==33)
assert(events.changed==1 and ctx.other_scan_at==50 and ctx.other_rebuilt_at==47)
ctx.frame=48
rebuild(22)
assert(events.changed==2 and #ctx.rigs==2 and ctx.other_scan_at==51 and ctx.other_rebuilt_at==47)
assert(not events.drop and not events.rescan and not events.release and not events.clear)
for _,case in ipairs({"main","preview_open","menu","cs_scene_search","loading"}) do
    rebuild,ctx,events=setup()
    if case=="loading" then ctx.last_gate="load" else ctx[case]=true end
    if case=="main" then rebuild() else rebuild(22) end
    assert(events.rebuilt==1 and events.release==1 and events.clear==1 and events.drop==1)
end
print("PASS native per-root retirement, repeated events and full lifecycle fallback")
