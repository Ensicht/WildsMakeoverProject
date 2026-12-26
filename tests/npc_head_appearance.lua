do
-- Lua 5.4。只给伪控制器的表写入两个测试值，关闭的文件句柄只用作 userdata。
local base = "src/runtime/"
local module = assert(loadfile(base.."NpcHeadMotionBasis.lua"))()
local function run(use_class, userdata)
    local values, lookups, class_calls,log={},0,0,{}
    local api, definition, field, nullable, flag, value, mode, enum, method = {},{},{},{},{},{},{},{},{}
    function api.find_type_definition(name)
        assert(name=="app.mcHumanHeadControl")
        return definition
    end
    function definition:get_method(name) assert(name=="updateMain()"); return method end
    function definition:get_field(name) assert(name=="_OverwriteMotionBasisMode");return field end
    function field:get_type()return nullable end
    function field:get_declaring_type()return definition end
    function field:is_static()return false end
    function field:get_offset_from_base()return 35 end
    function nullable:get_field(name)return name=="_HasValue" and flag or name=="_Value" and value end
    function nullable:get_full_name()return "System.Nullable`1<app.mcHumanHeadControl.MOTION_BASIS>" end
    function nullable:get_valuetype_size()return 3 end
    function flag:get_type()return {get_full_name=function()return "System.Boolean"end}end
    function flag:get_offset_from_fieldptr()return 0 end
    function value:get_type()return enum end
    function value:get_offset_from_fieldptr()return 2 end
    function enum:get_field(name)
        if name=="CHEST_DIRECT" then return {get_data=function()return 7 end} end
        assert(name=="value__")
        return {get_type=function()return {get_full_name=function()return "System.Byte"end}end}
    end
    local function get(o,p)
        assert(values[o] and (p==35 or p==37))
        log[#log+1]="r"..p.."="..values[o][p]
        return values[o][p]
    end
    local function set(o,p,x)
        assert(values[o] and (p==35 or p==37))
        log[#log+1]="w"..p.."="..x
        values[o][p]=x
    end
    local vt={get_type_definition=function()return definition end,
        get_object_size=function()return 71 end,get_address=function(o)return values[o].id end}
    local function unit(id)
        local o={}
        if userdata then
            o=assert(io.open(base.."NpcHeadMotionBasis.lua","rb"))
            o:close()
        end
        debug.setmetatable(o,{__index=function(_,k)
            if k=="read_byte" then lookups=lookups+1;return get end
            if k=="write_byte" then lookups=lookups+1;return set end
            return vt[k]
        end})
        values[o]={[35]=0,[37]=19,id=id}
        return o
    end
    local class={read_byte=function(...)class_calls=class_calls+1;return get(...)end,
        write_byte=function(...)class_calls=class_calls+1;return set(...)end}
    local first,second=unit(901),unit(902)
    local start,finish
    function api.hook(m,a,b)assert(m==method and not start);start,finish=a,b end
    function api.is_managed_object(o)return values[o]~=nil end
    api.to_int64=function(id)return id end
    local scope={}
    local state={get_hook_storage=function()return assert(scope[#scope])end}
    local function enter(id)
        scope[#scope+1]={}
        start({false,id})
    end
    local function leave()
        assert(finish(26)==26)
        assert(next(scope[#scope])==nil)
        scope[#scope]=nil
    end
    local generation=12
    local metric={active=0,submitted=0,consumed=0}
    local bind=module.new(api,state,metric,function()return generation end,use_class and class or nil)
    local function register(obj)
        return assert(bind(function()return obj end,generation,function()return true end,obj))
    end
    local a,b=register(first),register(second)
    assert(metric.active==2 and register(first)==a)
    for i=1,600 do
        local q,r=values[first],values[second]
        q[35],q[37]=0,19
        enter(901)
        assert(q[35]==1 and q[37]==7)
        enter(902)
        assert(r[35]==1 and r[37]==7)
        enter(901);leave()
        enter(500);leave()
        assert(q[35]==1 and q[37]==7)
        leave()
        assert(r[35]==0 and r[37]==19)
        if i%3==0 then q[35]=0 elseif i%3==1 then q[37]=63 end
        leave()
        if i%3==0 then assert(q[35]==0 and q[37]==7)
        elseif i%3==1 then assert(q[35]==1 and q[37]==63)
        else assert(q[35]==0 and q[37]==19)end
    end
    -- 当前调用尚未返回时，另一轮登记交回同一地址的新包装。
    local replacement=unit(901)
    local function bind_again(object)
        return assert(bind(function()return object end,generation,function()return true end,first))
    end
    local r1,r2=values[first],values[replacement]
    r1[35],r1[37],r2[35],r2[37]=0,11,0,43
    enter(901)
    assert(r1[35]==1 and r1[37]==7 and bind_again(replacement)==a)
    enter(901)
    assert(r2[35]==1 and r2[37]==7 and metric.active==2)
    leave()
    assert(r2[35]==0 and r2[37]==43 and r1[35]==1)
    leave()
    assert(r1[35]==0 and r1[37]==11)
    a()
    local release=bind_again(first)
    assert(release~=a)
    a()
    enter(901)
    assert(r1[35]==1 and r2[35]==0)
    leave()
    release()
    assert(metric.active==1)
    generation=13
    enter(902);leave()
    a();a();b()
    enter(901);leave()
    assert(metric.active==0 and metric.submitted==1203 and metric.consumed==200 and #scope==0)
    if use_class and userdata then assert(class_calls>8000 and lookups==0)
    else assert(lookups>8000 and class_calls==0) end
    return table.concat(log,",")
end
local standard=run(false,true)
assert(standard==run(true,true) and standard==run(true,false))
print("PASS 3609 head motion overrides including nesting, rebinding, early returns and external changes")

end
-- Current-cohort binding and native helmet policy, with no material/global writes.
local Head = assert(loadfile('src/runtime/NpcHeadAppearance.lua'))()
local function fixture(options)
    options = options or {}
    local ids, depth, writes, mutated = 0, 0, 0, {}
    local function object(kind, fields, methods)
        ids = ids + 1
        local result = {id = tostring(ids), kind = kind, fields = fields or {}, methods = methods or {}}
        function result:get_field(name) return self.fields[name] end
        function result:get_type_definition()
            -- REF is_a walks only parent classes, including for a real interface implementation.
            return {is_a = function() return false end}
        end
        function result:call(name, ...)
            name = name:gsub('%(.*%)$', '')
            if name == 'get_Valid' then return self.valid ~= false end
            if name == 'getComponent' then return self.components and self.components[...] end
            local method = assert(self.methods[name], self.kind .. ':' .. name)
            return method(self, ...)
        end
        return result
    end
    local root, input, face = object('root'), object('input'), object('face')
    input.fields._CharacterEditAppearance = options.native_face and nil or object('appearance_wrapper')
    local hair, mesh = object('hair'), object('hair_mesh')
    local setting = object('setting', {}, {get_Mesh = function() return mesh end})
    local regions = object('regions', {}, {getPartsObject = function()
        if not options.late_hair then return hair end
    end, get_IsCompletelyGenerated = function() return true end})
    local region = object('region', {_Root = regions, _MeshSetting = setting})
    mesh.methods.get_GameObject = function() return hair end
    mesh.methods.get_MeshReady = function() return true end
    mesh.methods.get_MaterialReady = function() return not options.material_pending end
    local motion = object('hair_motion', {}, {get_JointsConstructed = function() return not options.skeleton_pending end,
        get_SkeletonConstructCount = function() return 1 end})
    hair.components = {['app.CharacterEditRegion'] = region, ['app.MeshSetting'] = setting, ['via.motion.Motion'] = motion}
    root.components = {['app.CharacterEditRegionRoot'] = regions}
    local style = object('style_value', {_Value = options.bald and 0 or options.fixed or 5750})
    local appearance = object('appearance', {_HairStyle = object('style', {_Value = style})})
    local mc = object('mc', {_Appearance = appearance, IsUnapplicable = false, _CharacterEditRegionRoot = regions},
        {isFinishPartsSetup = function() return not options.head_pending end})
    local character = object('character', {}, {get_GameObject = function() return root end,
        get_CharaMakeController = function() return mc end})
    root.components['app.IHasCharaMakeController'] = character
    local access = object('access', {}, {get_Character = function() return character end})
    local ready = {get_IsReady = function() return true end}
    local face_creator = object('face_creator', {_VisualSetting = input, _Object = face}, ready)
    local param = object('param', {_DispOffHear = options.hide == true,
        _DispOffHearOtherParts0 = options.partial == true})
    local helper = object('helper', {_HelmParam = param, _HairStyle = 0, _HairDispType = 3})
    local helmet = object('helmet'); helmet.components = options.no_helper and {} or {['app.HairAdjustController'] = helper}
    local helm = object('helm_creator', {_VisualSetting = input, _Object = helmet}, ready)
    local creators = {helm}
    for i = 2, 6 do creators[i] = object('armor_creator', {_VisualSetting = input,
        _Object = object('armor'), _Mesh = object('armor_mesh')}, ready) end
    local array = {get_size = function() return 6 end, get_element = function(_, index) return creators[index + 1] end}
    local owner = object('owner', {_Owner = root, _VisualSetting = input, _Access = access,
        _FaceCreator = face_creator, _HunterEquipCreator = object('hunter', {_ArmorCreator = array})},
        {isBodyReady = function() return true end, get_IsEnd = function() return true end})
    local current = true
    local entry = {info = {owner = owner, object = root, context = {}, input_event = true}, replacement = input}
    local function write(name)
        assert(depth > 0 and current, 'native write escaped frame/current owner')
        writes = writes + 1; mutated[#mutated + 1] = name
        if options.fail == name then error('native failed') end
    end
    helper.methods.setupOwnerObj = function(self, value)
        write('owner'); assert(value == character); self.fields._OwnerObj = root
        if options.retire_during_setup then current = false end
    end
    helper.methods.setupFaceObj = function(self, value)
        write('face'); assert(value == character); self.fields._FaceObj = face
    end
    helper.methods.setupHairObj = function(self, value)
        write('hair'); assert(value == character); self.fields._HairObj = hair
    end
    helper.methods.setupEyebrowsObj = function() write('brows') end
    helper.methods.setupBeardObj = function() write('beard') end
    helper.methods.setHairStyle = function(self, value)
        write('style'); assert(value == (options.style or 5750)); self.fields._HairStyle = value
        -- NPC5750 has no HairAdjustParam. Helmet display rules still apply.
        self.fields._AdjustParam = options.style and object("current_hair") or nil
    end
    helper.methods.isHunterHelmDispOut = function() return options.hidden_helmet == true end
    helper.methods.updateHair = function(self, hidden)
        write('update_hair'); assert(hidden == (options.hidden_helmet == true))
        local mode = hidden and 3 or param.fields._DispOffHear and 1 or param.fields._DispOffHearOtherParts0 and 2 or 3
        if self.fields._HairDispType ~= mode then
            self.fields._HairDispType = mode; hair.display_mode = mode
        end
    end
    helper.methods.setHairParts = function(_, target, mode)
        write('set_hair_parts'); assert(target == setting, 'face/equipment passed to Hair setter')
        hair.display_mode = mode
    end
    helper.methods.set_IsNeedForceUpdateParts = function(_, value) write('force'); assert(value == true) end
    helper.methods.updateOtherParts = function(_, hidden)
        write('other'); assert(hidden == (options.hidden_helmet == true))
    end
    helper.methods.updateFacial = function() write('facial') end
    local lookups, repairs = 0, 0
    if options.recover then helper.fields._HelmParam = nil end
    input.fields._Gender = options.gender or 1
    local key = object('helmId')
    if not options.no_key then helm.fields._ArmorSetId = key end
    local packages = object('packages', {}, {
        ContainsKey = function(_, id)
            assert(id == key)
            return not options.unregistered
        end,
        get_Item = function(_, id)
            assert(id == key)
            if options.retire_at_lookup then current = false end
            if options.another_helmet then helm.fields._Object = object('late replacement') end
            if options.native_wins then
                helper.fields._HelmParam = object('later_native', {_DispOffHear = false, _DispOffHearOtherParts0 = false})
            end
            if not options.missing then return object('package', {_VisualParam = param}) end
        end
    })
    local list = object('list', {}, {get_ArmorPackages = function() return packages end})
    local catalog = object('catalog', {[input.fields._Gender == 1 and '_FemaleArmorList' or '_MaleArmorList'] = list})
    local manager = object('manager', {}, {get_Catalog = function() return catalog end})
    helper.methods.setHelmParam = function(self, value)
        assert(value == param and not self.fields._HelmParam)
        write('helm_param')
        repairs = repairs + 1
        if not options.reject_param then self.fields._HelmParam = value end
    end
    local function enum_field(name, value)
        return {get_name = function() return name end, is_static = function() return true end,
            get_data = function() return value end}
    end
    local sdk = {typeof = function(name) return name end,
        get_managed_singleton = function(name)
            lookups = lookups + 1
            assert(name == 'app.PlayerManager')
            return manager
        end, find_type_definition = function(name)
        if name == 'app.characteredit.Definition.HAIR_STYLE_Fixed' then
            return {get_fields = function() return {
                enum_field('ID_520', -1113463296), enum_field('ID_506', 109059808),
                {is_static = function() return false end},
            } end}
        end
        if name == 'app.characteredit.Definition.HAIR_STYLE' then
            return {get_field = function(_, key)
                if key == 'ID_520' then return enum_field(key, 45) end
                if key == 'ID_506' then return enum_field(key, 31) end
            end}
        end
        if name == 'app.IHasCharaMakeController' then return name end
        return {get_field = function(_, field)
            assert(field == 'Hair'); return {get_data = function() return 1341135168 end}
        end}
    end}
    local native = {with_global_frame = function(callback)
        depth = depth + 1
        local result = table.pack(pcall(callback)); depth = depth - 1
        if not result[1] then error(result[2], 0) end
        return table.unpack(result, 2, result.n)
    end}
    local head = Head.new(sdk, native, function(value) return value and value.id end)
    local slots = {}
    for index = 0, 5 do slots[index] = creators[index + 1] end
    return {head = head, entry = entry, helper = helper, owner = owner, hair = hair, options = options,
        armors = slots, mesh = mesh, face = face, input = input, object = object,
        run = function() return head:apply(entry, slots, function() return current end) end,
        lookups = function() return lookups end, repairs = function() return repairs end,
        writes = function() return writes end, retire = function() current = false end,
        replace_hair = function()
            hair = object('hair'); hair.components = {['app.CharacterEditRegion'] = region, ['app.MeshSetting'] = setting,
                ['via.motion.Motion'] = motion}
            return hair
        end}
end

for _, options in ipairs({{}, {hide = true}, {partial = true}, {hide = true, hidden_helmet = true}}) do
    local f = fixture(options)
    local ready, reason, receipt = f.run()
    assert(ready and reason == 'helmet_hair_applied', reason)
    assert(receipt.style == 5750 and receipt.native_adjust_param == false)
    local expected = options.hidden_helmet and 3 or options.hide and 1 or options.partial and 2 or 3
    assert(f.hair.display_mode == expected)
    local count = f.writes()
    ready, reason = f.run()
    assert(ready and reason == 'helmet_hair_retained' and f.writes() == count, reason)
end
local late = fixture({late_hair = true})
local ready, reason = late.run()
assert(not ready and reason == 'hair_pending' and late.writes() == 0)
late.options.late_hair = false
assert(late.run())
local pending = fixture({head_pending = true})
assert(not pending.run() and pending.writes() == 0)
local joints = fixture({skeleton_pending = true})
assert(not joints.run() and joints.writes() == 0, 'helmet captured unfinished Hair joints')
local bald = fixture({bald = true, late_hair = true})
ready, reason = bald.run()
assert(ready and reason == 'no_hair_parts' and bald.writes() == 0)
local old = fixture({}); old.retire()
assert(not old.run() and old.writes() == 0)
local changed = fixture({retire_during_setup = true})
assert(not changed.run() and changed.writes() == 1, 'later writes continued after owner retirement')
local failed = fixture({fail = 'style'})
ready, reason = failed.run()
assert(not ready and reason:find('native failed', 1, true) and not failed.entry.head_appearance_stamp)
local alias = fixture({})
alias.armors[5].fields._Mesh = alias.mesh
assert(not alias.run() and alias.writes() == 0, 'equipment alias was edited')
local ordinary = fixture({no_helper = true})
ready, reason = ordinary.run()
assert(ready and reason == 'no_helmet_adjustment' and ordinary.writes() == 0)
local native = fixture({}); native.input.fields._CharacterEditAppearance = nil
ready, reason = native.run()
assert(ready and reason == 'native_face_unchanged' and native.writes() == 0)
local mod = fixture({}); mod.entry.hide_native_hair = true
assert(not Head.reference(mod.entry) and mod.run() and mod.writes() == 0)
local event = fixture({}); event.entry.info.context = nil
assert(not Head.reference(event.entry) and event.run() and event.writes() == 0,
    'unsupported event actors entered scene-NPC backend completion')
-- A late new Hair has the same helmet and cached mode, but must receive its own write.
local replaced = fixture({hide = true}); assert(replaced.run())
local next_hair = replaced.replace_hair(); assert(replaced.run())
assert(next_hair.display_mode == 1)
print('PASS ordinary helmet binding, native full/partial hair policy, late Hair, owner exclusion and scalar reuse')
-- The serialized ID and the runtime enum are distinct even for the same hair.
for _, row in ipairs({{-1113463296, 45}, {109059808, 31}}) do
    for _, gender in ipairs({0, 1}) do
        local m = fixture({fixed = row[1], style = row[2], gender = gender, recover = true, partial = true})
        local ok, why, info = m.run()
        assert(ok and why == 'helmet_hair_applied', why)
        assert(info.style == row[2] and info.fixed_style == row[1] and info.catalog_param)
        assert(info.native_adjust_param and info.hair_policy == 'other_parts_0')
        assert(m.lookups() == 1 and m.repairs() == 1 and m.helper.fields._HairStyle == row[2])
        local first = m.writes()
        assert(m.run() and m.lookups() == 1 and m.repairs() == 1 and m.writes() == first)
        m.helper.fields._HelmParam = nil
        assert(m.run() and m.lookups() == 2 and m.repairs() == 2)
        assert(m.run() and m.lookups() == 2 and m.repairs() == 2)
        local original = fixture({fixed = row[1], style = row[2], gender = gender, hide = true})
        ok, why, info = original.run()
        assert(ok and original.lookups() == 0 and info.native_adjust_param and info.style == row[2])
        assert(not info.catalog_param and info.hair_policy == 'hidden')
    end
end
local lateParam = fixture({recover = true, missing = true})
local done, why = lateParam.run()
assert(not done and why == 'helmet_param_pending' and lateParam.writes() == 0)
lateParam.options.missing = false
assert(lateParam.run() and lateParam.repairs() == 1)
local noKey = fixture({recover = true, no_key = true})
assert(not noKey.run() and noKey.lookups() == 0 and noKey.writes() == 0)
local absent = fixture({recover = true, unregistered = true})
assert(not absent.run() and absent.repairs() == 0 and absent.writes() == 0)
local changedDuring = fixture({recover = true, retire_at_lookup = true})
assert(not changedDuring.run() and changedDuring.writes() == 0)
local unrelated = fixture({recover = true, another_helmet = true})
assert(not unrelated.run() and unrelated.writes() == 0)
local race = fixture({recover = true, native_wins = true})
assert(not race.run() and race.repairs() == 0 and race.writes() == 0)
assert(race.helper.fields._HelmParam.kind == 'later_native')
assert(race.run() and race.repairs() == 0 and race.lookups() == 1)
local failedParam = fixture({recover = true, reject_param = true})
assert(not failedParam.run() and failedParam.repairs() == 1 and failedParam.writes() == 1)
print('PASS current stock helmet, delayed parameter lookup, live hair enum, both genders, retained vs missing and changed owner')
