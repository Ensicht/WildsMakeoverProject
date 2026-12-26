local Module = {}

function Module.new(sdk, thread, metrics, live_generation, managed)
    local scopes = {}
    local definition, failure
    local binding = false
    local inflight = 0
    local item_key, byte_key = {}, {}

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

        -- 只复用已确认的类方法。每次仍读写当前控制器，嵌套回调各自按原对象恢复。
        -- 缺少类方法的 REF 和脚本对象仍使用实例接口。
        local function named_read(object, index)
            return object:read_byte(index)
        end
        local function named_write(object, index, value)
            return object:write_byte(index, value)
        end
        local reader = managed and managed.read_byte or named_read
        local writer = managed and managed.write_byte or named_write

        -- Use the native one-call motion override; leave the shared parameter and solved joints alone.
        sdk.hook(method, function(args)
            if metrics.active == 0 then return end
            local scope = scopes[address_of(args[2])]
            if not scope or scope.generation ~= live_generation() then return end
            local object = scope.object
            local read_byte, write_byte = reader, writer
            if type(object) ~= "userdata" then read_byte, write_byte = named_read, named_write end
            if read_byte(object, flag_at) ~= 0 then return end
            local storage = storage_for_call()
            storage[item_key], storage[byte_key] = object, read_byte(object, value_at)
            inflight = inflight + 1
            write_byte(object, value_at, chest)
            write_byte(object, flag_at, 1)
            metrics.submitted = metrics.submitted + 1
        end, function(retval)
            if inflight == 0 then return retval end
            local storage = storage_for_call()
            local object, previous = storage[item_key], storage[byte_key]
            if not object then return retval end
            storage[item_key], storage[byte_key] = nil, nil
            inflight = inflight - 1
            local read_byte, write_byte = reader, writer
            if type(object) ~= "userdata" then read_byte, write_byte = named_read, named_write end
            if read_byte(object, flag_at) == 0 then
                metrics.consumed = metrics.consumed + 1
            elseif read_byte(object, flag_at) == 1 and read_byte(object, value_at) == chest then
                -- An early return did not consume our input. Clear it before the next call.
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
            previous.object = object
            return previous.release
        end
        local scope = { object = object, generation = generation, owner = owner }
        scope.release = function()
            if scopes[address] ~= scope then return end
            scopes[address] = nil
            metrics.active = metrics.active - 1
        end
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
