-- Exercise source changes with complete skeleton bytes and the real derivation/cache.
local Legs = assert(loadfile('src/runtime/NpcAdultLegResource.lua'))()
local Resource = assert(loadfile('src/runtime/NpcNeckResource.lua'))().with_private_mount(true)
local Cache = assert(loadfile('src/runtime/NpcNeckCache.lua'))()
local stream = assert(io.open('assets/stock_rigs/WMP_StockHumanFemale.fbxskel.7', 'rb'))
local base = stream:read('a'); stream:close()
local count = string.unpack('<I4', base, 33)
local function row(name)
    local encoded = name:gsub('.', '%0\0') .. '\0\0'
    local pointer = assert(base:find(encoded, 48 + count * 72 + 1, true)) - 1
    for i = 0, count - 1 do
        local at = 49 + i * 64
        if string.unpack('<I8', base, at) == pointer then return at end
    end
    error('missing joint ' .. name)
end
local function float(data, at, value)
    return data:sub(1, at - 1) .. string.pack('<f', value) .. data:sub(at + 4)
end
local function source(offset, bent)
    local data = float(base, row('Hip') + 32, offset)
    for _, side in ipairs({'L_', 'R_'}) do
        data = float(data, row(side .. 'Knee') + 40, bent and 0.04 or 0)
        data = float(data, row(side .. 'Shin') + 40, 0)
        data = float(data, row(side .. 'Foot') + 40, 0)
    end
    return data
end
local sources = {['004'] = source(0, true), ['035'] = source(0.01, true),
    ['034'] = source(0.02, true), ['066'] = source(0.03, true), ordinary = source(0.04, false)}
local reference = {{demand = -0.5}, {demand = -0.5}}
local function fixture()
    local files, writes, metrics = {}, 0, {}
    for name, data in pairs(sources) do files[Resource.source_path(name)] = data end
    local select = Legs.new(Resource, Cache, {read = function(path) return files[path] end,
        write_new = function(path, data)
            assert(files[path] == nil)
            writes = writes + 1; files[path] = data; return true
        end}, metrics)
    local function choose(name, current, reach)
        local data = {FbxPath = name, FixBone = true, HideFace = true}
        local selected = select(data, current, function() return true end,
            reach and function() return reference end or nil)
        assert(data.FbxPath == name and data.FixBone == true, 'author config was mutated')
        assert(selected.HideFace == true)
        return selected
    end
    return select, choose, files, function() return writes end
end
local select, choose, files, writes = fixture()
local current = 'Art/Native/Npc.fbxskel'
for _, name in ipairs({'035', '004', '034', '004', '066', '004', '035'}) do
    local chosen = choose(name, current)
    local expected = assert(Legs.derive(sources[name]))
    assert(chosen.FbxPath ~= name and files[Resource.source_path(chosen.FbxPath)] == expected,
        'outfit ' .. name .. ' retained the previous outfit skeleton')
    assert(chosen.FixBone == true, 'source change suppressed bone construction')
    current = Resource.game_path(chosen.FbxPath, true)
    local before = writes()
    local same = select({FbxPath = name, FixBone = true}, current,
        function() error('same-source retention rechecked native eligibility') end)
    assert(same.FbxPath == chosen.FbxPath and same.FixBone == false and writes() == before,
        'same-source reload must retain the verified resource')
end
assert(writes() == 4, 'returning to a source rewrote its generated skeleton')
local ordinary = choose('ordinary', current)
assert(ordinary.FbxPath == 'ordinary' and ordinary.FixBone == true,
    'an outfit needing no derivation inherited an unrelated private skeleton')
local missing = choose('missing', current)
assert(missing.FbxPath == 'missing' and missing.FixBone == true,
    'a missing source was disguised as a successful stale skeleton')
local disabled = {FbxPath = '004', FixBone = false}
assert(select(disabled, current, function() error('disabled bone was inspected') end) == disabled)

local _, reach, reach_files = fixture()
current = 'Art/Native/Npc.fbxskel'
for _, name in ipairs({'004', '035', '004'}) do
    local chosen = reach(name, current, true)
    local expected = assert(Legs.derive_reach(sources[name], reference))
    assert(reach_files[Resource.source_path(chosen.FbxPath)] == expected,
        'reach correction retained another source or lost its original reference')
    assert(chosen.FixBone == true)
    current = Resource.game_path(chosen.FbxPath, true)
end
print('PASS adult leg reload: bidirectional sources, verified retention, memo reuse, reach and unmodified inputs')

local Wyverian = assert(loadfile("src/runtime/NpcWyverianLegs.lua"))()
local Placement = assert(loadfile("src/runtime/NpcAdultSolePlacement.lua"))()
local fixed = "WildsMakeoverProject/Constraints/WMPAdultSupport"
local temporary = "WMPSkeleton/Constraints/WMPAdultSupport"
local file = assert(io.open("assets/adult_support/WMPAdultSupportPlace.jcns.102", "rb"))
local template = file:read("a")
file:close()
local curves = {["$natives/STM/" .. fixed .. "Place48.jcns.102"] = template}
local writes = 0
local prepare = Placement.new({
    read = function(path) return curves[path] end,
    write_new = function(path, bytes)
        assert(path:find("$natives/STM/" .. temporary, 1, true) == 1)
        assert(curves[path] == nil and #bytes == 816)
        writes = writes + 1
        curves[path] = bytes
        return true
    end,
}, Resource)
for _, lift in ipairs({0.075, 0, -0.0352}) do
    local plan = assert(prepare(lift))
    assert(prepare(lift) == plan and math.abs(plan.metres - lift) < 1e-7)
    local path = ("$natives/STM/" .. temporary .. "Geometry%08x.jcns.102"):format(plan.token)
    assert(curves[path] == template:sub(1, 0x254) .. string.pack("<f", lift * 100):rep(3) .. template:sub(0x261))
end
assert(writes == 3)
local function support_fixture(height, measured, shifts, fault)
    local layers = {}
    local root, transform, ik, constraints = {id=1}, {id=2}, {id=3}, {id=4}
    local function vector(x,y,z) return {x=x,y=y,z=z} end
    local zero = vector(0,0,0)
    transform.Scale, ik.GameObject, ik.EnableGroundAdjust = vector(height,height,height), root, true
    ik.FootPositionCtrl, ik.LeftFootPos, ik.RightFootPos = 0, zero, zero
    local expected_lift = measured
    local suffix = measured and prepare(measured).suffix or "place48.jcns"
    local function layer(id, name, timing)
        local prefix = measured and id == 6 and temporary or fixed
        return {id=id, JointConstraintsAsset={ResourcePath=prefix .. name},
            Pause=false, BlendRate=1, EnabledOverrideUpdateTiming=true, OverrideUpdateTiming=timing}
    end
    local function read(obj, name, index)
        if not obj then return end
        if name == "getLayerCount" then return #layers end
        if name == "getLayer(System.Int32)" then return layers[index+1] end
        return obj[name:match("^get_(.+)$")]
    end
    local function call(obj, name, value)
        if name == fault and obj == ik then return false end
        if name == "setLayerCount(System.Int32)" then
            for i=#layers,value+1,-1 do layers[i]=nil end
        else
            obj[name:match("^set_([%w_]+)")] = value
        end
        return true
    end
    local support = Wyverian.new_support({
        vector=vector, address=function(obj) return obj and obj.id end,
        component=function(owner,name)
            assert(owner == root)
            return name == "via.motion.IkLeg2" and ik or constraints
        end,
        call=call, prepare_placement=prepare,
        load=function()
            return function(_, _, _, count, token, adaptive)
                assert(count == 0 and token == (expected_lift and prepare(expected_lift).token or 48) and adaptive == (measured and 1 or 0))
                layers[1] = layer(5,"reset.jcns",0)
                layers[2] = layer(6,suffix,1)
                return 0
            end
        end,
    })
    local status, lift, timing, placement = support(root,transform,ik,read,measured,shifts)
    if fault then
        assert(status=="post_solve" and not placement and timing=="after_late_update")
        assert(ik.FootPositionCtrl==0 and ik.LeftFootPos.z==0 and ik.RightFootPos.z==0)
        assert(ik.LeftFootPos.y==0 and ik.RightFootPos.y==0 and layers[2].OverrideUpdateTiming==1)
        return
    end
    assert(status == "post_solve" and placement and timing == "before_late_update_with_targets")
    assert(math.abs(lift - (measured and 0.075 or 0.048)*height) < 1e-7)
    assert(placement.current(root), "new verified placement could not be read back")
    -- 换装可更换资源内容但保持相同的层对象。路径、启用状态和目标必须每次复查。
    for index,layer in ipairs(layers) do
        local asset = layer.JointConstraintsAsset
        local path = asset.ResourcePath
        for i=1,80 do
            local alias = i%2==0 and "@"..path:upper():gsub("/", "\\")..".102" or path
            layer.JointConstraintsAsset = {ResourcePath=alias}
            assert(placement.current(root))
            layer.JointConstraintsAsset.ResourcePath = path..".other"
            assert(not placement.current(root))
            layer.JointConstraintsAsset = nil
            assert(not placement.current(root))
            layer.JointConstraintsAsset = asset
            assert(placement.current(root))
            for name,value in pairs({Pause=true,BlendRate=0.5,EnabledOverrideUpdateTiming=false,OverrideUpdateTiming=1}) do
                local old=layer[name]
                layer[name]=value
                assert(not placement.current(root))
                layer[name]=old
            end
            assert(placement.current(root))
        end
    end
    if shifts then
        assert(ik.FootPositionCtrl==1 and placement.forward and ik.LeftFootPos.z~=ik.RightFootPos.z)
        assert(math.abs(ik.LeftFootPos.z-shifts.L*height)<1e-6 and math.abs(ik.RightFootPos.z-shifts.R*height)<1e-6)
        assert(math.abs(ik.LeftFootPos.y-lift)<1e-6 and math.abs(ik.RightFootPos.y-lift)<1e-6)
        local _,_,_,again=support(root,transform,ik,read,measured,shifts)
        assert(again and again.current(root) and #layers==2)
        assert(again.forward(root,false) and ik.FootPositionCtrl==2 and ik.LeftFootPos.z==0)
        assert(math.abs(ik.RightFootPos.y-lift)<1e-6 and again.current(root))
        assert(again.forward(root,true) and ik.FootPositionCtrl==1 and again.current(root))
        local function update(new_lift, scale, prior)
            if scale then transform.Scale=vector(scale,scale,scale) end
            expected_lift = new_lift
            suffix = prepare(new_lift).suffix
            return support(root,transform,ik,read,new_lift,{L=shifts.L,R=shifts.R},prior or again)
        end
        return root, again, layers, ik, update
    end
    local actual = layers[2].JointConstraintsAsset.ResourcePath
    layers[2].JointConstraintsAsset.ResourcePath = (measured and fixed or temporary) .. suffix
    assert(not placement.current(root), "wrong asset owner was accepted")
    layers[2].JointConstraintsAsset.ResourcePath = actual
    transform.Scale.y = height + 0.001
    assert(not placement.current(root), "stale scale was accepted")
    assert(placement.restore(root) and ik.FootPositionCtrl == 0 and ik.LeftFootPos.y == 0)
    return root, placement, layers
end

do
    local shifts={L=0.04,R=0.072}
    local root,bound,layers,ik,update=support_fixture(1,0.075,shifts)
    for _, lift in ipairs({0.075,0,-0.03}) do
        for _, scale in ipairs({1.25,0.65,1.714,1,1.25}) do
            local _,_,_,next_binding=update(lift,scale,bound)
            assert(next_binding and next_binding.current(root) and #layers==2)
            assert(math.abs(ik.LeftFootPos.z-shifts.L*scale)<1e-6)
            assert(math.abs(ik.RightFootPos.z-shifts.R*scale)<1e-6)
            assert(math.abs(ik.RightFootPos.y-lift*scale)<1e-6)
            bound=next_binding
        end
    end
    assert(bound.forward(root,false))
    local _,_,_,muted=update(-0.03,0.8,bound)
    assert(muted==bound and ik.RightFootPos.z==0)
    assert(muted.forward(root,true) and math.abs(ik.RightFootPos.z-shifts.R*0.8)<1e-6)
    ik.RightFootPos.z=0.03125
    assert(not bound.current(root,true) and ik.RightFootPos.z==0.03125,"foreign foot pose was overwritten")
end
for _, height in ipairs({0.6,1,1.2,2.6}) do
    local shifts={L=0.044,R=0.057}
    local root, bound, layers, ik, update=support_fixture(height,0.075,shifts)
    local _,_,_,retained=update(0.075)
    assert(retained==bound and #layers==2)
    local result, lift, _, fresh=update(-0.0352)
    assert(result=="post_solve" and fresh~=bound and fresh.current(root) and #layers==2)
    assert(math.abs(lift+0.0352*height)<1e-6 and math.abs(ik.RightFootPos.z-height*shifts.R)<1e-6)
    assert(not bound.current(root),"superseded ownership survived")
    bound=fresh
    assert(bound.release(root) and ik.FootPositionCtrl==0 and #layers==0 and ik.RightFootPos.z==0)
    root,bound,layers,ik=support_fixture(height,0.075,shifts)
    ik.RightFootPos={x=0,y=0.13,z=-0.015}
    assert(not bound.current(root) and bound.release(root) and ik.RightFootPos.z==-0.015,
        "do not erase another controller's targets")
    for _,name in ipairs({"set_LeftFootPos","set_RightFootPos","set_FootPositionCtrl"}) do
        support_fixture(height,0.075,shifts,name)
    end
end
print("PASS local foot targets, corrected late contact, scaling, toggles, reuse and current owner")
for _, setting in ipairs({{height=1},{height=3.8,measured=0.075}}) do
    local root, placement, layers = support_fixture(setting.height,setting.measured)
    assert(placement.release(root) and #layers == 0, "private support pair survived retirement")
    root, placement, layers = support_fixture(setting.height,setting.measured)
    layers[3] = {id=7}
    assert(placement.release(root) and #layers == 3 and layers[3].id == 7)
    assert(layers[1].Pause and layers[2].Pause, "an old pair below a foreign layer was left active")
end
print("PASS measured and legacy adult sole readback and ownership-limited support retirement")

local Reload = assert(loadfile("src/runtime/NpcReloadRepair.lua"))()
local family = {profile="RYUJIN_SML",ik_asset="Small.ikleg2"}
local candidate, motion = {obj={}}, {get_JointsConstructed=true,get_SkeletonConstructCount=7}
local plan_state = {signature="owned",resource_path="WMPSkeleton/Previous.fbxskel",motion=motion}
local joints = {}
for _, side in ipairs({"L_","R_"}) do
    local parent
    for _, bone in ipairs({"Thigh","Knee","Shin","Foot","Instep","Toe"}) do
        local name = side .. bone
        joints[name] = {get_Valid=true,get_Parent=parent,get_Name=name}
        parent = joints[name]
    end
end
joints.COG, joints.Ground_Angle = {get_Valid=true}, {get_Valid=true}
local repair = Reload.new({
    classify=function() return family end, owner_valid=function() return true end,
    owns_previous_bone=function(_,_,entry) return entry.new_input end,
    path=function(data) return data.FbxPath end, normalized=string.lower,
    current_name=function() return "Previous" end,
    select_neck=function() return nil,"previous_resource_does_not_match_new_donor" end,
    transform=function(root) return root end, joint=function(_,name) return joints[name] end,
    read=function(obj,name) return obj and obj[name] end,
})
local new_outfit={FbxPath="BoneSystem/NewOutfit.fbxskel",FixBone=true}
assert(not repair(candidate,plan_state,{},new_outfit))
for _, profile in ipairs({"RYUJIN_SML","RYUJIN_NML"}) do
    family.profile=profile
    local resumed=assert(repair(candidate,plan_state,{new_input=true},new_outfit))
    assert(resumed.root_data.FixBone and resumed.repair_data.FixBone and not resumed.private_resource)
    local substitute={FbxPath="WMPSkeleton/NewOutfit.fbxskel",FixBone=true}
    local selected = Reload.choose(new_outfit,resumed,function(data, existing)
        assert(data==new_outfit and existing)
        return substitute
    end)
    assert(selected==substitute, "previous slot was reused in place of the new donor")
end
print("PASS small and adult live reload topology handoff to a different outfit")

do
    family.profile = "RYUJIN_SML"
    local resumed = assert(repair(candidate, plan_state, {new_input=true}, new_outfit))
    local same_root = {FbxPath="WMPSkeleton/Previous.fbxskel",FixBone=false}
    local new_parts = {FbxPath=same_root.FbxPath,FixBone=true}
    local root, helpers = Reload.choose(new_outfit,resumed,function() return same_root,new_parts end)
    assert(root == same_root and root.FixBone == false and helpers == new_parts and helpers.FixBone,
        "sharing an already-mounted skeleton must not cancel the new equipment's render mappings")
end

local Linked = assert(loadfile("src/runtime/NpcSmallLinkedRuntime.lua"))()
local resets, metrics = 0, {}
local linked = Linked.new(function() return function() return "applied" end, function() resets=resets+1 end end,
    function(entry) return entry.current end, metrics)
for _, setting in ipairs({{true,true,1},{true,false,1},{false,true,1}}) do
    local entry = {current=true}
    assert(linked.register(entry))
    linked.update(false,0)
    entry.current=setting[1]
    entry.retire_small_linked(setting[2])
    assert(resets==setting[3] and not linked.has_active())
end
print("PASS small Wyverian pose retirement resets only the live owner on explicit reload")

local Heel = assert(loadfile("src/runtime/NpcSmallHeelResource.lua"))()
for _, is_adult in ipairs({false,true}) do
    local names = {"WMP_StockHumanFemale","Mizuki_MK_MODS","RealOutfit"}
    local files, writes = {}, 0
    for i, name in ipairs(names) do files[Resource.source_path(name)] = source(i/100,true) end
    local select, retain = Heel.new({
        read=function(path) return files[path] end,
        write_new=function(path,bytes)
            assert(files[path]==nil,"should reuse existing resource bytes")
            files[path],writes=bytes,writes+1
            return true
        end,
    }, Resource, is_adult, nil, not is_adult)
    local previous = "Art/Native/Npc.fbxskel"
    for _, index in ipairs({1,2,3,2,1}) do
        local donor = {FbxPath=names[index],FixBone=true,HideFace=index==2}
        local chosen, outcome = retain(donor,previous)
        assert(chosen==donor and chosen.FixBone, tostring(outcome) .. ": previous donor was carried over")
        local derived = select(chosen,donor.FbxPath,previous)
        assert(derived~=donor and derived.FixBone and derived.HideFace==donor.HideFace)
        local path = Resource.game_path(derived.FbxPath,true)
        local _, source_key = Heel.current_name(path,is_adult)
        assert(source_key==Resource.key(files[Resource.source_path(donor.FbxPath)]),
            "derived skeleton must encode the actual selected donor's FNV key")
        local before = writes
        local same, reason = retain(donor,path)
        assert(reason=="private_resource_retained" and same.FbxPath==derived.FbxPath and same.FixBone==false)
        assert(writes==before,"same-donor retention should not derive a new resource")
        previous=path
    end
    local donor={FbxPath=names[1],FixBone=true}
    local derived = assert(Heel.current_name(previous,is_adult))
    files[Resource.source_path(derived)] = "corrupt"
    -- Use a fresh reader to model newly opened corrupted files before certification.
    local _, verify=Heel.new({read=function(path) return files[path] end},Resource,is_adult)
    local fresh, reason=verify(donor,previous)
    assert(fresh==donor and fresh.FixBone and reason=="private_resource_unconfirmed",
        "unconfirmed derived bytes may not override the current donor")
end
print("PASS stock, authored and realistic donors rotate independently for both Wyverian sizes")

do
    local hip={name="Hip"}
    local left={name="L_Thigh",position={x=.1,y=-.12,z=0},parent=hip}
    local right={name="R_Thigh",position={x=-.1,y=-.12,z=0},parent=hip}
    local rows={left,right,{name="L_Foot_HJ_00"},{name="R_Foot_HJ_00"}}
    local function read(object, method, at)
        if not object then return end
        if method=="get_Joints" then return rows end
        if method=="get_Length" then return #rows end
        if method=="get_Item" then return rows[at+1] end
        if method=="get_Name" then return object.name end
        if method=="get_Parent" then return object.parent end
        if method=="get_BaseLocalPosition" then return object.position end
    end
    local native=assert(Heel.capture_native_basis({},read))
    assert(native.sockets.L.x==.1 and native.sockets.R.x==-.1)
    assert(native.names.L_Foot_HJ_00 and not native.names.L_Instep)
    local files = {[Resource.source_path("source")]=base,[Resource.source_path("other")]=source(.01,true)}
    local resolve=Heel.new({
        read=function(path) return files[path] end,
        write_new=function(path,data) files[path]=data; return true end,
    },Resource,false,nil,true)
    local function lookup(name) return native.names[name] == true end
    local key="Art/Native/Small.fbxskel"
    local data={FbxPath="source",FixBone=true}
    local without=resolve(data,data.FbxPath,key)
    local with=resolve(data,data.FbxPath,key,lookup)
    local reversed=resolve(data,data.FbxPath,key,lookup)
    assert(without.FbxPath:match("^WMP_SmallHeel9_") and with.FbxPath:match("^WMP_SmallHeel1[12]_"),
        "an earlier fallback masked the newly verified native foot helpers")
    assert(reversed.FbxPath==with.FbxPath)
    local alternate=resolve({FbxPath="other",FixBone=true},"other",key,lookup)
    assert(alternate.FbxPath~=with.FbxPath and alternate.FbxPath:match("^WMP_SmallHeel1[12]_"))
end
print("PASS small Wyverian native topology and sockets survive donor changes and supersede a topology-free cache")


do
    local root, rig = {id=1}, {id=2}
    local direct, release_result, releases = true, 0, 0
    local env = {
        address=function(obj) return obj and obj.id end,
        component=function(obj,kind) assert(obj==root and kind=="via.motion.RetargetRig"); return rig end,
        with_backend_rig=function(_,use) return use(17) end,
        load=function(export)
            if export=="wmp_resource_wyverian_legs" then
                return function(_,owner,component,sex,prior)
                    assert(owner==1 and component==2 and sex==1)
                    return (prior==17 or direct) and 0 or 40
                end
            end
            assert(export=="wmp_resource_wyverian_legs_release")
            return function(_,owner,component,sex,prior)
                assert(owner==1 and component==2 and sex==1 and prior==0)
                releases=releases+1
                return release_result
            end
        end,
    }
    local apply, release = Wyverian.new(env), Wyverian.new_release(env)
    local status, identity, native_empty = apply(root,1,"author")
    assert(status=="applied" and identity==2 and native_empty)
    direct=false
    status, identity, native_empty = apply(root,1,"author")
    assert(status=="applied" and identity==2 and not native_empty,
        "authored rig handoff must not grant an empty original rig receipt")
    assert(release(root,3,1)=="ready" and releases==0,"a new component cannot inherit the previous release")
    release_result=2
    assert(release(root,2,1)=="pending" and releases==1)
    release_result=40
    status, identity = release(root,2,1)
    assert(status=="failed" and identity=="native_rig_resource_changed" and releases==2)
    release_result=0
    assert(release(root,2,1)=="ready" and releases==3)
end
print("PASS only successful native-empty retarget applies may author a verified release receipt")

-- 投影按实际脚链计算。分别变动一侧，另一侧必须保持原结果。
do
    local heel = assert(loadfile('src/runtime/NpcSmallHeelResource.lua'))()
    local raw, support = heel.derive(base, true, false, true)
    assert(raw and support)
    local files, reads = {}, 0
    local project = heel.forward_for_resource({read=function(path)
        reads=reads+1
        return files[path]
    end}, Resource)
    local function register(data)
        local name = "WMP_AdultSole7_" .. Resource.key(base) .. "_" .. Resource.key(data)
        files[Resource.source_path(name)]=data
        return Resource.game_path(name,true), Resource.source_path(name)
    end
    local path = register(raw)
    local ref = assert(project(path))
    assert(project(path)==ref and reads==1)
    local function anchor(leg, delta)
        local encoded = (leg..'_Toe'):gsub('.', '%0\0') .. '\0\0'
        local n=string.unpack('<I4',raw,33)
        local ptr=assert(raw:find(encoded,48+n*72+1,true))-1
        for i=0,n-1 do
            local at=49+i*64
            if string.unpack('<I8',raw,at)==ptr then
                local pos = at+40
                return float(raw,pos,string.unpack('<f',raw,pos)+delta)
            end
        end
        error('toe unavailable')
    end
    for _, side in ipairs({'L','R'}) do
        local other = side=='L' and 'R' or 'L'
        for _, distance in ipairs({-.07, .02, .13}) do
            local projected = assert(project(register(anchor(side,distance))))
            assert(math.abs(projected[side]-ref[side])>.5*math.abs(distance))
            assert(projected[other]==ref[other])
        end
    end
    assert(not project(register(base)), "source without support accepted")
    local stale, key = register(anchor("R",.025))
    files[key] = raw
    assert(not project(stale), "wrong resource reused")
end
print("PASS adult ankle projection follows both authored foot chains independently")
