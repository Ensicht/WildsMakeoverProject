-- The old scene_channel_keys also changes the scene walk. This feature only
-- touches Names already compiled by outfit_program_cache. Use the author's
-- raw output table, scratch buffer, dynamic U.norm, and exact call order.
do
    local mod = names.outfit_names
    local function raw_channel_keys(get, plan)
        local d = get(mod)
        local seen = d.occurrences
        assert(not seen.__wmp_key_add_raw and not seen.__wmp_key_add and not seen._ENV,
               "unrecognized name helper scope")
        assert(#(seen.key_buf or {}) == 6 and #(seen.raw_buf or {}) == 5 and #(seen.keys or {}) == 8,
               "unrecognized key readers")
        local head = find(d, 'local U = require("ShapeKeySystem_Core.Util") local N = {}', {})
        assert(head.first == 1, "unrecognized name environment")
        find(d, 'local keys, n = N.keys(channel_name, exact and raw_buf)', {})
        find(d, 'local keys, n = N.keys(channel_name)', {})
        local fn = assert(d:func("function N.keys("))
        local header = find(d, "local key_buf, raw_buf = {}, {} function N.keys(channel_name, raw)", {})
        assert(header.last == fn.args_end, "unknown raw key definition")
        local body = find(d, [=[
    local n = 0
    local is_lod = false
    local function add(s)
        if not s or s == "" then return end
        local base = s:gsub("_[Ll][Oo][Dd]%d+$", "")
        if base ~= s then is_lod = true end
        n = n + 1; key_buf[n] = U.norm(s)
        if raw then raw[n] = s end
        if base ~= s then
            n = n + 1; key_buf[n] = U.norm(base)
            if raw then raw[n] = base end
        end
    end
    add(channel_name)
    local first = channel_name:match("^[^%.]+%.(.+)$")
    add(first)
    local last = channel_name:match("^.+%.([^%.]+)$")
    if last ~= first then add(last) end
    for i = n + 1, #key_buf do key_buf[i] = nil end
    return key_buf, n, is_lod
]=], {}, fn)
        assert(body.first == fn.first and body.last == fn.last, "unknown raw key body")
        -- n, is_lod and raw are local to each invocation, including re-entry
        -- from U.norm or raw's __newindex. Never keep an output table here.
        add(plan, mod, d, "before", fn.header, [=[
local function __wmp_key_add_raw(s, n, is_lod, raw)
    if not s or s == "" then return n, is_lod end
    local base = s:gsub("_[Ll][Oo][Dd]%d+$", "")
    if base ~= s then is_lod = true end
    n = n + 1; key_buf[n] = U.norm(s)
    if raw then raw[n] = s end
    if base ~= s then
        n = n + 1; key_buf[n] = U.norm(base)
        if raw then raw[n] = base end
    end
    return n, is_lod
end
]=], {})
        add(plan, mod, d, "replace", body, [=[
    local n, is_lod = __wmp_key_add_raw(channel_name, 0, false, raw)
    local first = channel_name:match("^[^%.]+%.(.+)$")
    n, is_lod = __wmp_key_add_raw(first, n, is_lod, raw)
    local last = channel_name:match("^.+%.([^%.]+)$")
    if last ~= first then n, is_lod = __wmp_key_add_raw(last, n, is_lod, raw) end
    for i = n + 1, #key_buf do key_buf[i] = nil end
    return key_buf, n, is_lod
]=], {})
    end
    M.features[#M.features + 1] = {
        id="raw_channel_keys", modules={mod}, requires={"outfit_program_cache"},
        after_patches=true, patch=raw_channel_keys,
    }
end
