-- Run from the repository root: lua54 tests/static_compensation.lua [runtime-root]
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
function Object:get_field(name) return self.fields[name] end
function Object:set_field(name, value) self.fields[name] = value end
function Object:call(name)
    if name == "get_URI" then return self.uri end
    if name == "get_Path" then return self.path end
    if name == "get_Appearance" then return self.fields._Appearance end
    error("unexpected call " .. name)
end
function Object:get_size() return self.length end
function Object:get_element(index) return self.fields[index] end
local function object(name, fields)
    sequence = sequence + 1
    local result = setmetatable({name=name, fields={}, id=sequence, refs=0}, Object)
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
local function publication(npc, path, source, reason, with_face)
    local equipment = prefix .. "WMPStatic/Private/" .. npc .. "/1768eaa571de2580_Equip.user.3"
    local plan = {asset=path, source_visual=source, npc=npc, canonical=npc,
        outfit="ch03_035_0012", gender=1, slots=slots, hunter_face_required=with_face or nil}
    local material = {asset=path, source_visual=source, npc=npc, canonical=npc,
        outfit=plan.outfit, gender=1, slots=slots, status="materialized", private_equipment=equipment,
        equipment_sha256="gear",visual_sha256="visual"}
    local record = {asset=path,private_equipment=equipment,visual_sha256="visual",equipment_sha256="gear",
        status=reason and "blocked" or "leased",reason=reason}
    if source then
        record.route,record.instance_visual,record.fixed_id,record.source_visual="owned_shared_catalog_relay",path,1,source
    end
    if with_face then
        material.face_generation, material.private_face = "generation", equipment:gsub("Equip", "Face")
        material.face_route, material.face_fixed_id, material.native_core = "process_private_face", 4, 1
        record.face_generation, record.private_face = material.face_generation, material.private_face
        record.public_lookup_observation, record.face_publication = "query_observed", "private_verified_before_redirect"
        record.face_source, record.face_sha256 = "preset:17", string.rep("a",64)
    end
    return plan, material, record
end
local function assemble(specs)
    local plan = {schema="wmp.static-plan.v1", seed=123, states={}, face_sources={"preset:17"}}
    local coverage = {schema="wmp.static-coverage.v1",states={},materialized=0,unsupported=0,retained=0,plan_sha256="plan"}
    local published = {schema="wmp.static-publication.v1",states={},published=0,plan_sha256="plan"}
    for _, spec in ipairs(specs) do
        local choice, material, record = publication(table.unpack(spec))
        plan.states[#plan.states+1],coverage.states[#coverage.states+1] = choice, material
        published.states[#published.states+1] = record
        coverage.materialized = coverage.materialized + 1
        if record.status == "leased" then published.published=published.published+1 end
    end
    published.publication_evidence = published.published>0 and "files_leased" or "no_files_leased"
    local receipts = {coverage=coverage,publication=published}
    local self = setmetatable({mode="static",stage="frozen",seed=123,plan=plan,accepted={},count=0,
        json={load_string=function(s) return assert(receipts[s]) end},
        api={materialize=function() return "coverage" end,
            peek=function() return {stage="published", publication="publication"} end},
        face_service={prepare_faces=function()
            return {freeze=function() return {source="preset:17", graph={frozen=true}} end}
        end}}, Assembly)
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
        inspect=function(_,event,owner,incoming)
            return {key=owner.id,life_key=tostring(owner.id),npc_id=owner.npc,source=incoming,source_uri=incoming.uri,
                family="human",route=event,input_event=true,actor_key=owner.id,owner=owner,source_gender=incoming.fields._Gender}
        end,
        accepted=function(_,info,replacement) return info.owner.current==replacement end,
        bind=function(_,info,replacement) info.owner.current=replacement; return function() info.owner.current=info.source end end,
        appearance_source={face_source_revision=1,female_face_pool=true,
            materialize_frozen_face=function(_,receipt) return receipt end,
            face_on_female=function(_,_,donor) return donor end},
        wrap_hunter_face=function(_,donor) return object("app.user_data.CharacterEditAppearance",{_Appearance=donor}) end,
        hunter_face_prefab=function() local prefab=object(N.prefab); prefab.path="hunter"; return prefab,"hunter" end,
        face_appearance=Native.face_appearance,replacement_hunter_face=Native.replacement_hunter_face,
        female_face_prefab=function(self) return self:hunter_face_prefab() end}
    return Driver.new({api=api,native=native,types=Types,projection=Projection,service=service,assembly=assembly}), service
end
local function owner(npc) local result=object("controller");result.npc=npc;return result end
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
local tx=accept(d,who,original)
equal(tx.replacement.fields._Gender,1,"preloaded Nata gender")
local chest=tx.replacement.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1]
equal(chest.fields._ArmorID,35,"preloaded Nata chest")
equal(chest.fields._ArmorSubID,1,"preloaded Nata chest variant")
equal(chest.fields._IsInstantiate,true,"preloaded Nata armor enabled")
equal(original.fields._Gender,0,"shared original left intact")
equal(original.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1].fields._ArmorID,5,"original equipment left intact")
equal(service.draws,nil,"frozen outfit bypasses interactive selector")
equal(service.applied_count,nil,"compensation does not acknowledge next-process settings")
equal(tx.entry.ticket.face_template,"preset:17","frozen face")
equal(assembly.readback[key(nata_path)],"native_face_visual_readback_mismatch","instance failure recorded")
equal(assembly:report().verified_instances,0,"file publication is not static instance adoption")
equal(assembly:report().dynamic_compensation_instances,1,"compensation reported separately")
local old=tx.entry
service.policy.config.enabled=false
d.native.appearance_source.face_source_revision=2
local again=accept(d,who,original)
equal(again.entry,old,"menu edits preserve compensation choice and ticket")
local nested=accept(d,who,old.replacement)
equal(nested.entry,old,"projection of own output reuses original input")
equal(d.stats.built,1,"no clone-of-clone")
local alma_original=visual(alma,1,9,0)
alma_original.uri=alma_source
local alma_tx=accept(d,owner(alma),alma_original)
equal(alma_tx.replacement.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1].fields._ArmorID,35,"blocked Alma catalog compensated")
equal(alma_tx.entry.ticket.face_template,nil,"preserved female face ignores current face-pool setting")
equal(d:report().owners[1].static_dynamic_compensation,true,"owner report identifies compensation")
print("PASS preloaded Nata, blocked Alma, frozen outfit/face, reuse, separate receipts")

local blocked=assemble({{alma,alma_path,alma_source,"shared_catalog_lookup_already_observed"}})
local bd=driver(blocked)
equal(next(blocked.accepted),nil,"all-blocked fixture has no leases")
equal(bd:needs_inputs(),true,"all-blocked plan still observes setup")
accept(bd,owner(alma),alma_original)
print("PASS all static entrances blocked")

local unobserved=assemble({{alma,alma_path,alma_source}})
local ud=driver(unobserved)
equal(unobserved.publication.published,1,"unobserved query permits file publication")
accept(ud,owner(alma),alma_original)
equal(unobserved:report().verified_instances,0,"leased catalog does not prove input adoption")
equal(unobserved:report().dynamic_compensation_instances,1,"original input proves missed relay without access logging")
print("PASS unobserved early lookup with leased private relay")

local conflict=assemble({{alma,alma_path,alma_source,"loose_file_conflict"}})
local cd=driver(conflict)
equal(cd:prepare("setup",owner(alma),alma_original),nil,"publisher conflict remains blocked")
equal(d:prepare("setup",owner("NPC100_00_001"),alma_original),nil,"unplanned NPC is untouched")
local invalid_owner=owner(alma)
d.native.valid=function() return false end
equal(d:prepare("setup",invalid_owner,alma_original),nil,"invalid receiver is untouched")
print("PASS conflicts, unplanned NPCs and invalid receivers remain excluded")

local successful=assemble({{alma,alma_source}})
local sd=driver(successful)
local adopted=visual(alma,1,35,1)
adopted.uri=alma_source
adopted.fields._HunterEquipData.uri=successful.accepted[key(alma_source)].private_equipment
for i=0,4 do adopted.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[i].fields._IsInstantiate=true end
local stable=accept(sd,owner(alma),adopted)
equal(stable.passthrough,true,"adopted static input passes through")
equal(sd.stats.built,0,"successful static NPC allocates no dynamic projection")
equal(successful:report().verified_instances,1,"actual static adoption counted")
equal(successful:report().dynamic_compensation_instances,0,"static success is not compensation")
print("PASS existing successful static instance stays static")

local failed=assemble({{alma,alma_path,alma_source,"shared_catalog_lookup_already_observed"}})
local fd=driver(failed)
local fw=owner(alma)
local rejected=assert(fd:prepare("setup",fw,alma_original))
fd:attach(rejected)
fd:finish(rejected,false)
equal(fw.current,alma_original,"rejected engine input rolled back")
equal(fd.count,0,"rejected engine input not published")
equal(failed:report().dynamic_compensation_instances,0,"rejection is not compensation success")
equal(rejected.entry.disposed,true,"rejected projection released")
local accepted=accept(fd,fw,alma_original)
fd:scene(1)
equal(accepted.entry.disposed,true,"scene retirement releases compensation")
equal(fd.count,0,"scene ownership retired")
print("PASS rejection rollback and scene retirement")

local dd, dynamic_service=driver({mode="dynamic"})
-- Dynamic mode keeps its existing selector and appearance behavior.
dd.native.appearance_source.female_face_pool=false
local dyn=accept(dd,owner(alma),alma_original)
equal(dyn.replacement.fields._HunterEquipData.fields._ArmorData.fields._ArmorParts.fields[1].fields._ArmorID,99,"dynamic selector still controls outfit")
equal(dynamic_service.draws,1,"dynamic selector invoked")
equal(dynamic_service.applied_count,1,"dynamic rule acknowledged")
equal(dyn.entry.static_fallback,nil,"dynamic instance is not compensation")
print("PASS dynamic mode unchanged")

local Menu = require("WildsMakeoverProject.Menu")
for language, expected in pairs({zh="静态方案（含动态补偿）",en="Static with dynamic compensation"}) do
    local printed={}
    local imgui={same_line=function() end,tree_pop=function() end,
        text=function(value) printed[#printed+1]=value end,
        tree_node=function(label) return label:find("##WildsMakeoverProject",1,true)~=nil end}
    local menu=setmetatable({checkbox=function() end,feedback=function() end,settings=function() end,language=function() end,
        replacement={draw=function() end}},Menu)
    menu:draw(imgui,{ready=true,replacement=true,active_npc_mode="static",assembly=blocked,
        store={value={general={language=language,enabled=true},npc={replacement_mode="static"}}}})
    assert(table.concat(printed,"|"):find(expected,1,true),"compensation status missing: " .. language)
end
print("PASS compensation status in Chinese and English")
