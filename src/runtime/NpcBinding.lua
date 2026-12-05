local Binding = {}
Binding.__index = Binding
local external_type = "app.NpcParamHolder.EXTERNAL"
local target_field = "<UsedVisualSetting>k__BackingField"

function Binding.new(sdk)
    local holder = assert(sdk.find_type_definition("app.NpcParamHolder"))
    local field = assert(holder:get_field("_External"))
    local external = field:get_type()
    assert(external:get_full_name() == external_type and external:is_value_type(), "NPC External type changed")
    local target = assert(external:get_field(target_field))
    assert(not field:is_static() and not target:is_static(), "NPC External field changed")
    assert(target:get_type():get_full_name() == "app.user_data.NpcVisualSetting", "NPC visual reference changed")
    local offset = field:get_offset_from_base()
    local child_offset = target:get_offset_from_fieldptr()
    assert(type(offset) == "number" and offset >= 0 and offset % 8 == 0, "NPC External offset unavailable")
    assert(type(child_offset) == "number" and child_offset >= 0 and child_offset % 8 == 0,
        "NPC External child offset unavailable")
    return setmetatable({ sdk = sdk, holder = holder, external = external,
        offset = offset, span = child_offset + 8 }, Binding)
end

function Binding:address(owner)
    -- A concrete declaring type is required: do not infer inherited fieldptr
    -- offsets from an abstract ancestor's vtable.
    assert(owner:get_type_definition() == self.holder, "unexpected NPC ParamHolder implementation")
    assert(self.offset + self.span <= owner:get_object_size(), "NPC External extends past owner")
    return self.sdk.to_ptr(owner:get_address() + self.offset)
end

function Binding:slot(owner)
    local address = self:address(owner)
    local expected = owner:call("get_UsedVisualSetting")
    local view = self.sdk.get_native_field(address, self.external, target_field)
    local function same(a, b)
        return a == nil and b == nil or a ~= nil and b ~= nil and a:get_address() == b:get_address()
    end
    assert(same(expected, view), "NPC External address readback mismatch")
    return {
        expected = expected,
        get = function()
            self:address(owner)
            return owner:call("get_UsedVisualSetting")
        end,
        set = function(value)
            local current = self:address(owner)
            -- This is REFramework's typed managed-reference setter (add_ref,
            -- atomic exchange, release), not a raw pointer or whole-struct copy.
            self.sdk.set_native_field(current, self.external, target_field, value)
        end,
    }
end

return Binding
