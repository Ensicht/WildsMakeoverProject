local Features = require("WildsMakeoverProject.NpcSkeletonFeatures")
local scan_patterns = require("WildsMakeoverProject.StartupPaths").bone_patterns
local Compatibility = {}
Compatibility.__index = Compatibility
local wyverian = { wyverian_normal = true, wyverian_small = true }
-- Exact source contents with observed small-Wyverian neck failures. Shared
-- topology alone is not a verdict; other structural candidates stay unverified.
local small_neck_failures = {
    ["22136:d4b8c7f786d3ec51"] = true,
    ["22136:72a40622e770bd85"] = true,
}

function Compatibility.new(environment)
    return setmetatable({ env = environment, records = {}, revision = 0,
        stats = { refreshes = 0, config_reads = 0, source_reads = 0, parses = 0 } }, Compatibility)
end

-- Lua 会先按请求长度预留缓冲区。常见的小骨架一次读完，较大文件用同一文件句柄补读，仍按原上限验收。
local function read_bounded(read, stream, limit)
    local block = 32 * 1024
    local mt = type(stream) == "userdata" and type(getmetatable) == "function" and getmetatable(stream)
    if type(mt) ~= "table" or rawget(mt, "__name") ~= "FILE*" or limit <= block then
        return read(stream, limit)
    end
    local head = read(stream, block)
    if not head or #head < block then return head end
    local tail, reason, code = read(stream, limit - block)
    if reason ~= nil or code ~= nil then return nil end
    if tail == nil then return head end
    if #tail >= limit - block then return nil end
    return head .. tail
end

function Compatibility.environment(env, startup_paths)
    local paths
    local function index(found)
        for _, path in ipairs(found) do
            local name = path:gsub("\\", "/"):match("([^/]+)$")
            local key = name and name:lower():match("^(ch0[23]_%d%d%d_%d%d%d2)%.json$")
            if key then paths[key] = "BoneSystem/" .. name end
        end
    end
    local function scan()
        if paths then return end
        paths = {}
        if startup_paths then
            index(startup_paths)
            startup_paths = nil
            return
        end
        for _, pattern in ipairs(scan_patterns) do
            local ok, found = pcall(env.fs.glob, pattern)
            if ok and type(found) == "table" then index(found) end
        end
    end
    return {
        list_configs = function()
            scan()
            local ids = {}; for id in pairs(paths) do ids[#ids + 1] = id end
            return ids
        end,
        read_config = function(id)
            scan()
            return paths[id] and env.json.load_file(paths[id]) or nil
        end,
        read_resource = function(name)
            local path = Features.path(name)
            if not path then return nil end
            local stream = env.io.open(path, "rb")
            if not stream then return nil end
            local ok, data = pcall(read_bounded, stream.read, stream, Features.maximum_bytes + 1)
            stream:close()
            if ok and type(data) == "string" and #data <= Features.maximum_bytes then return data end
        end,
    }
end

function Compatibility:prepare()
    if self.preloaded then return end
    local ok, ids = pcall(self.env.list_configs)
    local catalog = { by_id = {} }
    if ok and type(ids) == "table" then
        for _, id in ipairs(ids) do
            if type(id) == "string" and id:match("^ch0[23]_%d%d%d_%d%d%d2$") then catalog.by_id[id] = true end
        end
    end
    self:refresh(catalog)
    self.preloaded, self.catalog = self.records, nil
end

local function source_record(self, id, sources, contents)
    self.stats.config_reads = self.stats.config_reads + 1
    local ok, config = pcall(self.env.read_config, id)
    if not ok or type(config) ~= "table" then return { kind = "unknown", reason = "bone_config_unavailable" } end
    -- An enabled BoneSystem profile is the NPC head-replacement marker.
    local hide_face = config.Enable ~= false
    local hide_hair = hide_face
    if config.Enable == false or config.FixBone == false then
        return { kind = "ordinary", reason = "root_binding_disabled", hide_face = hide_face, hide_hair = hide_hair }
    end
    if not Features.path(config.FbxPath) then
        return { kind = "unknown", reason = "bone_path_unavailable", hide_face = hide_face, hide_hair = hide_hair }
    end
    local path = config.FbxPath:lower()
    local function with_visibility(record)
        return { kind = record.kind, key = record.key, reason = record.reason,
            hide_face = hide_face, hide_hair = hide_hair }
    end
    if sources[path] then return with_visibility(sources[path]) end
    self.stats.source_reads = self.stats.source_reads + 1
    local read, data = pcall(self.env.read_resource, config.FbxPath)
    local record = { kind = "unknown", reason = "skeleton_source_unavailable" }
    if read and type(data) == "string" and #data <= Features.maximum_bytes then
        -- Lua string keys compare complete contents, including hash collisions.
        record = contents[data]
        if not record then
            self.stats.parses = self.stats.parses + 1
            record = Features.inspect(data)
            contents[data] = record
        end
    end
    sources[path] = record
    return with_visibility(record)
end

-- Keep the original head when either the face or the hair remains visible.
-- Both dynamic projection and the frozen static plan use the outfit's own flags.
function Compatibility.preserve_native_head(hide_face, hide_hair)
    return hide_face ~= true or hide_hair ~= true
end

-- 官包脸部预制体的主动作库中，含通用猎人脸未提供的专用表情动作。
-- 这里只记录资源能力。任何使用该资源的场景和角色复用同一规则。
local native_facial_actions = {
    ch00_500_0000 = true, ch00_500_0001 = true, ch00_500_0002 = true, ch00_500_0003 = true,
    ch00_500_0004 = true, ch00_500_0005 = true, ch00_500_0006 = true, ch00_500_0007 = true,
    ch00_515_0000 = true,
}

function Compatibility.preserve_native_expression_face(prefab_path, head_hidden)
    if head_hidden ~= true or type(prefab_path) ~= "string" then return false end
    local uri = prefab_path:lower():gsub("\\", "/"):gsub("^@", ""):gsub("^natives/stm/", "")
        :gsub("%.pfb%.%d+$", ".pfb")
    local face = uri:match("^gamedesign/npc/_prefab/model/humanface/(ch00_%d%d%d_%d%d%d%d)%.pfb$")
    return native_facial_actions[face] == true
end

function Compatibility:visibility(id)
    local record = self.records[id]
    return record ~= nil and record.hide_face == true, record ~= nil and record.hide_hair == true
end

-- Catalog work only. No source file, managed object or resource is retained.
function Compatibility:refresh(catalog)
    if catalog == self.catalog then return false end
    local records, sources, contents, ids = {}, {}, {}, {}
    local distinct = {}
    for id, profile in pairs(catalog.by_id) do
        if type(profile) == "table" and profile.variants then
            for _, variant in pairs(profile.variants) do distinct[variant.body_id] = true end
        else distinct[id] = true end
    end
    for id in pairs(distinct) do ids[#ids+1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        records[id] = self.preloaded and (self.preloaded[id] or { kind = "unknown", reason = "not_present_at_startup" })
            or source_record(self, id, sources, contents)
    end
    self.records, self.catalog = records, catalog
    self.revision, self.stats.refreshes = self.revision + 1, self.stats.refreshes + 1
    return true
end

function Compatibility:status(id, family)
    if not wyverian[family] then return "ordinary", "ordinary_family" end
    local record = self.records[id]
    if not record then return "unknown", "not_indexed" end
    if record.kind == "inserted_neck_rest" then
        if family == "wyverian_small" and small_neck_failures[record.key] then
            return "unverified", "private_neck_repair_trial"
        end
        return "unverified", "inserted_neck_rest"
    end
    return record.kind, record.reason
end

function Compatibility:random_allowed(id, family)
    local status = self:status(id, family)
    return status ~= "incompatible"
end

function Compatibility:snapshot()
    local result = { revision = self.revision, indexed = 0, structural_candidates = 0, unknown = 0 }
    for _, record in pairs(self.records) do
        result.indexed = result.indexed + 1
        if record.kind == "inserted_neck_rest" then result.structural_candidates = result.structural_candidates + 1 end
        if record.kind == "unknown" then result.unknown = result.unknown + 1 end
    end
    for key, value in pairs(self.stats) do result[key] = value end
    return result
end

return Compatibility
