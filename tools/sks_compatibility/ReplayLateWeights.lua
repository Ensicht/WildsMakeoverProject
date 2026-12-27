
-- Appended to the synthetic world and structural comparator in ScopeReplay.
local function verify_history(t,eager)
    assert(type(t.last)=="table" and #t.last==t.count)
    if eager then for i=1,t.count do assert(t.last[i]==-1) end end
end
local function fresh(s)
    for _,r in ipairs(s.rigs) do for _,t in ipairs(r.targets) do verify_history(t,true) end end
end
local function node(w)
    local real=w.scene.scan
    local env=setmetatable({
        Scene=w.scene, SKS={adapter=w.adapter}, C=w.ctx,
        cfg={enabled=true}, Writer={M_CNAME=true}, timer=os.clock, Perf={record=noop},
        fallback_tuning=noop,__wmp_outfit_module={plan=noop},
        __wmp_actor_retirement=w.retire,eff=function()return true end,known_names=noop,
        max=math.max,
    },{__index=_G})
    env.Scene.scan=real
    return env
end
local function writer(source,writes)
    local c={call=function(_,m)return #m.names end}
    local env=setmetatable({W={adapter={},flush=noop,set_weight=function(mesh,i,v,key)
        writes[#writes+1]={mesh.generation,i,v,key}
        return true
    end}, M_WC=c,M_CN=c,abs=math.abs,__wmp_sks={allow_mesh=function()return true end}},
    {__index=_G})
    return assert(load(source,"=test20writer","t",env))()
end
local function proceed(modules,tag,changed)
    local w=world(modules,false)
    local env=node(w)
    local C,A=w.ctx,w.adapter
    local S=w.scene
    C.rigs={}
    local scan=assert(load(modules.scan,"=handoff","t",env))()
    local writes={}
    local write=writer(modules.writer,writes)
    local first=scan()
    fresh(first)
    assert(#first.rigs==4)
    C.rigs,C.instances,C.parts=first.rigs,first.instances,first.primary_parts
    -- External Scene calls always receive a usable array, even with extra parameters.
    fresh(S.scan({index=C.index,scene_search=true,__wmp_defer_history=true},true))
    local part=first.instances[1]
    verify_history(S.build_target(part,C.index,3,{},true),true)
    for i,r in ipairs(C.rigs) do
        for _,t in ipairs(r.targets) do
            t.ready,t.stable=true,30+i
            write(t,{.2,.4,.6},false,.001)
        end
    end
    local prepared,wrapped=0,0
    local function inspect()
        for level=2,6 do
            if not debug.getinfo(level) then break end
            for i=1,64 do
                local k,v=debug.getlocal(level,i)
                if not k then break end
                if k=="res" then fresh(v);prepared=prepared+1;return end
            end
        end
        error("preparation did not see the result")
    end
    local previous=find(first,w.peer).targets[1]
    if tag=="change_mesh" then loadpeer(w)
    elseif tag=="same_address_new_layout" then w.peer.parts[1].mesh=w.mesh(w.reverse,98,previous.addr)
    elseif tag=="old_count" then previous.count=previous.count+1
    elseif tag=="old_layout" then previous.layout="different"
    elseif tag=="no_old_address" then previous.addr=nil
    elseif tag=="warm_only" then C.rigs={};C.warm={[previous.addr]={stable=11,ready=true}}
    elseif tag=="warm_full" then C.rigs={};C.warm={[previous.addr]=previous}
    elseif tag=="old_over_warm" then C.warm={[previous.addr]={stable=17,ready=false}}
    elseif tag=="retire" or tag=="return" or tag=="exchange" then
        assert(w.withdraw(w.target)==1)
        if tag=="exchange" then
            assert(w.withdraw(w.target)==0)
            loadpeer(w);w.extra.gone=true;late(w)
        end
        if tag~="retire" then w.advance() end
    elseif tag=="unrelated" then w.extra.gone=true;late(w)
    elseif tag=="prepare" then A.prepare_parts=inspect
    elseif tag=="prepare_meta" then setmetatable(A,{__index={prepare_parts=inspect}})
    elseif tag=="late_prepare" then
        local eye=A.eye_joints
        A.eye_joints=function(...)A.prepare_parts=inspect;return eye(...)end
    elseif tag=="wrapped" then
        local orig=S.scan
        S.scan=function(o) local z=orig(o);fresh(z);wrapped=wrapped+1;return z end
    elseif tag=="no_private" then S.__wmp_main_weight_scan=nil
    elseif tag=="crowd" then for i=1,19 do w.add("peer"..i)end
    elseif tag~="unchanged" then error(tag) end
    local observed
    env.Perf.record=function(name)
        if name~="scan_parts" then return end
        for slot=1,80 do
            local k,v=debug.getlocal(2,slot)
            if k=="res" then
                observed=0
                for _,r in ipairs(v.rigs)do for _,t in ipairs(r.targets)do
                    if not t.last then observed=observed+1 else verify_history(t,true) end
                end end
                return
            end
        end
        error("missing scan result")
    end
    local old={}
    for _,r in ipairs(C.rigs) do
        for _,t in ipairs(r.targets) do if t.addr then old[t.addr]=t end end
    end
    local warm=C.warm or {}
    local r=scan()
    local delayed=changed and not tag:match('prepare') and tag~='wrapped' and tag~='no_private'
    assert(observed==(delayed and #r.rigs or 0),tag..": unexpected pre-merge history "..tostring(observed))
    assert(prepared==(tag:match('prepare') and 1 or 0))
    assert(wrapped==(tag=='wrapped' and 1 or 0))
    local reused,initialized=0,0
    for _,rig in ipairs(r.rigs) do
        for _,t in ipairs(rig.targets) do
            local o=t.addr and (old[t.addr] or warm[t.addr])
            local reused_old=o and o.count==t.count and o.layout==t.layout
            verify_history(t,not reused_old)
            if reused_old then
                assert(rawequal(o.last,t.last))
                reused=reused+1
            else initialized=initialized+1 end
            if o then assert(t.stable==o.stable and t.ready==o.ready)end
            write(t,{.2,.4,.6},false,.001)
            write(t,{.2,.9,.6},false,.001)
            write(t,{0,0,0},true,.001)
        end
    end
    assert(not C.warm)
    if tag=="unchanged" then assert(reused==4 and initialized==0) end
    if tag=="return" then assert(reused==3 and initialized==1) end
    if tag=="same_address_new_layout"then assert(initialized==1) end
    return {state=snapshot(r),stats=w.stats,visits=w.visits,writes=writes,reused=reused,initialized=initialized}
end
local cases={"unchanged","change_mesh","same_address_new_layout","old_count","old_layout","no_old_address",
    "warm_only","warm_full","old_over_warm","retire","return","exchange","unrelated","prepare","prepare_meta",
    "late_prepare","wrapped","no_private","crowd"}
local nwrites=0
for _,tag in ipairs(cases)do
    local x,y=proceed(base,tag),proceed(trial,tag,true)
    eq(x,y,tag)
    nwrites=nwrites+#y.writes
    print("CASE",tag,y.reused,y.initialized,#y.writes)
end
print("TOTAL",#cases,nwrites)

-- Measure otherwise identical calls up to and including history transfer.
-- One synthetic owner has retired. Its replacement must get a fresh array.
local function crowd(modules)
    local w=world(modules,false)
    local env=node(w)
    local C=w.ctx
    C.rigs={}
    local labels,keys={},{}
    for i=1,34 do
        keys[i]="shape_"..i
        labels[i]="Face."..keys[i]
    end
    for i=1,24 do w.add("peer_"..i)end
    for _,root in ipairs(w.roots)do
        if root.parts[1] and root~=w.cold then w.resource(root.parts[1].mesh,labels,237) end
    end
    C.index=w.names.build_index(keys)
    local scan=assert(load(modules.scan,"=crowd","t",env))()
    local initial=scan()
    assert(#initial.rigs==28)
    fresh(initial)
    C.rigs,C.instances,C.parts=initial.rigs,initial.instances,initial.primary_parts
    for _,r in ipairs(C.rigs)do
        assert(#r.targets==1 and r.targets[1].count==34)
        r.targets[1].last[1]=.5
    end
    assert(w.withdraw(w.target)==1)
    w.advance()
    assert(#C.rigs==27)
    local function run()
        collectgarbage("collect")
        collectgarbage("stop")
        local before=collectgarbage("count")
        local r=scan()
        local delta=collectgarbage("count")-before
        collectgarbage("restart")
        local keep=0
        for _,rig in ipairs(r.rigs)do
            local row=rig.targets[1]
            assert(row.count==34 and #row.last==34)
            if rig.parent==w.target then verify_history(row,true)
            else assert(row.last[1]==.5);keep=keep+1 end
        end
        assert(keep==27 and #r.rigs==28)
        return delta
    end
    run()
    return run
end
local old,new=crowd(base),crowd(trial)
for i=1,4 do
    local a,b
    if i==1 or i==4 then a=old();b=new() else b=new();a=old() end
    print("LUA_KIB",i,a,b,b-a)
end

