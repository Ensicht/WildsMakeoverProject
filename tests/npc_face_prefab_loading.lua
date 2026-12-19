-- Run from the repository root: lua54 tests/npc_face_prefab_loading.lua
table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Native = arg[1] and assert(loadfile(arg[1]))() or require("WildsMakeoverProject.NpcNative")
local Driver = require("WildsMakeoverProject.NpcDriver")
local Armor = require("WildsMakeoverProject.ArmorProfile")
local expected = "GameDesign/NPC/_Prefab/Model/HumanFace/ch00_900_0001.pfb"
local sequence = 0
local function object(fields)
    sequence = sequence+1
    local value = {fields=fields or {},id=sequence,refs=0}
    function value:get_field(name) return self.fields[name] end
    function value:add_ref() self.refs=self.refs+1 end
    return value
end
local function fixture()
    local root = object({_Gender=-1})
    local calls = {created=0,standby=0,duplicates=0}
    local native = setmetatable({api={identity=function(value) return value.id end},sdk={
        create_userdata=function(kind,path)
            assert(kind=="app.user_data.NpcVisualSetting" and path:find("NPC112_00_040",1,true))
            calls.created=calls.created+1
            return root
        end}},Native)
    local stock = object()
    stock.path,stock.ready,stock.standby = expected,false,false
    function stock:call(name,value)
        if name=="get_Path" then return self.path end
        if name=="get_Ready" then return self.ready end
        if name=="set_Standby(System.Boolean)" then
            assert(value==true)
            calls.standby=calls.standby+1
            self.standby=true
            return
        end
        if name=="duplicate()" then
            calls.duplicates=calls.duplicates+1
            error("sol_lua_push: 8459635008 is not a managed object")
        end
        error("unexpected prefab method "..name)
    end
    return native,root,stock,calls
end

-- The native creation consumer makes its own copy. Lua must not call the
-- released-return duplicate wrapper before sol can retain the result.
do
    local native,root,stock,calls=fixture()
    root.fields._Gender=1
    root.fields._ModelData=object({_FaceInfo=object({_Prefab=stock})})
    stock.ready=true
    local prefab,path=native:hunter_face_prefab(1)
    assert(prefab==stock and path==expected and calls.duplicates==0)
    assert(root.refs==1,"shared prefab definition lost its USER owner")
end

do
    local native,root,stock,calls=fixture()
    local prefab,reason=native:hunter_face_prefab(1)
    assert(not prefab and reason=="hunter_face_reference_pending")
    assert(calls.created==1 and root.refs==1 and native.hunter_faces[1].resource==root,
        "asynchronous USER was not retained before its fields became available")
    for _=1,3 do
        prefab,reason=native:hunter_face_prefab(1)
        assert(not prefab and reason=="hunter_face_reference_pending")
    end
    assert(calls.created==1 and root.refs==1,"retry restarted the asynchronous USER load")
    root.fields._Gender=1
    root.fields._ModelData=object({_FaceInfo=object()})
    prefab,reason=native:hunter_face_prefab(1)
    assert(not prefab and reason=="hunter_face_prefab_pending")
    root.fields._ModelData.fields._FaceInfo.fields._Prefab=stock
    prefab,reason=native:hunter_face_prefab(1)
    assert(not prefab and reason=="hunter_face_prefab_pending")
    assert(stock.standby and calls.standby==1 and calls.duplicates==0,
        "the dormant face prefab did not begin loading")
    native:hunter_face_prefab(1)
    assert(calls.standby==1 and calls.created==1 and calls.duplicates==0)
    -- The engine completes the same resource after standby was requested.
    assert(stock.standby)
    stock.ready=true
    prefab,reason=native:hunter_face_prefab(1)
    assert(prefab==stock and reason==expected)
    assert(calls.created==1 and calls.duplicates==0 and root.refs==1)
    assert(native:hunter_face_prefab(1)==stock)
    assert(calls.created==1 and calls.standby==1 and calls.duplicates==0)
end

-- Known wrong references are terminal mismatches, not endless pending loads.
do
    local native,root,stock,calls=fixture()
    root.fields._Gender=0
    local prefab,reason=native:hunter_face_prefab(1)
    assert(not prefab and reason=="hunter_face_reference_mismatch")
    assert(calls.created==1 and calls.duplicates==0)
    root.fields._Gender=1
    root.fields._ModelData=object({_FaceInfo=object({_Prefab=stock})})
    stock.path="GameDesign/NPC/_Prefab/Model/HumanFace/ch00_900_0000.pfb"
    prefab,reason=native:hunter_face_prefab(1)
    assert(not prefab and reason=="hunter_face_prefab_mismatch")
    assert(calls.created==1 and calls.standby==0 and calls.duplicates==0)
end

-- Both public face helpers preserve the concrete pending reason.
do
    local native,_,_,calls=fixture()
    function native:face_appearance() return object(),"preset:17" end
    local prefab,reason=native:female_face_prefab(nil,true)
    assert(not prefab and reason=="hunter_face_reference_pending")
    local appearance
    appearance,reason=native:replacement_hunter_face("NPC102_00_001",1,true)
    assert(not appearance and reason=="hunter_face_reference_pending")
    assert(calls.created==1)
end

-- Live prebuild keeps the displayed NPC intact and reports its actual wait.
for _,detail in ipairs({"hunter_face_prefab_pending","hunter_face_prefab_mismatch",
    {source="local",managed_step="npc_private_face_unavailable",error="face copy failed"}}) do
    local source=object({_ParamPackOwCategory=1})
    local profile={body_id="ch03_035_0012",gender=1,parts={}}
    for _,part in ipairs(Armor.parts) do profile.parts[part]={id=35,sub_id=1} end
    local released=false
    local native={inspect=function()
        return {source=source,owner={},key="owner",life_key="life",route="setup",input_event=true,
            npc_id="NPC102_00_001",family="human",source_gender=1}
    end,valid=function() return true end,core_category=function() return 1 end}
    local driver=Driver.new({assembly={mode="dynamic"},native=native,
        api={identity=function(value) return value.id end,
            retain=function(value) value.refs=value.refs+1;return true end,
            release=function(value) value.refs=value.refs-1;return true end},
        service={policy={},configured=function() return true end,select=function() return profile end},
        projection={build=function()
            return object(),{face_template_error="female_face_prefab_unavailable",face_template_detail=detail,
                release=function() released=true;return true end}
        end}})
    local queued
    driver.live_reload={overrides={["NPC102_00_001"]={}},owns=function() return true end,
        queue_prepared=function(_,info,input,live,why)
            assert(info.source==source and input==source.id and live and not queued)
            queued=why
        end,
        observe=function() end,retire=function() end}
    local transaction,reason=driver:prepare("setup",{},source)
    local mismatch=type(detail)=="string" and detail:find("mismatch",1,true)
    local prefix=mismatch and "face_unavailable:" or "face_pending:"
    assert(not transaction and reason==prefix.."female_face_prefab_unavailable"..(type(detail)=="string" and ":"..detail or ""))
    assert(mismatch and not queued or not mismatch and queued==reason, "only pending face inputs may be scheduled")
    assert(driver:report().last_face_deferred.detail==detail,"discarded prebuild lost the face failure detail")
    assert(released and source.refs==0 and driver.count==0,"pending prebuild retained an incomplete input")
end

print("NPC hunter face references retain one asynchronous root and wait for standby readiness")
