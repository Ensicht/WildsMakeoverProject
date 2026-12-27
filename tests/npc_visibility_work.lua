-- From the snapshot root: lua -E tests/npc_visibility_work.lua [baseline-runtime]
-- Reuse the existing two-backend engine doubles; no game process or native plugin.
local path = "tests/npc_visibility_late_head.lua"
local file = assert(io.open(path, "rb"))
local source = file:read("a")
file:close()
local fixture, Runtime, object, definition, component, shared, FACE, REGION =
    assert(load(source .. "\nreturn fixture, Runtime, object, definition, component, shared, FACE, REGION", "@" .. path))()
local Native = require("WildsMakeoverProject.NpcNative")
local Reader = require("WildsMakeoverProject.NpcReader")
local baseline = arg[1] ~= nil
local function expected(old, new) return baseline and old or new end
local function report(name, value) print(("WORK %s %d"):format(name, value)) end

-- Validate the production reader at both entry points; the ownership path may
-- drop diagnostic fields but it must never retain identity from an earlier read.
do
    local fixed = "NPC111_00_001"
    local reader = setmetatable({
        species = {HUMAN=1,RYUJIN=2}, skeletons = {RYUJIN_NML=3,RYUJIN_SML=4},
        fixed_names = {[1]=fixed,[2]="NPC111_00_002"},
    }, Reader)
    local function item(id, fields)
        return { id=id, fields=fields or {}, get_field=function(self,k) return self.fields[k] end }
    end
    local full, numeric, checks, extra, essential = 0, 0, 0, 0, 0
    local function numeric_id(v) numeric=numeric+1; return assert(v.id) end
    local function text_id(v) full=full+1; return ("%x"):format(numeric_id(v)) end
    local native = setmetatable({reader=reader,api={identity=text_id,object_id=numeric_id}},Native)
    local access = item(100,{Category=-1, UniqueIndex=43})
    local ctx = item(1,{NpcID_Fixed=1, NpcID=12, Gender=1, Species=1, SkeletonType=4, TargetAccessKey=access})
    function ctx:get_field(key)
        if key=="NpcID" or key=="Gender" then extra=extra+1
        elseif key=="NpcID_Fixed" or key=="Species" or key=="SkeletonType" then essential=essential+1 end
        return self.fields[key]
    end
    local holder = item(2)
    function holder:call(name)
        if name=="get_IsDestroyed" then return self.dead==true end
        assert(name=="get_Npc")
        return self.current
    end
    holder.current=ctx
    local actor, input = item(3), item(4)
    local owner = item(5,{_IsDestroy=false,_Owner=actor,_VisualSetting=input})
    function owner:get_type_definition() return definition("app.mcNpcVisualController") end
    local current=holder
    local info={owner=owner,key=native:key(owner),npc_id=fixed,input_event=true,accept_field="_VisualSetting",
        object=actor,holder=holder,context=ctx,access_key="-1:43",current_holder=function()return current end}
    full,numeric=0,0
    local families={{1,4,"human"},{2,3,"wyverian_normal"},{2,4,"wyverian_small"}}
    for _,family in ipairs(families) do
        ctx.fields.Species,ctx.fields.SkeletonType,info.family=table.unpack(family)
        for i=1,16 do
            assert(native:owns_input(info,input))
            checks=checks+1
        end
    end
    assert(essential==3*checks and extra==expected(2,0)*checks)
    assert(numeric==checks*9 and full==checks*expected(9,1))
    report("ownership_checks",checks)
    report("fixed_species_skeleton_reads",essential)
    report("unused_npc_id_gender_reads",extra)
    report("managed_identity_checks",numeric)
    report("string_identity_calls",full)
    for _,family in ipairs(families) do
        ctx.fields.Species,ctx.fields.SkeletonType,info.family=table.unpack(family)
        local row = assert(reader:describe(ctx))
        assert(row.kind=="npc" and row.npc_id==fixed and row.family==info.family and row.native_id==12
            and row.species==family[1] and row.skeleton==family[2] and row.source_gender==1)
    end
    local function changed(t,k,v)
        local old=t[k]; t[k]=v
        assert(not native:owns_input(info,input),k)
        t[k]=old
        assert(native:owns_input(info,input),k)
    end
    changed(ctx.fields,"NpcID_Fixed",2)
    changed(ctx.fields,"NpcID_Fixed",77)
    changed(ctx.fields,"Species",1)
    changed(ctx.fields,"Species",9)
    changed(ctx.fields,"SkeletonType",3)
    changed(ctx.fields,"SkeletonType",9)
    changed(access.fields,"UniqueIndex",42)
    changed(access.fields,"Category",1)
    changed(holder,"dead",true)
    changed(holder,"current",item(12))
    changed(owner.fields,"_IsDestroy",true)
    changed(owner.fields,"_Owner",item(10))
    changed(owner.fields,"_VisualSetting",item(15))
    changed(info,"key","expired")
    current=item(91); assert(not native:owns_input(info,input))
    current=item(holder.id); assert(native:owns_input(info,item(input.id)))
    native.api.object_id=nil
    native.reader={describe=function(_,c)return reader:describe(c) end}
    assert(native:owns_input(info,input) and native:same(nil,nil) and not native:same(nil,actor))
    changed(ctx.fields,"NpcID_Fixed",2)
end

local names={"settings","creators","regions","accessories"}
local calls, valid, fields, reused, visits = 0,0,0,0,0
for _,detached in ipairs({false,true}) do
    local f=fixture(detached,nil,true)
    local rt=f.runtime
    local rec=rt.by_entry[f.entry]
    local face_region,acc
    for _,c in ipairs(f.face.components.items) do if c.td.name==REGION then face_region=c end end
    for _,c in ipairs(f.eyewear.go.components.items) do if c.td.name=="app.NpcAcc100_200" then acc=c end end
    assert(acc and face_region)
    -- Both the event subject and its sibling can be re-enabled by another setup.
    for _,case in ipairs({{"accessory_started",acc},{"region_registered",face_region}}) do
        local kind,source_component=table.unpack(case)
        local token=assert(rt:capture(kind,source_component))
        local old=source_component.fields._MeshSetting
        local fresh=object(old.td.name)
        fresh.mesh=old.mesh
        source_component.fields._MeshSetting=fresh
        f.eyewear.enabled[1],f.creator.fields._Mesh.enabled[1]=true,true
        assert(rt:complete(token,nil,true))
        assert(not f.eyewear.enabled[1] and not f.creator.fields._Mesh.enabled[1])
        assert(not rt:capture("material_setup",old) and rt:capture("material_setup",fresh))
        assert(rt:sks_faces()[1]==f.face.transform)
    end
    assert(#rt.errors==0)
    -- Wrappers may be stable or freshly allocated. Only metadata may be shared.
    local stable,cache=true,{}
    local function classify(c)
        local actual = c.td
        local proxy = stable and cache[actual]
        if not proxy then
            proxy={is_a=function(_,td)
                if td==rt.component_type then visits=visits+1 else calls=calls+1 end
                return actual:is_a(td)
            end}
            if stable then cache[actual]=proxy end
        end
        return proxy
    end
    rt.api=setmetatable({object_type=classify},{__index=shared})
    local original=rt.component_valid
    rt.component_valid={call=function(_,c) valid=valid+1;return original:call(c) end}
    for _,s in ipairs(rt.semantic) do
        local read=s.field
        s.field={get_data=function(_,c)fields=fields+1;return read:get_data(c)end}
    end
    local start_calls, start_visits, start_valid, start_fields=calls,visits,valid,fields
    local ids=rec.ready_creators
    ids[f.creator.id]=true
    ids[-100]=true
    for i=1,16 do
        local old=rec.creators
        local index=rt:_index_owner(rec)
        rt:_route_settings(rec,index)
        assert(rec.ready_creators[f.creator.id] and not rec.ready_creators[-100] and old~=rec.creators)
        for _,key in ipairs(names) do
            if rawequal(index[key],rec[key]) then reused=reused+1 end
            for id,v in pairs(index[key])do assert(rec[key][id]==v and rt[key][id]==rec) end
        end
        assert(rt.setting_count==2)
    end
    assert(visits-start_visits==16*5 and valid-start_valid==16*5 and fields-start_fields==16*2)
    assert(calls-start_calls==expected(16*5*3,4*3))
    local measured_calls, measured_visits, measured_valid, measured_fields=calls,visits,valid,fields
    stable=false
    local before=calls
    rt:_index_owner(rec);rt:_index_owner(rec)
    assert(calls-before==2*5*3)
    stable=true

    -- Alias checks must finish before committing any of the four route maps.
    local saved,ready={},rec.ready_creators
    for _,key in ipairs(names) do saved[key]=rec[key] end
    for _,key in ipairs(names) do
        local index=rt:_index_owner(rec)
        index[key]["occupied"]=true
        local other={}
        rt[key]["occupied"]=other
        assert(not pcall(rt._route_settings,rt,rec,index))
        for _,name in ipairs(names) do
            assert(rec[name]==saved[name])
            for id in pairs(saved[name]) do assert(rt[name][id]==rec) end
        end
        assert(rt[key]["occupied"]==other and rt.setting_count==2 and rec.ready_creators==ready)
        rt[key]["occupied"]=nil
    end
    local index=rt:_index_owner(rec)
    local root=index.hair_root
    assert(root and rt.hair_roots[root]==rec)
    index.hair_root=-34
    rt.hair_roots[-34]={}
    assert(not pcall(rt._route_settings,rt,rec,index) and rt.hair_roots[root]==rec)
    rt.hair_roots[-34]=nil
    -- No component, managed result, or MeshSetting may survive by type alone.
    acc.valid=false
    assert(not pcall(rt._index_owner,rt,rec))
    acc.valid=true
    local old=acc.td
    acc.td=definition("via.GameObject")
    assert(not pcall(rt._index_owner,rt,rec))
    acc.td=old
    local setting=acc.fields._MeshSetting
    acc.fields._MeshSetting=nil
    assert(not rt:_index_owner(rec).settings[shared.identity(setting)])
    acc.fields._MeshSetting=setting
    local mix=component(f.face,"mixed.semantic.type",{_MeshSetting=setting})
    function mix.td:is_a(td)
        return td.name=="via.Component" or td.name==REGION or td.name=="app.NpcAccessoryBase"
    end
    for i=1,2 do
        local m=rt:_index_owner(rec)
        assert(m.regions[shared.identity(mix)] and m.accessories[shared.identity(mix)])
    end
    calls,visits,valid,fields=measured_calls,measured_visits,measured_valid,measured_fields
    assert(rt:retire(f.entry) and rt.manager.held_refs==0 and rt.setting_count==0)
end
assert(reused==expected(0,128))
report("stable_type_tests",calls)
report("component_type_checks",visits)
report("component_valid_checks",valid)
report("live_setting_reads",fields)
report("adopted_route_maps",reused)

local waits, writes, completed=0,0,0
for _,detached in ipairs({false,true}) do
    for _,glasses in ipairs({false,true}) do
        local applies=0
        local head={reference=function()return true end,apply=function()applies=applies+1;return true end}
        local f=fixture(detached,head,glasses)
        local rt=f.runtime
        local rec=rt.by_entry[f.entry]
        assert(rt.stats.events==expected(2,1) and applies==0 and rec.pending and rec.retry_due)
        assert(rt.deferred_pending==1 and rt:reload_status(f.token)==false)
        assert(not rt:due(rec.retry_due-0.01) and rt:due(rec.retry_due))
        assert(f.creator.fields._Mesh.enabled[1])
        waits=waits+rt.stats.events
        writes=writes+rt.manager.stats.write_attempts
        if glasses then assert(not f.eyewear.enabled[1]); f.eyewear.enabled[1]=true end
        assert(rt:backend_ready(f.token) and not rec.retry_due and rt:due(0))
        assert(rt:drain(true,0) and rt:reload_status(f.token) and applies==1)
        assert(not rt:has_work() and (not glasses or not f.eyewear.enabled[1]))
        assert(f.creator.fields._Mesh.enabled[1] and #rt.errors==0)
        assert(rt:retire(f.entry) and rt.manager.held_refs==0)
        completed=completed+1
    end
    -- An actual in-flight notification or an unready mesh is not a redundant wait.
    for _,mode in ipairs({"same_actor","armor","backend","pending","rejected","material_error","fallback"}) do
        local original=Runtime.new
        local applies=0
        Runtime.new=function(opts)
            opts.clock=function()return 12 end
            local rt=assert(original(opts))
            local fired=false
            rt.wake=function()
                if fired then return end
                fired=true
                local rec=assert(next(rt.deferred_queue))
                if mode=="same_actor" then assert(rt:_event(rec,"region_registered"))
                elseif mode=="armor" then assert(rt:_queue_armor(rec))
                elseif mode=="backend" then
                    assert(rt:backend_ready({actor=rec.object_id,owner=rec.key,input=shared.identity(rec.entry.replacement)}))
                end
            end
            if mode=="pending" or mode=="material_error" then
                local orig=rt.manager.event
                rt.manager.event=function(self,...)
                    local receipt,why=orig(self,...)
                    if not fired then
                        if mode=="material_error" then return nil,"fixture_failed_probe" end
                        receipt.status="pending"
                    end
                    return receipt,why
                end
            elseif mode=="rejected" then
                local prepare=rt.adapter.prepare
                rt.adapter.prepare=function(self,...)
                    local spec,batch=prepare(self,...)
                    batch.rejected[1]={key="fixture",role="eyewear",reason="fixture_missing"}
                    return spec,batch
                end
            end
            return rt
        end
        local head={reference=function()return true end,apply=function()applies=applies+1;return true end}
        local f=fixture(detached,head,true)
        Runtime.new=original
        local rt=f.runtime
        local rec=rt.by_entry[f.entry]
        assert(rt.stats.events==(mode=="fallback" and expected(2,1) or 2),mode)
        assert(not f.eyewear.enabled[1] and f.creator.fields._Mesh.enabled[1],mode)
        if mode=="backend" then
            assert(applies==1 and not rt:has_work() and rt:reload_status(f.token),mode)
        else
            assert(applies==0 and rec.retry_due==13 and rt.deferred_pending==1,mode)
            local before=rt.stats.events
            assert(rt:drain(true,12.9) and rt.stats.events==before)
            assert(rt:drain(true,13) and rt.stats.events==before+1 and rec.retry_due==14)
            assert(rt:backend_ready(f.token) and rt:drain(true,13) and applies==1)
        end
        assert(not rt:has_work() and rt:retire(f.entry) and rt.manager.held_refs==0)
    end
end
assert(writes==2 and completed==4)
report("initial_wait_processes",waits)
report("initial_eyewear_writes",writes)
report("backend_completions",completed)
print("PASS visibility work, typed routes, actor ownership, wait-only scheduling, reentry and late materials")
