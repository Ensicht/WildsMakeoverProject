-- Exercise the real transformed publisher, independently of the full driver.
local text,copier=...
local rigs={}
local M={state={instances={},rev=0}}
local env=setmetatable({rigs=rigs,M=M,Guard={STABLE_FRAMES=3},U={}},{__index=_G})
local first=assert(text:find("local __wmp_snapshot_copy",1,true))
local last=assert(text:find("local function scan_options(",first,true))
local x=assert(text:find("local __wmp_instance_view",last,true))
local y=assert(text:find("function M.tick(",x,true))
local build=copier.."\n"..text:sub(first,last-1).."\n"..text:sub(x,y-1).."\nreturn __wmp_instance_view"
local update=assert(load(build,"=idle-instance","t",env))()
local copy=assert(env.U.copy)
local view={ui_open=false}
local function run(same,other)
    local prior,r=M.state.instances,M.state.rev
    update(other or view)
    assert(M.state.rev==r+1 and (prior==M.state.instances)==same)
    return M.state.instances
end
local function sample(n)
    local g={}
    for i=1,96 do g[i]=i*.25 end
    return {id=n,label="target"..n,prog={id="body"},binding={hit="match"},status="ok",
        warnings={},gains=g,eye_settings={pitch=7,nested={0.0,1.0,{b=true}}},
        targets={{count=5,stable=4}},manual={{values={1,2},stable=3}}}
end
run(false);run(true)
for i=1,30 do rigs[i]=sample(i) end
local old=run(false)
for i=1,200 do run(true) end
rigs[5].gains[9]=6.25
local current=run(false)
assert(old[5].gains[9]==2.25 and current[5].gains[9]==6.25 and old[1]~=current[1])
run(true)
for _,change in ipairs({
 function(r) r.eye_settings.nested[1]=-0.0 end, function(r) r.eye_settings.nested[3].b=false end,
 function(r) r.warnings[1]="test" end, function(r) r.warnings[1]=nil end,
 function(r) r.eye_settings.nested[2]=1 end,
 function(r) r.status=nil end, function(r) r.status="other" end,
 function(r) r.prog.id="next" end, function(r) r.targets[1].count=7 end,
 function(r) r.targets[1].stable=1 end, function(r) r.targets[1].stable=3 end,
 function(r) r.manual[1].stable=2 end, function(r) r.manual[1].values[2]=nil end,
 function(r) r.label="name" end, function(r) r.id=12 end, function(r) r.binding=nil end,
 function(r) r.gains.mixed=0 end, function(r) r.gains.mixed=nil end,
 function() rigs[30]=copy(rigs[30]) end, function() rigs[5],rigs[29]=rigs[29],rigs[5] end,
 function() M.state.instances[30].extra=5 end, function() M.state.instances[1].eyes.fake=false end,
 function() M.state.instances[1].gains[9]=17 end, function() M.state.instances.extraneous=true end,
 function() M.state.instances=copy(M.state.instances) end,
 function() setmetatable(M.state.instances[1],{__index=function() error("opaque") end}) end,
 function() M.state.rev=M.state.rev+1 end
}) do
    change(rigs[30]);run(false);run(true)
end
assert(M.state.instances[30].channels==8 and not M.state.instances[30].ready)
run(false,{ui_open=true});run(false,{ui_open=true});run(false,{});run(false);run(true)
local counter=0
env.U.copy=function(v)counter=counter+1;return copy(v)end
run(false);run(false);assert(counter>0);env.U.copy=copy;run(false);run(true)
local weak=setmetatable({rigs[1],M.state.instances},{__mode="v"})
old=nil;current=nil
for i=#rigs,1,-1 do rigs[i]=nil end
M.state.instances={}
collectgarbage("collect");collectgarbage("collect");assert(not next(weak))
run(false);run(true)
print("PASS idle reads, 30 rigs, fresh snapshots on edits, mutable options, release and diagnostics")
