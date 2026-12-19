-- Private FBXSKEL proxies for the render mapping; original IK joints are untouched.
local Module = { prefix = "WMP_SmallHeel5_" }
local native_small_prefix = "WMP_SmallHeel9_"
local attached_small_prefix = "WMP_SmallHeel11_"
local shared_small_prefix = "WMP_SmallHeel12_"
local adult_prefix = "WMP_AdultSole3_"
local adult_support_prefix = "WMP_AdultSole7_"
local measured_prefix = "WMP_AdultSole9_"
-- Native RYUJIN_SML ankle and toe bind, from the original ch04_207 rig.
local small_foot_x, small_foot_y, small_foot_z, small_foot_w = -.37940952, .04995021, -.12059048, .91597563
local small_toe_x, small_toe_w = -.57357651, .819152
local hashes = {
    L = {0xe4d0ac52,0x60efa59c,0x316f3847},
    R = {0x170f394f,0xd1fbb574,0x538a6304},
}
local suffixes = { "SoleHeel", "SoleFront", "SoleToe" }
local function wide(value) return value:gsub(".", "%0\0") .. "\0\0" end
local support_hash, root_hash = 0xbc4668b8, 0xaba7de3c
local cog_name, support_name = wide("COG"), wide("WMP_AdultSupport")
local names = {}
for _, side in ipairs({ "L", "R" }) do
    for _, name in ipairs({ "Foot", "Instep", "Toe", "SoleHeel", "SoleFront", "SoleToe" }) do
        local joint = side .. "_" .. name
        names[wide(name:sub(1,4) == "Sole" and "WMP_" .. joint or joint)] = joint
    end
end

local linked_joints = {
    {"L_Thigh", 0x0444f390, "WMP_L_ChainThigh", 0x28283ba6},
    {"L_Knee",  0x12d8c876, "WMP_L_ChainKnee",  0x79913b3b},
    {"L_Shin",  0x0bd29dfe, "WMP_L_ChainShin",  0x2110c298},
    {"R_Thigh", 0xa38aa67d, "WMP_R_ChainThigh", 0x3d49b6b3},
    {"R_Knee",  0x817df63b, "WMP_R_ChainKnee",  0x0de1beec},
    {"R_Shin",  0xae62e71b, "WMP_R_ChainShin",  0x62d2fecc},
}
for _, link in ipairs(linked_joints) do
    names[wide(link[1])], names[wide(link[3])] = link[1], link[3]
end

local function append_linked_leg(rows, index, joints, seen)
    local first = #rows
    assert(first + #linked_joints <= 2048)
    for k, link in ipairs(linked_joints) do
        local parent = joints[link[1]]
        assert(parent and string.unpack("<I4", parent.record) == link[2]
            and not joints[link[3]] and seen[link[4]] == nil)
        local mirror = first + (k <= 3 and k+2 or k-4)
        rows[#rows+1] = {name=wide(link[3]),
            record=string.pack("<I4i2I2ffffffffffI8", link[4], parent.index, mirror,
                0,0,0,1, 0,0,0, 1,1,1,0)}
        index[#index+1] = {link[4], first+k-1}
    end
end

local function decode(data)
    assert(type(data) == "string" and #data >= 48 and #data <= 2*1024*1024)
    local ver, magic, zero, start, index, n, reserved = string.unpack("<I4I4I8I8I8I8I8", data)
    assert(ver == 7 and magic == 1852599155 and zero == 0 and reserved == 0
        and start == 48 and n >= 6 and n <= 2042 and index == start+n*64 and index+n*8 < #data)
    local rows, table_rows, lookup, seen = {}, {}, {}, {}
    local cursor = index+n*8+1
    for i = 0, n-1 do
        local offset = start+i*64+1
        local ptr, key, parent, symmetry = string.unpack("<I8I4i2I2", data, offset)
        assert(ptr == cursor-1 and parent >= -1 and parent < i and (symmetry < n or symmetry == 65535)
            and not seen[key])
        local finish = cursor
        while finish+1 <= #data and finish-cursor <= 512 and data:sub(finish,finish+1) ~= "\0\0" do
            finish = finish + 2
        end
        assert(finish+1 <= #data and finish-cursor <= 512)
        local encoded = data:sub(cursor, finish+1)
        local name = names[encoded]
        local row = { name = encoded, record = data:sub(offset+8,offset+63), index = i, parent = parent }
        if name then assert(not lookup[name]); lookup[name] = row end
        rows[i+1], seen[key] = row, i
        cursor = finish + 2
    end
    assert(cursor == #data+1)
    local prior = -1
    for i = 0, n-1 do
        local key, j = string.unpack("<I4I4", data, index+i*8+1)
        assert(key > prior and seen[key] == j)
        table_rows[i+1], prior = {key,j}, key
    end
    return rows, table_rows, lookup, seen
end

local function multiply(ax, ay, az, aw, bx, by, bz, bw)
    return aw*bx+ax*bw+ay*bz-az*by, aw*by-ax*bz+ay*bw+az*bx,
        aw*bz+ax*by-ay*bx+az*bw, aw*bw-ax*bx-ay*by-az*bz
end

local function native_small_records(side, f, a, b)
    local ax,ay,az,aw,_,apy,apz = string.unpack("<fffffff",a.record,9)
    local bx,by,bz,bw,tx,ty,tz = string.unpack("<fffffff",b.record,9)
    local dx,dy,dz = 2*(ay*tz-az*ty),2*(az*tx-ax*tz),2*(ax*ty-ay*tx)
    local y,z = apy+ty+aw*dy+az*dx-ax*dz, apz+tz+aw*dz+ax*dy-ay*dx
    assert(y*y+z*z > 1e-8)
    -- Turn the authored ankle-to-toe axis onto the native downward axis.
    local angle = .5*math.atan(z,-y)
    local s,c = math.sin(angle),math.cos(angle)
    local qx,qy,qz,qw = multiply(s,0,0,c,multiply(ax,ay,az,aw,bx,by,bz,bw))
    qx,qy,qz,qw = multiply(-small_toe_x,0,0,small_toe_w,qx,qy,qz,qw)
    local front = a.record:sub(9)
    local toe = string.pack("<ffffffffffI8",qx,qy,qz,qw,0,0,0,1,1,1,0)
    local sign = side == "L" and 1 or -1
    local function bind(row, x,y,z,w, vertical)
        row.record = row.record:sub(1,8)..string.pack("<fffffff",x,y,z,w,0,vertical,0)..row.record:sub(37)
    end
    bind(f,small_foot_x,sign*small_foot_y,sign*small_foot_z,small_foot_w,-.13)
    bind(a,0,0,0,1,0)
    bind(b,small_toe_x,0,0,small_toe_w,-.10)
    return s,c,front,toe
end

local function with_parent(row, parent)
    local hash, _, mirror = string.unpack("<I4i2I2",row.record)
    row.record = string.pack("<I4i2I2",hash,parent,mirror)
        .. row.record:sub(9)
end

local function joint_name(wide_name)
    local units, offset = {}, 1
    while offset < #wide_name do
        local value
        value, offset = string.unpack("<I2",wide_name,offset)
        if value == 0 then break end
        if value >= 0xd800 and value <= 0xdbff then
            local low
            low, offset = string.unpack("<I2",wide_name,offset)
            assert(low >= 0xdc00 and low <= 0xdfff)
            value = 0x10000+((value-0xd800)<<10)+low-0xdc00
        end
        units[#units+1] = value
    end
    return utf8.char(table.unpack(units))
end

-- The shared driver helper must stay available to original animations. The
-- equip carrier can instead follow the copy using its own authored bind.
local sole_helpers = {
    L_Foot_HJ_00={0xbeb4a7a7,"WMP_L_SoleHelper0",0xa0ae5d28,"L_Foot"},
    L_Foot_HJ_01={0xb69b65de,"WMP_L_SoleHelper1",0xbe0f7c89,"L_Foot"},
    R_Foot_HJ_00={0x34de52ff,"WMP_R_SoleHelper0",0xebd10689,"R_Foot"},
    R_Foot_HJ_01={0x74eab84d,"WMP_R_SoleHelper1",0x2ba0a279,"R_Foot"},
}

local function attach_small_render_children(rows,index,joints,original_count,original_joint,seen)
    local follow, protected, by_name = {}, {}, {}
    for ordinal, row in ipairs(rows) do by_name[row.name]=ordinal-1 end
    for _, side in ipairs({"L_","R_"}) do
        for part, proxy in pairs({Thigh="ChainThigh",Knee="ChainKnee",Shin="ChainShin",
                Foot="SoleHeel",Instep="SoleFront",Toe="SoleToe"}) do
            local original = joints[side..part].index
            follow[original] = assert(by_name[wide("WMP_"..side..proxy)])
            protected[original] = true
        end
    end
    local moved, ordinary, attachments, shared = {}, {}, {}, {}
    for ordinal, row in ipairs(rows) do
        local from = ordinal-1
        local parent = string.unpack("<i2",row.record,5)
        local display_parent = follow[parent]
        if ordinal <= original_count and not protected[from] and (display_parent or moved[parent]) then
            local name = joint_name(row.name)
            if not original_joint(name) then
                moved[from] = true
                if display_parent then with_parent(row,display_parent) end
            else
                local helper = sole_helpers[name]
                if helper and parent == joints[helper[4]].index and not seen[helper[3]]
                    and string.unpack("<I4",row.record)==helper[1] and #rows+#shared<2048 then
                    shared[#shared+1] = {name=wide(helper[2]),
                        record=string.pack("<I4i2I2",helper[3],display_parent,65535)..row.record:sub(9)}
                end
            end
        end
        local group = moved[from] and attachments or ordinary
        group[#group+1] = from
    end
    for _, row in ipairs(shared) do
        local ordinal = #rows
        rows[ordinal+1],ordinary[#ordinary+1] = row,ordinal
        index[#index+1] = {string.unpack("<I4",row.record),ordinal}
    end
    if #attachments == 0 then return rows,index,#shared>0 end
    local order, ids = ordinary, {}
    for _, old in ipairs(attachments) do order[#order+1] = old end
    for i, old in ipairs(order) do ids[old]=i-1 end
    local reordered, sorted_index = {}, {}
    for i, old in ipairs(order) do
        local row = rows[old+1]
        local hash, parent, mirror = string.unpack("<I4i2I2",row.record)
        parent = parent == -1 and -1 or assert(ids[parent])
        mirror = mirror == 65535 and mirror or assert(ids[mirror])
        assert(parent < i-1)
        row.record = string.pack("<I4i2I2",hash,parent,mirror)..row.record:sub(9)
        reordered[i],sorted_index[i] = row,{hash,i-1}
    end
    return reordered,sorted_index,#shared>0
end

local function add_adult_support(rows, index, seen)
    if #rows >= 2042 or seen[support_hash] or not seen[root_hash] then return false end
    local cog
    for _, row in ipairs(rows) do
        if row.name == cog_name then
            if cog then return false end
            cog = row
        end
    end
    if not cog or cog.parent ~= seen[root_hash] then return false end

    -- Zero bind preserves the authored pose. The native constraints own placement.
    local at, parent = cog.index, cog.parent
    for _, row in ipairs(rows) do
        local hash, previous, mirror = string.unpack("<I4i2I2", row.record)
        row.parent = row == cog and at or previous >= at and previous + 1 or previous
        if mirror ~= 65535 and mirror >= at then mirror = mirror + 1 end
        if row.index >= at then row.index = row.index + 1 end
        row.record = string.pack("<I4i2I2", hash, row.parent, mirror) .. row.record:sub(9)
    end
    for _, entry in ipairs(index) do
        if entry[2] >= at then entry[2] = entry[2] + 1 end
    end
    table.insert(rows, at + 1, { name = support_name,
        record = string.pack("<I4i2I2ffffffffffI8", support_hash, parent, 65535,
            0,0,0,1, 0,0,0, 1,1,1, 0) })
    index[#index+1] = {support_hash, at}
    return true
end


local function rotate_vector(qx,qy,qz,qw,x,y,z)
    local a,b,c=2*(qy*z-qz*y),2*(qz*x-qx*z),2*(qx*y-qy*x)
    return x+qw*a+qy*c-qz*b,y+qw*b+qz*a-qx*c,z+qw*c+qx*b-qy*a
end

-- Only the driver toe is an IK target. The render proxy keeps the shoe bind.
local leg_links={"Foot","Shin","Knee","Thigh"}
local function adult_toe_anchor(rows, foot, instep, toe, side)
    local leg_x,leg_y,leg_z,leg_index=0,0,0,1
    local fx,fy,fz,fw=0,0,0,1
    local ancestor=foot
    while ancestor do
        local x,y,z,w,px,py,pz,sx,sy,sz=string.unpack("<ffffffffff",ancestor.record,9)
        if not (math.abs(x*x+y*y+z*z+w*w-1)<1e-5 and math.abs(sx-1)<1e-5
            and math.abs(sy-1)<1e-5 and math.abs(sz-1)<1e-5) then return end
        leg_x,leg_y,leg_z=rotate_vector(x,y,z,w,leg_x,leg_y,leg_z)
        if leg_index<=4 then
            if names[ancestor.name]~=side.."_"..leg_links[leg_index] then return end
            if leg_index<4 then leg_x,leg_y,leg_z=leg_x+px,leg_y+py,leg_z+pz end
            leg_index=leg_index+1
        end
        fx,fy,fz,fw=multiply(x,y,z,w,fx,fy,fz,fw)
        local parent=string.unpack("<i2",ancestor.record,5)
        ancestor=rows[parent+1]
    end
    local ax,ay,az,aw,apx,apy,apz=string.unpack("<fffffff",instep.record,9)
    local tx,ty,tz=string.unpack("<fff",toe.record,25)
    local x,y,z=rotate_vector(ax,ay,az,aw,tx,ty,tz)
    local _,drop,forward=rotate_vector(fx,fy,fz,fw,x+apx,y+apy,z+apz)
    local stock_forward=0.084302038
    if drop >= 0 then return end
    if forward <= stock_forward then return {demand=0,apply=function() end} end
    local target_forward = stock_forward
    local advance = forward - target_forward
    local projected = -leg_y
    if leg_index ~= 5 or projected <= 0 then return end
    -- Recover the chord lost by bringing the ankle back to the native line.
    local demand=advance*(2*0.113008355185*projected+advance)
    local delta_y=demand/(math.sqrt(projected*projected+demand)+projected)
    local ux,uy,uz,uw=multiply(fx,fy,fz,fw,ax,ay,az,aw)
    local function apply(lift, target)
        local dx,dy,dz=rotate_vector(-ux,-uy,-uz,uw,0,lift,target-forward)
        toe.record=toe.record:sub(1,24)..string.pack("<fff",tx+dx,ty+dy,tz+dz)..toe.record:sub(37)
    end
    return {demand=delta_y,target=target_forward,apply=apply}
end

local function with_rotation(binary, q)
    return string.pack("<ffff",q.x,q.y,q.z,q.w) .. binary:sub(17)
end

function Module.derive(data, adult, native_small, adult_support, original_joint, measured)
    local ok, output, support, shared = pcall(function()
        local rows, index, joints, seen = decode(data)
        local shared_sole
        local has_support = adult and adult_support and add_adult_support(rows, index, seen)
        local anchor_plans = {}
        local n = #rows
        -- The adult correction belongs to the NPC rig, not the outfit.
        local half_angle = adult and not measured and math.rad(7.5) or 0
        for ordinal, side in ipairs({ "L", "R" }) do
            local f, a, b = joints[side.."_Foot"], joints[side.."_Instep"], joints[side.."_Toe"]
            assert(f and a and b and a.parent == f.index and b.parent == a.index)
            for index, suffix in ipairs(suffixes) do
                assert(not joints[side.."_"..suffix] and seen[hashes[side][index]] == nil)
            end
            for _, row in ipairs({ f, a, b }) do
                local x,y,z = string.unpack("<fff", row.record, 37)
                assert(math.abs(x-1)<1e-4 and math.abs(y-1)<1e-4 and math.abs(z-1)<1e-4)
                if row ~= f then
                    local qx,qy,qz,qw,px,py,pz = string.unpack("<fffffff", row.record, 9)
                    assert(math.abs(qx*qx+qy*qy+qz*qz+qw*qw-1)<1e-3
                        and math.abs(px)<math.huge and math.abs(py)<math.huge and math.abs(pz)<math.huge)
                end
            end
            local first = n + (ordinal-1)*3
            local opposite = n + (2-ordinal)*3
            local s,c = math.sin(half_angle),math.cos(half_angle)
            local front, toe, toe_parent = a.record:sub(9), b.record:sub(9), first+1
            if measured then
                -- The authored position remains in each child. The Hunter
                -- animation supplies rotation at full weight in the reference.
                front = with_rotation(front, measured[side].instep)
                toe = with_rotation(toe, measured[side].toe)
            end
            if has_support then anchor_plans[ordinal]=adult_toe_anchor(rows,f,a,b,side) end
            if native_small then
                s,c,front,toe = native_small_records(side,f,a,b)
                toe_parent = b.index
            end
            local records = {
                string.pack("<I4i2I2ffffffffffI8", hashes[side][1], f.index, opposite,
                    s,0,0,c, 0,0,0, 1,1,1, 0),
                string.pack("<I4i2I2", hashes[side][2], first, opposite+1)..front,
                string.pack("<I4i2I2", hashes[side][3], toe_parent, opposite+2)..toe,
            }
            for k, suffix in ipairs(suffixes) do
                rows[#rows+1] = { name = wide("WMP_"..side.."_"..suffix), record = records[k] }
                index[#index+1] = {hashes[side][k], first+k-1}
            end
        end
        if has_support then
            local left,right=anchor_plans[1],anchor_plans[2]
            if left and right then
                -- Two feet share a hip. Neither may ask the other to reach farther.
                local lift = math.min(left.demand,right.demand)
                left.apply(lift,left.target)
                right.apply(lift,right.target)
            elseif left then
                left.apply(left.demand,left.target)
            elseif right then
                right.apply(right.demand,right.target)
            end
        end
        if native_small and not adult then
            append_linked_leg(rows,index,joints,seen)
            if original_joint then
                rows,index,shared_sole = attach_small_render_children(rows,index,joints,n,original_joint,seen)
            end
        end
        table.sort(index, function(a,b) return a[1]<b[1] end)
        local offset = 48+#rows*64
        local buffer = { string.pack("<I4I4I8I8I8I8I8",7,1852599155,0,48,offset,#rows,0) }
        local cursor = offset+#rows*8
        for _, row in ipairs(rows) do
            buffer[#buffer+1] = string.pack("<I8",cursor)..row.record
            cursor = cursor+#row.name
        end
        for _, row in ipairs(index) do buffer[#buffer+1] = string.pack("<I4I4",row[1],row[2]) end
        for _, row in ipairs(rows) do buffer[#buffer+1] = row.name end
        return table.concat(buffer),has_support,shared_sole
    end)
    if ok then return output,support,shared end
end

function Module.current_name(path, adult)
    if type(path) ~= "string" or #path > 320 then return nil end
    path = path:gsub("\\", "/"):gsub("^@", ""):lower():gsub("%.fbxskel%.7$", ".fbxskel")
    local folder, file = path:match("^([^/]+)/([^/]+)$")
    if folder ~= "bonesystem" and folder ~= "wmpskeleton" then return nil end
    if adult then
        local version, source, key = file:match("^wmp_adultsole([12345789])_([0-9a-f]+)_([0-9a-f]+)%.fbxskel$")
        if source and #source == 16 and #key == 16 then
            return "WMP_AdultSole" .. version .. "_" .. source .. "_" .. key, source, key, version
        end
        return nil
    end
    local version, source, key = file:match("^wmp_smallheel(%d+)_([0-9a-f]+)_([0-9a-f]+)%.fbxskel$")
    if source and #source == 16 and #key == 16
        and (version == "11" or version == "12" or #version == 1 and ("234589"):find(version,1,true)) then
        return "WMP_SmallHeel" .. version .. "_" .. source .. "_" .. key, source, key, version
    end
end

-- 只保存原生关节名和髋部绑定位，挂骨后不再持有原先的 Joint。
function Module.capture_native_basis(transform, read)
    local joints = read(transform, "get_Joints")
    local count = read(joints, "get_Length")
    if type(count) ~= "number" or count % 1 ~= 0 or count < 1 or count > 2048 then return end
    local names, sockets = {}, {}
    for i = 0, count - 1 do
        local joint = read(joints, "get_Item", i)
        local name = read(joint, "get_Name")
        if type(name) ~= "string" or name == "" then return end
        names[name] = true
        local side = name == "L_Thigh" and "L" or name == "R_Thigh" and "R"
        if side then
            local p = read(joint, "get_BaseLocalPosition")
            if not p or read(read(joint, "get_Parent"), "get_Name") ~= "Hip" then return end
            sockets[side] = {x=p.x, y=p.y, z=p.z}
        end
    end
    if sockets.L and sockets.R then return {names=names, sockets=sockets} end
end

function Module.new(io_api, resource, adult, adult_leg_bind, native_small, adult_support, measured)
    local selected, source_keys, retained = {}, {}, {}
    local function read(path) return path and io_api.read(path, resource.maximum_bytes) end
    local function key(source, raw)
        if source_keys[source] == nil then
            local original = raw or read(resource.source_path(source))
            source_keys[source] = original and resource.key(original) or false
        end
        return source_keys[source]
    end
    local function copy(data, name, keep)
        local result = {}
        for k,v in pairs(data) do result[k] = v end
        result.FbxPath = name
        if keep then result.FixBone = false end
        return result
    end
    local function select(data, original, original_rig, original_joint)
        local source = data.FbxPath
        if data.FixBone == false or type(source) ~= "string" or type(original) ~= "string" then return data end
        local memo = original .. "\0" .. source .. "\0" .. (original_rig or "")
            .. (original_joint and "\0native-topology" or "")
        if selected[memo] == nil then
            local ok, name = pcall(function()
                local raw = read(resource.source_path(source))
                -- Reuse the adult bind correction before appending the render proxies.
                local bind = adult and raw and adult_leg_bind and adult_leg_bind(raw) or raw
                local attached, shared
                if original_joint and bind then
                    local _
                    attached,_,shared = Module.derive(bind,false,true,false,original_joint)
                end
                local adapted = attached or native_small and bind and Module.derive(bind,false,true)
                local result, support = adapted, false
                -- Preserve the ordinary equipment mapping if a native small shoe chain cannot be built.
                if not result and bind and not native_small then
                    result, support = Module.derive(bind, adult, false, adult_support, nil, measured)
                end
                local input = result and key(original, source == original and raw or nil)
                if not input then return nil end
                local name = (adult and (measured and support and measured_prefix
                    or support and adult_support_prefix or adult_prefix)
                    or shared and shared_small_prefix or attached and attached_small_prefix
                    or adapted and native_small_prefix or Module.prefix)
                    .. input .. "_" .. resource.key(result)
                local path = resource.source_path(name)
                local existing = read(path)
                if existing == result or existing == nil and io_api.write_new(path,result) == true
                    and read(path) == result then return name end
            end)
            selected[memo] = ok and name or false
        end
        return selected[memo] and copy(data,selected[memo]) or data
    end
    local function retain(data, path)
        local name, source, expected = Module.current_name(path, adult)
        if not name then return data end
        local memo = tostring(data.FbxPath) .. "\0" .. name
        if retained[memo] == nil then
            local ok, valid = pcall(function()
                if type(data.FbxPath) ~= "string" or key(data.FbxPath) ~= source then return false end
                local result = read(resource.source_path(name))
                return result ~= nil and resource.key(result) == expected
            end)
            retained[memo] = ok and valid == true
        end
        if not retained[memo] then return data, "private_resource_unconfirmed" end
        return copy(data,name,true), "private_resource_retained"
    end
    return select, retain
end

-- Private setup audit; appended to the sealed test106 forefoot module.
function Module.project_adult_driver(data, terms)
    local _, _, joints, seen = decode(data)
    if not seen[support_hash] then return nil end
    local result = {}
    for _, side in ipairs({"L", "R"}) do
        local foot, instep, toe = joints[side.."_Foot"], joints[side.."_Instep"], joints[side.."_Toe"]
        assert(foot and instep and toe and instep.parent == foot.index and toe.parent == instep.index)
        local qx,qy,qz,qw,px,py,pz = string.unpack("<fffffff", instep.record, 9)
        local tx,ty,tz = string.unpack("<fff", toe.record, 25)
        local x,y,z = rotate_vector(qx,qy,qz,qw,tx,ty,tz)
        x,y,z = x+px,y+py,z+pz
        local lo,hi = math.huge,-math.huge
        for _, row in ipairs(terms[side]) do
            local v = x*row[1]+y*row[2]+z*row[3]-row[4]
            assert(math.abs(v) < math.huge, "invalid standing projection")
            lo,hi = math.min(lo,v),math.max(hi,v)
        end
        assert(lo <= hi, "missing standing projection")
        result[side] = (lo+hi)/2
    end
    return result
end

-- 原生站姿不同相位的方向与原始锚点，只用于投影。偏移量来自本套脚链，分别按左右脚计算。
-- 每行是同一原生站姿的局部前向轴 XYZ 和原始投影（米），不含外观、角色或版本条件。
local adult_forward_basis = {
    L = {
        {-0.24187217107157094, -0.1706805490213265, 0.9551785189413043, 0.04347736366656143},
        {-0.23912734833611698, -0.1718842932395796, 0.9556536511808384, 0.03857845797432292},
        {-0.2290811592977629, -0.16788759170136897, 0.9588198887212902, 0.03957719127914338},
        {-0.22866820023868484, -0.16541528501070157, 0.9593480274042518, 0.042233831825688045},
        {-0.23730516881995942, -0.16433161978412947, 0.9574347892104478, 0.045769920866544994},
        {-0.244145747603411, -0.16639638578763283, 0.9553560052273626, 0.046293791794912706},
        {-0.23795045388147995, -0.1713060052620417, 0.9560511670714905, 0.04382670361816698},
        {-0.227035331503993, -0.17592892503185426, 0.9578642761821781, 0.04140955485273608},
        {-0.2203943822471275, -0.1770712139672312, 0.9592038894093777, 0.041714299882940176},
        {-0.22439531388219586, -0.17599407996182098, 0.9584742181853944, 0.044209869617949385},
        {-0.24131676595579304, -0.17482779374661445, 0.9545687303711181, 0.04576133244562682},
        {-0.24509705982835658, -0.17358451612883863, 0.9538321901801239, 0.045651654542432425},
        {-0.2357123435534223, -0.17357056774668228, 0.9561971287912591, 0.043887083798849764},
        {-0.2298527898416285, -0.17096464484786172, 0.9580912196727744, 0.04056822358515355},
        {-0.2251839601720041, -0.16794535748525508, 0.9597325361684907, 0.03872537169449667},
        {-0.22155246980023008, -0.16377170581067563, 0.9612977330157811, 0.044379160815099766},
        {-0.22182229930025257, -0.16549849418150125, 0.960939704641662, 0.04606487909675591},
        {-0.2298004110138643, -0.17069276052909027, 0.9581522596126452, 0.04248480921402927},
        {-0.23564353369356508, -0.17137046325955846, 0.9566108348490592, 0.040102568176666575},
        {-0.24212933032158834, -0.1733797944278978, 0.9546270655508147, 0.03759623889711476},
        {-0.2475922081812855, -0.1739413086313732, 0.9531225102784638, 0.03611356029765865},
        {-0.2483450867075969, -0.1697176070368112, 0.9536879215812133, 0.04225211303457177},
        {-0.24470261736060334, -0.1649214736656059, 0.9554692755818135, 0.046966108786813045},
        {-0.23685971699335448, -0.16489111981522908, 0.9574488984128124, 0.04660262105911553},
        {-0.22984019813055928, -0.16205221038043377, 0.9596418938510975, 0.04556428853233622},
        {-0.2160683261087489, -0.1554637217206441, 0.9639219416951402, 0.04686552281436038},
        {-0.22143832299693747, -0.16122636920656064, 0.9617541925984905, 0.041665201916395},
        {-0.22703158749483546, -0.16580991583907934, 0.9596685522038388, 0.03997483608284915},
        {-0.24077280728501363, -0.1650669275390832, 0.9564420341583177, 0.04550197237297938},
        {-0.23702111004768311, -0.16977350567831245, 0.9565552520170802, 0.04558498615761292},
        {-0.23296431908431378, -0.17255246313291134, 0.9570544778121814, 0.0399047023720905},
        {-0.24433824205771715, -0.16754324435862483, 0.9551063211694971, 0.04450769188866293},
        {-0.2417277559793241, -0.16981513003899973, 0.9553693074403417, 0.044069808385934876},
        {0.05285721985121175, -0.309820080917637, 0.9493248294286784, 0.07935453531386477},
        {0.056917337783065604, -0.3110439577648021, 0.9486896610576592, 0.07772094174877367},
        {0.060976585067826695, -0.3122585262975337, 0.9480382211851791, 0.07608396124264279},
        {0.06110840559919389, -0.31033146497069947, 0.9486622921852981, 0.07716998192506375},
        {0.060404836771621125, -0.30773809181754835, 0.9495517482154872, 0.07883391621043892},
        {0.05970060147125718, -0.30514537572148964, 0.9504326056379595, 0.08041252711726549},
        {0.060139114625622166, -0.30323744374142025, 0.9510154255348411, 0.08191342518953812},
        {0.059818394592309546, -0.302589134373749, 0.9512421223996255, 0.08311268084252743},
        {0.0593300022493421, -0.30184188136207013, 0.9515100785009578, 0.08440329380471867},
        {0.057340966920402234, -0.3002112235139777, 0.952147695890125, 0.08650282636411744},
        {0.05535481700968817, -0.29857476860409043, 0.9527795924487665, 0.08539766888950165},
        {0.0523132550961557, -0.29940037765016864, 0.9526923623101954, 0.08234684068645422},
        {0.05068704885981537, -0.2999315492185982, 0.9526131895272152, 0.08081764810342477},
        {0.04872480711426756, -0.30137267576266435, 0.9522606804207183, 0.07869208726971133},
        {0.048126668303049486, -0.3040879869144506, 0.9514275169514308, 0.07652979537016283},
        {0.04824091976951935, -0.3074134710148554, 0.9503524459369743, 0.07608029730713042},
        {0.04835535781257888, -0.31073586153110233, 0.9492654969655967, 0.07563115776796889},
        {0.04846994071815949, -0.31405521978398926, 0.9481666434615851, 0.07518241534435903},
        {0.050176193941462305, -0.3165139279247079, 0.9472598814429025, 0.07521931189571451},
        {0.052722513155204036, -0.31851616833875024, 0.9464500975293942, 0.07551530901479159},
        {0.05522740925856173, -0.3145699486562573, 0.9476263402148479, 0.07863232003043946},
        {0.05490325299121277, -0.31182322099597076, 0.9485525350019792, 0.08014168221800849},
        {0.054970841807117234, -0.30917176874727487, 0.9494161489887869, 0.08153995745125447},
        {0.05761901543022449, -0.30715287783606, 0.949914290185108, 0.08221055175318669},
        {0.05564087966003257, -0.3013690674476003, 0.9518827541753351, 0.08487074387657143},
        {0.05331185077998639, -0.29529026461411223, 0.9539190249651905, 0.08636645987815496},
        {0.050870585513799194, -0.29040036869553176, 0.9555520966388917, 0.08618471661377897},
        {0.04953662207947812, -0.2978787536774321, 0.9533175605119915, 0.08196503266956136},
        {0.05011966251524027, -0.29982604266343865, 0.9526764212313328, 0.08132939524032778},
        {0.05051350279770147, -0.30212055265930643, 0.9519304374248898, 0.08045392928565617},
        {0.0503374895982989, -0.30415589573536433, 0.9512914002714203, 0.08016232246744484},
        {0.04974184869470752, -0.3060033302983855, 0.9507300933149903, 0.08044280537431578},
        {0.05285721985121175, -0.309820080917637, 0.9493248294286784, 0.07935453531386477},
        {-0.15494812001658292, -0.16676856552052616, 0.973745000324804, 0.04254031596047082},
        {-0.15321115868862134, -0.16850752629370136, 0.973720470379291, 0.04172322579912889},
        {-0.1445784717036324, -0.16665188095425754, 0.9753585064448098, 0.0431718375100896},
        {-0.1450903284497257, -0.1652557167867557, 0.9755200380615696, 0.0448158729706573},
        {-0.15462602693436475, -0.16386319780516584, 0.9742893021066987, 0.046549902060735254},
        {-0.1612773436338122, -0.16386190109625653, 0.9732106122518096, 0.04676364586275704},
        {-0.15711530140883612, -0.16604013056806716, 0.9735221913773459, 0.04473255844287276},
        {-0.14548830187575432, -0.17143560838084643, 0.9743936505316515, 0.04022022622588206},
        {-0.1383524656587763, -0.17041958476148994, 0.9756104552411577, 0.040871541140074366},
        {-0.14107568806043072, -0.16855541957584647, 0.975544320248899, 0.042750576996832185},
        {-0.15829489990226564, -0.16808451519509682, 0.9729801233409449, 0.04434023722566239},
        {-0.16261990449860786, -0.16933122426853647, 0.9720502575219978, 0.043814825877889554},
        {-0.15372581173213562, -0.17218434273544136, 0.9729958514423688, 0.04133077412707503},
        {-0.1491608012357444, -0.17435733854166485, 0.9733193586235598, 0.03853874649705484},
        {-0.14486034740948994, -0.17624615441649916, 0.9736286626850083, 0.035755568021503745},
        {-0.1443999562276186, -0.16978559117743997, 0.9748443494578964, 0.0394323064837688},
        {-0.14315389501662137, -0.16660327069640857, 0.9755769126700515, 0.04208732742560582},
        {-0.1487495136291529, -0.1680880917728768, 0.9744844665766836, 0.04187048323147943},
        {-0.1582554499626182, -0.17232990894322076, 0.9722435986113513, 0.039822956253274325},
        {-0.16860124914898228, -0.17794389820074075, 0.9694893438705383, 0.03678146708131452},
        {-0.17788493030729974, -0.18205212440308594, 0.9670646180943083, 0.034785921715322174},
        {-0.18063698021621977, -0.18081560369149924, 0.9667864287628596, 0.03641811537846906},
        {-0.16774788820255704, -0.1766808019294525, 0.9698683107686054, 0.039336113054399394},
        {-0.1666482496952473, -0.16823232815382133, 0.971558667625098, 0.042774161267337046},
        {-0.15538496501078944, -0.15788143916342395, 0.9751558664215081, 0.04514719548292371},
        {-0.13061406227021694, -0.1437387041497355, 0.9809582823273508, 0.04792665620338719},
        {-0.13103787683930285, -0.158792745673285, 0.9785775077912771, 0.0390790140934658},
        {-0.14816737658718795, -0.1682519169962326, 0.9745448788754487, 0.03894006655621683},
        {-0.15984425283032874, -0.1766318015483047, 0.9712111106854752, 0.03951722825346926},
        {-0.14479682453515696, -0.16873222078012529, 0.9749683673202645, 0.043608181123461556},
        {-0.14130860096731837, -0.17315459622157436, 0.9747047579139044, 0.0384559202608621},
        {-0.15526251981415548, -0.16740289705319988, 0.9735860619375949, 0.04223827935454322},
        {-0.15493542960767503, -0.16674329611386512, 0.9737513470354582, 0.042545109190218824},
    },
    R = {
        {0.20631120093112604, -0.16502875420312185, 0.9644693871018003, 0.042599839840581535},
        {0.20826685286085303, -0.1622060590466915, 0.9645279220468307, 0.039420853130387776},
        {0.21725784197036113, -0.15323685666967207, 0.9640111492407024, 0.04353886461889486},
        {0.21668417440014925, -0.14705267102111497, 0.9651028341633245, 0.04735544929501073},
        {0.20697380407129326, -0.1457154725630666, 0.9674341556322994, 0.04877021572381024},
        {0.19911680757683423, -0.1486438034467703, 0.9686369374731112, 0.04674660342369712},
        {0.20108246177868894, -0.15575394613351623, 0.9671124814771341, 0.04272134172577996},
        {0.20883020044358436, -0.15971268361980523, 0.9648221629262319, 0.0417493330362127},
        {0.21332305835737675, -0.1592020748694642, 0.9639232190015514, 0.043713300099301106},
        {0.21033716849250958, -0.15493880050282893, 0.9652731445810032, 0.04730771228213054},
        {0.198438531389431, -0.1508973899540227, 0.9684276570632778, 0.04742875105643801},
        {0.197674986570967, -0.1486988245243609, 0.968923763393819, 0.04603992504593743},
        {0.20749743147648858, -0.14655146371538785, 0.9671956805184447, 0.04567860186253647},
        {0.21186585670363123, -0.14620958584490723, 0.9662999615907564, 0.04303187164605768},
        {0.21622799695515785, -0.14587584373492501, 0.9653837017204009, 0.04164788017161286},
        {0.2210754106030055, -0.1428012200021081, 0.9647452899043467, 0.047770964747422026},
        {0.22320329249225002, -0.1433407702617926, 0.9641751468490436, 0.05008892272405578},
        {0.21736614650284974, -0.14895771831083776, 0.9646572222868242, 0.045151628941374644},
        {0.21294082231613343, -0.1463520939250444, 0.9660420647130661, 0.0427964335822035},
        {0.20798758524502634, -0.145043948931607, 0.9673176403138053, 0.04028129227480243},
        {0.20398698960486117, -0.14216058482372745, 0.9685967562378692, 0.038967801115754},
        {0.20335877123865984, -0.13639264454447608, 0.9695577634542807, 0.04522438394356515},
        {0.20622229926173571, -0.13705571683712142, 0.9688591712779862, 0.04874568059207986},
        {0.21272152734936575, -0.14258345011899037, 0.9666537702581615, 0.048160967970470675},
        {0.21879899138112296, -0.146756771710491, 0.9646706439649329, 0.04642294455194352},
        {0.23029230824579602, -0.14503541924320573, 0.9622526590910367, 0.0495846158374767},
        {0.2236845543376279, -0.15503554033346423, 0.9622521506259614, 0.04297002108220416},
        {0.21460828244950875, -0.15703763113675273, 0.9639929810486326, 0.040292932700514},
        {0.2021478093357752, -0.15363968996440963, 0.9672285711497501, 0.04532597634303373},
        {0.20468643616042623, -0.1590229929053779, 0.965823560791183, 0.046959008789671935},
        {0.2114093370438317, -0.16755242607394494, 0.962929009183659, 0.03881125346281902},
        {0.20629018204009525, -0.16253723668913356, 0.9648968895603949, 0.042168202616378825},
        {0.20652790486687023, -0.16500013266831853, 0.9644279033347898, 0.042623856603593},
        {0.26031169561028905, -0.23566423732907893, 0.9363226945730834, 0.060669009300246476},
        {0.2650595294360548, -0.23489205404982005, 0.9351840293757125, 0.060291034286653486},
        {0.26979795949419977, -0.23411412021898625, 0.9340233614673973, 0.05990940459264664},
        {0.2704387659711647, -0.23072318864374414, 0.9346815950269143, 0.061209116234673},
        {0.27020558705514275, -0.22677670900851815, 0.935714307347842, 0.06286528609626914},
        {0.2699679216741462, -0.2228290202448766, 0.9367307772266533, 0.06443612329291068},
        {0.26931194660592417, -0.21908371702931795, 0.9378024314043686, 0.06581271994101441},
        {0.26649387540012637, -0.21639496222714516, 0.9392306610715679, 0.06628031527528146},
        {0.2650795962362487, -0.21875007852247957, 0.9390853053933048, 0.06679521215347128},
        {0.2625576284611517, -0.22180461009132574, 0.9390773166673185, 0.067723205185573},
        {0.2600380236668555, -0.2248498266992633, 0.9390541952841416, 0.0654479625795078},
        {0.2584247062025947, -0.22769364080129273, 0.9388142932245729, 0.06251344095451546},
        {0.2566637358786849, -0.22966547125749126, 0.9388170737672334, 0.06095786038154742},
        {0.2546655531839558, -0.23260169998001345, 0.9386383250155075, 0.05871955190597636},
        {0.2541365842737105, -0.23620631944129244, 0.9378812137950571, 0.05690660986008493},
        {0.25435920761443076, -0.24023937454654715, 0.9367958349711227, 0.057015626741035705},
        {0.2545791147525034, -0.2442682563804343, 0.9356935894066466, 0.057125146526578116},
        {0.2551443597194934, -0.2424205259254923, 0.936020108925731, 0.05723517426732799},
        {0.2572788768044908, -0.23743463761317202, 0.9367136021280579, 0.058247646029246494},
        {0.26017171832939606, -0.2318573130915887, 0.9373115081697645, 0.05973957531995108},
        {0.260965390143708, -0.22914547014518882, 0.9377576545457159, 0.061041271934723},
        {0.26018599679623766, -0.22689207602912653, 0.9385218340061895, 0.06260487802284509},
        {0.25979372754143976, -0.22467941097416733, 0.939162595834409, 0.06416125232693108},
        {0.2627136750757135, -0.22380091790587026, 0.9385598937056185, 0.06567188282425288},
        {0.2619928103130979, -0.22143929551890773, 0.9393212473612715, 0.06794252758336622},
        {0.2609077847607937, -0.21883885605563258, 0.9402322494636512, 0.06895624713334986},
        {0.25984423807332385, -0.2162930889870327, 0.9411154401010223, 0.06829701309694512},
        {0.26000069783157115, -0.22113253992981458, 0.9399468266403612, 0.06350513965626445},
        {0.25989829418427585, -0.22424660792327145, 0.939237102927163, 0.0626488068073437},
        {0.25964537428572737, -0.2277351147762296, 0.9384673660335142, 0.06150543673016021},
        {0.258813207858691, -0.2310411445723144, 0.9378889662175416, 0.060796728402352354},
        {0.2576583483457882, -0.23282758487813293, 0.9377651578340582, 0.060879176249629435},
        {0.26031169561028905, -0.23566423732907893, 0.9363226945730834, 0.060669009300246476},
        {0.20337382331152326, -0.14643661659137386, 0.968088531753643, 0.03713139085213556},
        {0.2032791921301112, -0.14885937404011845, 0.9677388370874207, 0.036011435020527546},
        {0.2096888066650533, -0.14676259910819378, 0.9666909246819242, 0.03883012950231213},
        {0.20713734904544623, -0.14637420165952714, 0.9672997010849125, 0.03950638058695721},
        {0.1954795021933776, -0.1495805103147082, 0.9692334265574112, 0.036485305633468995},
        {0.1859719259167632, -0.15056670692417506, 0.970950106615587, 0.03469207103069055},
        {0.18733030966053935, -0.15226158595108324, 0.9704245279907897, 0.03351466942330525},
        {0.1977927416293657, -0.1515261536685289, 0.968461592482201, 0.035049702537404276},
        {0.20790085516686396, -0.14744178407063224, 0.9669737094311077, 0.03902586388802548},
        {0.20984162437139003, -0.14549067004062183, 0.9668500181580943, 0.04064150260784846},
        {0.19466387840544008, -0.14849520955637208, 0.9695644110542428, 0.03689618134427575},
        {0.187515990763624, -0.14961225860964733, 0.9708006619701373, 0.03528731466446265},
        {0.19356722304575308, -0.15055211307716354, 0.969466756217229, 0.035190000849110586},
        {0.20405663529524565, -0.15419013395266523, 0.9667400334027976, 0.03391323638381684},
        {0.21432366693285185, -0.16078006876596584, 0.9634392224110805, 0.03077839111204919},
        {0.22017722251246077, -0.15955292408493404, 0.9623226356594994, 0.03289155188196771},
        {0.21778645867978583, -0.15708340880387028, 0.9632724750008557, 0.035096059584860756},
        {0.2092842186339235, -0.15861043474370073, 0.9649056149806585, 0.033515541253738707},
        {0.2030271444595729, -0.1594071649262086, 0.9661104152128679, 0.03165797639420044},
        {0.19600883402861966, -0.16168961312094726, 0.9671799243116759, 0.02862361829451905},
        {0.18989944259081415, -0.16233153025203395, 0.9682905948059863, 0.026869074806588483},
        {0.18987885821299777, -0.15674435826551536, 0.9692147467696, 0.03030083140076198},
        {0.1935347714544382, -0.15409773217027167, 0.9689159825176059, 0.033928762130844184},
        {0.1953569369091447, -0.15163136671619803, 0.968939418038741, 0.034680722736117026},
        {0.21123745543356354, -0.1483951222008416, 0.9661043551961407, 0.03700380186773487},
        {0.2343041545512718, -0.14227497884095686, 0.9616961024959074, 0.04286004575999197},
        {0.23342991606146088, -0.14988084957892722, 0.9607529366164012, 0.035759062513789866},
        {0.21058496512241617, -0.14814408858356093, 0.9662853106004132, 0.034645558106782326},
        {0.19435827418600046, -0.1496153225693701, 0.9694535143615204, 0.03464790182268268},
        {0.20695688501423162, -0.14085096516966988, 0.9681579692157569, 0.04233256156426987},
        {0.21044999664840874, -0.14770075283227824, 0.9663825777214029, 0.03714238300368161},
        {0.19967882194434944, -0.15087116600417677, 0.9681767707063915, 0.033607017469867634},
        {0.20378774806241812, -0.14639569404093683, 0.9680076727515752, 0.037139357667854575},
    },
}

function Module.forward_for_resource(files, resource)
    local cache = {}
    return function(path)
        -- 具体能否计算由支撑辅助骨和实际脚链决定。名称用于定位、复用本套派生数据。
        local name, _, expected = Module.current_name(path, true)
        if not name then return nil end
        if cache[name] == nil then
            local raw = files.read(resource.source_path(name),resource.maximum_bytes)
            if raw and resource.key(raw) == expected then
                local ok, result = pcall(Module.project_adult_driver,raw,adult_forward_basis)
                cache[name] = ok and result or false
            end
        end
        return cache[name] or nil
    end
end

return Module
