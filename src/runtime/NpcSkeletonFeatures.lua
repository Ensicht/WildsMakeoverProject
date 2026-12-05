-- Read-only FBXSKEL7 metadata. This never creates resources or changes a pose.
local Features = { maximum_bytes = 2 * 1024 * 1024 }
local names = {}
for _, name in ipairs({ "Spine_2", "Neck_0", "Neck_1", "Head" }) do
    names[name] = name:gsub(".", "%0\0") .. "\0\0"
end

function Features.path(name)
    if type(name) ~= "string" or #name == 0 or #name > 240 or name:find("[%c:]")
        or name:find("..", 1, true) then return nil end
    name = name:gsub("\\", "/")
    if name:sub(1, 1) == "/" or name:sub(-1) == "/" or name:find("//", 1, true) then return nil end
    -- Mirror BoneSystem's FbxPath rule; suffixes can belong to the actual name.
    return "$natives/STM/BoneSystem/" .. name .. ".fbxskel.7"
end

-- Content cache key, not a security/authenticity signature or a game-version gate.
function Features.key(data)
    local hash = 0xcbf29ce484222325
    for index = 1, #data do hash = (hash ~ data:byte(index)) * 0x100000001b3 end
    return string.format("%d:%016x", #data, hash)
end

function Features.inspect(data)
    local ok, result = pcall(function()
        assert(type(data) == "string" and #data >= 64 and #data <= Features.maximum_bytes)
        local version, magic = string.unpack("<I4I4", data)
        assert(version == 7 and magic == 1852599155)
        local start = string.unpack("<I4", data, 17)
        local count = string.unpack("<I4", data, 33)
        local finish = start + count * 64
        assert(count > 0 and count <= 4096 and start >= 40 and finish <= #data)
        local found = {}
        for index = 0, count - 1 do
            local offset = start + index * 64
            local text = string.unpack("<I8", data, offset + 1)
            assert(text >= finish and text < #data and text % 2 == 0)
            for name, encoded in pairs(names) do
                if data:sub(text + 1, text + #encoded) == encoded then
                    assert(not found[name])
                    local parent = string.unpack("<i2", data, offset + 13)
                    local x, y, z, w = string.unpack("<ffff", data, offset + 17)
                    local square = x*x + y*y + z*z + w*w
                    assert(parent >= -1 and parent < count and square == square and square > 1e-24
                        and square < math.huge)
                    found[name] = { index = index, parent = parent, cosine = math.abs(w) / math.sqrt(square) }
                end
            end
        end
        local result = { kind = "ordinary", nodes = count, key = Features.key(data) }
        if not found.Neck_0 and not found.Neck_1 then return result end
        local previous
        for _, name in ipairs({ "Spine_2", "Neck_0", "Neck_1", "Head" }) do
            local row = assert(found[name])
            assert(not previous or row.parent == previous.index)
            previous = row
        end
        result.neck_degrees = math.deg(2 * math.acos(math.min(1, found.Neck_1.cosine)))
        if result.neck_degrees > 30 then result.kind = "inserted_neck_rest" end
        return result
    end)
    return ok and result or { kind = "unknown", reason = "skeleton_format_unavailable" }
end

return Features
