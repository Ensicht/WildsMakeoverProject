-- Exercise source changes with complete skeleton bytes and the real derivation/cache.
local Legs = assert(loadfile('src/runtime/NpcAdultLegResource.lua'))()
local Resource = assert(loadfile('src/runtime/NpcNeckResource.lua'))().with_private_mount(true)
local Cache = assert(loadfile('src/runtime/NpcNeckCache.lua'))()
local stream = assert(io.open('assets/stock_rigs/WMP_StockHumanFemale.fbxskel.7', 'rb'))
local base = stream:read('a'); stream:close()
local count = string.unpack('<I4', base, 33)
local function row(name)
    local encoded = name:gsub('.', '%0\0') .. '\0\0'
    local pointer = assert(base:find(encoded, 48 + count * 72 + 1, true)) - 1
    for i = 0, count - 1 do
        local at = 49 + i * 64
        if string.unpack('<I8', base, at) == pointer then return at end
    end
    error('missing joint ' .. name)
end
local function float(data, at, value)
    return data:sub(1, at - 1) .. string.pack('<f', value) .. data:sub(at + 4)
end
local function source(offset, bent)
    local data = float(base, row('Hip') + 32, offset)
    for _, side in ipairs({'L_', 'R_'}) do
        data = float(data, row(side .. 'Knee') + 40, bent and 0.04 or 0)
        data = float(data, row(side .. 'Shin') + 40, 0)
        data = float(data, row(side .. 'Foot') + 40, 0)
    end
    return data
end
local sources = {['004'] = source(0, true), ['035'] = source(0.01, true),
    ['034'] = source(0.02, true), ['066'] = source(0.03, true), ordinary = source(0.04, false)}
local reference = {{demand = -0.5}, {demand = -0.5}}
local function fixture()
    local files, writes, metrics = {}, 0, {}
    for name, data in pairs(sources) do files[Resource.source_path(name)] = data end
    local select = Legs.new(Resource, Cache, {read = function(path) return files[path] end,
        write_new = function(path, data)
            assert(files[path] == nil)
            writes = writes + 1; files[path] = data; return true
        end}, metrics)
    local function choose(name, current, reach)
        local data = {FbxPath = name, FixBone = true, HideFace = true}
        local selected = select(data, current, function() return true end,
            reach and function() return reference end or nil)
        assert(data.FbxPath == name and data.FixBone == true, 'author config was mutated')
        assert(selected.HideFace == true)
        return selected
    end
    return select, choose, files, function() return writes end
end
local select, choose, files, writes = fixture()
local current = 'Art/Native/Npc.fbxskel'
for _, name in ipairs({'035', '004', '034', '004', '066', '004', '035'}) do
    local chosen = choose(name, current)
    local expected = assert(Legs.derive(sources[name]))
    assert(chosen.FbxPath ~= name and files[Resource.source_path(chosen.FbxPath)] == expected,
        'outfit ' .. name .. ' retained the previous outfit skeleton')
    assert(chosen.FixBone == true, 'source change suppressed bone construction')
    current = Resource.game_path(chosen.FbxPath, true)
    local before = writes()
    local same = select({FbxPath = name, FixBone = true}, current,
        function() error('same-source retention rechecked native eligibility') end)
    assert(same.FbxPath == chosen.FbxPath and same.FixBone == false and writes() == before,
        'same-source reload must retain the verified resource')
end
assert(writes() == 4, 'returning to a source rewrote its generated skeleton')
local ordinary = choose('ordinary', current)
assert(ordinary.FbxPath == 'ordinary' and ordinary.FixBone == true,
    'an outfit needing no derivation inherited an unrelated private skeleton')
local missing = choose('missing', current)
assert(missing.FbxPath == 'missing' and missing.FixBone == true,
    'a missing source was disguised as a successful stale skeleton')
local disabled = {FbxPath = '004', FixBone = false}
assert(select(disabled, current, function() error('disabled bone was inspected') end) == disabled)

local _, reach, reach_files = fixture()
current = 'Art/Native/Npc.fbxskel'
for _, name in ipairs({'004', '035', '004'}) do
    local chosen = reach(name, current, true)
    local expected = assert(Legs.derive_reach(sources[name], reference))
    assert(reach_files[Resource.source_path(chosen.FbxPath)] == expected,
        'reach correction retained another source or lost its original reference')
    assert(chosen.FixBone == true)
    current = Resource.game_path(chosen.FbxPath, true)
end
print('PASS adult leg reload: bidirectional sources, verified retention, memo reuse, reach and unmodified inputs')
