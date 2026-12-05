-- 在 BoneSystem 私有 Lua 状态调用原版挂骨接口。诊断模式只由该后端提供。
local Backend = {}

function Backend.new(API, services)
    local config = services.config
    local sdk = services.sdk
    local call_any = services.call_any
    local get_address_text = services.get_address_text
    local get_component = services.get_component
    local safe_call = services.safe_call
    local resource_path_from_bone_data = services.resource_path
    local trim_text = services.trim_text
    local retained_resources = {}

    local function perform_stage(candidate, motion, custom_skeleton, target, bone_data,
        _, expression_scope, operation)
        local mode = tostring(config.mode or "probe")
        operation.mode = mode
        operation.resource_created = false
        operation.resource_owner = mode == "api_fix_bone" and "BoneSystem.fix_bone" or "WMP"
        operation.resource_precreate_skipped = mode == "api_fix_bone"
        operation.holder_ready = false
        operation.write_holder_ok = false
        operation.set_holder_ok = false
        operation.apply_custom_joint_ok = false

        local resource_path = resource_path_from_bone_data(bone_data)
        operation.desired_resource_path = tostring(resource_path or "")
        if not resource_path then
            operation.status = "missing FbxPath"
            return false, operation.status
        end

        if mode == "api_fix_bone" then
            local api_bone_data = bone_data
            if not target.wyverian_fallback then
                api_bone_data, operation.face_receiver = API.prepare_face(candidate.obj, api_bone_data, get_component, safe_call)
            end
            if type(api_bone_data) == "table" then
                operation.api_hide_face = tostring(api_bone_data.HideFace)
                operation.api_bind_face = tostring(api_bone_data.BindFace)
            end
            operation.api_fix_bone_type = type(API.fix_bone)
            if operation.api_fix_bone_type ~= "function" then
                operation.status = "BoneSystem fix_bone missing"
                return false, operation.status
            end
            local ok_api, api_result = services.measure_root(operation, API.fix_bone,
                candidate.obj, api_bone_data, nil, expression_scope)
            operation.api_fix_bone_ok = ok_api
            operation.api_fix_bone_result = trim_text(api_result, 500)
            if ok_api then
                local ok_post_holder, post_holder = call_any(custom_skeleton, "get_SkeletonResourceHandle")
                operation.post_holder_ready = ok_post_holder and post_holder ~= nil
                if operation.post_holder_ready then
                    operation.post_holder_object = tostring(post_holder)
                    operation.post_holder_address, operation.post_holder_address_raw = get_address_text(post_holder)
                    local ok_post_path, post_path = call_any(post_holder, "get_ResourcePath")
                    operation.post_resource_path = ok_post_path and tostring(post_path or "") or ""
                else
                    operation.post_resource_path = ""
                end
            end
            if not ok_api then
                operation.status = "api_fix_bone failed"
                return false, operation.status
            end
            operation.status = "api_fix_bone ok"
            return true, operation.status
        end

        local ok_holder, holder = call_any(custom_skeleton, "get_SkeletonResourceHandle")
        if not ok_holder or not holder then
            operation.status = "no current SkeletonResourceHandle"
            operation.error = trim_text(holder, 500)
            return false, operation.status
        end
        operation.holder_ready = true
        operation.holder_object = tostring(holder)
        operation.holder_address, operation.holder_address_raw = get_address_text(holder)

        local ok_add_ref, add_ref_result = call_any(holder, "add_ref")
        operation.holder_add_ref_ok = ok_add_ref
        operation.holder_add_ref_result = trim_text(add_ref_result, 200)

        local ok_current, current_path = call_any(holder, "get_ResourcePath")
        operation.current_resource_path = ok_current and tostring(current_path or "") or ""

        local ok_resource, resource = pcall(function()
            return sdk.create_resource("via.motion.SkeletonResource", resource_path)
        end)
        if not ok_resource or not resource then
            operation.status = "resource create failed"
            operation.error = trim_text(resource, 500)
            return false, operation.status
        end
        retained_resources[resource_path] = resource
        operation.resource_created = true
        operation.resource_object = tostring(resource)
        operation.resource_address, operation.resource_address_raw = get_address_text(resource)

        if mode == "probe" then
            operation.status = "probe ok"
            return true, operation.status
        end

        if mode == "write_holder" or mode == "set_holder" or mode == "native_direct" then
            if not operation.resource_address_raw then
                operation.status = "resource address missing"
                return false, operation.status
            end
            local ok_write, write_result = call_any(holder, "write_qword", 7, operation.resource_address_raw)
            operation.write_holder_ok = ok_write
            operation.write_holder_result = trim_text(write_result, 500)
            if not ok_write then
                operation.status = "write_holder failed"
                return false, operation.status
            end
        end

        if mode == "native_direct" then
            operation.motion_address, operation.motion_address_raw = get_address_text(motion)
            operation.custom_skeleton_address, operation.custom_skeleton_address_raw = get_address_text(custom_skeleton)
            operation.holder_address, operation.holder_address_raw = get_address_text(holder)
            operation.sdk_fix_bone_type = type(sdk.fix_bone)
            operation.default_value = bone_data.Default == true
            if operation.sdk_fix_bone_type ~= "function" then
                operation.status = "sdk.fix_bone missing"
                return false, operation.status
            end
            if not operation.motion_address_raw or not operation.custom_skeleton_address_raw or not operation.holder_address_raw then
                operation.status = "native address missing"
                return false, operation.status
            end
            local ok_native, native_result = pcall(function()
                return sdk.fix_bone(operation.motion_address_raw, operation.custom_skeleton_address_raw, operation.holder_address_raw, operation.default_value, 0)
            end)
            operation.native_direct_ok = ok_native
            operation.native_direct_result = trim_text(native_result, 500)
            if ok_native then
                local ok_apply, apply_result = call_any(custom_skeleton, "applyCustomJoint")
                operation.apply_custom_joint_ok = ok_apply
                operation.apply_custom_joint_result = trim_text(apply_result, 500)
                local ok_post_holder, post_holder = call_any(custom_skeleton, "get_SkeletonResourceHandle")
                if ok_post_holder and post_holder then
                    local ok_post_path, post_path = call_any(post_holder, "get_ResourcePath")
                    operation.post_resource_path = ok_post_path and tostring(post_path or "") or ""
                else
                    operation.post_resource_path = ""
                end
            end
            if not ok_native then
                operation.status = "native_direct failed"
                return false, operation.status
            end
        end

        if mode == "set_holder" then
            local ok_set, set_result = call_any(custom_skeleton, "set_SkeletonResourceHandle", holder)
            operation.set_holder_ok = ok_set
            operation.set_holder_result = trim_text(set_result, 500)
            if ok_set then
                local ok_apply, apply_result = call_any(custom_skeleton, "applyCustomJoint")
                operation.apply_custom_joint_ok = ok_apply
                operation.apply_custom_joint_result = trim_text(apply_result, 500)
                local ok_post_holder, post_holder = call_any(custom_skeleton, "get_SkeletonResourceHandle")
                if ok_post_holder and post_holder then
                    local ok_post_path, post_path = call_any(post_holder, "get_ResourcePath")
                    operation.post_resource_path = ok_post_path and tostring(post_path or "") or ""
                else
                    operation.post_resource_path = ""
                end
            end
            if not ok_set then
                operation.status = "set_holder failed"
                return false, operation.status
            end
        end

        operation.status = mode .. " ok"
        return true, operation.status
    end

    API.name = "bonesystem"
    API.apply_skeleton = perform_stage
    function API.apply_result_face(owner, data)
        return pcall(API.fix_bone, owner, data, nil)
    end
end

return Backend
