    -- Keep the author's startup index authoritative. Only a regular live batch
    -- may avoid an optional-file open, after the original reader checks.
    assert(guard.first == exists.first and alternate.last == exists.last,
        "unexpected file existence boundaries")
    -- Confirm which reader actually owns the path. A local io/json/fs or
    -- a captured filename can make a missing physical file a valid virtual one.
    params(util, reader, u, "json_path")
    assert(reader.args_end==reader.header.last+2 and exists.args_end==exists.header.last+2
        and exists.finish+1==reader.header.first, "unrecognized reader parameters")
    local header=find(util, [=[
local @api = {}
@api.ROOT = "ShapeKeySystem\\"
function @api.path(...) return @api.ROOT .. table.concat({ ... }, "\\") end
]=],u)
    assert(header.first==1,"unknown utility environment")
    local scope = ""
    if fast.first==guard.last+1 and alternate.first==fast.last+1 then
        assert(header.last+1==exists.header.first,"unknown local reader")
    end
    if fast.first ~= guard.last + 1 or alternate.first ~= fast.last + 1 then
        local positive = find(util, [=[
local @candidate = @index and @path:gsub("/", "\\")
if @candidate and @index[@candidate] then return true end
]=], u, exists)
        local absent = find(util, [=[
if @candidate and @candidate:sub(1, #@api.ROOT) == @api.ROOT and @candidate:find("%.json$") then return false end
]=], u, exists)
        assert(positive.first==guard.last+1 and fast.first==positive.last+1
            and absent.first==fast.last+1 and alternate.first==absent.last+1, "unknown startup path reader")
        local decl = find(util, [[
local @index
function @api.json_paths()
    if @index then return @index end
]], u)
        local control = find(util, [[
function @api.begin_json_scan() @index = @api.json_paths() end
function @api.end_json_scan() @index = nil end
]], u)
        local list = member(util,"json_paths",u)
        assert(decl.first==header.last+1 and list.header.first==decl.first+2
            and list.finish+1==control.first,"unknown startup reader environment")
        assert(decl.last < control.first and control.last + 1 == exists.header.first
            and exists.finish + 1 == reader.header.first, "unknown scan scope")
        -- Declaration, json_paths (2), begin/end, file_exists (2).
        assert(#(util.occurrences[u.index] or {})==7,"unknown path table alias")
        scope=", function() return @index ~= nil end, io, json, fs"
    end
