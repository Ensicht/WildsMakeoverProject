local Native = {}
local directory = assert(debug.getinfo(1, 'S').source:match('^@(.+[\\/])'), 'NPC expression module path required')
local ExpressionNative = assert(loadfile(directory .. 'ExpressionNative.lua'))()
local PARTS = {3471977595,2156620752,639293466,1274174449}
local ANCHORS = {'L_UpEyeLidJ_LOD02','R_UpEyeLidJ_LOD02','C_upLip_LOD02'}

function Native.new(sdk, read_config, receiver_selector, origin_reader, allow_hunter_model_npc)
    local scene_cleanup
    local policy = ExpressionNative.new(sdk, origin_reader or function() end, ExpressionNative.context(sdk, function()
        if scene_cleanup then scene_cleanup() end
    end))
    local expression_policy
    if origin_reader then
        local Policy = assert(loadfile(directory .. 'ExpressionPolicy.lua'))()
        expression_policy = Policy.new(policy)
    end
    local scopes = setmetatable({}, {__mode = 'k'})
    local function gameplay(root, refresh)
        if refresh then policy.refresh_context() end
        local mode, generation = policy.context()
        if mode ~= 'gameplay' then return false end
        local cached = scopes[root]
        if not cached or cached.generation ~= generation then
            local ok, kind = pcall(policy.classify, root)
            cached = {generation = generation, kind = ok and kind or nil}
            scopes[root] = cached
        end
        return cached.kind == 'npc'
    end
    local types = {}
    for _, name in ipairs({'app.CharacterEditRegionRoot','app.CharacterEditRegion','via.motion.Motion',
        'via.motion.ChildSecondary','via.render.Mesh','app.HunterCharacter'}) do
        if sdk.find_type_definition(name) then types[name] = sdk.typeof(name) end
    end
    local read = ExpressionNative.managed_read or function(object, ...) return object:call(...) end
    local address = ExpressionNative.identity or function(object)
        return object and math.tointeger(object:get_address())
    end
    local function component(root,name)
        return root and types[name] and read(root, 'getComponent(System.Type)',types[name])
    end
    local function call(object,method,...)
        if not object then return false end
        return pcall(object.call,object,method,...)
    end
    local function region(root)
        local value=component(root,'app.CharacterEditRegionRoot')
        if value then return value end
        local owner=component(root,'app.CharacterEditRegion')
        return owner and read(owner, 'getRoot')
    end
    local function face_identity_parts(face, part)
        local source = read(face, 'get_Transform')
        local mesh = component(part, 'via.render.Mesh')
        return address(source), address(mesh)
    end
    local function face_identity(value)
        return face_identity_parts(value.face, value.part)
    end
    local function anchors(object)
        local transform=object and read(object, 'get_Transform')
        if not transform then return false end
        for _,name in ipairs(ANCHORS) do
            local joint=read(transform, 'getJointByName',name)
            if not joint or read(joint, 'get_Valid')~=true then return false end
        end
        return true
    end
    local function player_model(root)
        -- 只有启用该能力的后端允许经原生 NPC 注册表核对的猎人模型。
        return component(root,'app.HunterCharacter')
            and (not allow_hunter_model_npc or policy.classify(root) ~= 'npc')
    end
    local function select_receiver(root,data)
        if player_model(root) then return end
        local edit=region(root)
        local face=edit and read(edit, 'getPartsObject',935285574)
        if not face or not anchors(face) then return end
        local preferred=read_config(data,'BindPart') or 1
        local part=PARTS[preferred] and read(edit, 'getPartsObject',PARTS[preferred])
        if part and part~=face and component(part,'via.render.Mesh')
            and (component(part,'via.motion.Motion') or component(part,'via.motion.ChildSecondary'))
            and anchors(part) then return preferred end
        return receiver_selector.choose(edit,face,component,call)
    end
    local function create_scope(root,data,expected_receiver,context)
        if type(context)~='table' or type(context.resolve)~='function'
            or type(context.subscribe_retirement)~='function'
            or type(context.life)~='number' then return end
        local expected_root=address(root)
        local hash=PARTS[read_config(data,'BindPart') or 1]
        if not expected_root or not hash or player_model(root) then return end
        local _, scope_generation = policy.context()
        local scope_gameplay = gameplay(root)
        local function allow_fallback()
            local mode, generation = policy.context()
            if mode ~= 'gameplay' then return false end
            if generation ~= scope_generation then
                -- Resolve through the owner only on a scope event; never pin an old root.
                local current = context.resolve(true)
                scope_gameplay = current and read(current, 'get_Valid') == true
                    and address(current) == expected_root and gameplay(current) or false
                scope_generation = generation
            end
            return scope_gameplay
        end
        -- Only the existing owner registry supplies roots. Never revive saved addresses.
        local function resolve_parts(validating)
            local resolve = context.resolve
            local current, checked = resolve(validating)
            if not current or read(current, 'get_Valid')~=true then return end
            -- 仅本次调用的原始解析函数可以提供地址。旧适配器的额外返回值没有此含义。
            local id = resolve == context.checked_resolver and checked or address(current)
            if id ~= expected_root then return end
            local edit=region(current)
            local face=edit and read(edit, 'getPartsObject',935285574)
            local part=edit and read(edit, 'getPartsObject',hash)
            local receiver=part and (component(part,'via.motion.Motion') or component(part,'via.motion.ChildSecondary'))
            if not face or not part or not receiver or address(receiver)~=expected_receiver then return end
            return face,part,hash,edit,receiver,context.life,current
        end
        -- Public callers can retain their snapshot. UBS uses the same checks and consumes
        -- the parts on the current call stack, including during nested callbacks.
        local function resolve(sample_distance, validating)
            local face,part,bind_hash,edit,receiver,life,current=resolve_parts(validating)
            if not face then return end
            local point
            if sample_distance and gameplay(current) then
                local transform=read(current, 'get_Transform')
                point=transform and read(transform, 'get_Position')
            end
            return {live=true,npc=true,npc_root=expected_root,life=life,subject=current,
                edit_root=edit,receiver=receiver,
                face=face,part=part,bind_hash=bind_hash,position=point}
        end
        -- 复查只需确认这一代的原接收方是否仍在。换装、首次绑定、后备复制和
        -- 无法确认的读数均沿用逐项解析，不能把上次的根或关节当作本次输入。
        local review
        if type(context.receiver_current)=="function" and type(sdk.to_ptr)=="function" then
            local inspect, pointer = context.receiver_current, sdk.to_ptr
            review = function(life, receiver, source, mesh)
                if life~=context.life or receiver~=expected_receiver or sdk.to_ptr~=pointer then return end
                local resolve_now=context.resolve
                local current,id=resolve_now(false)
                if not current or type(current)~="userdata" or resolve_now~=context.checked_resolver
                    or id~=expected_root then return end
                local ok
                if source and mesh then
                    ok=inspect(pointer(current),hash,receiver,source,mesh)
                elseif source==nil and mesh==nil then
                    ok=inspect(pointer(current),hash,receiver)
                end
                if ok==true then return current,id end
            end
        end
        return {resolve=resolve,resolve_parts=resolve_parts,review=review,receiver_id=expected_receiver,bind_hash=hash,
            life=context.life,subscribe_retirement=context.subscribe_retirement,
            allow_fallback=allow_fallback}
    end
    -- The original BoneSystem route owns HunterCharacter receivers. A stock
    -- admission must prove the live RegionRoot, actual part slot and receiver.
    local function stock_scope(expected)
        local motion = sdk.to_managed_object(expected)
        if not motion or address(motion) ~= expected then return end
        local kind = motion:get_type_definition():get_full_name()
        if kind ~= 'via.motion.Motion' and kind ~= 'via.motion.ChildSecondary' then return end
        local part = read(motion, 'get_GameObject')
        if not part or read(part, 'get_Valid') ~= true then return end
        local part_address = address(part)
        local walker = read(part, 'get_Transform')
        local edit, root
        for _ = 1, 6 do
            local object = walker and read(walker, 'get_GameObject')
            if not object then break end
            edit = edit or region(object)
            if component(object, 'app.HunterCharacter') then root = object; break end
            walker = read(walker, 'get_Parent')
        end
        if not edit or not root then return end
        local slot
        for _, hash in ipairs(PARTS) do
            if address(read(edit, 'getPartsObject', hash)) == part_address then slot = hash; break end
        end
        if not slot then return end

        return function()
            if read(root, 'get_Valid') ~= true or not component(root, 'app.HunterCharacter') then return end
            local current = read(edit, 'getPartsObject', slot)
            if address(current) ~= part_address or not current or read(current, 'get_Valid') ~= true then return end
            local current_motion = component(current, kind)
            if address(current_motion) ~= expected then return end
            local face = read(edit, 'getPartsObject', 935285574)
            if not face or read(face, 'get_Valid') ~= true then return nil, nil, true end
            local source, mesh = face_identity_parts(face, current)
            return source, mesh, true
        end
    end

    return {address=address,select_receiver=select_receiver,create_scope=create_scope,face_identity=face_identity,
        face_identity_parts=face_identity_parts,
        stock_scope=stock_scope, on_scene_load=function(callback) scene_cleanup = callback end,
        allow_fallback=function(root) return gameplay(root, true) end,
        expression_policy=expression_policy, recital_target=policy.recital_target,
        context_status=policy.context_status}
end

return Native
