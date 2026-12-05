-- Native nominal-height ratios only; authored rig proportions are not normalized.
local HumanSize = {}
HumanSize.__index = HumanSize
local visual_name = "app.user_data.NpcVisualSetting"
local global_name = "app.user_data.NpcGlobalParam"
local setting_name = global_name .. ".cModelSizeSetting"
local skeleton_name = "app.NpcDef.SKELETON_TYPE"
local plan_fields = { "skeleton_type", "baseline", "adult_baseline", "body_size",
    "has_override", "original_override", "native_scale", "height", "scale", "override" }

local function need(ok, reason) if not ok then error(reason, 0) end end
local function not_ready(reason)
    local ok, message = pcall(tostring, reason)
    return nil, "human_size_not_ready: " .. (ok and message or "unprintable size error")
end
local function finite(value)
    return type(value) == "number" and value > -math.huge and value < math.huge
end
local function single(value)
    need(finite(value), "nonfinite size")
    local result = string.unpack("<f", string.pack("<f", value))
    need(finite(result), "size outside Single range")
    return result
end
local function positive(value)
    value = single(value)
    need(value > 0, "nonpositive size")
    return value
end
local function close(a, b)
    return finite(a) and finite(b) and math.abs(a - b) <= math.max(math.abs(a), math.abs(b)) * 0.000001
end
local function spelling(td) return td:get_full_name():gsub("%+", ".") end
local function same_type(actual, expected)
    if actual == nil or spelling(actual) ~= spelling(expected) then return false end
    local crc = expected:get_crc_hash()
    return math.type(crc) == "integer" and crc >= 0 and crc <= 4294967295 and actual:get_crc_hash() == crc
end

function HumanSize.new(sdk)
    return setmetatable({ sdk = sdk }, HumanSize)
end

function HumanSize:resolve()
    if self.metadata then return self.metadata end
    local sdk, defs = self.sdk, {}
    for _, name in ipairs({ "app.GA", visual_name, global_name, setting_name, skeleton_name, "System.Single" }) do
        defs[name] = assert(sdk.find_type_definition(name), "missing size type " .. name)
        need(spelling(defs[name]) == name, "size type name contract " .. name)
    end
    local function method(owner, signature, params, result, static)
        local m = assert(defs[owner]:get_method(signature), "missing size method " .. signature)
        local actual = m:get_param_types()
        need(same_type(m:get_declaring_type(), defs[owner]) and m:is_static() == static
            and m:get_num_params() == #params and #actual == #params
            and same_type(m:get_return_type(), defs[result]), "size method contract " .. signature)
        for i, name in ipairs(params) do need(same_type(actual[i], defs[name]), "size parameter contract " .. signature) end
        return m
    end
    local out = {
        visual = defs[visual_name], global = defs[global_name], setting = defs[setting_name],
        global_get = method("app.GA", "get_NpcParam()", {}, global_name, true),
        skeleton_get = method(visual_name, "get_SkeletonType()", {}, skeleton_name, false),
        setting_get = method(global_name, "getModelSizeSetting(" .. skeleton_name .. ")", { skeleton_name }, setting_name, false),
        scale_get = method(visual_name, "getBodySizeScale(" .. global_name .. ")", { global_name }, "System.Single", false),
    }
    local adult = assert(defs[skeleton_name]:get_field("HUMAN_ADL"), "missing adult skeleton enum")
    need(adult:is_static() and same_type(adult:get_type(), defs[skeleton_name]), "adult skeleton enum contract")
    out.adult = adult:get_data(nil)
    need(math.type(out.adult) == "integer", "adult skeleton enum unavailable")
    out.body = assert(defs[setting_name]:get_field("_BodySize"), "missing model baseline")
    need(not out.body:is_static() and same_type(out.body:get_type(), defs["System.Single"]), "model baseline contract")
    -- Failed/unready reflection is never memoized; the next natural event retries.
    self.metadata = out
    return out
end

function HumanSize:inputs(visual)
    local m = self:resolve()
    need(same_type(visual:get_type_definition(), m.visual), "unexpected size visual type")
    local global = m.global_get:call(nil)
    need(global ~= nil and same_type(global:get_type_definition(), m.global), "global size not ready")
    local kind = m.skeleton_get:call(visual)
    need(math.type(kind) == "integer" and kind >= -2147483648 and kind <= 2147483647, "invalid skeleton type")
    local function baseline(key)
        local setting = m.setting_get:call(global, key)
        need(setting ~= nil and same_type(setting:get_type_definition(), m.setting), "model size not ready")
        return positive(m.body:get_data(setting))
    end
    return m, global, kind, baseline(kind), baseline(m.adult)
end

function HumanSize:plan(original, api)
    local ok, result = pcall(function()
        local m, global, kind, baseline, adult = self:inputs(original)
        local body = single(api.get_field(original, "_BodySize"))
        local overwrite = api.get_field(original, "_OverwriteBodySize")
        need(type(overwrite) == "table" and type(overwrite._HasValue) == "boolean", "invalid size Nullable")
        local value = single(overwrite._Value)
        -- No Single invoke arguments: the native getter owns range/override arithmetic.
        local native_scale = positive(m.scale_get:call(original, global))
        if overwrite._HasValue then
            need(close(native_scale, positive(value) / baseline), "native override unavailable")
        end
        local height = positive(overwrite._HasValue and value or single(baseline * native_scale))
        local scale = positive(height / adult)
        local current = api.get_field(original, "_OverwriteBodySize")
        need(current._HasValue == overwrite._HasValue and string.pack("<f", current._Value) == string.pack("<f", value)
            and string.pack("<f", api.get_field(original, "_BodySize")) == string.pack("<f", body),
            "original size input changed")
        local plan = { skeleton_type = kind, baseline = baseline, adult_baseline = adult,
            body_size = body, has_override = overwrite._HasValue, original_override = value,
            native_scale = native_scale, height = height, scale = scale, override = positive(baseline * scale) }
        local key = {}
        for _, name in ipairs(plan_fields) do
            local v = plan[name]
            key[#key + 1] = name == "skeleton_type" and string.pack("<i4", v)
                or type(v) == "boolean" and (v and "1" or "0") or string.pack("<f", v)
        end
        plan.key = table.concat(key)
        return plan
    end)
    if not ok then return not_ready(result) end
    return result
end

function HumanSize:verify(output, plan, api)
    local ok, failure = pcall(function()
        local m, global, kind, baseline, adult = self:inputs(output)
        need(kind == plan.skeleton_type and baseline == plan.baseline and adult == plan.adult_baseline,
            "size baseline changed")
        need(string.pack("<f", api.get_field(output, "_BodySize")) == string.pack("<f", plan.body_size),
            "original body size changed")
        local overwrite = api.get_field(output, "_OverwriteBodySize")
        need(overwrite._HasValue == true and overwrite._Value == plan.override, "size override readback")
        need(close(positive(m.scale_get:call(output, global)), plan.scale), "native size scale readback")
    end)
    if not ok then return not_ready(failure) end
    return true
end

return HumanSize
