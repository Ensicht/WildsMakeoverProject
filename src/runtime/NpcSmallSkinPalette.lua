-- Read the loose render mesh's skin palette and optional bind bounds, not vertices.
local M = {}
local leg = {}
local shared_foot = {L_Foot_HJ_00=1,L_Foot_HJ_01=2,R_Foot_HJ_00=4,R_Foot_HJ_01=8}
for _, side in ipairs({"L_", "R_"}) do
    for _, joint in ipairs({"Thigh", "Knee", "Shin", "Foot", "Instep", "Toe"}) do
        leg[side .. joint] = true
    end
end

local function sole_heights(read, offset, world, count, joints, toes)
    if offset == 0 or world == 0 then return end
    local rows, bounds = string.unpack("<I8I8",read(offset,16))
    if rows ~= count then return end
    local result, support = {}, {}
    for _,side in ipairs({"L","R"}) do
        local floor, ankle
        local shoe = {}
        support[side] = shoe
        for _,part in ipairs({"Foot","Instep","Toe"}) do
            local row = joints[side.."_"..part] or (part == "Toe" and toes and joints[toes[side]])
            if row then
                local m = {string.unpack("<ffffffffffffffff",read(world+64*row.bone,64))}
                local x,y,z,_,a,b,c = string.unpack("<ffffffff",read(bounds+32*row.palette,32))
                if part == "Foot" then ankle = m[14] end
                if x <= a and y <= b and z <= c and a-x+b-y+c-z > 0
                    and math.max(math.abs(x),math.abs(y),math.abs(z),math.abs(a),math.abs(b),math.abs(c)) < 4 then
                    -- The exporter stores weighted bounds in joint-local space.
                    local low = m[14]+math.min(m[2]*x,m[2]*a)
                        +math.min(m[6]*y,m[6]*b)+math.min(m[10]*z,m[10]*c)
                    if low == low then
                        -- Use the same joint-local envelope when an authored
                        -- seated gesture changes the shoe's attitude.
                        if row.name == side.."_"..part then floor = math.min(floor or low,low) end
                        shoe[part] = {lo={x=x,y=y,z=z},hi={x=a,y=b,z=c}}
                    end
                end
            end
        end
        local height = ankle and floor and ankle-floor
        if height and height > 0 and height < math.huge then result[side] = height end
    end
    return result, support
end

-- A shoe may weight an authored child of Instep instead of a stock Toe.
-- The bind data decides its forward direction. The standard chain takes priority.
local function authored_toes(read, hierarchy, world, bones, joints, palette)
    local aliases = {}
    if hierarchy == 0 or world == 0 then return aliases end
    local parents
    local function point(bone)
        return {string.unpack("<fff",read(world+64*bone+48,12))}
    end
    for _, side in ipairs({"L","R"}) do
        local ankle, front = joints[side.."_Foot"], joints[side.."_Instep"]
        if ankle and front and not joints[side.."_Toe"] then
            local a, b = point(ankle.bone),point(front.bone)
            local x,y,z = b[1]-a[1],b[2]-a[2],b[3]-a[3]
            parents = parents or read(hierarchy,bones*16)
            local best = 0
            for _, row in ipairs(palette) do
                local parent = string.unpack("<i2",parents,16*row.bone+3)
                if parent == front.bone then
                    local p = point(row.bone)
                    local ahead = (p[1]-b[1])*x+(p[2]-b[2])*y+(p[3]-b[3])*z
                    if ahead > best then
                        best,aliases[side] = ahead,row.name
                    end
                end
            end
        end
    end
    return aliases
end

local function read_palette(read, size, measure_sole, loose_name)
    local head = read(0,160)
    assert(head:sub(1,4) == "MESH")
    local names = string.unpack("<I2",head,21)
    local skeleton = string.unpack("<I8",head,121)
    local remap = string.unpack("<I8",head,137)
    local strings = string.unpack("<I8",head,153)
    if skeleton == 0 then return 0 end
    assert(names > 0 and names <= 8192 and remap > 0 and strings > 0)
    local bones, count = string.unpack("<I4I4",read(skeleton,8))
    assert(bones > 0 and bones <= 2048 and count <= bones)
    local palette = read(skeleton+48, count*2)
    local map = read(remap, bones*2)
    local offsets = read(strings,names*8)
    local used, flags, joints, weighted = 0, 0, {}, {}
    for i=1,count do
        local joint = string.unpack("<I2",palette,2*i-1)
        assert(joint < bones)
        local name = string.unpack("<I2",map,2*joint+1)
        assert(name < names)
        local offset = string.unpack("<I8",offsets,8*name+1)
        assert(offset < size)
        local value
        if loose_name then value = loose_name(offset)
        else value = read(offset,math.min(64,size-offset)):match("^([^\0]*)\0") end
        if value then
            local row = {name=value,bone=joint,palette=i-1}
            weighted[#weighted+1] = row
            flags = flags | (shared_foot[value] or 0)
            joints[value] = row
            if leg[value] then used = used+1 end
        end
    end
    local hierarchy, _, world = string.unpack("<I8I8I8",read(skeleton+16,24))
    local alias_ok, aliases = pcall(authored_toes,read,hierarchy,world,bones,joints,weighted)
    local height_ok, heights, support
    if measure_sole then
        height_ok,heights,support = pcall(sole_heights,read,string.unpack("<I8",head,113),world,count,joints,
            alias_ok and aliases)
    end
    return used,height_ok and heights or nil,alias_ok and aliases or nil,flags,height_ok and support or nil
end

function M.read(file, measure_sole)
    local size = assert(file:seek("end"))
    local function read(offset, count)
        assert(offset >= 0 and count >= 0 and offset <= size-count)
        assert(file:seek("set", offset))
        if count == 0 then return "" end
        local raw = assert(file:read(count))
        assert(#raw == count)
        return raw
    end
    -- 散装 MESH 的骨名通常相邻。每个文件只保留当前一页和跨页所需的 63 个字节，
    -- 名称仍限定为 64 字节内有结束符。原包由后台读取，不经过这条路径。
    local page, first
    local function loose_name(offset)
        assert(offset >= 0 and offset < size)
        local base = offset - offset % 512
        if first ~= base then
            first = base
            page = read(first, math.min(512+63, size-first))
        end
        local from = offset-first+1
        local stop = page:find("\0", from, true)
        if stop and stop-from < 64 then return page:sub(from, stop-1) end
    end
    return read_palette(read, size, measure_sole, loose_name)
end

local function mesh_key(path)
    path = tostring(path or ""):lower():gsub("\\","/"):gsub("^@","")
    local name = path:match("^(art/model/character/[cm]h0[23]/[%w_/%-]+%.mesh)$")
        or path:match("^(art/model/character/[cm]h0[23]/[%w_/%-]+%.mesh)%.241111606$")
    if name and #name <= 260 then return name end
end

-- 原包数据在工作线程读取，一次只缓存 Lua 解算所需的鞋底包络。
function M.packed(read_mesh)
    local cache = {}
    return function(path)
        local key = mesh_key(path)
        if not key then return end
        local result = cache[key]
        if not result then
            local bytes, provider = read_mesh(key .. ".241111606")
            if provider == "pending" then return nil, "pending" end
            result = {}
            if type(bytes) == "string" then
                local size = #bytes
                local function read(offset, count)
                    assert(offset >= 0 and count >= 0 and offset <= size - count)
                    return bytes:sub(offset + 1, offset + count)
                end
                local ok, _, _, _, _, support = pcall(read_palette, read, size, true)
                if ok then result.support = support end
            end
            cache[key] = result
        end
        return result.support
    end
end

function M.new(io_api)
    local cache = {}
    return function(path, measure_sole)
        local name = mesh_key(path)
        if not name then return nil end
        local result = cache[name]
        if result == nil or (measure_sole and not result.measured) then
            local file = io_api.open("$natives/STM/"..name..".241111606","rb")
            result = {measured=measure_sole or not file, loose=file~=nil}
            if file then
                local ok,count,heights,toes,flags,support = pcall(M.read,file,measure_sole)
                file:close()
                if ok then
                    result.count,result.heights,result.toes,result.flags = count,heights,toes,flags
                    result.support = support
                end
            end
            cache[name] = result
        end
        return result.count,measure_sole and result.heights or nil,result.toes,result.flags,result.support,result.loose
    end
end

return M
