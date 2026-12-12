-- Only the aligned 1.26 hold path may defer construction of public pose values.
-- No native scratch pointer escapes. Ten copied scalars survive failed captures,
-- restore/reapply, and reuse of the double buffers.
local pending = {}
local readers = setmetatable({}, {__mode = "k"})
local samples = setmetatable({}, {__mode = "k"})
local verified_at, can_defer

local function is_native(fn)
    if not debug or type(debug.getinfo) ~= "function" or type(fn) ~= "function" then return false end
    local info = debug.getinfo(fn, "S")
    return info and info.what == "C"
end

local function verify()
    if not (is_native(vector) and is_native(quaternion) and is_native(native.at)) then return false end
    local p, q = vector(.5, -.75, .125), quaternion(.875, .625, -.25, .375)
    return p.x == .5 and p.y == -.75 and p.z == .125
        and q.x == .625 and q.y == -.25 and q.z == .375 and q.w == .875
end

local function numeric_reader()
    if verified_at ~= native.at then
        verified_at = native.at
        local ok, result = pcall(verify)
        can_defer = ok and result == true
    end
    return can_defer and verified_at
end

function M.record_pose_reader(fn, get)
    readers[fn] = get
end

function M.record_pose_sample(handle, face, specs, holder)
    samples[handle.sample] = {handle=handle, face=face, specs=specs, holder=holder, values={}}
end

-- Public callers get the same full three concrete objects on every read within
-- this frame. Retained objects never change on a later pose or on a fallback.
function M.materialize(row)
    if row[1] == pending then
        row[1], row[2], row[3] = vector(row[4], row[5], row[6]),
            quaternion(row[10], row[7], row[8], row[9]), vector(row[11], row[12], row[13])
    end
end

-- A private view can be consumed only by the original field-only B.measure.
-- Once a public reader has seen the mutable objects, defer to the public path.
function M.measure_watched(measure, spec, sample, name)
    if not can_defer then return false end
    local binding = samples[sample]
    if not binding or binding.handle.sample ~= sample or binding.handle.flat or binding.specs[name] ~= spec then return false end
    local read = readers[binding.holder.pose]
    local row = read and read(binding.face, spec.bone or name)
    if not row or row[1] ~= pending then return false end
    local value = binding.values[name]
    if not value then value = {}; binding.values[name] = value end
    if spec.kind == "pos" then
        value.x, value.y, value.z = row[4], row[5], row[6]
        return true, measure(spec, value)
    end
    value.x, value.y, value.z, value.w = row[7], row[8], row[9], row[10]
    return true, measure(spec, nil, value)
end
