-- SKS 1.26. Avoid building closures (two open numeric/state upvalues on
-- every key split) in the synchronous scene walk. Keep the author's key_buf
-- lifetime, dynamic U.norm lookup, pcall, SDK reads, and target policy.
do
    local function unpack_keys(get,plan)
        local k,s=names.outfit_names,names.scene
        local d,a=get(k),get(s)
        assert(not d.occurrences.__wmp_key_add and not a.occurrences.__wmp_part_label)
        local fn=assert(d:func("function N.keys("))
        find(d,"local key_buf = {} function N.keys(channel_name)",{})
        local body=find(d,[=[
    local n = 0
    local is_lod = false
    local function add(s)
        if not s or s == "" then return end
        local base = s:gsub("_[Ll][Oo][Dd]%d+$", "")
        if base ~= s then is_lod = true end
        n = n + 1; key_buf[n] = U.norm(s)
        if base ~= s then n = n + 1; key_buf[n] = U.norm(base) end
    end
    add(channel_name)
    local first = channel_name:match("^[^%.]+%.(.+)$")
    add(first)
    local last = channel_name:match("^.+%.([^%.]+)$")
    if last ~= first then add(last) end
    for i = n + 1, #key_buf do key_buf[i] = nil end
    return key_buf, n, is_lod
]=],{},fn)
        assert(body.first==fn.first and body.last==fn.last)
        local name=assert(a:func("function S.go_name("))
        find(a,"function S.go_name(transform)",{})
        local read=find(a,[=[
    local ok, n = pcall(function() return transform:call("get_GameObject"):call("get_Name") end)
    return ok and n or "?"
]=],{},name)
        assert(read.first==name.first and read.last==name.last)
        add(plan,k,d,"before",fn.header,[=[
local function __wmp_key_add(s,n,is_lod)
    if not s or s == "" then return n,is_lod end
    local base = s:gsub("_[Ll][Oo][Dd]%d+$", "")
    if base ~= s then is_lod = true end
    n = n + 1; key_buf[n] = U.norm(s)
    if base ~= s then n = n + 1; key_buf[n] = U.norm(base) end
    return n,is_lod
end
]=],{})
        add(plan,k,d,"replace",body,[=[
    local n,is_lod = __wmp_key_add(channel_name,0,false)
    local first = channel_name:match("^[^%.]+%.(.+)$")
    n,is_lod = __wmp_key_add(first,n,is_lod)
    local last = channel_name:match("^.+%.([^%.]+)$")
    if last ~= first then n,is_lod = __wmp_key_add(last,n,is_lod) end
    for i = n + 1, #key_buf do key_buf[i] = nil end
    return key_buf, n, is_lod
]=],{})
        add(plan,s,a,"before",name.header,[=[
local function __wmp_part_label(transform)
    return transform:call("get_GameObject"):call("get_Name")
end
]=],{})
        add(plan,s,a,"replace",read,[=[
    local ok,n = pcall(__wmp_part_label,transform)
    return ok and n or "?"
]=],{})
    end
    M.features[#M.features+1]={id="scene_channel_keys",requires={"current_part_walk","outfit_program_cache"},
        after_patches=true,modules={names.scene,names.outfit_names},patch=unpack_keys}
end
