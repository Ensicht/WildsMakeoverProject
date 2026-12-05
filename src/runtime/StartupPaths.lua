-- REF applies every expression to the same recursive data-directory traversal.
-- Keep file discovery shared while each consumer still parses its own files.
local Paths = {}
Paths.avm_patterns = { [[ArmorVariantManager\\[^\\]+\.json]], [[ArmorVariantManager/[^/]+\.json]] }

local target_back = [[WildsMakeoverProject\\Skeleton\\Targets\\.*\.json]]
local target_forward = [[WildsMakeoverProject/Skeleton/Targets/.*\.json]]
local bone_back = [[BoneSystem\\.*\.json]]
local bone_forward = [[BoneSystem/.*\.json]]
Paths.bone_patterns = {bone_forward .. "$", bone_back .. "$"}
Paths.skeleton_prefixes = {
    [target_back] = [[WildsMakeoverProject\Skeleton\Targets\]],
    [target_forward] = "WildsMakeoverProject/Skeleton/Targets/",
    [bone_back] = [[BoneSystem\]],
    [bone_forward] = "BoneSystem/",
}
Paths.skeleton_pattern = "(" .. table.concat({target_back,target_forward,bone_back,bone_forward}, ")|(") .. ")"

local rules_folder = ("WildsMakeoverProject/Rules"):gsub("%a", function(c)
    return "[" .. c:lower() .. c:upper() .. "]"
end):gsub("/", "[/\\\\]")
Paths.rule_pattern = "^(.*[/\\\\])?" .. rules_folder .. "[/\\\\][^/\\\\]+[.][jJ][sS][oO][nN]$"

local union = "(" .. table.concat({Paths.rule_pattern, Paths.avm_patterns[1], Paths.avm_patterns[2],
    Paths.bone_patterns[1], Paths.bone_patterns[2], target_back, target_forward}, ")|(") .. ")"

local function dense_strings(entries)
    if type(entries) ~= "table" then return false end
    local count = 0
    for index, path in pairs(entries) do
        if math.type(index) ~= "integer" or index < 1 or index > #entries or type(path) ~= "string" then return false end
        count = count + 1
    end
    return count == #entries
end

local function skeleton_query(path)
    if not path:match("%.json$") then return nil end
    for pattern, prefix in pairs(Paths.skeleton_prefixes) do
        if path:sub(1, #prefix) == prefix then return pattern end
    end
end

function Paths.partition_skeleton(entries)
    if not dense_strings(entries) then return nil end
    local results = {}
    for pattern in pairs(Paths.skeleton_prefixes) do results[pattern] = {} end
    for _, path in ipairs(entries) do
        local pattern = skeleton_query(path)
        if not pattern or path:find("\0", 1, true) or path:find(":", 1, true) or path:match("[/\\]%.%.[/\\]") then
            return nil
        end
        local group = results[pattern]
        group[#group + 1] = path
    end
    return results
end

local function append_all(first, second)
    table.move(second, 1, #second, #first + 1, first)
    return first
end

local function partition(entries)
    if not dense_strings(entries) then return nil end
    local rules, avm_back, avm_forward, bone_forward_rows, bone_back_rows, skeleton = {}, {}, {}, {}, {}, {}
    local shareable = true
    for _, path in ipairs(entries) do
        -- The consumers keep their previous query order, including separator
        -- precedence for duplicate records. Retain the native order per query.
        local avm_separator = path:match("^ArmorVariantManager(\\)[^\\]+%.json$")
            or path:match("^ArmorVariantManager(/)[^/]+%.json$")
        local pattern = skeleton_query(path)
        local bucket
        if avm_separator then bucket = avm_separator == "\\" and avm_back or avm_forward end
        if pattern == bone_forward then bucket = bone_forward_rows end
        if pattern == bone_back then bucket = bone_back_rows end
        if bucket then bucket[#bucket + 1] = path end
        if pattern then
            skeleton[#skeleton + 1] = path
            -- REF returns native path bytes. Only pass JSON-compatible names
            -- between VMs; the local parsers can still use their original glob.
            if not utf8.len(path) then shareable = false end
        end

        local normalized = path:lower():gsub("\\", "/")
        local parent = normalized:match("^(.-)/[^/]+%.json$")
        if parent and (parent == "wildsmakeoverproject/rules" or parent:match("/wildsmakeoverproject/rules$")) then
            rules[#rules + 1] = path
        elseif not bucket and not pattern then return nil end
    end
    return {rules=rules, avm=append_all(avm_back, avm_forward),
        bones=append_all(bone_forward_rows, bone_back_rows), skeleton=shareable and skeleton or nil}
end

function Paths.collect(glob, scan)
    if type(scan) == "function" then
        local ok, files = pcall(scan)
        local paths = ok and partition(files)
        if paths then
            paths.source = "scoped"
            return paths
        end
    end
    if type(glob) ~= "function" then return nil end
    local ok, entries = pcall(glob, union)
    return ok and partition(entries) or nil
end

return Paths
