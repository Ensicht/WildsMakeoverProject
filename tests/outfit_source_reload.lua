table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Source=require("WildsMakeoverProject.OutfitSource")
local Store=require("WildsMakeoverProject.Config.Store")
local Schema=require("WildsMakeoverProject.Config.Schema")
local Values=require("WildsMakeoverProject.Config.Values")
local Settings=require("WildsMakeoverProject.Remote.Settings")
local Runtime=require("WildsMakeoverProject.Remote.Runtime")
local HunterReload=require("WildsMakeoverProject.Remote.LiveReload")
local HunterQueue=require("WildsMakeoverProject.Remote.ActionQueue")
local Catalog=require("WildsMakeoverProject.Remote.Catalog")
local Selection=require("WildsMakeoverProject.Remote.Selection")
local State=require("WildsMakeoverProject.Remote.State")
local Pool=require("WildsMakeoverProject.SharedPool")
local Policy=require("WildsMakeoverProject.NpcPolicy")
local Reload=require("WildsMakeoverProject.NpcLiveReload")
local App=require("WildsMakeoverProject.App")
local Armor=require("WildsMakeoverProject.ArmorProfile")
local alma="NPC102_00_001"
local function rules(id)
    return {random_mode="session",rules={{action="assign",target={kind="npc",scope="one",id=alma},
        outfits={scope="list",ids={id}}}}}
end
local digits={Helm=3,Body=2,Arm=1,Waist=5,Leg=4}
local function prefab(package,part)
    return package.body:sub(1,-2)..digits[part]..".pfb"
end
local function fixture(options)
    options=options or {}
    local env={now=0,role=0,save_ready=true,resources_ready=true,registered=true,registration=1,fail_write=false,requests=0,wakes=0}
    local disk={schema=3,outfit_source=options.source or "avm",replacement=rules("ch03_035_0012"),
        saved_outfit_replacement=rules("saved_0_001"),npc={random_enabled=false}}
    local storage={load=function(path) if path==Schema.PATH then return Values.copy(disk) end end,
        save=function(_,value) if env.fail_write then return false end;disk=Values.copy(value);return true end,
        list_external_rules=function() return {} end,backup=function() return true end}
    local store=assert(Store.open(storage,Settings,nil,function() return options.frozen or "avm" end))
    local pool=Pool.new(nil,42);pool:configure_replacement(store.index.npc,store.value.replacement.weights)
    local cfg=Schema.remote(store.value,Settings,store.index)
    local selection=Selection.new(cfg);selection:begin_generation(1)
    local runtime=setmetatable({env={shared_pool=pool,fs={glob=function() return {"ArmorVariantManager/ch03_035_0012.json"} end},
        json={load_file=function() return {presets={default={["0"]={mesh_enabled=true}}}} end}},
        modules={Catalog=Catalog,Settings=Settings},now=function() return env.now end,selection=selection,
        config=cfg,state=State.new(selection,{}),native_only={prefixes={}},natural_events_only=true,
        ready=true,driver={faulted=false},stats={},trace=function() end},Runtime)
    local row={slot=1,name="saved",parts={}}
    for _,part in ipairs(Armor.parts) do row.parts[part]={id=57,sub_id=1} end
    local saved={status="ready",snapshot={schema="wmp.saved-outfits.v1",role=0,rows={row}}}
    function saved:refresh()
        self.status=env.save_ready and "ready" or "awaiting_save"
        if env.save_ready then self.snapshot={schema="wmp.saved-outfits.v1",role=env.role,rows=env.empty and {} or {Values.copy(row)}} end
        return env.save_ready
    end
    function saved:index(prefixes)
        return require("WildsMakeoverProject.SavedOutfits").index(self,prefixes)
    end
    runtime.api={loading=function() return env.loading==true end,catalog_available=function() return env.resources_ready end,
        catalog_registration=function() return {usable=env.registered,female_id=env.registration,male_id=2,female_count=100,male_count=100} end,
        resolve_outfit=function(_,id,record,pending)
            if env.resolve then env.resolve(id) end
            if env.missing then return nil,"outfit_not_registered" end
            if env.native_pending then pending();return nil,"mesh_pending" end
            if record then return Catalog.resolve_saved(record,function(body) return {body=body} end,prefab) end
            return Catalog.resolve_prefabs(id,{body=id},prefab)
        end}
    runtime.live_reload=HunterReload.new(runtime,HunterQueue.new())
    local index=assert(runtime:read_avm_index())
    runtime:activate_source(index,Catalog.resolve_index(index,function(id) return runtime.api:resolve_outfit(id) end))
    local policy=Policy.new(pool);policy:configure(Schema.npc(store.value,store.index));policy:begin_generation(1)
    local main=setmetatable({ready=true,store=store,pool=pool,saved_outfits=saved,
        modules={Config=Schema,Settings=Settings},assembly={mode=options.mode or "static",
            frozen_settings={outfit_source=options.frozen or "avm"},saved_outfits_deferred=options.deferred},
        configure_admission=function() return true end}, {__index=App})
    main.service={policy=policy,mark_pending=function() end,refresh_configuration=function()
        policy:configure(Schema.npc(store.value,store.index))
    end}
    main.hunters={runtime=runtime,wake=function() env.wakes=env.wakes+1 end}
    local driver={service=main.service,assembly=main.assembly,native={reload_status=function() return true end}}
    function driver:reload(id)
        local _,_,_,profile=policy:choose({npc_id=id,kind="npc",family="human",generation=1,
            source_ready=true,source_gender=1,life_key="alma"})
        env.requests=env.requests+1
        env.display=profile and profile.parts
        return true,{}
    end
    main.live_reload=Reload.new({driver=driver,reader={ordered_ids={alma}},now=runtime.now,
        ready=function() return not main.outfit_sources.job end,complete=function() return "ready" end})
    main:bind_replacement()
    main.outfit_sources=Source.new(main)
    function env.tick()
        env.now=env.now+0.1
        main.outfit_sources:work();main.live_reload:work()
    end
    function env.finish()
        for _=1,40 do env.tick();if not main.outfit_sources.job and not next(main.live_reload.jobs) then return end end
        error("source transition did not finish: "..tostring(main.outfit_sources.reason))
    end
    return env,main,runtime,row
end

for _,mode in ipairs({"static","dynamic"}) do
    local e,m,r,row=fixture({mode=mode})
    local old_catalog=r.catalog
    e.save_ready=false
    assert(m:set_outfit_source("saved"));e.tick()
    assert(m.store.outfit_source=="avm" and r.catalog==old_catalog and e.requests==0)
    e.save_ready=true;e.finish()
    assert(m.store.outfit_source=="saved" and e.display.Body.id==57 and r.state.saved_source)
    assert(m.live_reload.rows[alma].status=="applied")
    assert(r:live_status(),"source activation must also queue present hunters")
    row.parts.Arm.id=66;m.outfit_sources:refresh();e.finish()
    assert(e.display.Body.id==57 and e.display.Arm.id==66,"same saved slot kept its old parts")
    assert(m:set_outfit_source("avm"));e.finish()
    assert(m.store.outfit_source=="avm" and e.display.Body.id==35 and not r.state.saved_source)
end

do
    local e,m,r=fixture()
    assert(m:set_outfit_source("saved"))
    e.resolve=function() e.resolve=nil;assert(m:set_outfit_source("avm")) end
    e.tick()
    assert(m.store.outfit_source=="avm" and not m.outfit_sources.job and e.requests==0,
        "superseded saved directory was published")
    assert(m:set_outfit_source("saved"));e.fail_write=true;e.finish()
    assert(m.store.outfit_source=="avm" and not r.state.saved_source and e.requests==0)
    assert(m.outfit_sources.status=="failed")
    e.fail_write=false;e.native_pending=true;assert(m:set_outfit_source("saved"));e.tick()
    assert(m.store.outfit_source=="avm" and e.requests==0)
    e.native_pending=false;e.finish()
    assert(m.store.outfit_source=="saved" and e.display.Body.id==57)
end

do
    local e,m,r=fixture()
    e.missing=true;assert(m:set_outfit_source("saved"));e.finish()
    assert(m.store.outfit_source=="avm" and not r.state.saved_source and e.requests==0)
    assert(m.outfit_sources.reason=="no_valid_outfits","unusable saved resources replaced the active source")
    local report=m.outfit_sources:report()
    assert(report.requested=="saved" and report.active=="avm","failed source request disappeared from the report")
end

do
    local e,m=fixture()
    e.registered=false;assert(m:set_outfit_source("saved"));e.tick()
    assert(m.store.outfit_source=="avm" and e.requests==0)
    e.registered=true
    e.resolve=function() e.resolve=nil;e.registration=e.registration+1 end
    e.now=e.now+0.3;e.tick()
    assert(m.store.outfit_source=="avm" and e.requests==0,"changing native dictionaries published a partial source")
    e.finish();assert(e.display.Body.id==57)
end

do
    local e,m=fixture({source="saved",frozen="saved",deferred=true})
    m.assembly.stage, m.assembly.reason="deferred","waiting_for_saved_outfits"
    e.save_ready=false
    m.outfit_sources:refresh();e.tick()
    assert(m.assembly.reason=="waiting_for_saved_outfits" and e.requests==0)
    e.save_ready=true;e.finish()
    assert(e.display.Body.id==57 and m.outfit_sources.overridden,"uncached saved startup still needed a restart")
    assert(m.assembly.reason=="live_catalog_ready" and m.assembly.stage=="deferred")
    e.empty=true;m.outfit_sources:refresh();e.finish()
    assert(not e.display and m.assembly.reason=="live_catalog_empty","empty catalog retained a previous outfit")
    e.empty=false;m.outfit_sources:refresh();e.finish()
    assert(e.display.Body.id==57 and m.assembly.reason=="live_catalog_ready")
    local count=e.requests
    m.outfit_sources:refresh();e.finish()
    assert(e.requests==count,"refreshing the unchanged save rebuilt existing outfits")
end

do
    local e,m,r,row=fixture({source="saved",frozen="saved"})
    local function publish_current()
        m.saved_outfits:refresh()
        local index=m.saved_outfits:index({})
        r:activate_source(index,Catalog.resolve_index(index,function(...) return r.api:resolve_outfit(...) end),m.saved_outfits)
    end
    publish_current()
    local slots={}
    for i=1,5 do slots[i]={57,1} end
    m.assembly.plan={states={{outfit="saved_0_001",gender=1,slots=slots}}}
    m.outfit_sources:refresh();e.finish()
    assert(e.requests==0,"matching frozen saved appearance was needlessly rebuilt")
    -- A script reset reads the latest saved snapshot, while native publication
    -- still owns the earlier slot values under exactly the same saved ID.
    row.parts.Arm.id=66;publish_current()
    m.outfit_sources=Source.new(m);m.outfit_sources:refresh();e.finish()
    assert(e.display.Arm.id==66 and e.requests==1,"reset lost the saved-slot override against the frozen plan")
end

do
    local e,m,r=fixture()
    e.loading=true;assert(m:set_outfit_source("saved"));e.tick()
    assert(e.requests==0 and m.store.outfit_source=="avm")
    r.selection.generation=2;e.loading=false;e.finish()
    assert(m.store.outfit_source=="saved" and e.display.Body.id==57)
    e.role=1;m.outfit_sources:refresh();e.finish()
    assert(r.index.valid.saved_1_001 and not e.display,"another character reused the old role's saved assignment")
end
print("PASS staged source switches, both NPC modes, saved slot updates, cancellation, pending resources and persistence failure")
