local prefix = "WildsMakeoverProject."
local Selected = assert(loadfile("src/runtime/UbsSelectedOutfit.lua"))()

local paths = {bone="Art/Native/Nata.fbxskel",rig="Motion/Npc/NpcRig_Test.retargetrig",
    female="BoneSystem/Female.fbxskel",female_rig="UniBonesystem/rig/female.retargetrig"}
local next_id = 100
local function fixture(options)
    options = options or {}
    local depth, sets, seen = 0, 0, nil
    local function object()
        next_id = next_id + 1
        local value = {id=next_id}
        function value:get_address() return self.id end
        return value
    end
    local resource_type
    local function holder(kind, path)
        local value = object()
        value.path, value.kind = path, kind
        function value:add_ref() self.refs=(self.refs or 0)+1 end
        function value:call(method) assert(method=="get_ResourcePath"); return self.path_readback or self.path end
        function value:get_type_definition()
            if kind=="Skeleton" then return resource_type end
            return {get_full_name=function() return "via.motion."..kind.."ResourceHolder" end,get_size=function() return 24 end}
        end
        function value:read_qword(offset) assert(offset==16); return self.path and #self.path+1000 end
        return value
    end
    local root, motion, skeleton, rig, region, layer = object(),object(),object(),object(),object(),object()
    root.components={['via.motion.RetargetRig']=not options.no_rig and rig or nil,['app.CharacterEditRegion']=region,
        ['via.motion.Motion']=motion,['via.motion.CustomSkeleton']=skeleton}
    function root:call(method)
        if method=="get_Valid" then return true end
        if method=="get_Name" then return "NPC201_00_035" end
        if method=="getComponent(System.Type)" or method=="get_Transform" then return nil end
        error(method)
    end
    motion.epoch, motion.ready, motion.count = 1,true,236
    function motion:call(method)
        if method=="get_SkeletonConstructCount" then return self.epoch end
        if method=="get_JointsConstructed" then return self.ready end
        if method=="get_JointCount" then return self.count end
        error(method)
    end
    skeleton.holder, layer.rate = holder("Skeleton",paths.bone),1
    if not options.empty_rig then rig.holder = holder("RetargetRig",paths.rig) end
    rig.solver, rig.leg_count, rig.writes = 0, 0, 0
    function skeleton:call(method,value)
        if method=="get_SkeletonResourceHandle" then return self.holder end
        assert(depth>0,"skeleton write escaped native scope")
        if method=="set_SkeletonResourceHandle" then self.holder=value; sets=sets+1
        elseif method=="applyCustomJoint" then
            motion.ready=false
            if not options.epoch_pending then motion.epoch=motion.epoch+1 end
            motion.count=236
        else error(method) end
    end
    function rig:call(method,value)
        if method=="get_RetargetRigAsset" then return self.holder end
        if method=="get_SkeletonAsset" then return self.skeleton end
        if method=="get_IkCalcType" then return self.solver end
        if method=="get_LegJointCount" then return self.leg_count end
        assert(method=="set_RetargetRigAsset" and depth>0)
        self.writes = self.writes + 1
        if not options.rig_ignored or value.path==paths.female_rig then self.holder=value end
    end
    function layer:call(method,value)
        if method=="get_BlendRate" then return self.rate end
        assert(method=="set_BlendRate" and depth>0)
        if not options.pose_ignored or value==0 then self.rate=value end
    end
    function region:get_field(name) assert(name=="_SequentialPoseBlendLayer"); return layer end
    local chest, face, parts = object(), object(), object()
    chest.name="mh03_054_0002"
    parts.chest=chest
    function chest:call(name) assert(name=="get_Name"); return self.name end
    function parts:call(method,slot)
        assert(method=="getPartsObject")
        if slot==3471977595 then return self.chest end
        if slot==935285574 then return face end
    end
    local actor={go=root,cs=skeleton,rr=not options.no_rig and rig or nil,region=region,root=parts,
        name="NPC101_00_004",nid=7,ngen=1,own_skel=paths.bone,
        own_rig=not options.no_rig and not options.empty_rig and paths.rig or nil,body=true}
    local native={config_names=function() end,part_bones=function() end}
    local rows={[root.id]={address=root.id,id=7,generation=1}}
    native.scan=function()
        seen.scan(rows,native)
        return rows
    end
    local scope={policy=options.policy,native=native,paths=paths,skeleton=skeleton,rig=rig,layer=layer,holder=holder,
        selected_actor=actor,no_rig=options.no_rig,empty_rig=options.empty_rig}
    setmetatable(scope,{__index=_G})
    local tick=assert(load([[
        local function set_feet(a,path)
            a.feet=path
            a.feet_zero=not path and true or nil
        end
        local function clear_bind(a) a.bind=nil end
        local function set_if_needed(kind, component, path)
            assert(kind=="skel")
            component:call("set_SkeletonResourceHandle",holder("Skeleton",path))
        end
        local settings = policy
        local function update_actor(a)
            if settings and settings.NPC==false then return end
            if not a.body or a.applied and a.worn then return end
            if a.test_source then
                a.src={kind=a.test_source.kind,skel=a.test_source.skel,cfg=a.test_source.cfg,t=a.test_source.t}
                set_if_needed("skel",a.cs,a.src.skel)
                set_feet(a,a.src.skel)
                a.native_steps=(a.native_steps or 0)+1
                if not a.await_face then a.worn,a.applied="same-outfit","loaded" end
                return
            end
            if a.test_stock then
                set_if_needed("skel",a.cs,a.test_author_path or a.own_skel)
                a.native_steps=(a.native_steps or 0)+1
                return
            end
            clear_bind(a)
            a.cs:call("set_SkeletonResourceHandle",holder("Skeleton",paths.female))
            if a.rr and not empty_rig then a.rr:call("set_RetargetRigAsset",holder("RetargetRig",paths.female_rig)) end
            a.pose={layer,layer:call("get_BlendRate")}; layer:call("set_BlendRate",0)
            set_feet(a,paths.female); a.bind={}; a.hidden={old_destroyed_mesh=true}
            a.applied="female"; a.worn="female"; a.src={kind="cbs",skel=paths.female}; a.touched=true
        end
        return function(a) native.scan(); update_actor(a) end
    ]],"@UnifiedBonesystem.lua","t",scope))()
    resource_type={get_full_name=function() return "via.motion.SkeletonResourceHolder" end,
        get_size=function() return 24 end,get_parent_type=function()
            return {get_full_name=function() return "via.ResourceHolder" end,get_size=function() return 24 end}
        end}
    local env={sdk={typeof=function(name) return name end,find_type_definition=function() return resource_type end,
        create_resource=function(kind,path)
            assert(depth>0,"resource snapshot escaped native scope")
            return {get_address=function() return #path+1000 end,create_holder_global=function(_,name)
                local short=assert(name:match("^via.motion.(.-)ResourceHolder$"))
                assert(kind=="via.motion."..short.."Resource")
                return holder(short,path)
            end}
        end},re={},debug=debug,ubs_native=native}
    local original_new=Selected.new
    local selected_provider=setmetatable({new=function(...)
        seen=original_new(...); return seen
    end},{__index=Selected})
    -- The production adapter resolves the same actual observer factory.
    local local_scope=setmetatable({require=function(name)
        if name==prefix.."UbsSelectedOutfit" then return selected_provider end
        if name==prefix.."NpcNeckResource" then return {game_path=function(path) return path end} end
        if name==prefix.."VariantPass" then return {new=function() end} end
        if name==prefix.."UbsExpressions" then return {new=function() return {} end} end
        return {}
    end},{__index=_G})
    local api=assert(loadfile("src/runtime/UbsSkeleton.lua","t",local_scope))().new(env)
    api.initialize_skeleton({get_component=function(who,name) assert(who==root); return root.components[name] end})
    local function protected(callback)
        depth=depth+1; local result=table.pack(pcall(callback)); depth=depth-1
        assert(result[1],result[2]); return table.unpack(result,2,result.n)
    end
    protected(function() tick(actor) end)
    motion.count=228
    return {api=api,actor=actor,root=root,motion=motion,skeleton=skeleton,rig=rig,region=region,layer=layer,
        protected=protected,tick=function() protected(function() tick(actor) end) end,
        sets=function() return sets end,object=object,drop=function() rows={} end,env=env,chest=chest,parts=parts}
end

local function capture(f, first_mount)
    return f.protected(function() return f.api.capture_original(f.root,f.motion,f.skeleton,first_mount) end)
end
local function restore(f,source,task)
    return f.protected(function() return f.api.restore_original(f.root,f.motion,f.skeleton,source,task) end)
end

-- Ordinary WMP armor keeps the NPC's motion rig while the shared pipeline
-- replaces only its skeleton with the requested male/female stock resource.
for _, options in ipairs({{}, {no_rig=true}, {no_chest=true}}) do
    local f=fixture(options); local source=assert(capture(f)); local entry={}
    local function prepare()
        return f.protected(function()
            return f.api.prepare_stock(f.root,f.motion,f.skeleton,source,entry,'ch03_008_0012')
        end)
    end
    if options.no_chest then f.actor.body=false end
    local before=f.skeleton.holder.path
    local status,reason=prepare()
    assert(status=='pending' and reason=='waiting_for_native_pose_cleanup')
    assert(f.skeleton.holder.path==before, 'stock motion reset wrote the original male skeleton')
    if not options.no_rig then assert(f.rig.holder.path==paths.rig) end
    assert(f.layer.rate==1 and not f.actor.bind and not f.actor.pose)
    f.actor.feet_zero=nil
    assert(prepare()=='ready')
    f.skeleton.holder.path='WMPSkeleton/WMP_StockHumanFemale.fbxskel'
    f.tick()
    assert(f.skeleton.holder.path=='WMPSkeleton/WMP_StockHumanFemale.fbxskel',
        'UBS replayed the previous source after stock preparation')
    assert(f.actor.applied=='wmp-stock|ch03_008_0012' and f.actor.worn=='ch03_008_0012')
end
for _, options in ipairs({{rig_ignored=true},{pose_ignored=true}}) do
    local f=fixture(options); local source=assert(capture(f)); local entry={}
    local status=f.protected(function()
        return f.api.prepare_stock(f.root,f.motion,f.skeleton,source,entry,'ch03_008_0012')
    end)
    assert(status=='failed', 'ignored stock motion restoration was accepted')
end
local missing_rig=fixture({}); local source=assert(capture(missing_rig)); source.rig=nil
local status,why=missing_rig.protected(function()
    return missing_rig.api.prepare_stock(missing_rig.root,missing_rig.motion,missing_rig.skeleton,source,{},'ch03_008_0012')
end)
assert(status=='failed' and why=='restore_rig_baseline_unavailable')

for _, options in ipairs({{}, {no_rig=true}}) do
    local f=fixture(options)
    local source=assert(capture(f))
    assert(source.path==paths.bone and f.motion.count==228,"author rig was captured as original")
    f.actor.body=false -- Original NPC no longer has a registered hunter chest.
    local task={}
    assert(restore(f,source,task)=="pending")
    assert(f.skeleton.holder.path==paths.bone and f.layer.rate==1)
    if not options.no_rig then assert(f.rig.holder.path==paths.rig) end
    assert(not f.actor.pose and not f.actor.bind and not next(f.actor.hidden))
    local count=f.sets()
    assert(restore(f,source,task)=="pending","old joints were accepted as restored")
    f.motion.ready=true
    assert(restore(f,source,task)=="pending","foot offset cleanup was not awaited")
    f.actor.feet_zero=nil
    assert(restore(f,source,task)=="ready")
    f.tick()
    assert(f.skeleton.holder.path==paths.bone and f.sets()==count,"UBS replayed the female outfit after restore")
end

for _, options in ipairs({{rig_ignored=true},{pose_ignored=true},{epoch_pending=true}}) do
    local f=fixture(options); local source=assert(capture(f)); local task={}; f.actor.body=false
    assert(restore(f,source,task)=="pending"); f.motion.ready=true; f.actor.feet_zero=nil
    local status,reason=restore(f,source,task)
    assert(status~="ready",reason)
end
local stale=fixture({}); local source=assert(capture(stale)); source.skeleton=-1
assert(restore(stale,source,{})=="failed")
for _, path in ipairs({paths.female,"WMPSkeleton/WMP_old.fbxskel","UniBonesystem/lbs/old.fbxskel"}) do
    local f=fixture({}); f.actor.own_skel=path
    assert(capture(f)==nil,"Lua reset's author skeleton became an original baseline")
end
local dropped=fixture({}); local saved=assert(capture(dropped)); dropped.actor.body=false; dropped.drop(); dropped.tick()
local task={}; assert(restore(dropped,saved,task)=="pending"); dropped.motion.ready=true
assert(restore(dropped,saved,task)=="ready","lost UBS roster discarded the retained native baseline")
print("PASS UBS native skeleton/rig/pose inverse, absent chest, delayed construction and stale-source exclusion")

local empty=fixture({empty_rig=true})
local source=assert(capture(empty))
assert(source.rig_empty and source.rig_id==empty.rig.id and not source.rig)
empty.actor.body=false
local task={}
assert(restore(empty,source,task)=="pending")
empty.motion.ready=true
assert(restore(empty,source,task)=="pending","temporary foot state was prematurely counted as restored")
empty.actor.feet_zero=nil
assert(restore(empty,source,task)=="ready")
assert(not empty.rig.holder and empty.rig.writes==0,"an original empty rig must not receive a replacement resource")

empty=fixture({empty_rig=true}); source=assert(capture(empty))
local entry={}
local function prepare_empty()
    return empty.protected(function()
        return empty.api.prepare_stock(empty.root,empty.motion,empty.skeleton,source,entry,"ch03_008_0012")
    end)
end
assert(prepare_empty()=="pending")
empty.actor.feet_zero=nil
assert(prepare_empty()=="ready" and empty.rig.writes==0)

for _, field in ipairs({"holder","skeleton","solver","leg_count"}) do
    empty=fixture({empty_rig=true}); source=assert(capture(empty))
    empty.rig[field]=1
    local original, reason=capture(empty)
    assert(not original and reason=="restore_rig_baseline_unavailable","changed native solver was treated as empty")
    local count=empty.sets()
    local status, why=restore(empty,source,{})
    assert(status=="failed" and why=="native_rig_readback_mismatch")
    assert(empty.sets()==count and empty.rig.writes==0,"a changed rig was touched by the restorer")
end
print("PASS UBS empty native RetargetRig capture, stock preparation, restoration and changed-rig protection")

for _, delay_epoch in ipairs({false,true}) do
    local f=fixture({epoch_pending=delay_epoch})
    local source=assert(capture(f))
    local previous=f.skeleton.holder
    local task={}; f.actor.body=false
    assert(restore(f,source,task)=="pending")
    f.skeleton.holder=previous
    f.motion.ready=delay_epoch -- Either the epoch or the joints must still be pending.
    local sets=f.sets()
    local status,reason=restore(f,source,task)
    assert(status=="pending" and reason=="waiting_for_native_joint_construction")
    f.motion.ready=true
    f.motion.epoch=task.backend_restore_epoch+1
    f.actor.feet_zero=nil
    status,reason=restore(f,source,task)
    assert(status=="failed" and reason=="native_bone_readback_mismatch","a changed resource must fail after construction")
    f.skeleton.holder=source.bone.holder
    f.skeleton.holder.path_readback="stale resource path"
    assert(restore(f,source,task)=="ready","the retained native resource identity proves the current binding")
    assert(f.sets()==sets,"restore readback must never replay a write")
end
print("PASS UBS restore waits for construction and verifies the retained native resource without replay")

do
    local art="Art/Model/Character/ch04/2/07/90/00/ch04_207_9000.fbxskel"
    local private="WMPSkeleton/WMP_SmallHeel12_75030eb74cd77384_e9b29d71aa9807ba.fbxskel"
    for _, options in ipairs({{empty_rig=true},{no_rig=true},{}}) do
        local f=fixture(options)
        assert(capture(f,true).path==paths.bone,"the authoritative UBS baseline must win")
        f.actor.body=false
        f.drop(); f.tick() -- WMP is ready on the new root before UBS observes that actor.
        f.skeleton.holder.path=art
        if not options.empty_rig and not options.no_rig then f.rig.holder.path=paths.rig end
        assert(capture(f)==nil,"a stock recovery cannot invent a missing pre-write record")
        local saved=assert(capture(f,true))
        assert(saved.path==art and (options.no_rig or saved.rig_empty or saved.rig.path==paths.rig))
        if options.empty_rig then
            f.rig.solver=3
            assert(capture(f,true)==nil,"occupied solver was guessed to be empty")
            f.rig.solver=0
        end
        for _, candidate in ipairs({private,paths.female,"OtherMod/Rig.fbxskel"}) do
            f.skeleton.holder.path=candidate
            assert(capture(f,true)==nil,"a derived or third-party donor became the original")
        end
        f.skeleton.holder.path=art
        f.root.components['via.motion.Motion']=f.object()
        assert(capture(f,true)==nil,"a replaced native component became the original")
        f.root.components['via.motion.Motion']=f.motion
        f.skeleton.holder.path=private
        local task={}
        assert(restore(f,saved,task)=="pending"); f.motion.ready=true
        assert(restore(f,saved,task)=="ready" and f.skeleton.holder.path==art,
            "the pre-write snapshot must survive a later author registration with only the WMP path")
    end
end
print("PASS UBS late registration on a new NPC root uses only a verified first-mount native snapshot")

local f=fixture({empty_rig=true})
local stock_body, derived="ch03_054_0002","WMPSkeleton/WMP_AdultSole9_Test.fbxskel"
local entry, owned={},true
f.env.WildsMakeoverProject={owns_npc_outfit=function(root,body) return owned and root==f.root and body==stock_body end}
f.api.owns_wyverian_rig=function(root) return root==f.root,entry.ubs_private_skeleton end
local function mount_stock()
    f.protected(function()
        assert(f.api.apply_outfit(f.skeleton,{FbxPath=derived},paths.bone,true))
    end)
    f.api.record_wyverian_skeleton(entry,f.chest.name,paths.bone,derived,stock_body,f.chest)
    f.actor.test_stock, f.actor.applied, f.actor.face_addr = true, nil, 1
end
f.chest.name="ch03_RRBunny_0002"
mount_stock()
local before=f.sets()
f.tick()
assert(f.sets()==before and f.skeleton.holder.path==derived and f.actor.native_steps==1)
assert(f.actor.face_addr==nil,"authored stale face watch survived the confirmed stock transition")
mount_stock(); f.actor.test_author_path=paths.female
f.tick()
assert(f.skeleton.holder.path==paths.female and f.actor.native_steps==2,"a real author profile must keep its own setter")
f.actor.test_author_path=nil
mount_stock(); f.parts.chest=f.object()
f.parts.chest.name=f.chest.name
f.tick()
assert(f.skeleton.holder.path==paths.bone,"another native chest must not inherit the WMP stock override")
f.parts.chest, owned=f.chest,false
mount_stock()
f.tick()
assert(f.skeleton.holder.path==paths.bone,"a released WMP owner must return control to UBS")
print("PASS UBS own fallback preserves only the current verified WMP stock rig and keeps author updates")

do
    local cfg={NPC=true,Enabled=true}
    local f=fixture({policy=cfg})
    assert(f.api.npc_bones_enabled())
    cfg.NPC=false
    assert(not f.api.npc_bones_enabled())
    cfg.NPC=true; cfg.Enabled=false
    assert(not f.api.npc_bones_enabled())
    cfg.Enabled=true; cfg.Multiplayer=false
    assert(f.api.npc_bones_enabled())
    cfg.NPC=nil
    assert(f.api.npc_bones_enabled() and fixture({}).api.npc_bones_enabled())
end
print("PASS only explicit author NPC or global disable pauses NPC skeleton work")

-- 旧套装在 UBS 留下脸对象地址。新套装没有隐藏配置，不能继承这项旧监视。
do
    local function replay(scoped,same,cfg)
        local f=fixture()
        local body="ch03_074_0002"
        f.chest.name=body
        assert(f.api.dependency_issue()==nil)
        f.env.WildsMakeoverProject={owns_npc_outfit=function(root,name)
            return scoped and root==f.root and name==body end}
        f.actor.test_source={kind="lbs",skel="UniBonesystem/lbs/Example_f.fbxskel",
            cfg=cfg and "Own" or nil,t=cfg and {BindFace=true} or nil}
        local key=f.parts:call("getPartsObject",935285574):get_address()
        f.actor.face_addr=same and key or -1
        f.actor.applied=nil
        for i=1,30 do
            f.tick()
            if f.actor.face_addr and f.actor.face_addr~=key then f.actor.applied=nil end
        end
        return f,key
    end
    local shown=assert(replay(true,false,false))
    assert(shown.actor.native_steps==1 and not shown.actor.face_addr,"previous face kept resetting the whole outfit")
    assert(shown.api.outfit_profile(shown.root,shown.chest).FbxPath==shown.actor.src.skel)
    local current,id=replay(true,true,false)
    assert(current.actor.face_addr==id and current.actor.native_steps==1)
    assert(replay(false,false,false).actor.face_addr==-1)
    assert(replay(true,false,true).actor.face_addr==-1)
    print("PASS UBS face lifetime, native preset with no hiding, live address, other owners and authored hiding")
end
