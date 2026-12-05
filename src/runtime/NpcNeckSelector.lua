-- 小型龙人头颈派生仅在现有骨架装配时处理，保留已挂载的私有骨架。
local Module = {}

function Module.new(env)
    local originals, generation = {}, nil
    local function call(object, method, ...)
        assert(object and env.valid(object), "invalid_original_object")
        return object:call(method, ...)
    end
    local function detached(data, path, keep_root)
        if not path then return data end
        local copy = {}
        for key, value in pairs(data) do copy[key] = value end
        copy.FbxPath = path
        if keep_root then copy.FixBone = false end
        return copy
    end
    local function verify(root, motion, transform, count)
        assert(env.id(call(root, "get_Transform")) == env.id(transform), "original_transform_changed")
        assert(call(motion, "get_SkeletonConstructCount") == count
            and call(motion, "get_JointsConstructed") == true, "skeleton_reconstructed")
    end
    local function verify_owner(transform, ...)
        for _, joint in ipairs({ ... }) do
            assert(env.id(call(joint, "get_Owner")) == env.id(transform), "joint_owner_changed")
        end
    end
    local function rotation(joint)
        local value = call(joint, "get_BaseLocalRotation")
        return { x = value.x, y = value.y, z = value.z, w = value.w }
    end
    local function read_native_basis(transform)
        local head = call(transform, "getJointByName(System.String)", "Head")
        local neck = call(head, "get_Parent")
        local spine = call(neck, "get_Parent")
        assert(call(neck, "get_Name") == "Neck" and call(spine, "get_Name") == "Spine_2", "original_chain_changed")
        verify_owner(transform, head, neck, spine)
        return rotation(neck), rotation(head)
    end
    local function native_bases()
        local current = env.generation()
        if current ~= generation then originals, generation = {}, current end
        return originals
    end
    local function remember(root, motion)
        -- UBS 可能先挂作者骨架。利用已有挂骨回调保存该实例的原生基准，只保存标量。
        pcall(function()
            local bases, key = native_bases(), env.id(root)
            local transform = call(root, "get_Transform")
            local motion_id, transform_id = env.id(motion), env.id(transform)
            local count = call(motion, "get_SkeletonConstructCount")
            local previous = bases[key]
            if previous and previous.motion == motion_id and previous.transform == transform_id
                and previous.count == count then return end
            if call(motion, "get_JointsConstructed") ~= true then return end
            local neck, head = read_native_basis(transform)
            verify(root, motion, transform, count)
            bases[key] = { neck = neck, head = head, motion = motion_id, transform = transform_id, count = count }
        end)
    end
    local function select(profile, root, data, state, entry, native_basis)
        if profile ~= "RYUJIN_SML" then return data, "ordinary_path" end
        if type(data) ~= "table" or type(data.FbxPath) ~= "string" or data.FixBone == false or type(entry) ~= "table"
            or type(state) ~= "table" or not state.signature then return data, "initial_state_unavailable" end
        local current = env.current_name(state.resource_path)
        local motion = state.motion
        local count_ok, count = pcall(call, motion, "get_SkeletonConstructCount")
        if not count_ok or type(count) ~= "number" or count < 0 or count % 1 ~= 0 then
            return detached(data, current, true), "initial_state_unavailable"
        end
        local prior = entry.wildsmakeoverproject_neck_resource
        if prior and prior.signature == state.signature and prior.source == data.FbxPath and prior.construction == count
            and prior.current == state.resource_path then
            return detached(data, prior.path, prior.keep_root), prior.reason
        end
        local ok, path, reason, retained_root = pcall(function()
            local transform = call(root, "get_Transform")
            assert(call(motion, "get_JointsConstructed") == true, "construction_unavailable")
            local neck0 = call(transform, "getJointByName(System.String)", "Neck_0")
            local neck1 = call(transform, "getJointByName(System.String)", "Neck_1")
            local neck, head
            if neck0 or neck1 then
                local leaf = call(transform, "getJointByName(System.String)", "Head")
                local spine = call(neck0, "get_Parent")
                assert(env.id(call(leaf, "get_Parent")) == env.id(neck1)
                    and env.id(call(neck1, "get_Parent")) == env.id(neck0)
                    and call(spine, "get_Name") == "Spine_2", "current_chain_changed")
                verify_owner(transform, leaf, neck0, neck1, spine)
                if current then
                    local selected, why = env.retain(data.FbxPath, state.resource_path)
                    verify(root, motion, transform, count)
                    return selected, why, true
                end
                assert(env.authored_bound(data, state), "different_authored_skeleton")
                local saved = native_bases()[env.id(root)]
                if not saved or saved.motion ~= env.id(motion) or saved.transform ~= env.id(transform)
                    or count < saved.count then saved = native_basis end
                assert(saved, "original_basis_unavailable")
                neck, head = saved.neck, saved.head
            else
                neck, head = read_native_basis(transform)
            end
            local selected, why = env.cache(data.FbxPath, neck, head)
            verify(root, motion, transform, count)
            return selected, why
        end)
        if not ok then path, reason = nil, "original_basis_unconfirmed" end
        -- 读盘失败时仍保留已挂载的私有骨架，避免退回未经处理的源骨架。
        local keep_root = retained_root == true or current ~= nil and path == nil
        if current and not path then path = current end
        entry.wildsmakeoverproject_neck_resource = { signature = state.signature, source = data.FbxPath,
            construction = count, current = state.resource_path, path = path, reason = reason, keep_root = keep_root }
        return detached(data, path, keep_root), reason
    end
    return select, remember
end

return Module
