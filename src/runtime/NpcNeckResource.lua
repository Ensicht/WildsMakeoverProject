-- Research candidate: immutable source bytes, no SDK or game-owned memory.
local Module = { maximum_bytes = 2 * 1024 * 1024 }
local required, widths = {}, {}
for _, name in ipairs({ "Spine_2", "Neck_0", "Neck_1", "Head" }) do
    local bytes = name:gsub(".", "%0\0")
    required[bytes], widths[#bytes] = name, true
end

-- 官包 ch04_207_9000 的原生小型龙人绑定位。仅在原生骨架已被替换且原有腿链入口
-- 已确认是原生小型龙人时使用。现场仍能读到的原生绑定位优先。
Module.small_native_basis = {
    neck = { x = 0.15643446147441864, y = 0, z = 0, w = 0.9876883029937744 },
    head = { x = -0.2588190734386444, y = 0, z = 0, w = 0.9659258127212524 },
}

local function unit(q)
    if type(q) ~= "table" then return nil end
    local square = 0
    for _, key in ipairs({ "x", "y", "z", "w" }) do
        local v = q[key]
        if type(v) ~= "number" or v ~= v or math.abs(v) > 1e6 then return nil end
        square = square + v * v
    end
    if square < 1e-24 then return nil end
    local length = math.sqrt(square)
    local sign = q.w ~= 0 and q.w or q.x ~= 0 and q.x or q.y ~= 0 and q.y or q.z
    if sign < 0 then length = -length end
    local function component(value)
        local normalized = value / length
        return normalized == 0 and 0 or normalized
    end
    return { x = component(q.x), y = component(q.y), z = component(q.z), w = component(q.w) }
end

local function multiply(a, b)
    return unit({ x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z })
end

local function pack(q) return string.pack("<ffff", q.x, q.y, q.z, q.w) end
local function inverse(q) return { x = -q.x, y = -q.y, z = -q.z, w = q.w } end
local function alignment(a, b)
    return math.min(1, math.abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w))
end
local function replace_rotation(data, offset, bytes)
    return data:sub(1, offset) .. bytes .. data:sub(offset + 17)
end

-- UBS 会把 BoneSystem 目录中的遗留骨架还原。WMP 的生成骨架使用自己的资源目录。
local function is_wmp_rig(name)
    if name == "WMP_StockHumanFemale" or name == "WMP_StockHumanMale" then return true end
    local key = name:match("^WMP_[%w_]+_(%x+)_[12]$") or name:match("^WMP_[%w_]+_(%x+)$")
    return key ~= nil and #key == 16
end

function Module.game_path(fbx, private)
    if type(fbx) ~= "string" or fbx == "" then return nil end
    if private and fbx:lower():match("^unibonesystem/.+%.fbxskel$") then return fbx end
    local folder = private and is_wmp_rig(fbx) and "WMPSkeleton" or "BoneSystem"
    return folder .. "/" .. fbx .. ".fbxskel"
end

-- 原版 BoneSystem 的挂骨入口会传入普通路径，只将 WMP 自有资源交给私有挂载目录。
function Module.stock_skeleton_path(path)
    local name = type(path) == "string" and path:match("^BoneSystem/(WMP_[%w_]+)%.fbxskel$")
    return name and is_wmp_rig(name) and Module.game_path(name, true) or path
end

function Module.source_path(fbx, private)
    if type(fbx) ~= "string" or #fbx == 0 or #fbx > 240 or fbx:find("[%c:]")
        or fbx:find("..", 1, true) then return nil end
    local relative = fbx:gsub("\\", "/")
    if relative == "" or relative:sub(1, 1) == "/" or relative:sub(-1) == "/"
        or relative:find("//", 1, true) then return nil end
    return "$natives/STM/" .. Module.game_path(relative, private) .. ".7"
end

function Module.with_private_mount(enabled)
    if not enabled then return Module end
    return setmetatable({
        source_path = function(name) return Module.source_path(name, true) end,
    }, { __index = Module })
end

local function parse(data)
    assert(type(data) == "string" and #data >= 64 and #data <= Module.maximum_bytes, "resource_size")
    local version, magic = string.unpack("<I4I4", data)
    assert(version == 7 and magic == 1852599155, "resource_format")
    local start, count = string.unpack("<I4", data, 17), string.unpack("<I4", data, 33)
    local finish = start + count * 64
    assert(count > 0 and count <= 4096 and start >= 40 and finish <= #data, "resource_layout")
    local found = {}
    for index = 0, count - 1 do
        local offset = start + index * 64
        local text = string.unpack("<I8", data, offset + 1)
        local parent, symmetry = string.unpack("<i2i2", data, offset + 13)
        assert(text >= finish and text < #data and text % 2 == 0, "resource_name_pointer")
        assert(parent >= -1 and parent < count and symmetry >= -1 and symmetry < count, "resource_index")
        -- 检查所有名称的终止符，用对齐的 UTF-16 原字节比较四个关节。
        local cursor = text + 1
        local finish_at = data:find("\0\0", cursor, true)
        while finish_at and finish_at - cursor <= 512 and (finish_at - cursor) % 2 ~= 0 do
            finish_at = data:find("\0\0", finish_at + 1, true)
        end
        assert(finish_at and finish_at - cursor <= 512, "resource_name_length")
        local name = widths[finish_at - cursor] and required[data:sub(cursor, finish_at - 1)]
        if name then
            assert(not found[name], "ambiguous_joint")
            local x, y, z, w = string.unpack("<ffff", data, offset + 17)
            local rotation = unit({ x = x, y = y, z = z, w = w })
            assert(rotation, "resource_rotation")
            found[name] = { index = index, parent = parent, rotation = rotation, offset = offset }
        end
    end
    local previous
    for _, name in ipairs({ "Spine_2", "Neck_0", "Neck_1", "Head" }) do
        local row = assert(found[name], "missing_required_joint")
        assert(not previous or row.parent == previous.index, "different_parent_chain")
        previous = row
    end
    return found
end

function Module.derive(data, original_neck, original_head)
    local ok, result, evidence = pcall(function()
        local rows, old = parse(data), unit(original_neck)
        assert(old, "invalid_original_basis")
        local first, second, head = rows.Neck_0.rotation, rows.Neck_1.rotation, rows.Head.rotation
        local combined = multiply(first, second)
        local degrees = math.deg(2 * math.acos(alignment(combined, old)))
        if degrees <= 30 + 1e-9 then return nil, "ordinary_basis" end
        local desired = multiply(inverse(first), old)
        local offset = rows.Neck_1.offset + 16
        local bytes = replace_rotation(data, offset, pack(desired))
        local observed_head = unit(original_head)
        local head_offset
        if observed_head then
            -- 保留套装头部的整体绑定位，将颈骨改变的旋转移到头骨的局部基准。
            -- 只有原生头骨支持这对抵消时才修改头骨。
            local paired = multiply(inverse(old), multiply(combined, head))
            if alignment(paired, observed_head) > alignment(head, observed_head) then
                head_offset = rows.Head.offset + 16
                bytes = replace_rotation(bytes, head_offset, pack(paired))
            end
        end
        return bytes, { offset = offset, changed_range_bytes = head_offset and 32 or 16,
            head_offset = head_offset, source_bytes = #data, mismatch_degrees = degrees,
            before = pack(second), after = pack(desired) }
    end)
    if not ok then return nil, "unsupported_source" end
    return result, evidence
end

local function basis_key(q)
    local value = unit(q)
    if not value then return nil end
    return string.pack("<dddd", value.x, value.y, value.z, value.w)
end

function Module.basis_key(neck, head)
    local key = basis_key(neck)
    return key and (key .. (basis_key(head) or ""))
end

-- The hash names the cache; full byte equality, not the hash, grants reuse.
function Module.key(data)
    local hash = 0xcbf29ce484222325
    -- 不改变缓存名的算法或字节顺序。一次读取八个字节，减少 Lua 到宿主的调用。
    local byte, multiplier = string.byte, 0x100000001b3
    local block = #data - #data % 8
    for i = 1, block, 8 do
        local a,b,c,d,e,f,g,h = byte(data, i, i+7)
        hash = (hash ~ a) * multiplier
        hash = (hash ~ b) * multiplier
        hash = (hash ~ c) * multiplier
        hash = (hash ~ d) * multiplier
        hash = (hash ~ e) * multiplier
        hash = (hash ~ f) * multiplier
        hash = (hash ~ g) * multiplier
        hash = (hash ~ h) * multiplier
    end
    for i = block+1, #data do hash = (hash ~ byte(data, i)) * multiplier end
    return string.format("%016x", hash)
end

-- Source relation, not a filename alone, confirms an existing owned variant.
function Module.matches_variant(original, current)
    local ok, result = pcall(function()
        local rows, changed = parse(original), parse(current)
        if #original ~= #current or rows.Neck_1.offset ~= changed.Neck_1.offset
            or rows.Head.offset ~= changed.Head.offset then return false end
        local offset = rows.Neck_1.offset + 16
        local restored = replace_rotation(current, offset, original:sub(offset + 1, offset + 16))
        if restored == original then return true end
        local head_offset = rows.Head.offset + 16
        if replace_rotation(restored, head_offset, original:sub(head_offset + 1, head_offset + 16)) ~= original then
            return false
        end
        -- 成对派生只改变局部基准。容差仅用于四元数落盘后的浮点误差。
        local function rest(joints)
            return multiply(multiply(joints.Neck_0.rotation, joints.Neck_1.rotation), joints.Head.rotation)
        end
        return alignment(rest(rows), rest(changed)) >= 1 - 1e-6
    end)
    return ok and result == true
end

function Module.private_name(path, prefix)
    if type(path) ~= "string" or #path > 320 then return nil end
    local value = path:gsub("\\", "/"):gsub("^@", "")
    if value:lower():sub(-10) == ".fbxskel.7" then value = value:sub(1, -3) end
    if value:lower():sub(-8) ~= ".fbxskel" then return nil end
    local folder, name = value:sub(1, -9):match("^([^/]+)/([^/]+)$")
    local mount = folder and folder:lower()
    if (mount ~= "bonesystem" and mount ~= "wmpskeleton")
        or name:sub(1, #prefix):lower() ~= prefix:lower() then return nil end
    local tail = name:sub(#prefix + 1):lower()
    local key = tail:match("^([a-f0-9]+)_[12]$") or tail:match("^[a-f0-9]+$")
    if key and #key == 16 then return name, key end
end

return Module
