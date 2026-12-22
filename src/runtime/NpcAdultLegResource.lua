-- Derive ordinary human leg binds once, before the native skeleton is installed.
local Module = {}
local names = {}
local sides = { "L_", "R_" }
local links = { "Thigh", "Knee", "Shin", "Foot", "Instep", "Toe" }
local socket_parts = { "Thigh", "Hip_HJ_00", "ThighRX_HJ_00", "ThighRZ_HJ_00" }
local function name_key(name)
    names[name:gsub(".", "%0\0") .. "\0\0"] = name
end
name_key("COG")
name_key("Hip")
for _, side in ipairs(sides) do
    for _, part in ipairs(links) do name_key(side .. part) end
    for _, part in ipairs(socket_parts) do name_key(side .. part) end
end

local function decode(data)
    local ver, magic, zero, start, index, count, reserved = string.unpack("<I4I4I8I8I8I8I8", data)
    assert(ver == 7 and magic == 1852599155 and zero == 0 and reserved == 0 and start == 48
        and count >= 8 and count <= 2048 and index == start + 64*count and index + 8*count < #data)
    local found, cursor = {}, index + 8*count + 1
    for i = 0, count-1 do
        local at = start + 64*i + 1
        local ptr, _, parent = string.unpack("<I8I4i2", data, at)
        assert(ptr == cursor-1 and parent >= -1 and parent < i)
        -- UTF-16 的零字节可能跨两个字符，只有对齐的零码元才是结尾。
        local finish = data:find("\0\0", cursor, true)
        while finish and finish - cursor <= 512 and (finish - cursor) % 2 == 1 do
            finish = data:find("\0\0", finish + 1, true)
        end
        assert(finish and finish - cursor <= 512)
        local name = names[data:sub(cursor, finish+1)]
        if name then
            assert(not found[name])
            found[name] = { index = i, parent = parent, at = at }
        end
        cursor = finish + 2
    end
    assert(cursor == #data+1)
    return found
end

local function translation(data, joint, straight_basis, wyverian)
    local qx, qy, qz, qw, x, y, z, sx, sy, sz = string.unpack("<ffffffffff", data, joint.at+16)
    assert(math.abs(sx-1) <= 1e-4 and math.abs(sy-1) <= 1e-4 and math.abs(sz-1) <= 1e-4)
    if straight_basis then
        assert(math.abs(qx) <= 1e-5 and math.abs(qy) <= 1e-5 and math.abs(qz) <= 1e-5
            and math.abs(math.abs(qw)-1) <= 1e-5)
    end
    if wyverian then
        assert(math.abs(x) < math.huge and math.abs(y) < math.huge and math.abs(z) < math.huge)
    else
        assert(math.abs(x) <= 0.15 and math.abs(y) <= 0.75 and math.abs(z) <= 0.15)
    end
    return y, z, x, qx, qy, qz, qw, sx, sy, sz
end

local function basis(qx, qy, qz, qw, sx, sy, sz)
    local length_sq = qx*qx + qy*qy + qz*qz + qw*qw
    assert(math.abs(length_sq-1) <= 1e-3)
    local norm = math.sqrt(length_sq)
    return { qx/norm, qy/norm, qz/norm, qw/norm, sx, sy, sz }
end

local function rotate(qx, qy, qz, qw, x, y, z)
    local tx, ty, tz = 2*(qy*z-qz*y), 2*(qz*x-qx*z), 2*(qx*y-qy*x)
    return x+qw*tx+qy*tz-qz*ty, y+qw*ty+qz*tx-qx*tz, z+qw*tz+qx*ty-qy*tx
end

local function to_parent(b, x, y, z)
    return rotate(b[1], b[2], b[3], b[4], x*b[5], y*b[6], z*b[7])
end

local function to_local(b, x, y, z)
    local dx, dy, dz = rotate(-b[1], -b[2], -b[3], b[4], x, y, z)
    return dx/b[5], dy/b[6], dz/b[7]
end

local function replace_floats(data, edits)
    table.sort(edits, function(a, b) return a[1] < b[1] end)
    local chunks, from = {}, 1
    for _, edit in ipairs(edits) do
        chunks[#chunks+1] = data:sub(from, edit[1]-1)
        chunks[#chunks+1] = string.pack("<f", edit[2])
        from = edit[1]+4
    end
    chunks[#chunks+1] = data:sub(from)
    return table.concat(chunks)
end

local function derive(data, rotated, decoded)
    local ok, output, reason = pcall(function()
        local joints, edits = decoded or decode(data), {}
        for _, side in ipairs({ "L_", "R_" }) do
            local thigh, knee, shin, foot = joints[side.."Thigh"], joints[side.."Knee"],
                joints[side.."Shin"], joints[side.."Foot"]
            assert(thigh and knee and shin and foot and knee.parent == thigh.index
                and shin.parent == knee.index and foot.parent == shin.index)
            translation(data, thigh, false, rotated)
            local ky, kz, _, kqx, kqy, kqz, kqw, ksx, ksy, ksz = translation(data, knee, not rotated, rotated)
            local sy, sz, sx, sqx, sqy, sqz, sqw, ssx, ssy, ssz = translation(data, shin, not rotated, rotated)
            local fy, fz, fx = translation(data, foot, false, rotated)
            local knee_basis, shin_basis
            local lower, lower_z = fy, fz
            if rotated then
                knee_basis = basis(kqx, kqy, kqz, kqw, ksx, ksy, ksz)
                shin_basis = basis(sqx, sqy, sqz, sqw, ssx, ssy, ssz)
                _, sy, sz = to_parent(knee_basis, sx, sy, sz)
                _, lower, lower_z = to_parent(knee_basis, to_parent(shin_basis, fx, fy, fz))
            end
            local upper, upper_z = ky+sy, kz+sz
            local minimum = rotated and 0 or 0.15
            assert(upper < -minimum and lower < -minimum)
            -- Split the fore/aft offset in thigh space, then cancel the
            -- knee translation in the ankle parent's bind frame.
            local shift = (upper_z+lower_z) * upper/(upper+lower) - upper_z
            if rotated and shift ~= 0 or not rotated and math.abs(shift) >= 0.001 then
                local dx, dy, dz = 0, 0, -shift
                if rotated then
                    dx, dy, dz = to_local(shin_basis, to_local(knee_basis, dx, dy, dz))
                end
                edits[#edits+1] = { knee.at+40, kz+shift }
                if dx ~= 0 then edits[#edits+1] = { foot.at+32, fx+dx } end
                if dy ~= 0 then edits[#edits+1] = { foot.at+36, fy+dy } end
                edits[#edits+1] = { foot.at+40, fz+dz }
            end
        end
        if #edits == 0 then return nil, "ordinary_basis" end
        return replace_floats(data, edits)
    end)
    if not ok then return nil, "unsupported_source" end
    return output, reason
end

function Module.derive(data)
    return derive(data, false)
end

function Module.derive_wyverian(data)
    return derive(data, true)
end

local function compose(a, b)
    local x,y,z,w = a[1],a[2],a[3],a[4]
    local u,v,s,t = b[1],b[2],b[3],b[4]
    return { w*u+x*t+y*s-z*v, w*v-x*s+y*t+z*u, w*s+x*v-y*u+z*t, w*t-x*u-y*v-z*s }
end

local function frame(x,y,z,qx,qy,qz,qw,sx,sy,sz)
    assert(x == x and y == y and z == z and math.abs(x)+math.abs(y)+math.abs(z) < 4
        and math.abs(sx-1) <= 1e-4 and math.abs(sy-1) <= 1e-4 and math.abs(sz-1) <= 1e-4)
    return {x,y,z}, basis(qx,qy,qz,qw,1,1,1)
end

local function distance(a,b)
    return math.sqrt((a[1]-b[1])^2+(a[2]-b[2])^2+(a[3]-b[3])^2)
end

local function geometry(read)
    local position, cog = read("COG")
    local _, hip = read("Hip","COG")
    -- The native human motion writes Hip translation, so do not count its bind offset.
    local parent = compose(cog,hip)
    local legs = {}
    for i,side in ipairs(sides) do
        local p,q,previous,points = position,parent,"Hip",{}
        local segment_length = 0
        for j,part in ipairs(links) do
            local name = side..part
            local t,rot = read(name,previous)
            if j >= 2 and j <= 4 then
                segment_length = segment_length + math.sqrt(t[1]^2+t[2]^2+t[3]^2)
            end
            local x,y,z = rotate(q[1],q[2],q[3],q[4],t[1],t[2],t[3])
            p,q,previous = {p[1]+x,p[2]+y,p[3]+z},compose(q,rot),name
            points[j] = p
        end
        local thigh,knee,shin,foot,toe = points[1],points[2],points[3],points[4],points[6]
        local length = distance(thigh,shin)+distance(shin,foot)
        local projected = thigh[2]-foot[2]
        assert(projected > 0 and projected <= length+1e-8)
        -- A backward Shin helper cancels some bind reach but not the native segment lengths.
        local shin_direction = (shin[1]-knee[1])*(shin[1]-thigh[1])
            + (shin[2]-knee[2])*(shin[2]-thigh[2]) + (shin[3]-knee[3])*(shin[3]-thigh[3])
        if shin_direction < 0 then length = segment_length end
        legs[i] = { demand = foot[2]-toe[2]+length-thigh[2],
            length = length, reserve = math.max(0,1-projected/length) }
    end
    return legs,parent
end

function Module.reference(transform, call)
    local good, result = pcall(function()
        return geometry(function(name, previous)
            local joint = assert(call(transform,"getJointByName(System.String)",name))
            if previous then
                local parent = assert(call(joint,"get_Parent"))
                assert(call(parent,"get_Name") == previous)
            end
            local p = assert(call(joint,"get_BaseLocalPosition"))
            local q = assert(call(joint,"get_BaseLocalRotation"))
            local s = assert(call(joint,"get_BaseLocalScale"))
            return frame(p.x,p.y,p.z,q.x,q.y,q.z,q.w,s.x,s.y,s.z)
        end)
    end)
    return good and result or nil
end

local function asset_frame(data, row)
    local qx,qy,qz,qw,x,y,z,sx,sy,sz = string.unpack("<ffffffffff",data,row.at+16)
    return frame(x,y,z,qx,qy,qz,qw,sx,sy,sz)
end

local function socket_rows(data, joints)
    local rows, hip = {}, assert(joints.Hip)
    for _,side in ipairs(sides) do
        for _,part in ipairs(socket_parts) do
            local row = assert(joints[side..part])
            local p = asset_frame(data,row)
            -- All sockets share Hip space; translating them together
            -- preserves any offset authored between the thigh and helpers.
            assert(row.parent == hip.index)
            rows[#rows+1] = { at = row.at+32, p = p }
        end
    end
    table.sort(rows,function(a,b) return a.at < b.at end)
    return rows
end

function Module.derive_reach(data, reference)
    local good, output, why = pcall(function()
        -- 基础修正只覆写等长的浮点字段，关节索引、名称、父子关系及偏移全部不变。
        local joints = decode(data)
        local base = derive(data, false, joints) or data
        local legs, hip = geometry(function(name, previous)
            local row = assert(joints[name])
            assert(not previous or row.parent == joints[previous].index)
            return asset_frame(base,row)
        end)
        local lift = math.huge
        -- Both sides share the hip: use the smaller difference so the
        -- correction does not exceed either leg's measured demand.
        for i,leg in ipairs(legs) do lift = math.min(lift,leg.demand-reference[i].demand) end
        if not (lift > 1e-6 and lift < math.huge) then return nil,"ordinary_basis" end
        local x,y,z = rotate(-hip[1],-hip[2],-hip[3],hip[4],0,lift,0)
        local edits = {}
        for _,row in ipairs(socket_rows(base,joints)) do
            local p,at = row.p,row.at
            edits[#edits+1] = {at,p[1]+x}
            edits[#edits+1] = {at+4,p[2]+y}
            edits[#edits+1] = {at+8,p[3]+z}
        end
        return replace_floats(base,edits)
    end)
    if good then return output,why end
    return nil,"unsupported_source"
end

local function matches_reach(original,current)
    if #original ~= #current then return false end
    local joints = decode(original)
    local base = derive(original, false, joints) or original
    local from, shift = 1
    for _,row in ipairs(socket_rows(base,joints)) do
        if base:sub(from,row.at-1) ~= current:sub(from,row.at-1) then return false end
        local x,y,z = string.unpack("<fff",current,row.at)
        local delta = {x-row.p[1],y-row.p[2],z-row.p[3]}
        shift = shift or delta
        if not (distance(shift,delta) <= 1e-6) then return false end
        from = row.at+12
    end
    local _, cog = asset_frame(base,joints.COG)
    local _, hip = asset_frame(base,joints.Hip)
    local q = compose(cog,hip)
    local x,y,z = rotate(q[1],q[2],q[3],q[4],shift[1],shift[2],shift[3])
    return y > 0 and y < math.huge and math.abs(x)+math.abs(z) < 1e-6
        and base:sub(from) == current:sub(from)
end

function Module.new(resource, cache, files, metrics)
    local prefix = "WMP_AdultLeg1_"
    local resolve, retain = cache.new({
        maximum_bytes = resource.maximum_bytes, source_path = resource.source_path,
        key = resource.key, private_name = resource.private_name,
        basis_key = function() return prefix end,
        derive = Module.derive,
        matches_variant = function(original, current) return Module.derive(original) == current end,
    }, files, prefix, metrics)
    local reach_prefix = "WMP_HumanReach1_"
    local resolve_reach, retain_reach = cache.new({
        maximum_bytes = resource.maximum_bytes, source_path = resource.source_path,
        key = resource.key, private_name = resource.private_name,
        basis_key = function(reference) return "reach:" .. string.pack("<dd",
            reference[1].demand,reference[2].demand) end,
        derive = Module.derive_reach,
        matches_variant = matches_reach,
    }, files, reach_prefix, metrics and (function()
        metrics.reach = {}
        return metrics.reach
    end)())

    return function(data, current_path, eligible, reference)
        if data.FixBone == false or type(data.FbxPath) ~= "string" then return data end
        local current = resource.private_name(current_path, prefix)
        local current_reach = resource.private_name(current_path, reach_prefix)
        local path
        if current_reach then
            path = retain_reach(data.FbxPath,current_path)
        elseif current then
            path = retain(data.FbxPath, current_path)
        end
        local retained = path ~= nil
        if not path and eligible() then
            local original = reference and reference()
            if original then path = resolve_reach(data.FbxPath,original) end
            if not path then path = resolve(data.FbxPath) end
        end
        if not path then return data end
        local result = {}
        for k, v in pairs(data) do result[k] = v end
        result.FbxPath = path
        if retained then result.FixBone = false end
        return result
    end
end

return Module
