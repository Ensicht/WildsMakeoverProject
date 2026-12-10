-- Run from the repository root: lua54 tests/avm_catalog.lua
table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Catalog=require("WildsMakeoverProject.Remote.Catalog")
local Early=require("WildsMakeoverProject.EarlyArmorCatalog")
local Native=require("WildsMakeoverProject.Remote.NativeApi")
local Armor=require("WildsMakeoverProject.ArmorProfile")
local Plan=require("WildsMakeoverProject.NpcStaticPlan")
local Schema=require("WildsMakeoverProject.Config.Schema")
local Settings=require("WildsMakeoverProject.Remote.Settings")
local Rules=require("WildsMakeoverProject.ReplacementRules")
local digits={"3","2","1","5","4"}
local numbers={34,35,57,66}
local configs,paths,proof,packages={},{},{model_evidence="verified_official_pak_index",packages={},unproven_models={}},{ch02={},ch03={}}

-- Reduced from the four installed AVM defaults: empty mod meshes still have
-- inherited 60-series material names. The JSON has no equipment-slot contract.
for _,number in ipairs(numbers) do
    local id=string.format("ch03_%03d_0012",number)
    paths[#paths+1]="ArmorVariantManager/"..id..".json"
    configs[paths[#paths]]={default_preset="Default",presets={Default={
        ["0"]={mesh_enabled=true,materials={CustomHair=true}},
        ["1"]={mesh_enabled=true,materials={CustomBody=true}},
        ["2"]={mesh_enabled=true,materials={ch03_060_0001_arm=true,skin=true}},
        ["3"]={mesh_enabled=true,materials={ch03_060_0005_wst=true}},
        ["4"]={mesh_enabled=true,materials={ch03_060_0004_leg=true}},
    }}}
end
for family,rows in pairs(packages) do
    for _,pair in ipairs({{34,1},{35,1},{57,1},{66,1},{60,0}}) do
        local id,sub=table.unpack(pair)
        local key=string.format("%s_%03d_%03d2",family,id,sub)
        local scalar,objects={},{}
        for slot,part in ipairs(Armor.parts) do
            local path=string.format("GameDesign/Equipment/%s_%03d_%03d%s.pfb",family,id,sub,digits[slot])
            scalar[part]=path
            objects[part]={call=function(_,method)
                -- A prefab containing an empty render mesh is a valid prefab.
                if method=="get_IsEmpty" then return false end
                if method=="get_Exist" then return true end
                if method=="get_ResourcePath" then return path end
                error(method)
            end}
        end
        proof.packages[key]=scalar
        rows[id..":"..sub]={call=function(_,method) return objects[assert(method:match("^get_(.+)$"))] end}
    end
end
local function read(path) return assert(configs[path],"unexpected non-AVM read: "..path) end
local env={json={load_string=function(raw) assert(raw=="proof"); return proof end}}
local index=assert(Catalog.read_index(paths,read,{}))
local early=assert(Early.resolve(index,env,function() return "proof" end))

local lists={}
for family,rows in pairs(packages) do
    local dictionary={call=function(_,method,key)
        local package=rows[key._ID..":"..key._SubID]
        if method=="ContainsKey" then return package~=nil end
        assert(method=="get_Item"); return package
    end}
    lists[family]={call=function(_,method) assert(method=="get_ArmorPackages"); return dictionary end}
end
local native_catalog={get_field=function(_,name) return lists[name=="_FemaleArmorList" and "ch03" or "ch02"] end}
local manager={call=function(_,method) assert(method=="get_Catalog"); return native_catalog end}
local native=setmetatable({sdk={get_managed_singleton=function(name) assert(name=="app.PlayerManager"); return manager end},
    trace=function() end,make_value=function() return {set_field=function(self,k,v) self[k]=v end} end},Native)
local dynamic=Catalog.resolve_index(index,function(id,saved) return native:resolve_outfit(id,saved) end)

local function same_set(catalog,route)
    assert(#catalog.profiles==4,route.." lost an outfit")
    for _,number in ipairs(numbers) do
        local id=string.format("ch03_%03d_0012",number)
        local profile=assert(catalog.by_id[id],catalog.rejected[id])
        for _,part in ipairs(Armor.parts) do
            local value=profile.parts[part]
            assert(value.id==number and value.sub_id==1,
                route.." "..id.." "..part.." unexpectedly selected "..value.id.."/"..value.sub_id)
        end
    end
end
same_set(early,"static catalog")
same_set(dynamic,"dynamic/remote catalog")
print("PASS four AVM outfits keep their own five slots in early and native catalogs")

local ids={"NPC101_00_004","NPC102_00_001","NPC102_00_010","NPC101_00_002"}
local assignments,inventory={},{}
for i,npc in ipairs(ids) do
    assignments[npc]=string.format("ch03_%03d_0012",numbers[i])
    inventory[i]={npc=npc,family="human",gender=1,
        asset="natives/STM/GameDesign/NPC/Character/Main/"..npc.."/Data/"..npc.."_VisualSetting.user.3"}
end
local settings=assert(Schema.normalize_rules({schema=2,npc={assignments=assignments},general={face_sources={"preset:17"}}},Settings))
local plan=Plan.compile(settings,Rules.compile(settings.replacement),early,nil,inventory,123)
assert(plan.replaced==4,"static plan lost an assignment")
for _,state in ipairs(plan.states) do
    local expected=tonumber(assignments[state.npc]:match("ch03_(%d+)_"))
    for _,pair in ipairs(state.slots) do assert(pair[1]==expected and pair[2]==1,"static plan changed a slot") end
end
print("PASS frozen static plans preserve the corrected equipment slots")

local automatic=assert(Schema.normalize_rules(nil,Settings))
local rules=automatic.replacement
rules=assert(Rules.edit(rules,"assign","npc","one",{ids[1]},"list",{"ch03_034_0012"}))
rules=assert(Rules.edit(rules,"assign","npc","one",{ids[2]},"list",{"ch03_035_0012","ch03_066_0012"}))
rules=assert(Rules.edit(rules,"exclude","npc","one",{ids[4]},"all"))
automatic.replacement=rules
local function by_actor()
    local compiled=Plan.compile(automatic,Rules.compile(rules),early,nil,inventory,123)
    local rows={}
    for _,state in ipairs(compiled.states) do rows[state.npc]=state end
    return rows
end
local fixed=by_actor()
assert(fixed[ids[1]].outfit=="ch03_034_0012" and fixed[ids[2]].outfit and fixed[ids[3]].outfit)
rules.random_mode="load"
local encountered=by_actor()
assert(encountered[ids[1]].outfit==fixed[ids[1]].outfit,"a fixed assignment still uses the startup asset")
for _,id in ipairs({ids[2],ids[3]}) do
    assert(not encountered[id].outfit and encountered[id].reason=="encounter_random",
        "a per-encounter outfit was frozen at startup")
end
assert(encountered[ids[4]].reason=="npc_disabled","an excluded actor was admitted to encounter draws")
automatic.npc.random_enabled=false
encountered=by_actor()
assert(encountered[ids[2]].reason=="encounter_random" and encountered[ids[3]].reason=="random_disabled")
print("PASS automatic planning prepares fixed outfits and leaves only eligible encounter draws to runtime")

local saved={slot=1,parts={Helm={id=34,sub_id=1},Body={id=35,sub_id=1},Arm={id=60,sub_id=0},
    Waist={id=57,sub_id=1},Leg={id=66,sub_id=1}}}
local saved_index={valid={saved=true},saved={saved=saved},rejected={},ignored=0,source="saved"}
local saved_early=assert(Early.resolve(saved_index,env,function() return "proof" end))
local saved_native=Catalog.resolve_index(saved_index,function(id,row) return native:resolve_outfit(id,row) end)
for _,catalog in ipairs({saved_early,saved_native}) do
    for _,variant in pairs(assert(catalog.by_id.saved).variants) do
        for part,pair in pairs(saved.parts) do
            assert(variant.parts[part].id==pair.id and variant.parts[part].sub_id==pair.sub_id,"explicit saved mix changed")
        end
    end
end
print("PASS explicit saved mixed equipment remains mixed for both physiques")

for _,config in pairs(configs) do
    assert(config.presets.Default["2"].materials.ch03_060_0001_arm==true,"AVM visibility data changed")
end
print("PASS AVM material visibility inputs remain intact")

-- Hidden faces can still supply native action tracks unavailable on a hunter face.
local Compatibility=require("WildsMakeoverProject.NpcCompatibility")
local singer="NPC202_01_018"
local visible="ch03_035_0012"
local hidden="ch03_034_0012"
local visibility=Compatibility.new({})
visibility.records[hidden]={hide_face=true,hide_hair=true}
visibility.records[visible]={hide_face=false,hide_hair=true}
local function expression_plan(npc, gender, outfit, face)
    local settings=assert(Schema.normalize_rules(nil,Settings))
    settings.face_matching={default_pool={"preset:17"},weights={},rules={
        {target={kind="npc",id=npc}, action="assign",sources={"preset:17"}},
    }}
    settings.replacement=assert(Rules.edit(settings.replacement,"assign","npc","one",{npc},"list",{outfit}))
    local states={{npc=npc,family="wyverian_normal",gender=gender,
        asset="natives/STM/GameDesign/NPC/Character/Lobby/"..npc.."/Data/"..npc.."_VisualSetting.user.3",
        native_face_prefab=face and "GameDesign/NPC/_Prefab/Model/HumanFace/"..face..".pfb"}}
    local plan=Plan.compile(settings,Rules.compile(settings.replacement),early,visibility,states,123)
    assert(plan.replaced==1 and plan.states[1].outfit==outfit,"the applied outfit must stay selected")
    return plan.states[1]
end

assert(expression_plan(singer,1,hidden,"ch00_515_0000").female_face_pool==nil)
assert(expression_plan(singer,1,visible,"ch00_515_0000").female_face_pool==true)
assert(expression_plan(singer,1,hidden,"ch00_900_0001").female_face_pool==true)
assert(expression_plan("NPC102_00_906",1,hidden,"ch00_500_0000").female_face_pool==nil)
assert(expression_plan("NPC112_50_021",1,hidden,"ch00_500_0005").female_face_pool==nil)
assert(expression_plan("NPC202_01_017",1,hidden,nil).female_face_pool==true)
assert(expression_plan(singer,0,hidden,"ch00_515_0000").hunter_face_required==true)
print("PASS static face plan preserves specialized hidden animation by prefab without changing outfit")
