-- Bind a stock helmet's own hair rules to the current WMP face cohort.
local Head = {}
Head.__index = Head

function Head.reference(entry)
    return entry and entry.info and entry.info.context and entry.info.input_event == true
        and entry.replacement and not entry.disposed
        and entry.hide_native_face ~= true and entry.hide_native_hair ~= true or nil
end

function Head.new(sdk, native, identity)
    local types = {}
    for _, name in ipairs({'app.HairAdjustController', 'app.IHasCharaMakeController', 'app.CharacterEditRegionRoot',
        'app.CharacterEditRegion', 'app.MeshSetting', 'via.render.Mesh', 'via.motion.Motion'}) do types[name] = assert(sdk.typeof(name)) end
    local hashes = assert(sdk.find_type_definition('app.characteredit.Definition.RegionNameHash'))
    return setmetatable({sdk = sdk, native = native, identity = identity, types = types,
        hair = assert(hashes:get_field('Hair'))}, Head)
end

function Head:_component(object, name)
    return object and object:call('getComponent(System.Type)', self.types[name])
end

-- 存档中的发型是固定编号，控制器接收当前版本的运行时枚举。
-- 只在首次处理露脸套装时按字段名映射，之后只查数字，不持有角色或资源。
function Head:_hair_style(fixed_id)
    if not self.styles then
        local fixed = self.sdk.find_type_definition('app.characteredit.Definition.HAIR_STYLE_Fixed')
        local current = self.sdk.find_type_definition('app.characteredit.Definition.HAIR_STYLE')
        local map = {}
        if fixed and current then
            for _, field in ipairs(fixed:get_fields()) do
                if field:is_static() then
                    local target = current:get_field(field:get_name())
                    if target then map[field:get_data(nil)] = target:get_data(nil) end
                end
            end
        end
        self.styles = map
    end
    return self.styles[fixed_id] or fixed_id
end

-- 头盔晚于角色重建时，原生 setup 可能没收到头盔参数。沿用当前头部
-- 创建器的完整装备键，直接查游戏已加载的护具目录，不拼装文件路径。
function Head:_helmet_param(helm, input)
    local key = helm:get_field('_ArmorSetId')
    local gender = input:get_field('_Gender')
    if not key or (gender ~= 0 and gender ~= 1) then return end
    local manager = self.sdk.get_managed_singleton('app.PlayerManager')
    local catalog = manager and manager:call('get_Catalog')
    local list = catalog and catalog:get_field(gender == 1 and '_FemaleArmorList' or '_MaleArmorList')
    local packages = list and list:call('get_ArmorPackages')
    if not packages or packages:call('ContainsKey', key) ~= true then return end
    local package = packages:call('get_Item', key)
    return package and package:get_field('_VisualParam')
end

function Head:_apply(entry, armors, owner_current)
    if not Head.reference(entry) then return true, 'head_policy_unchanged' end
    local input, info = entry.replacement, entry.info
    if not input:get_field('_CharacterEditAppearance') then return true, 'native_face_unchanged' end
    local identity = self.identity
    local function same(left, right)
        return left ~= nil and right ~= nil and identity(left) == identity(right)
    end
    local owner, root = info.owner, info.object
    local function owns()
        return owner_current() and not entry.disposed and same(entry.replacement, input)
            and root:call('get_Valid') == true and same(owner:get_field('_Owner'), root)
            and same(owner:get_field('_VisualSetting'), input)
    end
    if not owns() then return false, 'head_owner_changed' end
    if owner:call('isBodyReady()') ~= true or owner:call('get_IsEnd()') ~= true then
        return false, 'head_body_pending'
    end
    -- The runtime preserves native ARMOR_PARTS indices: Helm=0, Body=1.
    local helm = armors and armors[0]
    if not helm or helm:call('get_IsReady') ~= true then return false, 'helmet_pending' end
    if not same(helm:get_field('_VisualSetting'), input) then return false, 'helmet_input_changed' end
    local helmet = helm:get_field('_Object')
    if not helmet or helmet:call('get_Valid') ~= true then return false, 'helmet_pending' end
    local helper = self:_component(helmet, 'app.HairAdjustController')
    if not helper then return true, 'no_helmet_adjustment' end
    if helper:call('get_Valid') ~= true then return false, 'helmet_adjustment_pending' end
    local face_creator = owner:get_field('_FaceCreator')
    if not face_creator or not same(face_creator:get_field('_VisualSetting'), input)
        or face_creator:call('get_IsReady') ~= true then return false, 'face_pending' end
    local face = face_creator:get_field('_Object')
    if not face or face:call('get_Valid') ~= true then return false, 'face_pending' end
    local access = owner:get_field('_Access')
    local character = access and access:call('get_Character') or info.creator or info.setupper
    if not character or not same(self:_component(root, 'app.IHasCharaMakeController'), character)
        or not same(character:call('get_GameObject'), root) then return false, 'head_character_pending' end
    local controller = character:call('get_CharaMakeController')
    if not controller or controller:get_field('IsUnapplicable') ~= false
        or controller:call('isFinishPartsSetup()') ~= true then return false, 'head_parts_pending' end
    local appearance = controller:get_field('_Appearance')
    local edit = appearance and appearance:get_field('_HairStyle')
    local value = edit and edit:get_field('_Value')
    local fixed = value and value:get_field('_Value')
    if math.type(fixed) ~= 'integer' then return false, 'hair_style_pending' end
    local style = self:_hair_style(fixed)
    local regions = controller:get_field('_CharacterEditRegionRoot')
    if not regions or not same(regions, self:_component(root, 'app.CharacterEditRegionRoot')) then
        return false, 'head_regions_pending'
    end
    local hash = self.hair:get_data(nil)
    if math.type(hash) ~= 'integer' or hash == 0 then return false, 'hair_region_pending' end
    local hair = regions:call('getPartsObject(System.UInt32)', hash)
    if not hair and style == 0 and regions:call('get_IsCompletelyGenerated()') == true then
        return true, 'no_hair_parts', {style = style, owner = identity(owner), input = identity(input)}
    end
    if not hair or hair:call('get_Valid') ~= true then return false, 'hair_pending' end
    local region = self:_component(hair, 'app.CharacterEditRegion')
    local setting = region and region:get_field('_MeshSetting')
    local mesh = setting and setting:call('get_Mesh')
    if not region or not same(region:get_field('_Root'), regions) or not mesh
        or not same(self:_component(hair, 'app.MeshSetting'), setting)
        or mesh:call('get_Valid') ~= true or not same(mesh:call('get_GameObject'), hair)
        or mesh:call('get_MeshReady') ~= true or mesh:call('get_MaterialReady') ~= true then
        return false, 'hair_mesh_pending'
    end
    if same(hair, face) or same(hair, root) then return false, 'hair_aliases_face' end
    local motion = self:_component(hair, 'via.motion.Motion')
    if not motion or motion:call('get_JointsConstructed') ~= true then return false, 'hair_joints_pending' end
    local epoch = motion:call('get_SkeletonConstructCount')
    if math.type(epoch) ~= 'integer' then return false, 'hair_joints_pending' end
    local hunter = owner:get_field('_HunterEquipCreator')
    local all = hunter and hunter:get_field('_ArmorCreator')
    if not all or all:get_size() ~= 6 then return false, 'armor_list_pending' end
    for index = 0, 5 do
        local creator = all:get_element(index)
        if creator and (same(creator:get_field('_Object'), hair) or same(creator:get_field('_Mesh'), mesh)) then
            return false, 'hair_aliases_equipment'
        end
    end
    local param = helper:get_field('_HelmParam')
    local restore_param = param == nil
    if restore_param then param = self:_helmet_param(helm, input) end
    if not param then return false, 'helmet_param_pending' end
    local hidden = false
    if not restore_param then hidden = helper:call('isHunterHelmDispOut()') end
    local off, partial = param:get_field('_DispOffHear'), param:get_field('_DispOffHearOtherParts0')
    if type(hidden) ~= 'boolean' or type(off) ~= 'boolean' or type(partial) ~= 'boolean' then
        return false, 'helmet_visibility_pending'
    end
    local mode = hidden and 3 or off and 1 or partial and 2 or 3
    local function stamp()
        return table.concat({identity(owner), identity(input), identity(helmet), identity(helper),
            identity(face), identity(hair), identity(mesh), identity(appearance), identity(param),
            identity(motion), tostring(epoch), tostring(style), tostring(hidden), tostring(off), tostring(partial)}, ':')
    end
    local function current_parts()
        return owns() and same(helm:get_field('_Object'), helmet)
            and same(helm:get_field('_VisualSetting'), input)
            and same(self:_component(helmet, 'app.HairAdjustController'), helper)
            and same(owner:get_field('_FaceCreator'), face_creator)
            and same(face_creator:get_field('_Object'), face)
            and same(character:call('get_CharaMakeController'), controller)
            and same(controller:get_field('_Appearance'), appearance)
            and same(controller:get_field('_CharacterEditRegionRoot'), regions)
            and value:get_field('_Value') == fixed
            and same(self:_component(hair, 'via.motion.Motion'), motion)
            and motion:call('get_JointsConstructed') == true and motion:call('get_SkeletonConstructCount') == epoch
            and same(regions:call('getPartsObject(System.UInt32)', hash), hair)
            and same(region:get_field('_Root'), regions) and same(region:get_field('_MeshSetting'), setting)
            and same(setting:call('get_Mesh'), mesh)
    end
    local function current()
        return current_parts() and same(helper:get_field('_HelmParam'), param)
    end
    local function bound()
        return same(helper:get_field('_OwnerObj'), root) and same(helper:get_field('_FaceObj'), face)
            and same(helper:get_field('_HairObj'), hair) and helper:get_field('_HairStyle') == style
            and helper:get_field('_HairDispType') == mode
    end
    local receipt = {style = style, fixed_style = fixed, catalog_param = restore_param,
        hair_policy = mode == 1 and 'hidden' or mode == 2 and 'other_parts_0' or 'visible',
        helm_hidden = hidden, owner = identity(owner), input = identity(input), helmet = identity(helmet),
        face = identity(face), hair = identity(hair)}
    if entry.head_appearance_stamp == stamp() and current() and bound() then
        receipt.native_adjust_param = helper:get_field('_AdjustParam') ~= nil
        return true, 'helmet_hair_retained', receipt
    end
    local function call(method, ...)
        assert(current(), 'head_owner_or_parts_changed')
        helper:call(method, ...)
    end
    local accepted, reason = self.native.with_global_frame(function()
        if restore_param then
            assert(current_parts(), 'head_owner_or_parts_changed')
            if not helper:get_field('_HelmParam') then
                helper:call('setHelmParam(app.user_data.PlayerArmorVisualParam)', param)
            end
        end
        for _, name in ipairs({'setupOwnerObj', 'setupFaceObj', 'setupHairObj', 'setupEyebrowsObj', 'setupBeardObj'}) do
            call(name .. '(app.IHasCharaMakeController)', character)
        end
        hidden = helper:call('isHunterHelmDispOut()')
        assert(type(hidden) == 'boolean', 'helmet_visibility_pending')
        mode = hidden and 3 or off and 1 or partial and 2 or 3
        receipt.helm_hidden = hidden
        receipt.hair_policy = mode == 1 and 'hidden' or mode == 2 and 'other_parts_0' or 'visible'
        call('setHairStyle(app.characteredit.Definition.HAIR_STYLE)', style)
        call('updateHair(System.Boolean)', hidden)
        -- updateHair caches its mode; a late replacement Hair must receive the
        -- same mode again even when the helmet's native value did not change.
        call('setHairParts(app.MeshSetting, app.HairAdjustController.DISP_TYPE)', setting, mode)
        call('set_IsNeedForceUpdateParts(System.Boolean)', true)
        call('updateOtherParts(System.Boolean)', hidden)
        call('updateFacial()')
        assert(current() and bound(), 'head_adjustment_readback_mismatch')
        return true
    end)
    if accepted ~= true then return false, reason or 'head_global_frame_not_accepted' end
    entry.head_appearance_stamp = stamp()
    receipt.native_adjust_param = helper:get_field('_AdjustParam') ~= nil
    return true, 'helmet_hair_applied', receipt
end

function Head:apply(...)
    local ok, ready, reason, receipt = pcall(self._apply, self, ...)
    if not ok then return false, 'head_adjustment_failed:' .. tostring(ready) end
    return ready, reason, receipt
end

return Head
