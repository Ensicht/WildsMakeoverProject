-- Built on the private ordered-reader patch. Do not change either of the
-- author's cache limits. Eviction still invalidates all signatures at once.
do
    local module = "ShapeKeySystem_Games.Wilds.Adapter"
    local function workspace(get, plan)
        local d, v = get(module), {}
        local fn = member(d, "signature", v)
        params(d, fn, v, "root")
        local begin = find(d, [=[
local @owner = @owners[@root]
local __wmp_list = __wmp_sig_spare or {}
__wmp_sig_spare = nil
]=], v, fn)
        local probe = find(d, [=[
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
local @parts = {}
]=], v, fn)
        local finish = find(d, [=[
local @sig = table.concat(@parts, "|")
if not @entry and next(@cache) ~= nil then
    local @n = 0
    for @i in pairs(@cache) do @n = @n + 1 end
    if @n >= 16 then @cache = {} end
end
if @addr then @cache[@addr] = { key = @key, sig = @sig, reuse = 0 } end
return @sig
]=], v, fn)
        assert(begin.first == fn.first and finish.last == fn.last and begin.last < probe.first and probe.last < finish.first)
        find(d, "local @cache = {} local @interval = 6", v)
        assert(not d.occurrences.__wmp_recycle and not d.occurrences.__wmp_names_spare)
        -- The descriptor must remain a private array of strings. Reject custom
        -- consumers and extra uses of the borrowed key, row, or output list.
        local function uses(name, expected)
            local count = 0
            for _, p in ipairs(d.occurrences[name]) do
                if p >= fn.first and p <= fn.last then count = count + 1 end
            end
            assert(count == expected, "custom signature reader: " .. name)
        end
        uses(v.entry, 9)
        uses(v.key, 9)
        uses(v.parts, 16)
        find(d, "local @read = __wmp_try_names(__wmp_nodes, @parts)", v, fn)
        find(d, [=[
if @count and @count > 0 then
    @parts[#@parts + 1] = table.concat({ @part_addr, @mesh:get_address(), @count, @path(@mesh) or "" }, ":")
end
]=], v, fn)
        add(plan, module, d, "before", fn.header, [=[
local __wmp_keys, __wmp_rows, __wmp_names_spare = {}, {}
local function __wmp_recycle(row)
    local t = row.key
    if type(t) == "table" then
        for i = #t, 1, -1 do t[i] = nil end
        if not __wmp_sig_spare then __wmp_sig_spare = t
        elseif #__wmp_keys < 15 then __wmp_keys[#__wmp_keys + 1] = t end
    end
    row.key, row.sig, row.reuse = nil, nil, nil
end
]=], v)
        add(plan, module, d, "replace", begin, [=[
local @owner = @owners[@root]
local __wmp_list = __wmp_sig_spare
__wmp_sig_spare = nil
if not __wmp_list then
    local last = #__wmp_keys
    if last > 0 then __wmp_list, __wmp_keys[last] = __wmp_keys[last], nil
    else __wmp_list = {} end
end
]=], v)
        add(plan, module, d, "replace", probe, [=[
local @entry = @addr and @cache[@addr]
if @entry and @entry.reuse < @interval and __wmp_sig_equal(@entry.key, @key) then
    if @key == __wmp_list and not __wmp_sig_spare then
        for i = #__wmp_list, 1, -1 do __wmp_list[i] = nil end
        __wmp_sig_spare = __wmp_list
    end
    @entry.reuse = @entry.reuse + 1
    if __wmp_nodes then __wmp_done_nodes(__wmp_nodes) end
    return @entry.sig
end
-- A full read must keep its own key until all getters have returned.
-- Any of them can reenter and evict even this very same root.
local @parts = __wmp_names_spare or {}
__wmp_names_spare = nil
]=], v)
        add(plan, module, d, "replace", finish, [=[
local @sig = table.concat(@parts, "|")
if not __wmp_names_spare and #@parts <= 512 then
    for i = #@parts, 1, -1 do @parts[i] = nil end
    __wmp_names_spare = @parts
end
if not @entry and next(@cache) ~= nil then
    local @n = 0
    for @i in pairs(@cache) do @n = @n + 1 end
    if @n >= 16 then
        for _, retired in pairs(@cache) do
            __wmp_recycle(retired)
            if #__wmp_rows < 16 then __wmp_rows[#__wmp_rows + 1] = retired end
        end
        @cache = {}
    end
end
if @addr then
    local row = @cache[@addr]
    if row then
        __wmp_recycle(row)
    else
        local last = #__wmp_rows
        if last > 0 then row, __wmp_rows[last] = __wmp_rows[last], nil
        else row = {} end
    end
    row.key, row.sig, row.reuse = @key, @sig, 0
    @cache[@addr] = row
end
return @sig
]=], v)
    end
    M.features[#M.features + 1] = {
        id = "wilds_signature_workspace", modules = {module}, after_patches = true,
        requires = {"wilds_signature_addresses"}, patch = workspace,
    }
end
