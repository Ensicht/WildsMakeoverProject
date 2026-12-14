-- Run from the repository root: lua54 tests/npc_static_input.lua [runtime-root]
local runtime = arg[1] or "src/runtime"
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile(runtime .. "/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local Assembly = require("WildsMakeoverProject.NpcAssembly")
local Driver = require("WildsMakeoverProject.NpcDriver")
local Projection = require("WildsMakeoverProject.NpcProjection")
local Native = require("WildsMakeoverProject.NpcNative")
local Types = require("WildsMakeoverProject.NpcTypes")
local N, sequence = Types.names, 0
local function equal(actual, expected, message)
    assert(actual == expected, (message or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local Object = {}
Object.__index = Object
function Object:get_field(name)
    if self.name == "controller" and name == "_VisualSetting" then return self.current end
    return self.fields[name]
end
function Object:get_type_definition()
    return {get_full_name=function() return self.name end}
end
function Object:set_field(name, value) self.fields[name] = value end
function Object:add_ref() self.wrapper_refs = self.wrapper_refs + 1 end
function Object:call(name)
    if name == "get_URI" then return self.uri end
    if name == "get_Path" then return self.path end
    if name == "get_Appearance" then return self.fields._Appearance end
    if name == "get_PhysiqueStyle" then return 2 end
    if name == "get_Species" then return self.species end
    if name == "get_SkeletonType" then return self.skeleton end
    error("unexpected call " .. name)
end
function Object:get_size() return self.length end
function Object:get_element(index) return self.fields[index] end
local function object(name, fields)
    sequence = sequence + 1
    local result = setmetatable({name=name, fields={}, id=sequence, refs=0, wrapper_refs=0}, Object)
    for _, field in ipairs(Types.instance_fields(name)) do
        local ty = field.type
        if ty == "System.Boolean" then result.fields[field.name] = false
        elseif ty == "System.Single" or ty == "System.Int32" or ty == "System.UInt32"
            or ty == "app.CharacterDef.GENDER" or ty:match("_Fixed$") then result.fields[field.name] = 0
        elseif ty == "System.Nullable`1<System.Single>" then
            result.fields[field.name] = {_HasValue=false, _Value=1}
        elseif ty == "via.Float4" then result.fields[field.name] = {x=0,y=0,z=0,w=0} end
    end
    if name == N.weapon_type then result.fields._Value = 15 end
    for key, value in pairs(fields or {}) do result.fields[key] = value end
    return result
end
local function array(name, count)
    local result = object(name .. "[]")
    result.length = count
    return result
end
local api = {describe=Types.describe, type_name=function(o) return o.name end,
    identity=function(o) return o and o.id end, get_field=function(o,k) return o.fields[k] end,
    set_field=function(o,k,v) o.fields[k]=v; return true end,
    array_length=function(o) return o.length end, new_instance=object, new_array=array,
    retain=function(o) o.refs=o.refs+1; return true end,
    release=function(o) o.refs=o.refs-1; assert(o.refs>=0); return true end,
    prefab_is_empty=function(o) return not o.path end,
    value_key=function(v)
        return table.concat({tostring(v._HasValue),tostring(v._Value),tostring(v.x),tostring(v.y),tostring(v.z),tostring(v.w)}, ":")
    end}
api.clone = function(o) return object(o.name, o.fields) end
local function visual(npc, gender, id, sub)
    local slots = array(N.info, 6)
    for i=0,5 do slots.fields[i] = object(N.info, {_ArmorID=id,_ArmorSubID=sub,_IsInstantiate=false}) end
    local equip = object(N.equip, {_ArmorData=object(N.armor, {_ArmorParts=slots}),
        _WeaponData=object(N.weapon, {_WeaponID=8,_WpType=object(N.weapon_type),
            _CustomPartsConditionList=array(N.condition,0)})})
    equip.uri = npc .. "_original_equip.user"
    return object(N.visual, {_Gender=gender, _HunterEquipData=equip,
        _ModelData=object(N.model, {_ModelInfo=object(N.body, {_Prefab=object(N.prefab),
            _PartsList=array(N.part,0),_MatList=array(N.material,0)}),
            _FaceInfo=object("app.cNpcVisualDataBase.cFaceModelInfo", {_Prefab=object(N.prefab)})})})
end
local prefix = "natives/STM/GameDesign/NPC/Character/"
local nata = "NPC101_00_004"
local alma = "NPC102_00_001"
local nata_path = prefix .. "Main/" .. nata .. "/Data/" .. nata .. "_VisualSetting_99.user.3"
local alma_source = prefix .. "Main/" .. alma .. "/Data/" .. alma .. "_00_VisualSetting.user.3"
local alma_path = prefix .. "WMPStatic/Private/" .. alma .. "/1768eaa571de2580_VisualSetting.user.3"
local slots = {{35,1},{35,1},{35,1},{35,1},{35,1}}
local function key(path) return path:lower():gsub("^natives/stm/", ""):gsub("%.3$", "") end
local function publication(npc, path, source, reason, with_face, options)
    options = options or {}
    local generation = with_face and string.rep("f",32)
    local equipment = prefix .. "WMPStatic/Private/" .. npc .. "/1768eaa571de2580"
        .. (with_face and ("_" .. generation) or "") .. "_Equip.user.3"
    if options.stem then equipment = equipment:gsub("1768eaa571de2580", options.stem) end
    local plan = {asset=path, source_visual=source, npc=npc, canonical=npc,
        outfit="ch03_035_0012", gender=1, slots=slots, hunter_face_required=with_face or nil}
    local material = {asset=path, source_visual=source, npc=npc, canonical=npc,
        outfit=plan.outfit, gender=1, slots=slots, status="materialized", private_equipment=equipment,
        equipment_sha256="gear",visual_sha256="visual"}
    local record = {asset=path,private_equipment=equipment,visual_sha256="visual",equipment_sha256="gear",
        status=reason and "blocked" or "leased",reason=reason}
    if source and not options.generic_shared then
        record.route,record.instance_visual,record.fixed_id,record.source_visual="owned_shared_catalog_relay",path,1,source
    elseif options.composite then
        record.route,record.instance_visual,record.fixed_id="owned_composite_parent_relay",options.composite,1
    end
    if reason and reason:find("lookup_already_observed",1,true) then
        record.status, record.reason, record.public_entrance_closed = "leased", nil, reason
    end
    if record.status == "leased" then
        record.setup_visual = options.setup_visual or options.composite or (source and path)
            or equipment:gsub("_Equip%.", "_input.")
    end
    if with_face then
        material.face_generation, material.private_face = generation, equipment:gsub("Equip", "Face")
        material.face_route, material.face_fixed_id, material.native_core = "process_private_face", options.fixed_id or 4, 1
        record.face_generation, record.private_face = material.face_generation, material.private_face
        record.public_lookup_observation, record.face_publication = "query_observed", "private_verified_before_redirect"
        record.face_source, record.face_sha256 = "preset:17", string.rep("a",64)
    end
    return plan, material, record
end
local function assemble(specs, retained, entrances)
    local plan = {schema="wmp.static-plan.v1", seed=123, states={}, face_sources={"preset:17"}}
    local coverage = {schema="wmp.static-coverage.v1",states={},materialized=0,unsupported=0,retained=0,plan_sha256="plan"}
    local published = {schema="wmp.static-publication.v1",states={},published=0,plan_sha256="plan",settlement_entrances=entrances}
    local resources, loads = {}, {}
    for _, spec in ipairs(specs) do
        local choice, material, record = publication(table.unpack(spec,1,6))
        plan.states[#plan.states+1],coverage.states[#coverage.states+1] = choice, material
        published.states[#published.states+1] = record
        coverage.materialized = coverage.materialized + 1
        if record.status == "leased" then published.published=published.published+1 end
        if record.setup_visual then
            local input = visual(choice.npc, choice.gender, choice.slots[2][1], choice.slots[2][2])
            input.uri, input.fields._ParamPackOwCategory = record.setup_visual, material.native_core
            local equip = input.fields._HunterEquipData
            equip.uri = record.private_equipment
            for i=0,4 do equip.fields._ArmorData.fields._ArmorParts.fields[i].fields._IsInstantiate=true end
            if record.private_face then
                local face = object("app.user_data.CharacterEditAppearance",
                    {_Appearance=object("app.characteredit.tribes.cXXAppearance")})
                face.uri = record.private_face
                input.fields._CharacterEditAppearance = face
            end
            resources[key(record.setup_visual)] = input
        end
    end
    for _, choice in ipairs(retained or {}) do
        plan.states[#plan.states+1] = choice
        coverage.states[#coverage.states+1] = {asset=choice.asset, source_visual=choice.source_visual,
            npc=choice.npc, status="retained"}
        coverage.retained = coverage.retained + 1
    end
    published.publication_evidence = published.published>0 and "files_leased" or "no_files_leased"
    local receipts = {coverage=coverage,publication=published}
    local self = setmetatable({mode="static",stage="frozen",seed=123,plan=plan,accepted={},count=0,
        resources=resources, loads=loads, sdk={create_userdata_global=function(ty, path)
            equal(ty,N.visual,"prepared USER type")
            loads[path] = (loads[path] or 0) + 1
            return resources[path]
        end},
        json={load_string=function(s) return assert(receipts[s]) end},
        api={materialize=function() return "coverage" end,
            peek=function()
                if #specs > 0 then return {stage="published", publication="publication"} end
                return {stage="frozen"}
            end},
        native_face_provider={available=function() return false end},
        face_service={prepare_faces=function() error("static adoption called the live face factory") end}}, Assembly)
    self:prepare()
    assert(self.prepared and self.stage ~= "failed", self.reason)
    return self
end
local function driver(assembly)
    local service = {policy={config={}}, pending={}, scene=function() end, applied=function(self) self.applied_count=(self.applied_count or 0)+1 end,
        select=function(self) self.draws=(self.draws or 0)+1; return {body_id="ch03_099_0002",gender=1,
            parts={Helm={id=99,sub_id=0},Body={id=99,sub_id=0},Arm={id=99,sub_id=0},Waist={id=99,sub_id=0},Leg={id=99,sub_id=0}}} end}
    local native = {reader={fixed_ids={[nata]=4,[alma]=1}},
        valid=function(_, info) return info.valid ~= false end, core_category=function() return 1 end,
        same=function(_,a,b) return a==b end,
        key=function(_,who) return who.id end,
        inspect=function(_,event,owner,incoming)
            return {key=owner.id,life_key=tostring(owner.id),npc_id=owner.npc,source=incoming,source_uri=incoming.uri,
                family="human",route=event,input_event=true,actor_key=owner.id,owner=owner,source_gender=incoming.fields._Gender}
        end,
        accepted=function(_,info,replacement) return info.owner.current==replacement end,
        owns_input=function(_,info,replacement) return info.owner.current==replacement end,
        bind=function(_,info,replacement) info.owner.current=replacement; return function() info.owner.current=info.source end end,
        appearance_source={face_source_revision=1,female_face_pool=true,
            face_on_female=function(_,_,donor) return donor end},
        wrap_hunter_face=function(_,donor) return object("app.user_data.CharacterEditAppearance",{_Appearance=donor}) end,
        hunter_face_prefab=function() local prefab=object(N.prefab); prefab.path="hunter"; return prefab,"hunter" end,
        face_appearance=Native.face_appearance,replacement_hunter_face=Native.replacement_hunter_face,
        female_face_prefab=function(self) return self:hunter_face_prefab() end}
    return Driver.new({api=api,native=native,types=Types,projection=Projection,service=service,assembly=assembly}), service
end
local function owner(npc) local result=object("controller");result.npc=npc;return result end
local function observe_acceptance(driver)
    local seen={accepted={},retired={}}
    driver.live_reload={overrides={},owns=function() return false end,
        observe=function(_,entry) seen.accepted[#seen.accepted+1]=entry end,
        retire=function(_,entry) seen.retired[#seen.retired+1]=entry end}
    return seen
end
local function accept(driver, who, source)
    local rejected=driver.stats.rejected
    local tx, reason = driver:prepare("setup", who, source)
    assert(tx, reason or "no replacement transaction")
    driver:attach(tx)
    who.current=tx.replacement
    driver:finish(tx,true)
    equal(driver.stats.rejected,rejected,"accepted transaction")
    return tx
end

-- The original USER and all of its equipment references already exist before
-- the publisher reports leased files. Late publication cannot change this object.
local original = visual(nata,0,5,0)
original.uri=nata_path
local assembly = assemble({{nata,nata_path,nil,nil,true}, {alma,alma_path,alma_source,"shared_catalog_lookup_already_observed"}})
local d, service = driver(assembly)
local who=owner(nata)
local prepared_nata = assembly.setup_inputs[nata .. ":" .. key(nata_path)]
local ready_nata = assembly.resources[prepared_nata.setup_visual]
equal(assembly:report().verified_instances,0,"file publication is not instance adoption")
local tx=accept(d,who,original)
equal(tx.entry.ticket,nil,"cached USER must use the generated native input without a projection")
equal(tx.replacement,ready_nata,"controller receives the exact generated USER")
equal(tx.replacement.fields._Gender,1,"preloaded Nata gender")
local chest=tx.replacement.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1]
equal(chest.fields._ArmorID,35,"preloaded Nata chest")
equal(chest.fields._ArmorSubID,1,"preloaded Nata chest variant")
equal(chest.fields._IsInstantiate,true,"preloaded Nata armor enabled")
equal(original.fields._Gender,0,"shared original left intact")
equal(original.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1].fields._ArmorID,5,"original equipment left intact")
equal(service.draws,nil,"frozen outfit bypasses interactive selector")
equal(service.applied_count,nil,"static setup does not acknowledge next-process settings")
equal(tx.entry.face_template,"preset:17","frozen face token")
equal(tx.entry.info.source,ready_nata,"visibility receipt points at the accepted USER")
equal(assembly.readback[key(nata_path)],"native_face_visual_readback_mismatch","instance failure recorded")
equal(assembly:report().verified_instances,1,"engine accepted the prepared input")
equal(assembly:report().rebound_instances,1,"cached input adoption is reported")
local old=tx.entry
service.policy.config.enabled=false
d.native.appearance_source.face_source_revision=2
local again=accept(d,who,original)
equal(again.entry,old,"menu edits preserve the accepted static input")
local nested=accept(d,who,old.replacement)
equal(nested.entry,old,"native setup with the same leased input reuses its receipt")
equal(d.stats.built,0,"static setup never builds a projection")
equal(assembly.loads[prepared_nata.setup_visual],1,"the native USER is created once")
local alma_original=visual(alma,1,9,0)
alma_original.uri=alma_source
local alma_tx=accept(d,owner(alma),alma_original)
equal(alma_tx.replacement.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1].fields._ArmorID,35,"cached Alma Catalog uses the leased native appearance")
equal(alma_tx.entry.face_template,nil,"preserved female face ignores current face-pool setting")
equal(d:report().owners[1].static_rebound,true,"owner report identifies the prepared input")
print("PASS preloaded Nata and Alma use the baked outfit and face without projections")

local blocked=assemble({{alma,alma_path,alma_source,"shared_catalog_lookup_already_observed"}})
local bd=driver(blocked)
equal(blocked.publication.states[1].public_entrance_closed,"shared_catalog_lookup_already_observed","public relay remains closed")
equal(bd:needs_inputs(),true,"private lease observes setup even when no public entrance is available")
accept(bd,owner(alma),alma_original)
print("PASS private-only publication with a previously queried Catalog")

local unobserved=assemble({{alma,alma_path,alma_source}})
local ud=driver(unobserved)
equal(unobserved.publication.published,1,"unobserved query permits file publication")
accept(ud,owner(alma),alma_original)
equal(unobserved:report().verified_instances,1,"leased input reaches native setup")
equal(unobserved:report().rebound_instances,1,"original input proves missed relay without access logging")
print("PASS unobserved early lookup with leased private relay")

-- The generic shared publisher emits the already actor-private VisualSetting
-- as its setup resource. Unlike a catalog or composite relay, it has no fixed_id.
-- These are the actor and asset stem present in PID 37520's leased payload.
local shared_actor = "NPC111_50_023"
local shared_stem = "5c51abf62cfa799d"
local shared_source = prefix .. "Main/NPC101_00_002/Data/NPC101_00_002_VisualSetting.user.3"
local shared_path = prefix .. "WMPStatic/Private/" .. shared_actor .. "/" .. shared_stem .. "_VisualSetting.user.3"
local shared_options = {generic_shared=true, stem=shared_stem, fixed_id=-23}
local shared_orig = visual(shared_actor,1,9,0)
shared_orig.uri = shared_source
local shared = assemble({{shared_actor,shared_path,shared_source,nil,true,shared_options},
    {nata,nata_path,nil,nil,true}})
local shared_driver, shared_service = driver(shared)
shared_driver.native.reader.fixed_ids[shared_actor] = shared_options.fixed_id
local shared_inspect = shared_driver.native.inspect
shared_driver.native.inspect = function(self, event, who, incoming)
    local info = shared_inspect(self,event,who,incoming)
    info.state_native_id = who.native_id
    return info
end
local unverified = owner(shared_actor)
unverified.native_id = false
equal(shared_driver:prepare("setup",unverified,shared_orig),nil,"shared public URI cannot identify the receiving actor")
equal(accept(shared_driver,owner(shared_actor),shared_orig).entry.face_template,"preset:17",
    "generic shared setup keeps the generated face")
equal(shared:report().rebound_instances,1,"generic shared visual reaches native setup")
equal(shared_driver.stats.built,0,"generic shared fixed outfit has no dynamic projection")
equal(shared_service.draws,nil,"generic shared outfit uses the frozen choice")
equal(shared:report().binding_rejections,nil,"generic shared receipt is valid")
print("PASS leased generic shared visual may serve as setup without catalog relay metadata")

local composite_asset = prefix .. "Main/" .. alma .. "/Data/" .. alma .. "_01_VisualSetting.user.3"
local composite = assemble({{alma,composite_asset,nil,nil,false,{composite=alma_path}}})
local composite_driver = driver(composite)
local composite_orig = visual(alma,1,9,0)
composite_orig.uri = composite_asset
equal(accept(composite_driver,owner(alma),composite_orig).entry.face_template,nil,
    "composite relay keeps the native face when no replacement is planned")
equal(composite_driver.stats.built,0,"composite setup keeps the baked input")
print("PASS composite relay using its leased visual preserves the native face")

local invalid_shared = {generic_shared=true, stem=shared_stem, setup_visual=alma_path}
local partial = assemble({{shared_actor,shared_path,shared_source,nil,false,invalid_shared},
    {nata,nata_path,nil,nil,true}})
local partial_driver, partial_service = driver(partial)
equal(partial:report().binding_rejections[1].reason,"private_setup_visual_changed","wrong actor's setup path is rejected")
equal(partial:report().publication.published,2,"native publication is retained for cleanup")
equal(partial_driver:prepare("setup",owner(shared_actor),shared_orig),nil,"invalid state has no fallback")
equal(accept(partial_driver,owner(nata),original).entry.static_input,true,"valid row survives the invalid setup")
equal(partial_driver.stats.built,0,"partial binding uses no dynamic projection")
equal(partial_service.draws,nil,"partial binding does not reroll affected roles")
print("PASS invalid setup receipt is row-local and keeps other baked outfits")

local conflict=assemble({{alma,alma_path,alma_source,"loose_file_conflict"}})
local cd=driver(conflict)
equal(cd:prepare("setup",owner(alma),alma_original),nil,"publisher conflict remains blocked")
equal(d:prepare("setup",owner("NPC100_00_001"),alma_original),nil,"unplanned NPC is untouched")
local invalid_owner=owner(alma)
d.native.valid=function() return false end
equal(d:prepare("setup",invalid_owner,alma_original),nil,"invalid receiver is untouched")
print("PASS conflicts, unplanned NPCs and invalid receivers remain excluded")

local encounter_state={npc=alma,asset=alma_path,source_visual=alma_source,reason="encounter_random"}
local alma_fixed=visual(alma,1,9,0)
alma_fixed.uri=prefix .. "Main/" .. alma .. "/Data/" .. alma .. "_01_VisualSetting.user.3"
local encounter_assembly=assemble({{nata,nata_path,nil,"loose_file_conflict"},{alma,alma_fixed.uri}}, {encounter_state})
local encounter_driver, encounter_service=driver(encounter_assembly)
encounter_driver.native.appearance_source.female_face_pool=false
local encounter_owner=owner(alma)
equal(encounter_driver:prepare("setup",owner(nata),original),nil,"static file conflict must not trigger a live draw")
equal(encounter_driver:prepare("setup",owner(nata),alma_original),nil,"an encounter route belongs to its planned actor")
equal(accept(encounter_driver,owner(alma),alma_fixed).entry.static_input,true,
    "the same actor's fixed state still adopts its prepared USER")
equal(encounter_service.draws,nil,"blocked targets did not select a live outfit")
local encounter_tx=accept(encounter_driver,encounter_owner,alma_original)
equal(encounter_tx.entry.outfit,"ch03_099_0002","an encounter selects its runtime outfit")
equal(encounter_tx.entry.static_input,nil,"encounter outfit is an in-memory projection")
equal(accept(encounter_driver,encounter_owner,encounter_owner.current).reused,true,
    "an encounter still routes through its original URI after receiving its own projection")
print("PASS automatic encounters use the runtime path without bypassing static publication conflicts")

local encounter_only=assemble({},{encounter_state})
equal(encounter_only.reason,"encounter_runtime","encounter-only plan completes without publishing files")
local encounter_only_driver=driver(encounter_only)
equal(encounter_only_driver:needs_inputs(),true,"encounter draw needs hooks without a static lease")
encounter_only_driver.native.appearance_source.female_face_pool=false
accept(encounter_only_driver,owner(alma),alma_original)

local successful=assemble({{alma,alma_source}})
local sd=driver(successful)
local adopted=visual(alma,1,35,1)
adopted.uri=alma_source
adopted.fields._HunterEquipData.uri=successful.accepted[key(alma_source)].private_equipment
for i=0,4 do adopted.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[i].fields._IsInstantiate=true end
local static_observation=observe_acceptance(sd)
local stable=accept(sd,owner(alma),adopted)
equal(stable.passthrough,true,"adopted static input passes through")
equal(sd.stats.built,0,"successful static NPC allocates no dynamic projection")
equal(successful:report().verified_instances,1,"actual static adoption counted")
equal(successful:report().rebound_instances,0,"native route requires no input rewrite")
equal(static_observation.accepted[1],stable.entry,"first frozen static adoption notifies completion observer")
local reused_static=accept(sd,stable.info.owner,adopted)
equal(reused_static.entry,stable.entry,"same static input reused")
equal(#static_observation.accepted,2,"reused static input notifies the deduplicating observer")
sd:retire(stable.entry)
equal(static_observation.retired[1],stable.entry,"static input retirement cancels its completion observer")
print("PASS existing successful static instance stays static")

local failed=assemble({{alma,alma_path,alma_source,"shared_catalog_lookup_already_observed"}})
local fd=driver(failed)
local fw=owner(alma)
local rejected=assert(fd:prepare("setup",fw,alma_original))
fd:attach(rejected)
fd:finish(rejected,false)
equal(fw.current,alma_original,"rejected engine input rolled back")
equal(fd.count,0,"rejected engine input not published")
equal(failed:report().rebound_instances,0,"rejection grants no acceptance receipt")
equal(rejected.entry.disposed,true,"rejected static input released")
local accepted=accept(fd,fw,alma_original)
fd:scene(1)
equal(accepted.entry.disposed,true,"scene retirement releases the accepted static input")
equal(fd.count,0,"scene ownership retired")
print("PASS rejection rollback and scene retirement")

local dd, dynamic_service=driver({mode="dynamic"})
local natural_observation=observe_acceptance(dd)
-- Dynamic mode keeps its existing selector and appearance behavior.
dd.native.appearance_source.female_face_pool=false
local dyn=accept(dd,owner(alma),alma_original)
equal(dyn.replacement.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1].fields._ArmorID,99,"dynamic selector still controls outfit")
equal(dynamic_service.draws,1,"dynamic selector invoked")
equal(dynamic_service.applied_count,1,"dynamic rule acknowledged")
equal(dyn.entry.static_input,nil,"dynamic instance stays on its original pipeline")
equal(natural_observation.accepted[1],dyn.entry,"natural dynamic setup notifies completion observer")
print("PASS dynamic mode unchanged")

local Menu = require("WildsMakeoverProject.Menu")
for language, expected in pairs({zh="已用预生成外观替换 1 次缓存输入",en="1 cached inputs replaced with prepared appearances"}) do
    local printed={}
    local imgui={same_line=function() end,tree_pop=function() end,
        separator=function() end, button=function() return false end,
        checkbox=function() return false end, begin_table=function() return false end,
        text=function(value) printed[#printed+1]=value end,
        tree_node=function(label) return label:find("##WildsMakeoverProject",1,true)~=nil
            or label:find("##WMPDiagnostics",1,true)~=nil end}
    local menu=setmetatable({checkbox=function() end,feedback=function() end,settings=Menu.diagnostics,language=function() end,
        replacement={draw=function() end}},Menu)
    menu:draw(imgui,{ready=true,replacement=true,active_npc_mode="static",assembly=blocked,
        store={value={general={language=language,enabled=true},npc={replacement_mode="static"},skeleton={}}}})
    assert(table.concat(printed,"|"):find(expected,1,true),"prepared input count missing: " .. language)
end
print("PASS prepared input status in Chinese and English")

local LiveReload = require("WildsMakeoverProject.NpcLiveReload")
local function live_fixture(assembly, npc, original, options)
    options = options or {}
    local d, service = driver(assembly)
    local who, holder = owner(npc), object("param_holder")
    holder.controller = who
    local clock, requests, baseline_reads, scope_depth = 0, 0, 0, 0
    d.native.with_global_frame = function(callback)
        if options.no_prebuild_scope then return nil,"native_global_frame_context_unavailable" end
        scope_depth=scope_depth+1
        local values=table.pack(pcall(callback))
        scope_depth=scope_depth-1
        if not values[1] then error(values[2],0) end
        return table.unpack(values,2,values.n)
    end
    local baseline_path = options.baseline_path or "WMPBaseline/" .. npc .. ".user"
    local baseline_original, baseline_published = original.uri, false
    assembly.api = assembly.api or {}
    assembly.api.baseline = function(asset)
        baseline_reads = baseline_reads + 1
        if key(asset) == key(baseline_path) then
            if not baseline_published or options.reject_private_alias then return nil, "baseline_unknown_asset" end
        else
            assert(key(asset) == key(baseline_original) or key(asset) == key(npc == nata and nata_path or alma_path),
                "baseline requested for another visual: " .. tostring(asset))
        end
        baseline_published = true
        return baseline_path, baseline_original
    end
    assembly.sdk = assembly.sdk or {}
    assembly.sdk.create_userdata=function(_, path)
        equal(path, baseline_path, "baseline resource path")
        return not options.baseline_pending and (options.baseline_source or original) or nil
    end
    service.policy.invalidate_npcs = function(_, targets)
        assert(targets[npc], "the changed outfit target must be invalidated")
    end
    local face_service = d.native.appearance_source
    face_service.face_sources = {}
    face_service.female_source = function(self, id, _, prepare, same_gender)
        service.current_faces = (service.current_faces or 0) + 1
        equal(id, npc, "current face selection target")
        if options.face_pending then return nil, "face_sources_pending" end
        if options.require_prebuild_scope and scope_depth==0 then
            return nil,"face_sources_pending",{source="preset:17",managed_step="npc_private_face_unavailable",
                error="sol_lua_push: appearance returned outside global frame"}
        end
        local donor = object("app.characteredit.protagonist.cXXAppearance")
        local result, reason = prepare(self, donor, "hunter", "current-face")
        return result, result and "current-face" or reason
    end
    face_service.snapshot_face_source = function(_, donor) return object(donor.name, donor.fields) end
    face_service.face_on_female = function(_, _, donor) return object(donor.name, donor.fields) end
    local inspect = d.native.inspect
    if options.family == "wyverian_small" then
        d.native.reader.species, d.native.reader.skeletons = {HUMAN=0, RYUJIN=2}, {RYUJIN_NML=4, RYUJIN_SML=5}
        d.native.reader.family = require("WildsMakeoverProject.NpcReader").family
    end
    if options.typed_key then
        d.native.key = function(_, target) return "app.mcNpcVisualController:" .. tostring(target.id) end
    end
    d.native.inspect = function(self, event, target, incoming, ...)
        if target == holder then
            local info = inspect(self, event, who, incoming, ...)
            info.key, info.owner, info.input_event = holder.id, holder, false
            return info
        end
        local info = inspect(self, event, target, incoming, ...)
        info.key = self:key(target)
        info.family = options.family or info.family
        if options.scene_npc then info.context, info.accept_field = true, "_VisualSetting" end
        return info
    end
    d.native.reload_target = function(_, id)
        equal(id, npc, "reload target")
        if options.not_loaded then return nil,"npc_not_loaded" end
        return {owner=who, source=who.current, actor=who.id}
    end
    d.native.request_reload = function(_, target, replacement, owned_input, is_accepted, _, edit_face)
        options.edit_face = edit_face
        equal(scope_depth,0,"prebuild scope did not close before the native request")
        requests = requests + 1
        local prepared = assert(d.explicit_reload, "projection must exist before requesting native rebuild")
        equal(target.owner,who,"native request retains the resolved actor")
        equal(replacement,prepared.replacement,"native request receives the prepared input")
        equal(owned_input,prepared.previous and prepared.previous.replacement,"native request receives only the prior owned input")
        equal(is_accepted(),false,"native request can query acceptance before submission")
        options.last_transaction = prepared
        equal(prepared.finished, nil, "prebuilt transaction remains unsubmitted")
        if options.no_hook then return end
        if options.reselect then
            equal(d:prepare("reselect", holder, original), nil, "entity reselect cannot create a second projection")
        end
        local hook = assert(d:prepare("recreate", who, options.incoming or who.current))
        equal(hook, prepared, "recreate hook consumes the prebuilt transaction")
        equal(hook.consumed, true, "prebuilt transaction is consumed once")
        d:attach(hook)
        if options.accept ~= false then
            -- requestVisualRecreate synchronously calls the separately hooked
            -- setup before its own post hook accepts the outer transaction.
            local retired=d.stats.retired
            local setup=d:prepare("setup",who,hook.replacement)
            options.inner_setup=setup
            if setup then d:attach(setup) end
            who.current=setup and setup.replacement or hook.replacement
            if setup then d:finish(setup,true) end
            options.inner_owner=d.entries[who.id]
            options.inner_retired=d.stats.retired-retired
        end
        d:finish(hook, options.accept ~= false)
        equal(is_accepted(),options.accept ~= false,"native cleanup observes the final synchronous acceptance")
    end
    d.native.reload_status = function(_, _, token)
        equal(token.owner, d.native:key(who), "render receipt owner")
        equal(token.input, who.current.id, "render receipt input")
        if options.model_pending then return false, "model_pending" end
        return true
    end
    local reload = LiveReload.new({driver=d, reader={ordered_ids={npc}}, now=function() return clock end,
        ready=function() return not options.loading end, complete=function() return "ready" end})
    d.live_reload = reload
    return {driver=d, service=service, who=who, reload=reload, options=options,
        advance=function() clock=clock+0.2 end, requests=function() return requests end,
        baseline_reads=function() return baseline_reads end}
end
local function chest_id(input)
    return input.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1].fields._ArmorID
end
local function request_live(fixture, changes)
    fixture.reload:configure(changes)
    fixture.reload:work()
    return fixture.reload:report().instances[fixture.who.npc]
end

do
    local assembly = assemble({{nata,nata_path,nil,nil,true}})
    local fixture = live_fixture(assembly,nata,original,{scene_npc=true,typed_key=true})
    local row = assembly.setup_inputs[nata .. ":" .. key(nata_path)]
    local input = assembly.resources[row.setup_visual]
    local model = input.fields._ModelData
    input.fields._ModelData = nil
    local tx, reason = fixture.driver:prepare("setup",fixture.who,original)
    equal(tx,nil,"an incomplete baked USER cannot enter native setup")
    equal(reason,"static_userdata_pending","asynchronous USER load is visible")
    fixture.who.current = original
    fixture.options.not_loaded = true
    fixture.reload:work()
    equal(fixture.reload:report().pending,true,"a newly instantiating owner remains eligible")
    fixture.options.not_loaded = false
    fixture.advance()
    fixture.reload:work()
    equal(fixture.requests(),0,"pending USER cannot submit a rebuild")
    equal(assembly.loads[row.setup_visual],1,"pending USER retains the same native root")
    input.fields._ModelData = model
    fixture.advance(); fixture.reload:work()
    equal(fixture.requests(),1,"ready USER submits one native rebuild")
    equal(fixture.who.current,input,"retry submits the exact prepared USER")
    equal(fixture.driver.stats.built,0,"retry performs no dynamic projection")
    equal(assembly:report().rebound_instances,1,"ready retry reaches native acceptance")
    fixture.advance(); fixture.reload:work()
    equal(fixture.reload.rows[nata].status,"applied","prepared rebuild reaches model and backend completion")
    equal(fixture.reload:owns(nata),false,"startup adoption does not change menu rules")
end

do
    local assembly = assemble({{alma,alma_path,alma_source}})
    local fixture = live_fixture(assembly,alma,alma_original,{scene_npc=true})
    local row = assembly.setup_inputs[alma .. ":" .. key(alma_source)]
    local input = assembly.resources[row.setup_visual]
    local model = input.fields._ModelData
    input.fields._ModelData = nil
    equal(fixture.driver:prepare("setup",fixture.who,alma_original),nil)
    local other = visual(alma,1,9,0)
    other.uri = alma_source
    fixture.who.current = other
    input.fields._ModelData = model
    fixture.reload:work()
    equal(fixture.requests(),0,"a different native input invalidates the queued rebuild")
    equal(fixture.who.current,other,"the obsolete setup did not replace the new input")
    equal(fixture.reload.rows[alma].reason,"reload_owner_changed")
end
print("PASS asynchronous prepared USER is retained and only retried for its original owner and input")

local function late_fixture()
    local assembly = assemble({{alma,alma_path,alma_source,"shared_catalog_lookup_already_observed"}})
    local fixture = live_fixture(assembly,alma,alma_original,{scene_npc=true,typed_key=true})
    fixture.who.current = alma_original
    local row = assert(assembly.setup_inputs[alma .. ":" .. key(alma_source)])
    equal(assembly:closed_setup(alma, alma_source),true,"the sealed original entrance is closed")
    fixture.reload:queue_publication(assembly.closed_setup_ids)
    return fixture, assembly, assembly.resources[row.setup_visual]
end

do
    local fixture, assembly, input = late_fixture()
    fixture.options.loading = true
    local model = input.fields._ModelData
    input.fields._ModelData = nil
    fixture.reload:work()
    equal(fixture.requests(),0,"a late publication cannot rebuild during loading")
    fixture.options.loading = false
    fixture.advance(); fixture.reload:work()
    equal(fixture.requests(),0,"the private USER must finish loading before the rebuild")
    equal(fixture.reload.jobs[alma].prepared.owner,fixture.driver.native:key(fixture.who),"retry pins the actual controller")
    equal(fixture.reload.jobs[alma].prepared.input,alma_original.id,"retry pins the actual visual root")
    input.fields._ModelData = model
    fixture.advance(); fixture.reload:work()
    equal(fixture.requests(),1,"only the missed controller rebuilds")
    equal(fixture.who.current,input,"the unchanged controller receives the original frozen choice")
    equal(fixture.driver.stats.built,0,"late publication never builds a projection")
    equal(fixture.service.draws,nil,"late publication never recomputes the draw")
    equal(assembly:report().rebound_instances,1)
    fixture.advance(); fixture.reload:work()
    equal(fixture.reload.rows[alma].status,"applied")
    fixture.reload:queue_publication(assembly.closed_setup_ids)
    fixture.advance()
    equal(fixture.reload:work(),false,"the publication cannot queue itself again")
    equal(fixture.requests(),1)
end

do
    local fixture, _, input = late_fixture()
    local model = input.fields._ModelData
    input.fields._ModelData = nil
    fixture.reload:work()
    local replacement = visual(alma,1,9,0)
    replacement.uri = alma_source
    fixture.who.current = replacement
    input.fields._ModelData = model
    fixture.advance(); fixture.reload:work()
    equal(fixture.requests(),0,"the same URI is insufficient after current input changes")
    equal(fixture.who.current,replacement)
    equal(fixture.reload.rows[alma].reason,"reload_owner_changed")
end

for _, kind in ipairs({"already_private","foreign_visual","not_loaded","disabled","overridden"}) do
    local fixture, _, input = late_fixture()
    if kind == "already_private" then
        fixture.who.current = input
    elseif kind == "foreign_visual" then
        local foreign = visual(alma,1,9,0)
        foreign.uri = "GameDesign/NPC/Foreign/VisualSetting.user"
        fixture.who.current = foreign
    elseif kind == "not_loaded" then
        fixture.options.not_loaded = true
    elseif kind == "disabled" then
        fixture.service.policy.disabled_reason = function() return "npc_disabled" end
    else
        fixture.reload.overrides[alma] = {outfit=true}
    end
    fixture.reload:work()
    equal(fixture.requests(),0,kind .. " cannot trigger an automatic private rebuild")
    equal(fixture.driver.stats.built,0)
    equal(fixture.service.draws,nil)
    equal(fixture.reload:report().pending,false)
end

do
    local fixture, assembly, input = late_fixture()
    fixture.reload:scene()
    fixture.reload:queue_publication(assembly.closed_setup_ids)
    equal(fixture.reload:work(),false,"leaving the scene cancels the old publication retry")
    equal(fixture.requests(),0)
    local tx = accept(fixture.driver,fixture.who,alma_original)
    equal(tx.replacement,input,"the next scene naturally receives the same published input")
end
print("PASS one closed publication uses its frozen native input once per current owner")

-- Explicit prebuild runs on the Lua update callback, outside a native input
-- event. The appearance factory must hand its result to a retained ticket
-- before the engine can process deferred releases at the end of that scope.
do
    local native=visual(alma,1,0,0);native.uri=alma_source
    local guarded=live_fixture(assemble({{alma,alma_path,nil,alma_source}}),alma,native,{require_prebuild_scope=true})
    guarded.who.current=native
    local select=guarded.service.select
    for i,id in ipairs({35,34,57,66,35}) do
        guarded.service.select=function(self)
            local profile=select(self)
            profile.body_id=("ch03_%03d_0012"):format(id)
            for _,pair in pairs(profile.parts) do pair.id,pair.sub_id=id,1 end
            return profile
        end
        local row=request_live(guarded,{outfits={[alma]=true}})
        equal(row.status,"accepted","face factory ran outside the explicit prebuild frame")
        equal(guarded.requests(),i,"protected prebuild never reached native recreation")
        guarded.advance();guarded.reload:work()
        equal(guarded.reload.rows[alma].status,"applied","protected prebuild did not finish")
    end
    guarded.options.no_prebuild_scope=true
    local row=request_live(guarded,{outfits={[alma]=true}})
    equal(row.status,"failed","unavailable native scope reported success")
    equal(row.reason,"native_global_frame_context_unavailable","scope failure detail lost")
    equal(guarded.requests(),5,"failed scope still submitted a native request")
end
print("PASS repeated explicit face prebuilds retain native temporaries inside GlobalFrame and reject missing context")

-- A prepared static input is replaced in place, and its per-process edit
-- remains authoritative when the native game later sends the old source again.
local live_assembly=assemble({{nata,nata_path,nil,nil,true}})
local live=live_fixture(live_assembly,nata,original)
local initial=accept(live.driver,live.who,original)
equal(initial.entry.static_rebound,true,"initial live target is the prepared static USER")
local accepted_before=live.driver.stats.accepted
local row=request_live(live,{outfits={[nata]=true}})
equal(row.status,"accepted","native acceptance is reported before model readiness")
equal(live.options.inner_setup,nil,"native nested setup uses the submitted input without another transaction")
equal(live.options.inner_owner,initial.entry,"prior owner survives until the outer post hook")
equal(live.options.inner_retired,0,"nested setup cannot retire the prior owner")
equal(live.driver.stats.accepted,accepted_before+1,"outer recreate records a single acceptance")
equal(live.service.draws,1,"outer recreate selects the outfit once")
equal(chest_id(live.who.current),99,"current NPC immediately uses the edited outfit")
equal(live.driver.entries[live.who.id].source,original,"live projection uses the verified original")
equal(live.baseline_reads(),1,"private static URI resolves to its original baseline")
equal(live.driver.entries[live.who.id].info.source_uri,original.uri,"live override inherits original visual identity")
equal(live.driver.entries[live.who.id].info.source_gender,0,"live override inherits original input gender")
equal(live.driver.entries[live.who.id].live_override,true,"live owner uses the edited rule")
equal(live.service.current_faces,1,"live outfit uses the current face service")
equal(live_assembly:report().rebound_instances,1,"live override leaves the startup acceptance count unchanged")
live.options.model_pending=true
live.advance();live.reload:work()
equal(live.reload:report().instances[nata].status,"accepted","unfinished model cannot be reported applied")
live.options.model_pending=false
live.advance();live.reload:work()
equal(live.reload:report().instances[nata].status,"applied","completed model receives applied receipt")
local natural=accept(live.driver,live.who,original)
equal(chest_id(natural.replacement),99,"later natural input retains edited outfit")
equal(natural.entry.live_override,true,"later input retains live ownership")
print("PASS prepared input to immediate override, render completion and later natural input")

-- Re-submitting an already selected outfit reuses the published entry. Its
-- visibility certificate retains the accepted info table, not the fresh hook receipt.
local reused_owner = live.driver.entries[live.who.id]
local visibility_info = reused_owner.info
row = request_live(live,{outfits={[nata]=true}})
equal(live.options.last_transaction.reused,true,"same outfit reuses the accepted projection")
equal(live.driver.entries[live.who.id],reused_owner,"same outfit retains the published owner")
equal(reused_owner.info,visibility_info,"reused explicit hook must preserve the accepted visibility receipt")
equal(row.status,"accepted","same outfit accepts a new native request")
live.options.accept=false
row = request_live(live,{outfits={[nata]=true}})
equal(row.status,"failed","rejected reused request is reported separately")
equal(reused_owner.info,visibility_info,"rejected reused hook must preserve the prior visibility receipt")
live.options.accept=true
print("PASS repeated explicit reuse preserves the accepted visibility receipt on success and rejection")

local cancel_baseline=visual(nata,0,5,0)
cancel_baseline.uri=original.uri
local cancel_live=live_fixture(assemble({{nata,nata_path,nil,nil,true}}),nata,original,{baseline_source=cancel_baseline})
accept(cancel_live.driver,cancel_live.who,original)
request_live(cancel_live,{outfits={[nata]=true}})
equal(cancel_live.baseline_reads(),1,"static edit initially side-loads the verified baseline")
local cancel_selections=0
cancel_live.service.select=function() cancel_selections=cancel_selections+1;return nil,"disabled",7 end
local cancel_owner=cancel_live.driver.entries[cancel_live.who.id]
local cancel_input=cancel_live.who.current
local cancel_accepted,cancel_retired=cancel_live.driver.stats.accepted,cancel_live.driver.stats.retired
cancel_live.options.accept=false
row=request_live(cancel_live,{outfits={[nata]=true}})
equal(row.status,"failed","outer restore rejection is not accepted")
equal(cancel_live.who.current,cancel_input,"outer restore rejection rolls back to the displayed input")
equal(cancel_live.driver.entries[cancel_live.who.id],cancel_owner,"outer restore rejection retains the prior owner")
equal(cancel_live.driver.stats.accepted,cancel_accepted,"rejected restore does not add an acceptance")
equal(cancel_live.driver.stats.retired,cancel_retired,"rejected restore does not retire the prior owner")
equal(cancel_live.baseline_reads(),1,"rejected restore does not side-load another original")
cancel_live.options.accept=true
cancel_selections=0
row=request_live(cancel_live,{outfits={[nata]=true}})
equal(row.status,"accepted","outer restore alone accepts the original input")
equal(cancel_live.options.inner_setup,nil,"nested restore setup does not create another transaction")
equal(cancel_live.options.inner_owner,cancel_owner,"nested restore setup preserves the prior owner")
equal(cancel_live.options.inner_retired,0,"nested restore setup cannot retire the prior owner")
equal(cancel_selections,1,"restore selects current policy once")
equal(cancel_live.driver.stats.accepted,cancel_accepted+1,"outer restore records a single acceptance")
equal(cancel_live.driver.stats.retired,cancel_retired+1,"outer restore retires the prior owner once")
equal(cancel_live.who.current,cancel_baseline,"cancelling a live override restores its held original input")
equal(cancel_live.baseline_reads(),1,"cancellation reuses the held baseline")
equal(cancel_live.driver.count,0,"cancelled override retires projection ownership")
print("PASS a prepared input override and cancellation reuse the verified original source")

-- A process that started with no replacement rule still receives the game's
-- original input. Its first live assignment must not replace that source with
-- an independently side-loaded copy.
local retained_assembly=assemble({})
retained_assembly.plan.states={{npc=alma,asset=alma_path,source_visual=alma_source}}
local retained_original=visual(alma,1,9,0)
retained_original.uri=alma_source
local newly_enabled=live_fixture(retained_assembly,alma,retained_original)
newly_enabled.who.current=retained_original
equal(newly_enabled.driver.count,0,"retained original has no prior WMP ownership")
row=request_live(newly_enabled,{outfits={[alma]=true}})
equal(row.status,"accepted","first live assignment admits a retained original NPC")
equal(chest_id(newly_enabled.who.current),99,"first live assignment equips the selected outfit")
equal(newly_enabled.driver.entries[newly_enabled.who.id].source,retained_original,"first assignment retains the actual game input")
equal(newly_enabled.baseline_reads(),0,"first assignment reuses a planned retained original")
equal(retained_assembly:retained_original(alma,alma_source),true,"retained source_visual identifies original input")
equal(retained_assembly:retained_original(alma,alma_path),true,"retained asset identifies original input")
equal(retained_assembly:retained_original(nata,alma_source),false,"retained source cannot authorize another NPC")
equal(retained_assembly:retained_original(alma,nata_path),false,"retained plan cannot authorize another visual")
equal(retained_assembly:retained_original(alma,nil),false,"missing URI cannot authorize an original input")
newly_enabled.service.select=function() return nil,"disabled",7 end
request_live(newly_enabled,{outfits={[alma]=true}})
equal(newly_enabled.who.current,retained_original,"cancellation returns the actual initial game input")
equal(newly_enabled.baseline_reads(),0,"first assignment and cancellation avoid side-loading")
equal(newly_enabled.driver.count,0,"cancelled first assignment retires projection ownership")
print("PASS retained original to first live assignment and cancellation without side-loading")

-- The engine can pass the original again to recreate and then setup, even
-- when the first setup already accepted WMP's live input. During a saved
-- catalog refresh this state might never have had a published replacement.
do
    for _, data in ipairs({{alma,alma_path,alma_source},{nata,nata_path,nata_path}}) do
        local id,asset,uri=table.unpack(data)
        local a=assemble({})
        a.plan.states={{npc=id,asset=asset,source_visual=uri}}
        local input=visual(id,1,9,0)
        input.uri=uri
        local f=live_fixture(a,id,input,{scene_npc=true,typed_key=true,not_loaded=true,baseline_pending=true})
        -- REF uses string keys in the normal live-observation queue.
        f.who.id=tostring(f.who.id)
        f.driver.api=setmetatable({identity=function(o) if o then return tostring(o.id) end end},{__index=f.driver.api})
        f.driver.native.reload_status=function(self,actor,token)
            equal(actor,id)
            equal(token.owner,self:key(f.who))
            equal(token.actor,f.who.id)
            equal(token.input,tostring(f.who.current.id))
            return true
        end
        f.who.current=input
        equal(request_live(f,{outfits={[id]=true}}).status,"not_loaded")
        f.options.not_loaded=false
        local first=accept(f.driver,f.who,input)
        local expected=first.replacement
        equal(f.baseline_reads(),0)
        equal(chest_id(expected),99)
        for _,event in ipairs({"recreate","setup","recreate"}) do
            local tx,why=f.driver:prepare(event,f.who,input)
            assert(tx, event .. " lost retained stock input: " .. tostring(why))
            f.driver:attach(tx)
            if event=="recreate" then
                -- The controller can forward its received input to setup.
                local child=accept(f.driver,f.who,tx.replacement)
                equal(child.replacement,expected,"nested setup must not clone again")
            else
                f.who.current=tx.replacement
            end
            f.driver:finish(tx,true)
            assert(tx.accepted and tx.reused,"same live input must remain accepted")
            equal(f.who.current,expected,"same original must not trigger a second clone")
        end
        equal(f.baseline_reads(),0,"accepted stock input does not require a private baseline")
        f.advance(); f.reload:work()
        equal(f.reload.rows[id].status,"applied")
        equal(f.requests(),0,"no extra native reload is needed")
        equal(f.driver.count,1)
        equal(f.driver.stats.built,1)
        f.service.select=function() return nil,"disabled",7 end
        request_live(f,{outfits={[id]=true}})
        equal(f.who.current,input,"restore to the original seen by the game")
        equal(f.baseline_reads(),0)
    end
    -- A different incoming object does not inherit the previous receipt
    -- just because it advertises the same URI.
    local a=assemble({})
    a.plan.states={{npc=alma,asset=alma_path,source_visual=alma_source}}
    local changed=live_fixture(a,alma,retained_original,{baseline_pending=true})
    changed.who.current=retained_original
    request_live(changed,{outfits={[alma]=true}})
    local another=visual(alma,1,9,0)
    another.uri=alma_source
    local before=changed.who.current
    local tx,reason=changed.driver:prepare("recreate",changed.who,another)
    equal(tx,nil)
    equal(reason,"baseline_pending")
    equal(changed.who.current,before)
    equal(changed.baseline_reads(),1)
end
print("PASS repeated native original after late first setup, retained on two NPCs")

do
    local untouched=live_fixture(retained_assembly,alma,retained_original)
    untouched.who.current=retained_original
    untouched.service.select=function() return nil,"random_disabled",3 end
    local row=request_live(untouched,{outfits=true})
    equal(row.status,"accepted","unchanged native NPC was rejected by a global refresh")
    equal(untouched.requests(),0,"unchanged NPC was needlessly rebuilt")
    untouched.advance();untouched.reload:work()
    row=untouched.reload.rows[alma]
    equal(row.status,"applied","unchanged native input did not satisfy the current rule")
    equal(row.reason,"native_unmodified","unchanged native input was reported as a rebuild")
    equal(untouched.who.current,retained_original,"global refresh changed an unmanaged input")
end
print("PASS global source refresh verifies an unchanged native NPC without recreating it")
do
    local requests=newly_enabled.requests()
    request_live(newly_enabled,{outfits=true})
    local token=newly_enabled.reload.jobs[alma].token
    assert(token.unchanged and token.needs_restore,"previously owned input skipped its bone restoration check")
    equal(newly_enabled.requests(),requests,"already native input was unnecessarily recreated")
end

-- A genuinely adopted static USER is not the baseline for another projection.
local adopted_assembly=assemble({{alma,alma_source}})
local adopted_original=visual(alma,1,9,0)
adopted_original.uri=alma_source
local static_live=live_fixture(adopted_assembly,alma,adopted_original)
local generated=visual(alma,1,35,1)
generated.uri=alma_source
generated.fields._HunterEquipData.uri=adopted_assembly.accepted[key(alma_source)].private_equipment
for i=0,4 do generated.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[i].fields._IsInstantiate=true end
local static_receipt=accept(static_live.driver,static_live.who,generated)
equal(static_receipt.entry.static_input,true,"starting visual is an adopted generated USER")
equal(adopted_assembly:retained_original(alma,alma_source),false,"planned replaced state is not an original input")
request_live(static_live,{outfits={[alma]=true}})
equal(chest_id(static_live.who.current),99,"adopted static actor changes immediately")
equal(static_live.driver.entries[static_live.who.id].source,adopted_original,"adopted input is replaced from original baseline")
assert(static_live.baseline_reads()>0,"adopted static input must retrieve an original baseline")
equal(chest_id(generated),35,"generated static data remains immutable")
print("PASS adopted static input uses a distinct original baseline")

local face_assembly=assemble({{nata,nata_path,nil,nil,true}})
local face_live=live_fixture(face_assembly,nata,original)
accept(face_live.driver,face_live.who,original)
equal(face_live.driver.entries[face_live.who.id].face_template,"preset:17","starting face follows startup freeze")
request_live(face_live,{faces={[nata]=true}})
equal(chest_id(face_live.who.current),35,"face-only edit retains frozen outfit")
equal(face_live.service.draws,nil,"face-only edit does not consult live outfit selector")
equal(face_live.driver.entries[face_live.who.id].ticket.face_template,"current-face","face-only edit uses current face source")
equal(face_live.service.current_faces,1,"current face source was actually materialized")
equal(face_live.options.edit_face,true,"face edit did not reach native recreate")
local face_receipt = face_live.reload.jobs[nata].token
equal(face_receipt.edit_face,true,"face edit did not reach native completion")
equal(face_receipt.selected_face,true,"selected donor was not included in the completion proof")
print("PASS face-only edit keeps frozen outfit and refreshes the face source")

local encounter_face=live_fixture(encounter_assembly,alma,alma_original)
accept(encounter_face.driver,encounter_face.who,alma_original)
encounter_face.driver.native.appearance_source.face_source_revision=2
row=request_live(encounter_face,{faces={[alma]=true}})
equal(row.status,"accepted","face-only edit still works for an encounter outfit")
equal(chest_id(encounter_face.who.current),99,"encounter face-only edit keeps the live outfit")
equal(encounter_face.driver.entries[encounter_face.who.id].ticket.face_template,"current-face",
    "encounter face-only edit uses the updated face source")
equal(encounter_face.baseline_reads(),0,"encounter face-only edit reuses its original input")
print("PASS automatic encounter keeps its outfit during a face-only hot reload")

-- Disabling after a static adoption restores the original USER, not the
-- generated 35/1 input retained when the actor was first observed.
static_live.service.select=function() return nil,"disabled",7 end
local adopted_baseline_reads=static_live.baseline_reads()
request_live(static_live,{outfits={[alma]=true}})
equal(static_live.who.current,adopted_original,"disabled replacement restores original baseline")
equal(chest_id(static_live.who.current),9,"restored NPC is not the startup generated outfit")
equal(static_live.driver.count,0,"restoration retires WMP projection ownership")
equal(static_live.baseline_reads(),adopted_baseline_reads,"cancellation reuses the baseline retained by the previous live input")
print("PASS disabling a static override restores original baseline")

-- A restored controller exposes its private baseline URI after Driver retires
-- entries/roots. Only the native session still owns that path's original identity.
do
    for _, case in ipairs({{alma,alma_source,231,1,9,true}, {alma,alma_source,231,1,9,false},
        {nata,nata_path,220,0,5,false}}) do
        local npc,source_uri,index,gender,armor,reject_private = table.unpack(case)
        local native = visual(npc,gender,armor,0)
        native.uri = source_uri
        local baseline = visual(npc,gender,armor,0)
        baseline.uri = "GameDesign/NPC/Character/WMPBaseline/1084-134412531163653599/VisualSetting_" .. index .. ".user"
        local assembly = assemble({{npc,source_uri}})
        local cycle = live_fixture(assembly,npc,native,{baseline_source=baseline,baseline_path=baseline.uri,
            reject_private_alias=reject_private})
        cycle.who.current = native
        local selected
        cycle.service.select = function()
            if not selected then return nil,"disabled",7 end
            local parts = {}
            for _, name in ipairs({"Helm","Body","Arm","Waist","Leg"}) do parts[name]={id=selected,sub_id=1} end
            return {body_id=string.format("ch03_%03d_0012",selected),gender=1,parts=parts},"assigned",7
        end
        for step, outfit in ipairs({34,false,35,false,34,false}) do
            selected = outfit
            local row = request_live(cycle,{outfits={[npc]=true}})
            if reject_private and step == 3 then
                equal(row.status,"failed","old native contract rejects the restored private baseline URI")
                equal(row.reason,"baseline_unknown_asset","old private-alias failure is reproduced exactly")
                equal(cycle.who.current,baseline,"failed reassignment leaves the original model intact")
                equal(cycle.requests(),2,"unknown baseline cannot submit another native rebuild")
                break
            end
            equal(row.status,"accepted","same actor accepts repeated assignment and cancellation")
            cycle.advance(); cycle.reload:work()
            equal(cycle.reload.rows[npc].status,"applied","repeated transaction completes")
            equal(chest_id(cycle.who.current),outfit or armor,"repeated transaction uses the latest selection")
            if outfit then
                local entry = assert(cycle.driver.entries[cycle.who.id])
                equal(entry.source,baseline,"reassignment reuses the original baseline root")
                equal(entry.info.source_uri,source_uri,"private baseline keeps the original rule identity")
            else
                equal(cycle.who.current,baseline,"cancellation restores the same private USER")
                equal(cycle.driver.count,0,"cancellation retires the prior projection")
                assert(not next(cycle.driver.entries) and not next(cycle.driver.roots),"cancelled actor retained projection ownership")
                if step == 4 then assembly.live_sources = nil end -- The native session survives a Lua VM reset.
            end
        end
        if not reject_private then
            equal(cycle.requests(),6,"each assign/cancel submits exactly once")
            local source, original_uri = assembly:live_source(baseline:call("get_URI"))
            equal(source,baseline,"native private-alias lookup survives the lost Lua loading cache")
            equal(original_uri,source_uri,"restored private USER resolves back to its original source")
            local frozen = assert(assembly:live_profile(npc,original_uri))
            equal(frozen.body_id,"ch03_035_0012","face-only lookup still finds the frozen static outfit")
        end
    end
end
print("PASS private baseline assignment/cancellation cycles, old-contract rejection and Lua cache reset")

do
    local npc = "NPC221_01_056"
    local source_uri = prefix .. "Lobby/" .. npc .. "/Data/" .. npc .. "_VisualSetting.user.3"
    local native, baseline = visual(npc,-1,20,0), visual(npc,-1,20,0)
    native.uri, native.species, native.skeleton = source_uri, 2, 5
    baseline.uri = "GameDesign/NPC/Character/WMPBaseline/1084-134412531163653599/VisualSetting_9710.user"
    baseline.species, baseline.skeleton = 2, 5
    local assembly = assemble({{npc,source_uri}})
    local cycle = live_fixture(assembly,npc,native,{
        baseline_source=baseline,baseline_path=baseline.uri,family="wyverian_small",
    })
    cycle.who.current = native
    local select = cycle.service.select
    local selected = true
    cycle.service.select = function(service)
        if not selected then return nil,"random_disabled",7 end
        return select(service)
    end
    for _, value in ipairs({true,false,true,false}) do
        selected = value
        local row = request_live(cycle,{outfits={[npc]=true}})
        equal(row.status,"accepted",row.reason or "small Wyverian controller accepted the new input")
        cycle.advance(); cycle.reload:work()
        equal(cycle.reload.rows[npc].status,"applied","small Wyverian hot reload completes")
        equal(cycle.who.current:get_field("_Gender"),selected and 1 or -1,"current input preserves intended gender")
        equal(chest_id(cycle.who.current),selected and 99 or 20,"current input preserves intended outfit")
        if not selected then equal(cycle.who.current,baseline,"random off restores the original small Wyverian USER") end
    end
    equal(baseline:get_field("_Gender"),-1,"original source is never assigned the replacement gender")
    equal(cycle.requests(),4,"every accepted small Wyverian change submits exactly once")
end
print("PASS small Wyverian native unset gender survives repeated female outfit / random-off reloads")

-- A new main VM has no projection ownership, while the actor may still hold
-- the previous VM's URI-less output. Resolve its actual ParamHolder form.
do
    for _, case in ipairs({{false,false},{"",false},{"",true}}) do
        local empty_uri, face_only = table.unpack(case)
        local original = visual(alma,1,9,0)
        original.uri = alma_source
        local baseline = visual(alma,1,9,0)
        baseline.uri = "GameDesign/NPC/Character/WMPBaseline/60696-134412531163653599/VisualSetting_231.user"
        local cycle = live_fixture(assemble({{alma,alma_source}}),alma,original,{baseline_source=baseline,
            baseline_path=baseline.uri})
        local visible = visual(alma,1,35,1)
        visible.uri = empty_uri or nil
        cycle.who.current = visible
        local used, candidate_reads = original,0
        local holder = {}
        function holder:call(name)
            equal(name,"get_UsedVisualSetting","current ParamHolder getter")
            candidate_reads = candidate_reads + 1
            return used
        end
        local entity = {}
        function entity:call(name) equal(name,"get_VisualController"); return cycle.who end
        local access = {}
        function access:call(name)
            if name == "get_NpcEntity" then return entity end
            equal(name,"get_ParamHolder"); return holder
        end
        cycle.who.fields._Access = access
        function cycle.who:get_field(name)
            if name == "_VisualSetting" then return self.current end
            return Object.get_field(self,name)
        end
        cycle.driver.native.reload_source_uri = Native.reload_source_uri
        assert(not next(cycle.driver.entries) and not next(cycle.driver.roots),"new VM unexpectedly knows the old private projection")
        row = request_live(cycle,face_only and {faces={[alma]=true}} or {outfits={[alma]=true}})
        equal(row.status,"accepted","URI-less reset input could not reload: " .. tostring(row.reason))
        equal(chest_id(cycle.who.current),face_only and 35 or 99,"reset reload used the wrong outfit selection")
        local entry = assert(cycle.driver.entries[cycle.who.id])
        equal(entry.source,baseline,"ParamHolder root was borrowed without native baseline verification")
        equal(entry.info.source_uri,alma_source,"reset reload lost the actual form identity")
        equal(entry.info.source,visible,"reset source recovery rewrote the native input receipt")
        assert(candidate_reads > 0,"reset reload guessed an entrance instead of reading ParamHolder")
        equal(cycle.baseline_reads(),1,"reset reload did not use the existing baseline API")
        local reads = candidate_reads
        request_live(cycle,face_only and {faces={[alma]=true}} or {outfits={[alma]=true}})
        equal(candidate_reads,reads,"known projection unnecessarily rediscovered the native form")
    end
end
print("PASS new VM recovers a URI-less current input through its own ParamHolder for outfit and face-only edits")

for _, options in ipairs({{accept=false},{no_hook=true}}) do
    local rejected_live=live_fixture(assemble({{nata,nata_path,nil,nil,true}}),nata,original,options)
    local prior=accept(rejected_live.driver,rejected_live.who,original).entry
    local prior_input=rejected_live.who.current
    local source_refs=original.refs
    local accepted,retired=rejected_live.driver.stats.accepted,rejected_live.driver.stats.retired
    row=request_live(rejected_live,{outfits={[nata]=true}})
    equal(row.status,"failed","unaccepted request has no successful live receipt")
    equal(row.reason,"reload_not_accepted","unaccepted request reports rejection")
    equal(rejected_live.who.current,prior_input,"rejection preserves previously displayed input")
    equal(rejected_live.driver.entries[rejected_live.who.id],prior,"rejection retains previous ownership")
    equal(rejected_live.driver.explicit_reload,nil,"unaccepted explicit transaction is retired")
    equal(rejected_live.driver.stats.accepted,accepted,"unaccepted recreate does not add an acceptance")
    equal(rejected_live.driver.stats.retired,retired,"unaccepted recreate does not retire the prior owner")
    equal(rejected_live.options.last_transaction.entry.disposed,true,"unaccepted projection is released")
    equal(original.refs,source_refs,"unaccepted projection releases its baseline reference")
end
print("PASS explicit hook rejection and missing hook cannot report success")


do
    local late = live_fixture(assemble({{alma,alma_source}}),alma,adopted_original,
        {baseline_pending=true,not_loaded=true,scene_npc=true,typed_key=true})
    local info = request_live(late,{outfits={[alma]=true},faces={[alma]=true}})
    equal(info.status,"not_loaded","no NPC yet")
    late.who.current = generated
    local tx, reason = late.driver:prepare("setup",late.who,generated)
    equal(tx,nil,"no destructive rebuild from an incomplete source")
    equal(reason,"baseline_pending","original asset is still pending")
    equal(late.reload:report().pending,true,"preserve the pending event for a later scene actor")
    late.advance();late.reload:work()
    equal(late.requests(),0,"wait for actual owner")
    late.options.not_loaded = false
    late.advance();late.reload:work()
    equal(late.requests(),0,"no rebuild until baseline ready")
    late.options.baseline_pending=false
    late.advance();late.reload:work()
    equal(late.requests(),1,"consume the deferred edit when the source is ready")
    equal(late.options.edit_face,true,"deferred edit retains the face setting")
    equal(chest_id(late.who.current),99,"new outfit applies after late baseline arrival")
    late.advance();late.reload:work()
    equal(late.requests(),1,"no duplicate rebuild")
    equal(late.reload:report().pending,false,"finish once")
end


for _,variation in ipairs({"accepted","scene","superseded","owner","wrong_asset"}) do
    local env = live_fixture(assemble({{alma,alma_source}}),alma,adopted_original,
        {baseline_pending=true,not_loaded=true,scene_npc=true,typed_key=true})
    request_live(env,{outfits={[alma]=true}})
    env.who.current=generated
    env.options.not_loaded=false
    local tx, reason=env.driver:prepare("setup",env.who,generated)
    equal(tx,nil,"original baseline still loading")
    equal(reason,"baseline_pending","original baseline expected")
    env.options.baseline_pending=false
    if variation=="accepted" then
        local tx=accept(env.driver,env.who,generated)
        env.who.current=tx.replacement
    elseif variation=="scene" then
        env.reload:scene()
    elseif variation=="owner" then
        env.who.id="another NPC with same name"
    elseif variation=="wrong_asset" then
        env.who.current=adopted_original
    elseif variation=="superseded" then
        env.reload:configure({outfits={[alma]=true}})
    end
    for _=1,4 do env.advance(); env.reload:work() end
    equal(env.requests(),variation=="superseded" and 1 or 0,"obsolete reload requested after "..variation)
    equal(env.reload:report().pending,false,"pending state after "..variation)
end
print("PASS late original baseline, current inputs, supersession, cancellation and already accepted appearance")

-- 角色先于捏脸资源出现时，原来的全局热修改任务可能已在空场景结束。
-- 和晚到的原始外观表一样，等待本次实例的输入，不能把全场重做一遍。
for _, kind in ipairs({"prefab", "source", "forced", "mismatch", "left", "replaced"}) do
    local env = live_fixture(assemble({{alma,alma_source}}),alma,adopted_original,
        {not_loaded=true,scene_npc=true,typed_key=true})
    if kind=="forced" then
        -- 原始男性外观使用必选猎人脸的装配入口。
        local male=visual(alma,0,9,0)
        male.uri=alma_source
        env.options.baseline_source=male
    end
    local native=env.driver.native
    local source_ready=native.hunter_face_prefab
    if kind=="source" then
        env.options.face_pending=true
    else
        native.hunter_face_prefab=function()
            return nil,kind=="mismatch" and "hunter_face_prefab_mismatch" or "hunter_face_prefab_pending"
        end
    end
    local row=request_live(env,{outfits={[alma]=true},faces={[alma]=true}})
    equal(row.status,"not_loaded","empty scene has no live mesh yet")
    env.who.current=generated
    local input,why=env.driver:prepare("setup",env.who,generated)
    equal(input,nil,"pending face cannot replace current owner")
    assert(type(why)=="string",kind.." must report the loading reason")
    if kind=="mismatch" then
        assert(why:find("mismatch",1,true))
        equal(env.reload:report().pending,false,"a mismatched prefab is not a load request")
    else
        assert(why:find("pending",1,true),kind.." expected pending, got "..why)
        equal(env.reload:report().pending,true,"late "..kind.." reuses the owner queue")
        env.options.not_loaded=false
        env.advance();env.reload:work()
        equal(env.requests(),0,"never submit before the prefab or selected face is ready")
        if kind=="left" then env.reload:scene()
        elseif kind=="replaced" then env.who.current=adopted_original end
        native.hunter_face_prefab=source_ready
        env.options.face_pending=false
        env.advance();env.reload:work()
        local accepted=kind~="left" and kind~="replaced"
        equal(env.requests(),accepted and 1 or 0,"only the same still-current actor receives the edit")
        env.advance();env.reload:work()
        equal(env.reload:report().pending,false,"consume the pending ticket once")
        if accepted then
            equal(env.reload:report().instances[alma].status,"applied","ready state without a second change")
            equal(env.options.edit_face,true,"keep face edits through async preparation")
            equal(chest_id(env.who.current),99,"late face gets the selected chest")
        end
    end
end
print("PASS live face source, required hunter prefab, conflicting owner and scene retirement")

local pending_live=live_fixture(assemble({{alma,alma_source}}),alma,adopted_original,{baseline_pending=true})
local pending_input=accept(pending_live.driver,pending_live.who,generated).replacement
row=request_live(pending_live,{outfits={[alma]=true}})
equal(pending_live.requests(),0,"pending baseline cannot request destructive native rebuild")
equal(row.status,"queued","pending baseline stays queued")
equal(pending_live.who.current,pending_input,"pending baseline preserves current model input")
equal(pending_live.reload:report().pending,true,"pending baseline remains retryable")
pending_live.options.baseline_pending=false
pending_live.advance();pending_live.reload:work()
equal(pending_live.requests(),1,"ready baseline submits the queued request")
equal(pending_live.reload:report().instances[alma].status,"accepted","ready baseline reaches native acceptance")
equal(chest_id(pending_live.who.current),99,"baseline retry uses the edited outfit")
print("PASS pending baseline leaves the current NPC intact")

local pending_face=live_fixture(assemble({{nata,nata_path,nil,nil,true}}),nata,original,{face_pending=true})
local pending_face_transaction=accept(pending_face.driver,pending_face.who,original)
local pending_face_input=pending_face_transaction.replacement
row=request_live(pending_face,{faces={[nata]=true}})
equal(pending_face.requests(),0,"pending selected face cannot request destructive native rebuild")
equal(row.status,"queued","pending face stays queued")
equal(pending_face.who.current,pending_face_input,"pending face preserves current model input")
equal(pending_face.driver.entries[pending_face.who.id],pending_face_transaction.entry,"pending face preserves current owner")
equal(pending_face.reload:report().pending,true,"pending selected face remains retryable")
pending_face.options.face_pending=false
pending_face.advance();pending_face.reload:work()
equal(pending_face.requests(),1,"ready face submits the queued request")
equal(pending_face.reload:report().instances[nata].status,"accepted","ready face reaches native acceptance")
equal(pending_face.driver.entries[pending_face.who.id].ticket.face_template,"current-face","face retry uses the selected current face")
equal(chest_id(pending_face.who.current),35,"face retry keeps frozen outfit")
pending_face.advance();pending_face.reload:work()
equal(pending_face.reload:report().instances[nata].status,"applied","face retry completes the model receipt")
print("PASS pending selected face leaves the current NPC intact")

-- Dynamic entity wrappers naturally reselect ParamHolder before their recreate
-- call. That callback must not construct or publish a second transaction.
local reselect_live=live_fixture({mode="dynamic"},alma,adopted_original,{reselect=true})
accept(reselect_live.driver,reselect_live.who,adopted_original)
local built=reselect_live.driver.stats.built
row=request_live(reselect_live,{outfits={[alma]=true}})
equal(row.status,"accepted","dynamic entity reselect permits explicit recreate")
equal(reselect_live.driver.stats.built,built,"same dynamic outfit reuses its existing projection")
equal(reselect_live.requests(),1,"dynamic wrapper requests a single rebuild")
print("PASS dynamic wrapper reselect does not steal the explicit transaction")

-- Native BaseCreator copies the shared definition for each native instance.
-- Two detached inputs may therefore retain the same read-only face Prefab.
local shared_native=driver({mode="dynamic"}).native
local shared_prefab=object(N.prefab)
shared_prefab.path="hunter"
shared_native.hunter_face_prefab=function() return shared_prefab,"hunter" end
shared_native.appearance_source.female_source=function()
    return object("app.characteredit.protagonist.cXXAppearance"),"preset:17"
end
shared_native.appearance_source.snapshot_face_source=function(_,donor) return object(donor.name,donor.fields) end
local shared_profile={body_id="ch03_035_0012",gender=1,parts={}}
for _,name in ipairs({"Helm","Body","Arm","Waist","Leg"}) do shared_profile.parts[name]={id=35,sub_id=1} end
local shared_options={api=api,types=Types,face_native=shared_native,face_target_id=nata}
local first_source=visual(nata,0,5,0)
local second_source=visual("NPC101_00_002",0,5,0)
local first_input,first_ticket=Projection.build(first_source,shared_profile,shared_options)
assert(first_input,first_ticket)
local second_input,second_ticket=Projection.build(second_source,shared_profile,shared_options)
assert(second_input,second_ticket)
equal(first_input.fields._ModelData.fields._FaceInfo.fields._Prefab,shared_prefab,"first input shares read-only face definition")
equal(second_input.fields._ModelData.fields._FaceInfo.fields._Prefab,shared_prefab,"second input shares read-only face definition")
assert(first_input.fields._ModelData.fields._FaceInfo~=second_input.fields._ModelData.fields._FaceInfo,"face model inputs must stay private")
assert(first_input.fields._CharacterEditAppearance~=second_input.fields._CharacterEditAppearance,"face appearance wrappers must stay private")
assert(first_input.fields._CharacterEditAppearance.fields._Appearance~=second_input.fields._CharacterEditAppearance.fields._Appearance,
    "face appearance values must stay private")
equal(shared_prefab.refs,2,"each ticket holds its own shared prefab lease")
assert(first_ticket:release())
equal(shared_prefab.refs,1,"releasing one ticket retains the other face reference")
assert(second_ticket:check_unchanged(),"remaining projection must stay reusable")
for _,source in ipairs({first_source,second_source}) do
    equal(source.fields._Gender,0,"shared face does not mutate source gender")
    equal(chest_id(source),5,"shared face does not mutate source equipment")
    equal(source.fields._ModelData.fields._FaceInfo.fields._Prefab.path,nil,"shared face does not mutate source prefab")
end
assert(second_ticket:release())
equal(shared_prefab.refs,0,"both shared prefab leases are released")
print("PASS concurrent projections retain a shared read-only face Prefab with private appearance inputs")

local function verify_expression_projection(npc, gender, face_path, hide_face, hide_hair, keep_native)
    local d=driver({mode="dynamic"})
    d.outfit_policy={visibility=function() return hide_face,hide_hair end}
    local source=visual(npc,gender,5,0)
    local original_head=source.fields._ModelData.fields._FaceInfo
    original_head.fields._Prefab.path=face_path and "GameDesign/NPC/_Prefab/Model/HumanFace/"..face_path..".pfb"
    local appearance=object("app.user_data.CharacterEditAppearance",{
        _Appearance=object("app.characteredit.protagonist.cXXAppearance")})
    source.fields._CharacterEditAppearance=appearance
    local selected=object("app.user_data.CharacterEditAppearance",{
        _Appearance=object("app.characteredit.protagonist.cXXAppearance")})
    local choices=0
    d.native.face_appearance=function()
        choices=choices+1
        return selected,"preset:17"
    end
    d.native.replacement_hunter_face=function(self)
        choices=choices+1
        local prefab,path=self:hunter_face_prefab()
        return selected,"preset:17",prefab,path
    end
    local tx=accept(d,owner(npc),source)
    local result=tx.replacement.fields
    equal(chest_id(tx.replacement),99,"the outfit must still change")
    equal(result._ModelData.fields._FaceInfo==original_head,keep_native,"preserve native face prefab by action capability")
    equal(result._CharacterEditAppearance==appearance,keep_native,"preserve both references of an active native source")
    equal(choices,keep_native and 0 or 1,"only an eligible face selection is read")
end

local one, two = "NPC202_01_018", "NPC202_01_017"
verify_expression_projection(one,1,"ch00_515_0000",true,true,true)
verify_expression_projection(two,1,"ch00_515_0000",true,true,true)
verify_expression_projection(one,1,"ch00_900_0001",true,true,false)
verify_expression_projection(two,1,"ch00_500_0006",true,true,true)
verify_expression_projection(one,1,"ch00_515_0000",false,true,false)
verify_expression_projection(two,1,"ch00_500_0006",true,false,false)
verify_expression_projection(two,1,nil,true,true,false)
verify_expression_projection(one,0,"ch00_515_0000",true,true,false)
print("PASS hot reload preserves hidden native facial actions by actual source prefab and ordinary face choices")

-- Real creator inspection, sealed static input, binding and post-setup
-- ownership. Only the SDK objects and the published data are synthetic.
do
    local function settlement(npc, name, stem, selector_stem, variant, expected)
        local stock = prefix .. "Main/" .. npc .. "/Data/" .. npc
        local private = prefix .. "WMPStatic/Private/" .. npc .. "/"
        local asset = private .. stem .. "_VisualSetting.user.3"
        local source = stock .. (npc == alma and "_00" or "") .. "_VisualSetting.user.3"
        local has_face = variant == "face" or variant == "face_changed"
        local assembly = assemble({{npc, asset, source, nil, has_face, {stem=stem, fixed_id=1}}})
        local route = {prefab="natives/STM/GameDesign/Accessory/_Prefab/Player/" .. name .. ".pfb.18",
            state=asset, target=private .. selector_stem .. "_Selector.user.3", status="leased"}
        assembly.publication.settlement_entrances = {route}
        local d, service = driver(assembly)
        d.native = Native.new({typeof=function(k) return k end}, api, {
            fixed_ids={[npc]=variant == "wrong_id" and 2 or 1}, family=function() return "human" end})
        local key_visual = key(asset)
        local replacement = assembly.resources[key_visual]
        local incoming = visual(npc,0,5,0)
        incoming.uri = key(source)
        local data = object("app.user_data.NpcVisualSelector")
        data.uri = key(stock .. "_VisualSelector.user.3")
        local creator = object("app.NpcVisualCreator",{_VisualSetting=incoming, _VisualData=data})
        local root = object("via.GameObject")
        function root:call(method, ty)
            if method == "get_Name" then return variant == "wrong_actor" and "Acc000_099" or name end
            if method == "getComponent(System.Type)" and ty == "app.NpcVisualCreator" then return creator end
        end
        local who = owner(npc)
        who.fields._Owner = root
        if variant == "private" then
            data.uri, incoming, creator.fields._VisualSetting = key(route.target), replacement, replacement
        elseif variant == "wrong_state" then route.state = private .. "other_VisualSetting.user.3"
        elseif variant == "wrong_selector" then data.uri = key(stock .. "_02_VisualSelector.user.3")
        elseif variant == "wrong_private" then data.uri = key(private .. "1234567890abcdef_Selector.user.3")
        elseif variant == "wrong_type" then data.name = N.visual
        elseif variant == "wrong_target" then route.target = route.target:gsub(npc, "NPC101_00_999")
        elseif variant == "missing" then assembly.publication.settlement_entrances = nil
        elseif variant == "blocked" then route.status = "blocked"
        elseif variant == "closed" then route.status = "prefab_lookup_closed"
        elseif variant == "direct" then route.target = asset
        elseif variant == "bad_slot" then
            replacement.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[4].fields._ArmorID = 9
        end
        local tx = d:prepare("setup", who, incoming)
        if expected then
            assert(tx, variant .. ": " .. tostring(assembly.readback and assembly.readback[key_visual]))
            equal(tx.entry.reason, expected, variant)
            equal(tx.replacement, replacement, "same private object")
            d:attach(tx)
            who.current = tx.replacement
            if variant == "face_changed" or variant == "selector_changed" then
                creator.fields._VisualData = object(data.name)
            end
            if variant == "destroyed" then who.fields._IsDestroy = true end
            d:finish(tx,true)
            local accepted = variant ~= "face_changed" and variant ~= "selector_changed" and variant ~= "destroyed"
            equal(tx.accepted, accepted, "settlement commit " .. variant)
            equal(creator.fields._VisualSetting, accepted and replacement or incoming, "creator binding or rollback")
            equal(d.count, accepted and 1 or 0, "actor ownership")
        else
            equal(tx,nil,"rejected " .. variant)
            equal(assembly.readback[key_visual], variant == "bad_slot" and "native_equipment_slot_readback_mismatch"
                or "parent_relay_native_identity_unverified", variant)
            equal(creator.fields._VisualSetting, incoming, "rejection kept incoming")
        end
        equal(service.draws,nil,"settlement does not redraw")
        equal(d.stats.dynamic_bind_calls,0,"settlement does not project")
    end
    local function check(npc, name, stem, selector_stem)
        for _, case in ipairs({"stock", "closed", "private", "face", "face_changed", "selector_changed", "destroyed"}) do
            settlement(npc, name, stem, selector_stem, case, case == "private" and "static_native" or "static_prepared_input")
        end
        for _, case in ipairs({"wrong_id","wrong_actor","wrong_state","wrong_selector","wrong_private",
            "wrong_type","wrong_target","missing","blocked","direct","bad_slot"}) do
            settlement(npc, name, stem, selector_stem, case)
        end
    end
    check("NPC101_00_002", "Acc000_052", "5c51abf62cfa799d", "dfda15867720ad66")
    check("NPC102_00_010", "Acc000_051", "d40c7e36709c0e51", "ec93871136722f42")
    check(alma, "Acc000_050", "1768eaa571de2580", "ee30a96b1a9581ba")
    local function direct(variant, pass)
        local npc = "NPC101_00_009"
        local src = prefix .. "Main/" .. npc .. "/Data/" .. npc .. "_VisualSetting.user.3"
        local stem = "792c94868917f6cc"
        local path = prefix .. "WMPStatic/Private/" .. npc .. "/" .. stem .. "_VisualSetting.user.3"
        local route = {state=path, target=path, status="leased",
            prefab="natives/STM/GameDesign/Accessory/_Prefab/Player/Acc000_053.pfb.18"}
        if variant == "closed" then route.status="prefab_lookup_closed"
        elseif variant == "blocked" then route.status="blocked"
        elseif variant == "wrong_target" then route.target=src end
        local a = assemble({{npc,path,src,nil,true,{generic_shared=true,stem=stem,fixed_id=1}}},nil,{route})
        a:warm_setup_inputs()
        local d, service = driver(a)
        d.native=Native.new({typeof=function(k) return k end},api,{
            fixed_ids={[npc]=variant == "id" and 2 or 1},family=function()return "human" end})
        local incoming = visual(npc,0,9,0)
        incoming.uri=key(src)
        local creator=object("app.NpcVisualCreator",{_VisualSetting=incoming,_VisualData=incoming})
        if variant=="other_data" then
            creator.fields._VisualData=visual(npc,0,9,0)
            creator.fields._VisualData.uri=incoming.uri
        elseif variant=="type" then incoming.name="app.user_data.NpcVisualSelector" end
        local root=object("via.GameObject")
        function root:call(method,ty)
            if method=="get_Name" then return variant=="actor" and "Acc000_052" or "Acc000_053" end
            if method=="getComponent(System.Type)" and ty=="app.NpcVisualCreator" then return creator end
        end
        local who=owner(npc)
        who.fields._Owner=root
        local tx=d:prepare("setup",who,incoming)
        if pass then
            assert(tx,variant)
            equal(a.loads[key(path)],1,"already cached")
            equal(tx.entry.reason,"static_prepared_input","private direct appearance")
            d:attach(tx)
            who.current=tx.replacement
            if variant=="replaced" then creator.fields._VisualData=visual(npc,0,9,0) end
            d:finish(tx,true)
            equal(tx.accepted,variant~="replaced","same direct asset " .. variant)
        else
            equal(tx,nil,"rejected direct " .. variant)
        end
        equal(service.draws,nil,"no direct redraw")
        equal(d.stats.dynamic_bind_calls,0,"no direct projection")
    end
    for _, t in ipairs({"stock","closed","replaced"}) do direct(t,true) end
    for _, t in ipairs({"blocked","wrong_target","id","other_data","type","actor"}) do direct(t,false) end
    print("PASS direct settlement fallback, identity, substitution and rollback")
    print("PASS settlement creator selectors, private setup, rejection and rollback")
    -- The creator actually selected an alternate native VisualSetting. Do not
    -- substitute the default just because it anchors the settlement prefab.
    local function costume(npc, name, variant, pass)
        local dir = prefix .. "Main/" .. npc .. "/Data/" .. npc
        local private = prefix .. "WMPStatic/Private/" .. npc .. "/"
        local anchor = private .. "1234567890abcdef_VisualSetting.user.3"
        local asset = dir .. "_01_VisualSetting.user.3"
        local a = assemble({
            {npc, anchor, dir .. "_VisualSetting.user.3", nil, true, {stem="1234567890abcdef",fixed_id=1}},
            {npc, asset, nil, nil, true, {stem="1122334455667788",fixed_id=1}},
        })
        local route = {prefab="natives/STM/GameDesign/Accessory/_Prefab/Player/" .. name .. ".pfb.18",
            state=anchor, target=private .. "0123456789abcdef_Selector.user.3", status="leased"}
        a.publication.settlement_entrances = {route}
        local d, service = driver(a)
        d.native = Native.new({typeof=function(k) return k end}, api, {
            fixed_ids={[npc]=1}, family=function() return "human" end})
        local row = a.accepted[key(asset)]
        local incoming = a.resources[row.setup_visual]
        incoming.uri = key(asset)
        local data = object("app.user_data.NpcVisualSelector")
        data.uri = key(dir .. "_VisualSelector.user.3")
        local creator = object("app.NpcVisualCreator",{_VisualSetting=incoming, _VisualData=data})
        local root = object("via.GameObject")
        function root:call(method, ty)
            if method == "get_Name" then return name end
            if method == "getComponent(System.Type)" and ty == "app.NpcVisualCreator" then return creator end
        end
        local who = owner(npc)
        who.fields._Owner = root
        if variant == "closed" then route.status="prefab_lookup_closed"
        elseif variant == "private" then data.uri=key(route.target)
        elseif variant == "blocked" then route.status="blocked"
        elseif variant == "other" then a.accepted[key(anchor)].npc="NPC102_00_999"
        elseif variant == "id" then a.accepted[key(anchor)].relay_fixed_id=2
        elseif variant == "anchor" then route.state=asset
        elseif variant == "source" then row.setup_source=key(anchor)
        elseif variant == "selector" then data.uri=key(dir .. "_02_VisualSelector.user.3")
        elseif variant == "entry" then a.accepted[key(anchor)]=nil
        elseif variant == "equipment" then incoming.fields._HunterEquipData.uri="other"
        elseif variant == "slot" then incoming.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[4].fields._ArmorID=77
        elseif variant == "face" then incoming.fields._CharacterEditAppearance.uri="other" end
        local tx = d:prepare("setup",who,incoming)
        if pass then
            assert(tx, variant .. ": " .. tostring(a.readback and a.readback[key(asset)]))
            equal(tx.entry.reason,"static_native",variant)
            equal(tx.replacement,incoming,"keep direct costume")
            d:attach(tx)
            who.current=incoming
            if variant == "replaced" then creator.fields._VisualData=object(data.name) end
            d:finish(tx,true)
            equal(tx.accepted,variant~="replaced","same live creator " .. variant)
        else
            equal(tx,nil,"rejected costume " .. variant)
        end
        equal(creator.fields._VisualSetting,incoming,"do not change incoming " .. variant)
        equal(service.draws,nil,"do not redraw")
        equal(d.stats.dynamic_bind_calls,0,"no dynamic binding")
    end
    for _, case in ipairs({{"NPC102_00_010","Acc000_051"}, {"NPC101_00_002","Acc000_052"}, {alma,"Acc000_050"}}) do
        for _, test in ipairs({"stock","private","closed","replaced"}) do costume(case[1],case[2],test,true) end
        for _, test in ipairs({"blocked","other","id","anchor","source","selector","entry","equipment","slot","face"}) do
            costume(case[1],case[2],test,false)
        end
    end
    print("PASS settlement costume ownership, actor changes and equipment readback")
end
