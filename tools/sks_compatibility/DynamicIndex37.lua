-- Scope to one synchronous Wilds rebuild. Public item records and all
-- mutable target state stay private. No old target or mesh is consulted.
do
    local function dynamic_index(get, plan)
        local key = names.sculpt
        local d = get(key)
        local f = d:func("function S.rebuild(")
        local function check(pattern, scope)
            return find(d,pattern,{},scope or f)
        end
        assert(not d.occurrences.__wmp_indices and count_fields(d,"idx")==11
            and count_fields(d,"dyn_by_norm")==5 and count_fields(d,"items")==10,
            "sculpt index use changed")
        local start=check("local keys, by_name, targets = {}, {}, {}")
        local first=check("item_of[name] = { key = key, idx = {} }")
        local append=check("table.insert(item_of[name].idx, idx)")
        local copy=check("it = { key = key, idx = {} }")
        local append_copy=check("it.idx[#it.idx + 1] = idx")
        local dynamic=check([=[
for _, t in ipairs(targets) do
    t.dyn_by_norm, t.dyn_prev = {}, {}
    for i, item in ipairs(t.items) do
        if #item.idx > 0 then
            local name = Ext.norm(item.key.name)
            local bucket = t.dyn_by_norm[name] or {}
            bucket[#bucket + 1], t.dyn_by_norm[name] = i, bucket
        end
    end
end
]=])
        check("if W.adapter.active_sculpt then for _, t in ipairs(targets) do")
        check("t.by_key[item.key.name] = i if #item.idx > 0 then local name = Ext.norm(item.key.name)")
        assert(start.last<first.first and first.last<append.first and append.last<copy.first
            and copy.last<append_copy.first and append_copy.last<dynamic.first)
        local normal=d:func("function S.tick(")
        local active=d:func("local function tick_active(")
        check("if i and #t.items[i].idx > 0 and not t.pending_set[i] then",d:func("function S.mark_dirty("))
        check("for i, item in ipairs(t.items) do if #item.idx > 0 then queue(t, i) end end",active)
        check("for _, i in ipairs(item.idx) do local last = t.last[i]",active)
        check("for _, i in ipairs(item.idx) do local l = last[i]",d:func("local function write_item("))
        check("for _, item in ipairs(t.items) do n = n + #item.idx end",normal)
        check("for _, i in ipairs(t.dyn_by_norm[name] or {}) do current[i] = true end",normal)
        check("for _, i in ipairs(t.dyn_by_norm[name] or {}) do now[i] = true end",normal)
        check("for _, i in ipairs(item.idx) do local l = t.last[i]",d:func("function S.zero_all("))
        add(plan,key,d,"before",f.header,[=[
-- One singleton per channel, detached before appending a second LOD.
local function __wmp_append_index(pool, item, index)
    local vector = item.idx
    if not pool or #vector >= 2 then
        vector[#vector+1] = index
    elseif #vector == 1 then
        item.idx = {vector[1],index}
    else
        local single = pool[index]
        if not single then single = {index}; pool[index] = single end
        item.idx = single
    end
end

-- Compare the actual ordered result of normalization, including skipped
-- items. Equal maps need no name hash, preset or part identity assumption.
local function __wmp_dynamic_maps(targets, pool)
    local tags, previous, count = {}, nil, 0
    for _, t in ipairs(targets) do
        local n = #t.items
        local same = previous and n == count
        for i,item in ipairs(t.items) do
            local label = pool.empty
            if #item.idx > 0 then label = Ext.norm(item.key.name) end
            if tags[i] ~= label then tags[i], same = label, false end
        end
        if not same then
            local buckets = {}
            for i=1,n do
                local name = tags[i]
                if name ~= pool.empty then
                    local bucket = buckets[name]
                    if not bucket then
                        local single = pool[i]
                        if not single then single = {i}; pool[i] = single end
                        buckets[name] = single
                    elseif #bucket == 1 then
                        buckets[name] = {bucket[1],i}
                    else
                        bucket[#bucket+1] = i
                    end
                end
            end
            previous, count = buckets, n
        end
        t.dyn_by_norm, t.dyn_prev = previous, {}
    end
end
]=],{})
        add(plan,key,d,"after",start,[=[
local __wmp_indices = type(parts) == "table" and getmetatable(parts) == nil and rawget(parts,2)
    and W.adapter.id == "mhwilds" and not W.adapter.active_sculpt
    and {empty={}} or nil
]=],{})
        add(plan,key,d,"replace",first,"item_of[name] = {key=key, idx=__wmp_indices and __wmp_indices.empty or {}}",{})
        add(plan,key,d,"replace",append,"__wmp_append_index(__wmp_indices, item_of[name], idx)",{})
        add(plan,key,d,"replace",copy,"it = {key=key, idx=__wmp_indices and __wmp_indices.empty or {}}",{})
        add(plan,key,d,"replace",append_copy,"__wmp_append_index(__wmp_indices, it, idx)",{})
        add(plan,key,d,"before",dynamic,"if __wmp_indices then __wmp_dynamic_maps(targets,__wmp_indices) else",{})
        add(plan,key,d,"after",dynamic,"end",{})
    end
    M.features[#M.features+1] = {id="sculpt_scan_indices",requires={"sculpt_single_owner"},
        modules={names.sculpt},after_patches=true,patch=dynamic_index}
end
