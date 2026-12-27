-- Run from the repository root: lua54 tests/npc_visibility_late_head.lua [old-runtime-root]
table.insert(package.searchers,1,function(name)
    local leaf=name:match("^WildsMakeoverProject%.(.+)$")
    if leaf then
        leaf=leaf:gsub("%.","/")..".lua"
        local path=arg[1] and arg[1].."/"..leaf
        if path then local file=io.open(path,"rb"); if file then file:close(); return assert(loadfile(path)) end end
        return assert(loadfile("src/runtime/"..leaf))
    end
end)
local Native=require("WildsMakeoverProject.NpcVisibilityNative")
local Runtime=require("WildsMakeoverProject.NpcVisibilityRuntime")
local Policy=require("WildsMakeoverProject.NpcVisibility")
local P="app.mcNpcVisualController"
local C,V,H=P..".cPartsCreator",P..".cVisualSettingCreator",P..".cHunterEquipCreator"
local B="app.cNpcVisualDataBase"
local ROOT,REGION="app.CharacterEditRegionRoot","app.CharacterEditRegion"
local HASH="app.characteredit.Definition.RegionNameHash"
local LIST="System.Collections.Generic.List`1<via.GameObject>"
local HAIR,BROWS,FACE=1341135168,3610039982,935285574
local types,fields,parents={},{},{
    ["via.Transform"]="via.Component",["via.render.Mesh"]="via.Component",[ROOT]="via.Component",
    [REGION]="via.Component",["app.MeshSetting"]="ace.MeshSettingCore",
    ["app.NpcAccessoryBase"]="via.Component",["ace.MeshSettingCore"]="via.Component",
    [P..".cFaceCreator"]=P..".cBaseCreator",[P..".cBaseCreator"]=V,[V]=C,
    [H..".cArmorCreator"]=C,[P..".cUniqueCreator"]=V,
    ["app.NpcAcc100_200"]="app.NpcAccessoryBase",[B..".cUniqueModelInfo"]=B..".cModelInfoBase",
    [B..".cFaceModelInfo"]=B..".cModelInfoBase",
    ["via.render.MeshResourceHolder"]="via.ResourceHolder",["via.render.MeshMaterialResourceHolder"]="via.ResourceHolder",
}
fields[P]={_VisualSetting="app.user_data.NpcVisualSetting",_Access="app.NpcAccessor",_IsActualDestroy="System.Boolean",
    _BaseCreator=P..".cBaseCreator",_HelmCreator=P..".cHelmCreator",_FaceCreator=P..".cFaceCreator",
    _UniqueCreator=P..".cUniqueCreator",_AttachCreator=P..".cAttachCreator[]",_HunterEquipCreator=H}
fields[C]={_VisualSetting="app.user_data.NpcVisualSetting",_Object="via.GameObject",_ChildObjects=LIST,
    _Mesh="via.render.Mesh",_Prefab="via.Prefab"}
fields[V]={_ModelInfo=B..".cModelInfoBase"}
fields[P..".cFaceCreator"]={_HairObject="via.GameObject"}
fields[H]={_ArmorCreator=H..".cArmorCreator[]",_WeaponCreator=H..".cWeaponCreator[]"}
fields["app.user_data.NpcVisualSetting"]={_ModelData="app.cNpcBaseModelData",_CategoryData="app.cNpcCategoryData"}
fields["app.cNpcBaseModelData"]={_FaceInfo=B..".cFaceModelInfo",_UniqueInfo=B..".cUniqueModelInfo"}
fields[B..".cModelInfoBase"]={_Prefab="via.Prefab"}
fields[B..".cAttachmentModelHolder"]={_ModelInfo=B..".cAttachModelInfo"}
fields[LIST]={_items="via.GameObject[]",_size="System.Int32",_version="System.Int32"}
fields[REGION]={_RegionNameHash="app.cNameHash",_Root=ROOT,_MeshSetting="ace.MeshSettingCore"}
fields["app.cNameHash"]={_Hash="System.UInt32"}
fields["app.NpcAccessoryBase"]={_MeshSetting="app.MeshSetting"}
fields["app.NpcChildBase"]={_MeshSetting="app.MeshSetting"}
local closure=P..".cPartsCreator.<>c__DisplayClass14_0"
fields[closure]={owner="via.GameObject",["<>4__this"]=C}
fields[HASH]={Face={"System.UInt32[]",true},Hair={"System.UInt32",true},Eyebrows={"System.UInt32",true}}
fields["app.NpcDef.ATTACHMENT_MODEL"]={MANTLE={"app.NpcDef.ATTACHMENT_MODEL",true},
    STOLE={"app.NpcDef.ATTACHMENT_MODEL",true},WARM_CLOTHES={"app.NpcDef.ATTACHMENT_MODEL",true}}
local statics={}
local returns={get_Components="via.Component[]",getComponent="via.Component",get_Transform="via.Transform",
    get_Parent="via.Transform",get_Valid="System.Boolean",get_GameObject="via.GameObject",getPartsObject="via.GameObject",
    GetLength="System.Int32",get_IsReady="System.Boolean",get_Mesh="via.render.Mesh",get_Access="app.NpcAccessor",
    get_MaterialNum="System.UInt32",getMaterialsEnableCount="System.UInt64",getMaterialsEnable="System.Boolean",
    setMaterialsEnable="System.Void",get_MeshReady="System.Boolean",get_MaterialReady="System.Boolean",
    getMesh="via.render.MeshResourceHolder",get_Material="via.render.MeshMaterialResourceHolder",get_ResourcePath="System.String",
    get_AttachmentType="System.Int32",
    creating="System.Boolean",["<creating>b__0"]="System.Void",doSetupMaterialAfter="System.Void",doStart="System.Void"}
local function definition(name)
    if types[name] then return types[name] end
    local td={name=name,methods={}}
    types[name]=td
    function td:get_full_name() return self.name end
    function td:is_generic_type() return false end
    function td:is_array() return self.name:sub(-2)=="[]" end
    function td:is_a(other)
        if self:is_array() and other.name=="System.Array" then return true end
        local current=self.name
        while current do if current==other.name then return true end; current=parents[current] end
        return false
    end
    function td:get_fields()
        local out={}
        for key,spec in pairs(fields[self.name] or {}) do
            local ft=type(spec)=="table" and spec[1] or spec
            local static=type(spec)=="table" and spec[2]==true
            local owner=self
            out[#out+1]={get_name=function() return key end,get_type=function() return definition(ft) end,
                is_static=function() return static end,get_declaring_type=function() return owner end,
                get_data=function(_,object) return static and statics[owner.name..":"..key] or object.fields[key] end}
        end
        return out
    end
    function td:get_method(signature)
        if self.methods[signature] then return self.methods[signature] end
        local method,parameters=signature:match("^(.-)%((.*)%)$")
        local ps={}
        for parameter in parameters:gmatch("[^,]+") do ps[#ps+1]=definition(parameter:gsub("^%s+", "")) end
        local result=method=="Get" and self.name:sub(1,-3) or method=="register"
            and (self.name==ROOT and "System.Boolean" or "System.Void") or assert(returns[method],signature)
        local owner=self
        local bound={get_declaring_type=function() return owner end,is_static=function() return false end,
            get_num_params=function() return #ps end,get_param_types=function() return ps end,
            get_return_type=function() return definition(result) end}
        function bound:call(object,...)
            local argument=...
            if method=="get_Access" then return object.access end
        if method=="get_Components" then return object.components end
            if method=="getComponent" then
                for _,value in ipairs(object.components.items) do if value.td:is_a(argument) then return value end end
                return nil
            end
            if method=="get_Valid" then return object.valid~=false end
            if method=="get_GameObject" then return object.go end
            if method=="get_Transform" then return object.transform end
            if method=="get_Parent" then return object.parent end
            if method=="GetLength" then return object.length end
            if method=="Get" then return object.items[argument+1] end
            if method=="getPartsObject" then return object.parts[argument] end
            if method=="get_IsReady" then return object.ready~=false end
            if method=="get_Mesh" then return object.mesh end
            if method=="get_MeshReady" or method=="get_MaterialReady" then return object.ready~=false end
            if method=="get_MaterialNum" or method=="getMaterialsEnableCount" then return #object.enabled end
            if method=="getMaterialsEnable" then return object.enabled[argument+1] end
            if method=="setMaterialsEnable" then object.enabled[argument+1]=select(2,...);return end
            if method=="getMesh" then return object.geometry end
            if method=="get_Material" then return object.material end
            if method=="get_ResourcePath" then return object.path end
            error("unexpected fixture engine call "..signature)
        end
        self.methods[signature]=bound
        return bound
    end
    return td
end
local serial=256
local function object(name,values)
    serial=serial+1
    local value={td=definition(name),fields=values or {},id=serial,valid=true}
    function value:get_type_definition() return self.td end
    return value
end
local function array(name,items,length)
    local value=object(name)
    value.items,value.length=items or {},length or #(items or {})
    return value
end
local function go()
    local value=object("via.GameObject")
    value.components=array("via.Component[]",{})
    value.transform=object("via.Transform");value.transform.go=value
    return value
end
local function component(owner,name,values)
    local value=object(name,values);value.go=owner
    owner.components.items[#owner.components.items+1]=value
    owner.components.length=#owner.components.items
    return value
end
statics[HASH..":Face"]=array("System.UInt32[]",{FACE})
statics[HASH..":Hair"],statics[HASH..":Eyebrows"]=HAIR,BROWS
for i,key in ipairs({"MANTLE","STOLE","WARM_CLOTHES"}) do statics["app.NpcDef.ATTACHMENT_MODEL:"..key]=i-1 end
local sdk={find_type_definition=definition,typeof=definition,is_managed_object=function(value) return type(value)=="table" and value.td~=nil end,
    to_ptr=function(value) return value end,to_int64=function(value) return type(value)=="table" and value.id or value end}
local objects={}
sdk.to_managed_object=function(pointer) return type(pointer)=="table" and pointer or objects[pointer] end
local shared={identity=function(value) return value and string.format("%x",value.id) end,
    retain=function(value) value.refs=(value.refs or 0)+1;return true end,
    release=function(value) value.refs=value.refs-1;assert(value.refs>=0);return true end}
local function fixture(detached, head, glasses, starting)
    local body,face=go(),go()
    local root=component(body,ROOT);root.parts={}
    local function part(hash,parent,linked_root)
        local target=go();target.transform.parent=parent.transform
        local mesh=component(target,"via.render.Mesh");mesh.enabled={true};mesh.ready=true
        mesh.geometry=object("via.render.MeshResourceHolder");mesh.geometry.path="head.mesh"
        mesh.material=object("via.render.MeshMaterialResourceHolder");mesh.material.path="head.mdf2"
        local setting=object("ace.MeshSettingCore");setting.mesh=mesh
        local region=component(target,REGION,{_Root=linked_root or root,_RegionNameHash=object("app.cNameHash",{_Hash=hash}),_MeshSetting=setting})
        objects[region.id]=region
        return {object=target,mesh=mesh,region=region,setting=setting}
    end
    local original=object("app.user_data.NpcVisualSetting")
    local prefab=object("via.Prefab")
    local face_info=object(B..".cFaceModelInfo",{_Prefab=prefab})
    local input=object("app.user_data.NpcVisualSetting",{_ModelData=object("app.cNpcBaseModelData",{_FaceInfo=face_info})})
    local face_part=part(FACE,body)
    face=face_part.object
    local child_list=object(LIST,{_items=array("via.GameObject[]",{}),_size=0,_version=0})
    local creator=object(P..".cFaceCreator",{_VisualSetting=input,_Object=face,_Mesh=face_part.mesh,
        _Prefab=prefab,_ModelInfo=face_info,_ChildObjects=child_list,_HairObject=object("via.GameObject")})
    creator.fields._HairObject.valid=false
    local owner=object(P,{_VisualSetting=input,_Access=object("app.NpcAccessor"),_IsActualDestroy=false,_FaceCreator=creator,
        _HunterEquipCreator=object(H,{_ArmorCreator=array(H..".cArmorCreator[]",{},6),_WeaponCreator=array(H..".cWeaponCreator[]",{})})})
    local eyewear
    if glasses then
        local target=go()
        eyewear=component(target,"via.render.Mesh")
        eyewear.enabled,eyewear.ready={true},true
        eyewear.geometry=object("via.render.MeshResourceHolder");eyewear.geometry.path="unique.mesh"
        eyewear.material=object("via.render.MeshMaterialResourceHolder");eyewear.material.path="unique.mdf2"
        local setting=component(target,"app.MeshSetting");setting.mesh=eyewear
        local accessory=component(target,"app.NpcAcc100_200",{_MeshSetting=setting})
        accessory.access=owner.fields._Access
        local model=object(B..".cUniqueModelInfo",{_Prefab=prefab})
        input.fields._ModelData.fields._UniqueInfo=model
        owner.fields._UniqueCreator=object(P..".cUniqueCreator",{_VisualSetting=input,_Object=target,
            _Mesh=eyewear,_Prefab=prefab,_ModelInfo=model,_ChildObjects=child_list})
    end
    if head then
        local armors=owner.fields._HunterEquipCreator.fields._ArmorCreator
        for slot=0,4 do
            local armor=object(H..".cArmorCreator",{_VisualSetting=input,_Object=go()})
            armor.slot=slot
            armors.items[slot+1]=armor
        end
    end
    local entry={source=original,replacement=input,source_held=true,ticket={root=input},key="owner:"..owner.id,
        life_key="same-life",hide_native_face=head==nil,hide_native_hair=head==nil,
        info={owner=owner,object=body,input_event=true,accept_field="_VisualSetting",generation=0}}
    local native={owns_input=function() return true end}
    local runtime=assert(Runtime.new({sdk=sdk,api=shared,native=native,adapter=Native,policy=Policy,detached_hair=detached,head=head}))
    for _,row in ipairs(runtime.methods) do if row.event=="hair_root_registered" then runtime.hair_registration_hook=true end end
    assert(runtime.hair_registration_hook,"BoneSystem must listen for late head-region registration")
    root.parts[FACE]=face
    if starting then creator.ready=false end
    assert(runtime:accepted(entry))
    local record=runtime.by_entry[entry]
    if starting then
        assert(runtime.stats.empty_routes==1 and record.state=="active_no_targets")
        assert(face_part.mesh.enabled[1] and #runtime:sks_faces()==0)
        assert(runtime:_event(record,"creator_step"))
        assert(runtime.stats.empty_routes==2 and face_part.mesh.enabled[1])
        creator.ready=true
        if starting=="cohort" or starting=="cancel" then
            runtime:configure_work_limit(8)
            runtime:begin_work_frame()
            runtime.wake=function()end
            runtime.native.loading=function()return true end
            for n=1,7 do assert(runtime:_event(record,"creator_step")) end
            assert(runtime:waiting_for_parts() and runtime.deferred_pending==1 and record.handle==nil)
            assert(runtime.stats.part_merges==6 and face_part.mesh.enabled[1])
            assert(runtime:sks_faces()[1]==face.transform)
            if starting=="cancel" then
                assert(runtime:retire(entry))
                assert(not runtime:waiting_for_parts() and not runtime:has_work())
                assert(runtime:drain(true,1,runtime.loading_parts))
                assert(not record.handle and face_part.mesh.enabled[1] and runtime.manager.held_refs==0)
                return true
            end
            assert(runtime:drain(true,1,runtime.loading_parts))
            assert(not runtime:waiting_for_parts() and not runtime:has_work() and record.handle)
        else
            assert(runtime:_event(record,"ready"))
        end
        assert(runtime:sks_faces()[1]==face.transform)
    end
    local details={}
    for _,row in ipairs(runtime.errors) do details[#details+1]=row.message end
    for _,row in ipairs(record.rejected_details or {}) do details[#details+1]=row.reason end
    assert(face_part.mesh.enabled[1]==(head~=nil),"native Face visibility changed: "..table.concat(details,"; "))
    return {runtime=runtime,eyewear=eyewear,root=root,face=face,entry=entry,creator=creator,part=part,children=child_list,
        token={actor=shared.identity(body),owner=entry.key,input=shared.identity(input)}}
end

local function register(env,value,hash)
    local token=env.runtime:capture("hair_root_registered",env.root,value.region)
    assert(token,"late head-region registration did not find its current owner")
    env.root.parts[hash]=value.object
    assert(env.runtime:complete(token,nil,true))
    assert(env.runtime:has_work(),"late registration did not schedule collection")
    assert(env.runtime:drain(true,1))
    for _,row in ipairs(env.runtime.errors) do error(row.stage..": "..row.message) end
end

do
    local env=fixture(false)
    local hair=env.part(HAIR,env.face)
    hair.mesh.ready=false
    register(env,hair,HAIR)
    assert(hair.mesh.enabled[1],"unready hair was written")
    hair.mesh.ready=true
    local token=assert(env.runtime:capture("material_setup",hair.setting),
        "late material setting not indexed: "..shared.identity(hair.setting).." settings="..env.runtime.setting_count)
    assert(env.runtime:complete(token,nil,true))
    assert(not hair.mesh.enabled[1],"late generated Hair outside creator children remained visible")
    local brows=env.part(BROWS,env.face)
    register(env,brows,BROWS)
    assert(not brows.mesh.enabled[1],"late generated eyebrows remained visible")
    hair.mesh.enabled[1]=true
    hair.object.transform.parent=go().transform
    local written=pcall(env.runtime.adapter.api.set_material,hair.mesh,0,false)
    assert(not written and hair.mesh.enabled[1],"cached claim wrote after head part moved to another Face")
    assert(env.creator.fields._HairObject.valid==false,"invalid creator hint was used or replaced")
    assert(env.runtime:retire(env.entry))
    assert(not env.runtime:capture("hair_root_registered",env.root,brows.region),"retired owner still received registration")
    print("PASS late Hair/material/eyebrow registration, direct current Face ownership and retirement")
end

for _,changed in ipairs({"other_root","old_face","invalid_object"}) do
    local env=fixture(false)
    local other=go()
    local part=env.part(HAIR,changed=="old_face" and other or env.face,changed=="other_root" and component(other,ROOT) or nil)
    if changed=="invalid_object" then part.object.valid=false end
    register(env,part,HAIR)
    assert(part.mesh.enabled[1],changed.." was incorrectly hidden")
end
print("PASS other Root, old Face and invalid registered object are excluded")

do
    local env=fixture(false)
    local hair=env.part(HAIR,go())
    env.children.fields._items=array("via.GameObject[]",{hair.object})
    env.children.fields._size=1
    env.children.fields._version=1
    register(env,hair,HAIR)
    assert(not hair.mesh.enabled[1],"existing creator-registered Hair contract was lost")
    local detached=fixture(true)
    local part=detached.part(HAIR,go())
    register(detached,part,HAIR)
    assert(not part.mesh.enabled[1],"UBS detached Hair contract changed")
    local facial=fixture(false)
    local brows=facial.part(BROWS,facial.root.go)
    register(facial,brows,BROWS)
    assert(not brows.mesh.enabled[1],"existing independent facial slot contract was restricted to Face children")
end
print("PASS existing creator-child, independent facial slot and UBS detached Hair contracts remain supported")

do
    local env=fixture(false)
    assert(env.runtime:reload_status(env.token),"optional absent parts blocked completion")
    local record=env.runtime.by_entry[env.entry]
    for _,field in ipairs({"pending","queued"}) do
        record[field]=true
        local ready,reason=env.runtime:reload_status(env.token)
        assert(ready==false and reason=="visibility_pending")
        record[field]=nil
    end
    for _,queue in ipairs({env.runtime.armor_queue,env.runtime.deferred_queue}) do
        queue[record]=true
        local ready,reason=env.runtime:reload_status(env.token)
        assert(ready==false and reason=="visibility_pending")
        queue[record]=nil
        queue[{}]=true
        assert(env.runtime:reload_status(env.token),"unrelated owner work blocked completion")
    end
    env.runtime.processing=record
    assert(env.runtime:reload_status(env.token)==false,"active own collection did not delay completion")
    env.runtime.processing={}
    assert(env.runtime:reload_status(env.token),"another owner's collection blocked completion")
    env.runtime.processing=nil
    for _,field in ipairs({"owner","input"}) do
        local old=env.token[field]
        env.token[field]="old"
        local ready,reason=env.runtime:reload_status(env.token)
        assert(ready==nil and reason=="visibility_owner_changed")
        env.token[field]=old
    end
    assert(env.runtime:retire(env.entry))
    local ready,reason=env.runtime:reload_status(env.token)
    assert(ready==nil and reason=="visibility_owner_missing")
end
print("PASS reload completion waits for its own visibility work and rejects retired/stale inputs")

do
    local calls,ready=0,false
    local head={reference=function(entry) return not entry.hide_native_face and not entry.hide_native_hair end,
        apply=function(_,entry,armors,current)
            assert(armors and current(),"ordinary head lost its current armor/owner proof")
            assert(armors[0] and armors[0].slot==0 and armors[1].slot==1,
                "runtime changed native Helm=0 / Body=1 slot mapping")
            calls=calls+1
            return ready,"head_parts_pending"
        end}
    local env=fixture(false,head)
    assert(calls==0,"head joint references were captured before the bone backend completed")
    assert(env.runtime:reload_status(env.token)==false)
    assert(env.runtime:backend_ready(env.token))
    assert(env.runtime:drain(true,1))
    assert(calls>0,"ordinary visible heads bypassed helmet adaptation")
    assert(env.runtime:reload_status(env.token)==false,"unadapted head was reported complete")
    local hair=env.part(HAIR,env.face)
    ready=true
    register(env,hair,HAIR)
    assert(env.runtime:drain(true,2))
    assert(env.runtime:reload_status(env.token))
    assert(hair.mesh.enabled[1],"ordinary hair was blanket-hidden by the MOD visibility policy")
    local count=calls
    assert(env.runtime:retire(env.entry))
    env.runtime:drain(true,10)
    assert(calls==count,"retired head adapter was called again")
end
print("PASS ordinary helmet adaptation shares late head scheduling and completion without hiding the face")

-- Keep a visible native face while its original eyewear must stay hidden.
-- Rebuilds can reset the material after the creator callback and before rig handoff.
for _,detached in ipairs({false,true}) do
    local head={reference=function() return true end, apply=function() return true end}
    local env=fixture(detached,head,true)
    local runtime=env.runtime
    assert(not env.eyewear.enabled[1], "fixture failed to claim the native accessory")
    env.eyewear.enabled[1]=true
    assert(runtime:backend_ready(env.token))
    assert(runtime:drain(true,1))
    for _,row in ipairs(runtime.errors) do error(row.stage..": "..row.message) end
    assert(not env.eyewear.enabled[1] and runtime:reload_status(env.token))
    assert(runtime:backend_ready(env.token) and not runtime:has_work(), "duplicate rig callback queued more work")
    assert(runtime:retire(env.entry))
end
print("PASS rig completion refreshes the original accessory without repeating idle work")


do
    local env=fixture(false)
    local runtime, entry, creator=env.runtime,env.entry,env.creator
    local revision=runtime:sks_face_revision()
    assert(revision>0 and runtime:sks_faces()[1]==env.face.transform,"ordinary ready Face is not inventoried")
    assert(#runtime:sks_faces()==1 and runtime:sks_face_revision()==revision,"query must not wake SKS")
    assert(runtime:accepted(entry) and runtime:sks_face_revision()==revision,"unchanged creator woke SKS")
    creator.fields._VisualSetting=entry.source
    assert(#runtime:sks_faces()==0,"old creator VisualSetting supplied a Face")
    creator.fields._VisualSetting=entry.replacement
    creator.ready=false
    assert(#runtime:sks_faces()==0,"unfinished creator supplied a Face")
    creator.ready=true
    local own=env.face.transform.parent
    env.face.transform.parent=go().transform
    assert(#runtime:sks_faces()==0,"face from another actor's hierarchy was supplied")
    env.face.transform.parent=own

    local next_face=env.part(FACE,entry.info.object)
    creator.fields._Object,creator.fields._Mesh=next_face.object,next_face.mesh
    env.root.parts[FACE]=next_face.object
    assert(#runtime:sks_faces()==0,"unregistered replacement leaked into the inventory")
    assert(runtime:accepted(entry))
    assert(runtime:sks_faces()[1]==next_face.object.transform and runtime:sks_face_revision()==revision+1,
        "current recreated Face was not registered once")
    assert(runtime:retire(entry) and #runtime:sks_faces()==0 and runtime:sks_face_revision()==revision+2,
        "retired Face retained its SKS slot")

    local another=fixture(false)
    assert(another.runtime:scene(1) and #another.runtime:sks_faces()==0,
        "face inventory carried an actor into the next generation")
end
print("PASS SKS inventory uses current ordinary Face identity and increments only on mount or retirement")

-- Loading ownership is driven by actual admission and the engine's loading query.
do
    for _,detached in ipairs({false,true}) do
        local f=fixture(detached)
        local r=f.runtime
        local active=true
        r.native.loading=function()return active end
        r:configure_work_limit(8)
        local wake=0
        r.wake=function()wake=wake+1 end
        local rec=r.by_entry[f.entry]
        local before=r.stats.events
        for _,kind in ipairs({'region_registered','created','material_setup','creator_step','accessory_started'}) do
            assert(r:_event(rec,kind))
        end
        assert(r.stats.events==before and r.deferred_pending==1 and r:waiting_for_parts() and wake==1)
        assert(r.stats.part_events==5 and r.stats.part_merges==4)
        assert(r:reload_status(f.token)==false)
        assert(r:drain(true,1,r.loading_parts))
        assert(r.stats.events==before+1 and r.deferred_pending==0 and not r:waiting_for_parts())
        assert(#r.errors==0)
        assert(r:_event(rec,'created') and r:waiting_for_parts())
        active=false
        assert(r:_event(rec,'material_setup') and not r:waiting_for_parts() and r.stats.events==before+2)
        r.native.loading=function()error('unavailable')end
        assert(r:_event(rec,'creator_step') and not r:waiting_for_parts() and r.stats.events==before+3)
        r.native.loading=function()return true end
        assert(r:_event(rec,'region_registered') and r:waiting_for_parts())
        assert(r:retire(f.entry) and not r:waiting_for_parts() and not r:has_work())
    end
    local e=fixture(false)
    local rt=e.runtime
    rt.native.loading=function()return true end
    rt.wake=function()end
    rt:configure_work_limit(8)
    rt:_event(rt.by_entry[e.entry],'created')
    assert(rt:waiting_for_parts())
    assert(rt:scene(1))
    assert(not rt:has_work() and not rt:waiting_for_parts())
end
print("PASS loading notifications coalesce by current owner and terminate at scene, retirement and immediate reload")

for _,detached in ipairs({false,true}) do
    local f=fixture(detached,nil,nil,true)
    assert(f.runtime:retire(f.entry))
end
print("PASS both hosts defer unready initial Face and apply the first ready notification")

do
    for _,detached in ipairs({false,true}) do
        local f=fixture(detached)
        local r=f.runtime
        local active=true
        r.native.loading=function()return active end
        r:configure_work_limit(8)
        r.wake=function()end
        local t=r.by_entry[f.entry]
        local b=r.stats.events
        for i=1,5 do assert(r:_queue_armor(t)) end
        assert(r:waiting_for_parts() and r.armor_pending==1 and r.stats.ready_notifications==1)
        r:begin_work_frame()
        assert(r:drain(true,1,r.loading_parts))
        assert(r.stats.events==b+1 and not r:waiting_for_parts() and not r:has_work())
        for _,kind in ipairs({"paused","expired","fault","event","retiring","inflight","busy"}) do
            local old=t.entry.info.route
            active=kind~="paused"
            if kind=="expired" then t.retry_due=2 end
            if kind=="fault" then r.native.loading=function()error("unavailable")end end
            if kind=="event" then t.entry.info.route="event" end
            if kind=="retiring" then t.forward_stopped=true end
            if kind=="inflight" then t.entry.inflight=true end
            if kind=="busy" then r.busy=true end
            assert(r:_queue_armor(t) and not r:waiting_for_parts(),kind)
            r:_drop_armor(t)
            r.native.loading=function()return active end
            t.retry_due=nil;t.entry.info.route=old;t.forward_stopped=nil;t.entry.inflight=nil;r.busy=false
        end
        local hair=f.part(HAIR,f.face)
        local hook=assert(r:capture("hair_root_registered",f.root,hair.region))
        f.root.parts[HAIR]=hair.object
        assert(r:complete(hook,nil,true))
        assert(r:waiting_for_parts() and r.deferred_pending==1)
        assert(r:_queue_armor(t))
        assert(r:drain(true,3,r.loading_parts))
        assert(not hair.mesh.enabled[1] and not r:has_work() and not r:waiting_for_parts())
        assert(r:_queue_armor(t) and r:waiting_for_parts())
        assert(r:scene(1) and not r:waiting_for_parts() and not r:has_work())
    end
    print("PASS current armor readiness, coalescing, wake, owner, callback failure, reentry and scene cleanup")
end

for _,detached in ipairs({false,true}) do
    for _,kind in ipairs({"cohort","cancel"}) do
        local f=fixture(detached,nil,nil,kind)
        if kind=="cohort" then assert(f.runtime:retire(f.entry) and f.runtime.manager.held_refs==0)
        else assert(f==true) end
    end
end
print("PASS immediate first-ready owner, promotion, coalescing, retirement before and after acceptance")

do
    for _,detached in ipairs({false,true}) do
        for _,mode in ipairs({"ready","missing","no_head","end_scene","retire","interleaved"}) do
            local f=fixture(detached)
            local r,t=f.runtime,f.runtime.by_entry[f.entry]
            local active=true
            r.native.loading=function()return active end
            r:configure_work_limit(8)
            r.wake=function()end
            local b=r.stats.events
            for id=1,5 do t.creators[-id]=id-1 end
            if mode=="no_head" then t.creators[-1]=nil end
            for i=5,2,-1 do
                t.ready_creators[-i]=true
                assert(r:_queue_armor(t) and r.armor_pending==1)
                assert((not not r:waiting_for_parts())==(mode=="no_head" and i==2))
            end
            if mode=="ready" then
                t.ready_creators[-1]=true
                assert(r:_queue_armor(t) and r.armor_pending==1)
                assert(r:waiting_for_parts() and r.stats.ready_notifications==1)
            end
            if mode=="interleaved" then
                r:_event(t,"ready")
                assert(r:waiting_for_parts())
            end
            if mode=="missing" then active=false end
            if mode=="end_scene" then assert(r:scene(1))
            elseif mode=="retire" then assert(r:retire(f.entry))
            else
                r:begin_work_frame()
                assert(r:drain(true,2,active and r.loading_parts or nil))
                assert(r.stats.events==b+1,mode)
            end
            assert(not r:has_work() and not r:waiting_for_parts(),mode)
        end
    end
    print("PASS staggered armor dispatch, empty helm, face interleave, partial and retire")
end

do
    local total, after, reads, alerts = 0, 0, 0, 0
    for i=1,24 do
        local f=fixture(i%2==1)
        local rt=f.runtime
        local active=true
        rt.native.loading=function()return active end
        rt:configure_work_limit(8)
        rt.wake=function()alerts=alerts+1 end
        local rec=rt.by_entry[f.entry]
        local orig=rt._index_owner
        local ids=0
        rt._index_owner=function(self,r)
            ids=ids+1
            return orig(self,r)
        end
        local sid=next(rt.settings)
        local rid=next(rt.regions)
        local ok=rt:_event(rec,"created")
        assert(ok and rt:waiting_for_parts())
        for n=1,19 do
            local key,kind=sid,"material_setup"
            if not sid or n%3==1 then key,kind=rid,"region_registered" end
            if key then
                assert(rt:_event(rec,kind,key))
                total=total+1
            end
        end
        assert(ids==1, 'Repeated notifications from established components must not reindex the actor')
        reads=reads+ids
        assert(rt.deferred_pending==1)
        assert(rt:drain(true,1,rt.loading_parts))
        assert(not rt:waiting_for_parts() and rt.deferred_pending==0)
        assert(rt:sks_faces()[1]==f.face.transform and rec.active)
        local done=ids
        active=false
        assert(rt:_event(rec,"material_setup",sid))
        assert(not rt:waiting_for_parts() and ids>done)
        after=after+ids
        assert(rt:retire(f.entry))
        assert(rt.deferred_pending==0 and not rt:waiting_for_parts())
    end
    assert(total==456 and reads==24 and after==72 and alerts==24)
    print("PASS queued actor revalidation: 456 mapped notifications, 24 first passes, 24 final checks")
end
-- 只有已有归属的部件通知能合并。新创建器、未知归属和退场仍走原先的完整处理。
do
    for _,exit in ipairs({"keep","retire","scene","late","replace","error","loading_ended","busy","ownership"}) do
        local env=fixture(false)
        local rt=env.runtime
        local rec=rt.by_entry[env.entry]
        local active=true
        local hair=env.part(HAIR,env.face)
        register(env,hair,HAIR)
        assert(not hair.mesh.enabled[1])
        local first=assert(rt:capture("material_setup",hair.setting))
        local second=assert(rt:capture("region_registered",hair.region))
        local reads=0
        local raw=rt._index_owner
        rt._index_owner=function(self,r) reads=reads+1;return raw(self,r) end
        rt.native.loading=function()return active end
        rt:configure_work_limit(8)
        rt.wake=function()end
        assert(rt:complete(first,nil,true))
        assert(reads==1 and rt.deferred_pending==1 and rt:waiting_for_parts())
        local serial=rec.event_serial
        for i=1,32 do
            local token=assert(rt:capture(i%2==0 and "material_setup" or "region_registered",i%2==0 and hair.setting or hair.region))
            assert(rt:complete(token,nil,true))
        end
        assert(reads==1 and rec.event_serial==serial+32 and rt.deferred_pending==1)
        assert(rt:_event(rec,"region_registered","unregistered"))
        assert(reads==2)
        assert(rt:_event(rec,"material_setup",nil) and reads==3)
        assert(rt:_event(rec,"created") and reads==4)
        assert(rt:_event(rec,"creator_step") and reads==5)
        hair.mesh.enabled[1]=true
        if exit=="scene" then
            assert(rt:scene(1))
            assert(rt:complete(second,nil,true))
            assert(not rt:waiting_for_parts() and not rt:has_work() and hair.mesh.enabled[1])
        elseif exit=="retire" then
            assert(rt:retire(env.entry))
            assert(rt:complete(second,nil,true))
            assert(not rt:waiting_for_parts() and not rt:has_work() and hair.mesh.enabled[1])
        elseif exit=="loading_ended" then
            active=false
            assert(rt:complete(second,nil,true))
            assert(reads>5 and not rt:waiting_for_parts() and not hair.mesh.enabled[1])
        elseif exit=="ownership" then
            rt.native.owns_input=function()return false end
            assert(rt:complete(second,nil,true))
            assert(rt:drain(true,1,rt.loading_parts))
            assert(hair.mesh.enabled[1],"Wrote an actor after losing ownership")
        else
            local late
            if exit=="replace" then
                local next_face=env.part(FACE,env.entry.info.object)
                env.creator.fields._Object,env.creator.fields._Mesh=next_face.object,next_face.mesh
                env.root.parts[FACE]=next_face.object
                assert(rt:_event(rec,"created")and reads==6)
                assert(rt:sks_faces()[1]==next_face.object.transform)
            elseif exit=="late" then
                late=env.part(BROWS,env.face)
                local token=assert(rt:capture("hair_root_registered",env.root,late.region))
                env.root.parts[BROWS]=late.object
                assert(rt:complete(token,nil,true))
                assert(rt:complete(second,nil,true))
            elseif exit=="busy" then
                rt.busy=true
                assert(rt:complete(second,nil,true))
                rt.busy=false
                assert(rt.deferred_pending==1)
            elseif exit=="error" then
                rt.native.loading=function()error("temporary scene query failure")end
                assert(rt:complete(second,nil,true))
                assert(reads>5 and not rt:waiting_for_parts())
            end
            rt:begin_work_frame()
            assert(rt:drain(true,1,rt.loading_parts))
            if exit~="replace" then assert(not hair.mesh.enabled[1],exit) end
            if late then assert(not late.mesh.enabled[1])end
            assert(not rt:waiting_for_parts() and rt.deferred_pending==0,exit)
            for _,row in ipairs(rt.errors) do error(exit.." "..row.stage..": "..row.message)end
        end
    end
    print("PASS queued setup notifications, late brows, face replacement, lost ownership, retirement and scene edges")
end
