local Module = {}

function Module.new(sdk, thread, metrics, live_generation, managed)
    local scopes = {}
    local definition, failure
    local binding = false
    local inflight = 0
    local item_key, byte_key = {}, {}

    local access_for
    local function install()
        local td = assert(sdk.find_type_definition("app.mcHumanHeadControl"))
        local field = assert(td:get_field("_OverwriteMotionBasisMode"))
        local nullable = field:get_type()
        local flag = assert(nullable:get_field("_HasValue"))
        local value = assert(nullable:get_field("_Value"))
        local enum = value:get_type()
        local method = assert(td:get_method("updateMain()"))
        assert(nullable:get_full_name() == "System.Nullable`1<app.mcHumanHeadControl.MOTION_BASIS>"
            and field:get_declaring_type() == td and not field:is_static()
            and flag:get_type():get_full_name() == "System.Boolean"
            and enum:get_field("value__"):get_type():get_full_name() == "System.Byte")
        local chest = math.tointeger(assert(enum:get_field("CHEST_DIRECT")):get_data(nil))
        local offset, span = field:get_offset_from_base(), nullable:get_valuetype_size()
        local f, v = flag:get_offset_from_fieldptr(), value:get_offset_from_fieldptr()
        assert(chest and chest >= 0 and chest <= 255 and offset >= 16 and f ~= v
            and f >= 0 and f < span and v >= 0 and v < span)
        local flag_at, value_at = offset + f, offset + v
        local storage_for_call = assert(thread.get_hook_storage)
        local address_of = sdk.to_int64

        -- 控制器每次更新都读写同一对字段。复用 REF 的类方法，
        -- 每次传入本次登记的对象，脚本代理和缺少类方法的环境沿用原调用。
        local reader, writer = managed and managed.read_byte, managed and managed.write_byte
        local function method_read(object, index)
            return object:read_byte(index)
        end
        local function method_write(object, index, value)
            return object:write_byte(index, value)
        end

        -- 同一控制器只在登记时选择调用方式。嵌套回调保留各自的对象和接口。
        access_for = function(object, generation, owner)
            local direct = type(object) == "userdata"
            return {object=object, generation=generation, owner=owner,
                read=direct and reader or method_read, write=direct and writer or method_write}
        end

        -- Use the native one-call motion override; leave the shared parameter and solved joints alone.
        sdk.hook(method, function(args)
            if metrics.active == 0 then return end
            local access = scopes[address_of(args[2])]
            if not access or access.generation ~= live_generation() then return end
            local object, read_byte = access.object, access.read
            if read_byte(object, flag_at) ~= 0 then return end
            local storage = storage_for_call()
            storage[item_key], storage[byte_key] = access, read_byte(object, value_at)
            inflight = inflight + 1
            local write_byte = access.write
            write_byte(object, value_at, chest)
            write_byte(object, flag_at, 1)
            metrics.submitted = metrics.submitted + 1
        end, function(retval)
            if inflight == 0 then return retval end
            local storage = storage_for_call()
            local access, previous = storage[item_key], storage[byte_key]
            if not access then return retval end
            storage[item_key], storage[byte_key] = nil, nil
            inflight = inflight - 1
            local object, read_byte = access.object, access.read
            if read_byte(object, flag_at) == 0 then
                metrics.consumed = metrics.consumed + 1
            elseif read_byte(object, flag_at) == 1 and read_byte(object, value_at) == chest then
                -- An early return did not consume our input. Clear it before the next call.
                local write_byte = access.write
                write_byte(object, flag_at, 0)
                write_byte(object, value_at, previous)
            end
            return retval
        end)
        return td, offset + span
    end

    local min_size
    local function bind(resolve, generation, owns_actor, owner)
        local function current()
            return generation ~= nil and live_generation() == generation and owns_actor()
        end
        if failure then return nil, "native_layout_unavailable" end
        if not current() then return nil, "controller_scope_changed" end
        local object = resolve(current)
        if not current() then return nil, "controller_scope_changed" end
        if not sdk.is_managed_object(object) then return nil, "controller_unavailable" end
        if not current() then return nil, "controller_scope_changed" end
        if not definition then
            local ok, td, span = pcall(install)
            if not ok then
                failure = true
                metrics.status = tostring(td)
                return nil, "native_layout_unavailable"
            end
            definition, min_size = td, span
            metrics.status = "installed"
        end
        if not current() then return nil, "controller_scope_changed" end
        -- REF compares RETypeDefinition pointers; do not reflect a live controller's name here.
        local actual_type = object:get_type_definition()
        if actual_type ~= definition then
            return nil, "controller_type_mismatch", actual_type
        end
        if not current() then return nil, "controller_scope_changed" end
        if object:get_object_size() < min_size then return nil, "controller_size_mismatch" end
        local address = object:get_address()
        if not current() then return nil, "controller_scope_changed" end
        if not address or address == 0 then return nil, "controller_unavailable" end
        local previous = scopes[address]
        if previous then
            if not owner or previous.owner ~= owner or previous.generation ~= generation then
                return nil, "controller_already_bound"
            end
            if rawequal(previous.object, object) then return previous.release end
            -- 包装已更换，保留同一撤销句柄。执行中的回调仍使用原对象。
            local current_access = access_for(object, generation, owner)
            current_access.release = previous.release
            scopes[address] = current_access
            return previous.release
        end
        local scope = access_for(object, generation, owner)
        local function release()
            local live = scopes[address]
            if not live or live.release ~= release then return end
            scopes[address] = nil
            metrics.active = metrics.active - 1
        end
        scope.release = release
        scopes[address] = scope
        metrics.active = metrics.active + 1
        metrics.bound = (metrics.bound or 0) + 1
        return scope.release
    end

    return function(resolve, generation, owns_actor, owner)
        if binding then
            metrics.reentrant_skips = (metrics.reentrant_skips or 0) + 1
            return nil, "controller_bind_reentered"
        end
        binding = true
        local ok, release, reason, actual_type = pcall(bind, resolve, generation, owns_actor, owner)
        binding = false
        if not ok then return nil, tostring(release) end
        return release, reason, actual_type
    end
end

return Module
