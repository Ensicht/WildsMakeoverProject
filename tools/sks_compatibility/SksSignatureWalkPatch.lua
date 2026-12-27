-- Match the complete protected Wilds address walk and the private cache contract.
-- Keep the author's full signature (including mesh and face checks) and cadence.
local function wilds_signature_addresses(get, plan)
    local key, v = names.wilds_adapter, {}
    local d = get(key)
    local signature = member(d, "signature", v)
    params(d, signature, v, "root")
    local probe = find(d, [=[
local @owner = @roots[@root]
local @ok, @addr, @key = pcall(function()
    local @list = {}
    if @owner then
        @list[1] = @owner.face
        @visit(@root, function(@node) @list[#@list + 1] = @node:get_address() end)
    else
        local @child = @root:call("get_Child")
        while @child do
            @list[#@list + 1] = @child:get_address()
            @child = @child:call("get_Next")
        end
    end
    return @root:get_address(), table.concat(@list, ",")
end)
if not @ok then @addr, @key = nil, nil end
local @entry = @addr and @cache[@addr]
if @entry and @entry.key == @key and @entry.reuse < @interval then
    @entry.reuse = @entry.reuse + 1
    return @entry.sig
end
]=], v, signature)
    local walk = find(d, [=[
local function @visit(@item, @callback)
    @callback(@item)
    local @part = @item:call("get_Child")
    while @part do
        @visit(@part, @callback)
        @part = @part:call("get_Next")
    end
end
]=], v)
    find(d, "local @cache = {} local @interval = 6", v)
    local store = find(d, [=[
local @sig = table.concat(@parts, "|")
if not @entry and next(@cache) ~= nil then
    local @n = 0
    for @i in pairs(@cache) do @n = @n + 1 end
    if @n >= 16 then @cache = {} end
end
if @addr then @cache[@addr] = { key = @key, sig = @sig, reuse = 0 } end
return @sig
]=], v, signature)
    local full_check = {first = probe.last + 1, last = store.first - 1}
    assert(not d:find(v.key, full_check, nil, true) and not d:find(v.entry, full_check, nil, true),
        "signature key escapes the probe")
    local body = [=[
    else
        local @child = @root:call("get_Child")
        while @child do
            local @name = @get_name(@child)
            if @is_face(@name) then
                @parts[#@parts + 1] = @name .. "@" .. tostring(@child:get_address())
]=]
    local tail = [=[
            end
            @child = @child:call("get_Next")
        end
    end
]=]
    assert(find(d, "function @api.is_part(@part_name)", v).last < signature.header.first, "part predicate moved")
    local scan = find(d, body .. [=[
            elseif @name:find("Player_Face", 1, true) == 1 then
                @parts[#@parts + 1] = @name
            elseif @api.is_part(@name) then
                local @mesh = @mesh_of(@child)
                local @count = @mesh and @mesh:call("get_BlendShapeChannelNum")
                @parts[#@parts + 1] = @count == 0 and (@name .. "#0") or @name
]=] .. tail, v, full_check, true) or find(d, body .. [=[
            elseif @name:find("Player_Face", 1, true) == 1 or @api.is_part(@name) then
                @parts[#@parts + 1] = @name
]=] .. tail, v, full_check)
    assert(scan.last == full_check.last, "unknown work after signature scan")
    local first = find(d, 'local @child = @root:call("get_Child")', v, scan)
    local advance = find(d, '@child = @child:call("get_Next")', v, scan)
    add(plan, key, d, "replace", first, [=[
local __wmp_pos, @child = 1
-- Nested calls or third-party callbacks may have rebuilt the parent in place.
if __wmp_current_walk ~= __wmp_walk_generation or @api.is_part ~= __wmp_original_part then
    __wmp_nodes = nil
end
if __wmp_nodes then
    @child = __wmp_nodes[1]
else
    @child = @root:call("get_Child")
end
]=], v)
    add(plan, key, d, "replace", advance, [=[
if __wmp_nodes and __wmp_current_walk == __wmp_walk_generation and @api.is_part == __wmp_original_part then
    __wmp_pos = __wmp_pos + 1
    @child = __wmp_nodes[__wmp_pos]
else
    __wmp_nodes = nil
    @child = @child:call("get_Next")
end
]=], v)
    add(plan, key, d, "before", store, [=[
if __wmp_nodes then __wmp_done_nodes(__wmp_nodes) end
]=], v)

    local references = 0
    d:find(v.cache, nil, nil, true, function() references = references + 1; return false end)
    assert(walk.last < signature.header.first and probe.first == signature.first
        and store.last == signature.last and references == 6, "Wilds signature cache lifetime changed")

    add(plan, key, d, "before", signature.header, [=[
-- A borrowed vector never aliases a published key, even on reentrant reads.
local __wmp_sig_spare, __wmp_nodes_spare
local __wmp_walk_generation, __wmp_original_part = 0, @api.is_part
-- Borrow the ordered children for just this synchronous signature call.
-- On an error the detached vector dies with this frame. Never cache a Transform.
local function __wmp_done_nodes(nodes)
    if not __wmp_nodes_spare and #nodes <= 512 then
        for i = #nodes, 1, -1 do nodes[i] = nil end
        __wmp_nodes_spare = nodes
    end
end
local function __wmp_sig_tree(node, list)
    list[#list + 1] = node:get_address()
    local child = node:call("get_Child")
    while child do
        __wmp_sig_tree(child, list)
        child = child:call("get_Next")
    end
end

local function __wmp_sig_read(root, owner, list, nodes)
    if owner then
        list[1] = owner.face
        __wmp_sig_tree(root, list)
    else
        local child = root:call("get_Child")
        while child do
            if nodes then nodes[#nodes + 1] = child end
            list[#list + 1] = child:get_address()
            child = child:call("get_Next")
        end
    end
    local addr = root:get_address()
    -- Only bounded dense integer keys are kept. Preserve the original conversion
    -- and protected error semantics for other values, including invalid objects.
    if #list <= 512 then
        local i = 1
        while i <= #list and math.type(list[i]) == "integer" do i = i + 1 end
        if i > #list then return addr, list end
    end
    return addr, table.concat(list, ",")
end

local function __wmp_sig_equal(old, current)
    if type(old) ~= "table" or type(current) ~= "table" then
        if type(old) == "table" then old = table.concat(old, ",") end
        if type(current) == "table" then current = table.concat(current, ",") end
        return old == current
    end
    if #old ~= #current then return false end
    for i = 1, #old do if old[i] ~= current[i] then return false end end
    return true
end
]=], v)
    add(plan, key, d, "replace", probe, [=[
local @owner = @roots[@root]
local __wmp_list = __wmp_sig_spare or {}
__wmp_sig_spare = nil
__wmp_walk_generation = __wmp_walk_generation + 1
local __wmp_current_walk = __wmp_walk_generation
local __wmp_nodes
if not @owner and @api.is_part == __wmp_original_part then
    __wmp_nodes = __wmp_nodes_spare or {}
    __wmp_nodes_spare = nil
end
local @ok, @addr, @key = pcall(__wmp_sig_read, @root, @owner, __wmp_list, __wmp_nodes)
if not @ok then
    @addr, @key, __wmp_nodes = nil, nil, nil
end
local @entry = @addr and @cache[@addr]
if @entry and __wmp_sig_equal(@entry.key, @key) then
    if @key == __wmp_list and not __wmp_sig_spare then
        for i = #__wmp_list, 1, -1 do __wmp_list[i] = nil end
        __wmp_sig_spare = __wmp_list
    end
    @key = @entry.key
    if @entry.reuse < @interval then
        @entry.reuse = @entry.reuse + 1
        if __wmp_nodes then __wmp_done_nodes(__wmp_nodes) end
        return @entry.sig
    end
end
]=], v)
end

M.features[#M.features + 1] = {
    id = "wilds_signature_addresses", modules = {names.wilds_adapter},
    patch = wilds_signature_addresses,
}
