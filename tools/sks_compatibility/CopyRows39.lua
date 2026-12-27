-- Per-rebuild sharing of read-only descriptors for consecutive copy parts.
-- A slot is compared after *current* ownership, separators and key lookup.
-- Never stores a live target, actor, mesh or previous key in a cache.
do
    local function copies(get,plan)
        local k=names.sculpt
        local d=get(k)
        local f=d:func("function S.rebuild(")
        local api=get(names.api)
        -- The companion API only counts these targets and checks identities.
        -- It must not acquire an item or hand it to a second writer.
        local allowed={
            find(api,"next(Sculpt.K.targets)",{}),
            find(api,[=[
for _,t in ipairs(Sculpt.K.targets) do
    if rawequal(t, target) then member=true
    elseif t.mesh==mesh or t.addr==target.addr then return false end
end
]=],{}),
            find(api,"if cfg.enabled and #Sculpt.K.targets > 0 then",{})}
        assert(not api.occurrences.items and not api.occurrences["\0items"],"additional API item access")
        local function covers(ranges,offset)
            for _,r in ipairs(ranges) do
                if r.first<=offset and offset<=r.last then return true end
            end
        end
        for _,offset in ipairs(api.occurrences.Sculpt) do
            local tok=api.tokens
            if tok[offset+1].value=="." and tok[offset+2].value=="K" then
                assert(tok[offset+3].value==".","indirect Sculpt.K access")
                if tok[offset+4].value=="targets" then
                    assert(covers(allowed,offset),"unrecognized API target access")
                end
            end
        end
        local uses={}
        local function uses_of(pattern,scope)
            local hit=find(d,pattern,{},scope)
            uses[#uses+1]=hit
            return hit
        end
        local function at_source(pattern,scope)
            return uses_of(pattern,scope or f)
        end
        assert(not d.occurrences.__wmp_copy_rows)
        assert(count_fields(d,"items")==12 and count_fields(d,"weight")==3,
            "unexpected item readers")
        local before=at_source("local seen_part = {}")
        local loop=at_source([=[
local items, item_of = {}, {}
for i, cn in ipairs(part.names) do
    local idx = i - 1
    local key = cn ~= "" and not Labels.separator_title(S.key_of(cn)) and by_name[S.key_of(cn)]
    if key and not own[idx] then
        local it = item_of[key.name]
        if not it then
            it = {key=key, idx=__wmp_indices and __wmp_indices.empty or {}}
            item_of[key.name] = it; items[#items + 1] = it
        end
        __wmp_append_index(__wmp_indices, it, idx)
    end
end
]=])
        local publish=at_source("K.keys, K.by_name, K.targets = keys, by_name, targets")
        local active=d:func("local function tick_active(")
        local entry=at_source("for name in pairs(dynamic_names) do dynamic_names[name] = nil end",active)
        at_source([=[
local item = t.items[item_index]
if full or item.weight == nil or t.pending_set[item_index] or current[item_index] or t.dynamic[item_index] then
    item.weight = value_for(item.key, t.id, preview)
end
local w, keep = item.weight, false
]=],active)
        local normal=d:func("function S.tick(")
        at_source("for _, item in ipairs(t.items) do writes = writes + write_item(t, item, preview, eps, batch) end",normal)
        at_source("for i in pairs(current) do writes = writes + write_item(t, t.items[i], preview, eps, batch) end",normal)
        local write=d:func("local function write_item(")
        uses_of("local function write_item(t, item, preview, eps, batch)")
        at_source("local w = value_for(item.key, t.id, preview)",write)
        at_source("for _, i in ipairs(item.idx) do",write)
        at_source("if W.set_weight(t.mesh, i, w, item.key.name, batch) then",write)
        at_source('Trail.event("sculpt: %s channel %d (%s) refused by the game adapter", t.id, i, item.key.name)',write)
        uses_of([=[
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
]=])
        uses_of([=[
local n = #t.items
local same = previous and n == count
for i,item in ipairs(t.items) do
    local label = pool.empty
    if #item.idx > 0 then label = Ext.norm(item.key.name) end
]=])
        at_source("local items = {} local item_of = {}")
        at_source("if not item_of[name] then")
        at_source([=[
item_of[name] = {key=key, idx=__wmp_indices and __wmp_indices.empty or {}}
items[#items + 1] = item_of[name]
]=])
        at_source("__wmp_append_index(__wmp_indices, item_of[name], idx)")
        at_source([=[
items = items, layout = part.layout or part.fingerprint,
last = {}, stable = 0, dirty = true }
]=])
        at_source([=[
items = items, layout = part.layout or part.fingerprint,
last = {}, stable = 0, dirty = true, copy = true }
]=])
        at_source([=[
for i, item in ipairs(t.items) do
    if #item.idx > 0 then
        local name = Ext.norm(item.key.name)
]=])
        at_source([=[
for i, item in ipairs(t.items) do
    t.by_key[item.key.name] = i
    if #item.idx > 0 then
        local name = Ext.norm(item.key.name)
]=])
        at_source("if i and #t.items[i].idx > 0 and not t.pending_set[i] then",d:func("function S.mark_dirty("))
        at_source("for i, item in ipairs(t.items) do if #item.idx > 0 then queue(t, i) end end",active)
        at_source("for _, i in ipairs(item.idx) do",active)
        at_source("if W.set_weight(t.mesh, i, w, item.key.name, batch) then",active)
        at_source([=[
for _, item in ipairs(t.items) do n = n + #item.idx end
Trail.event("sculpt: writing %s (%d keys, %d channels)", t.id, #t.items, n)
]=],normal)
        at_source([=[
for _, item in ipairs(t.items) do
    for _, i in ipairs(item.idx) do
        local l = t.last[i]
        if l ~= nil and l ~= 0 then pcall(W.set_weight, t.mesh, i, 0.0, item.key.name) end
        t.last[i] = 0.0
    end
end
]=],d:func("function S.zero_all("))
        -- A new field assignment, alias, rawset or argument escape outside
        -- the verified expressions turns off only this mechanism.
        for _,symbol in ipairs({"item","items","item_of","it"}) do
            assert(not d.occurrences["\0"..symbol],"indirect item access")
            for _,offset in ipairs(d.occurrences[symbol]) do
                assert(covers(uses,offset),"unknown item access: "..symbol)
            end
        end
        local lookup=d:func("local function lookup(")
        for _,offset in ipairs(d.occurrences.t) do
            if d.tokens[offset+1].value=="[" then
                assert(lookup.first<=offset and offset<=lookup.last,"indirect target access")
            end
        end
        assert(before.last<loop.first and loop.last<publish.first and publish.last<entry.first)
        add(plan,k,d,"before",f.header,[=[
local __wmp_copy_shared=false
local function __wmp_copy_rows(work,pool,names,own,by_name)
    local same,n=work.items~=nil,0
    for i,cn in ipairs(names) do
        local key=cn~="" and not Labels.separator_title(S.key_of(cn)) and by_name[S.key_of(cn)]
        local row=key and not own[i-1] and key or false
        if work[i]~=row then work[i],same=row,false end
        n=i
    end
    if same and work.n==n then work.shared=true;return work.items end
    local items,item_of={},{}
    for i=1,n do
        local key=work[i]
        if key then
            local it=item_of[key.name]
            if not it then
                it={key=key,idx=pool.empty}
                item_of[key.name]=it;items[#items+1]=it
            end
            __wmp_append_index(pool,it,i-1)
        end
    end
    work.items,work.n=items,n
    return items
end
]=],{})
        add(plan,k,d,"before",before,
            "local __wmp_copy = __wmp_indices and rawget(parts,3) and {} or nil",{})
        add(plan,k,d,"before",loop,[=[
local items
if __wmp_copy and type(part.names)=="table" and getmetatable(part.names)==nil
    and type(own)=="table" and getmetatable(own)==nil then
    items=__wmp_copy_rows(__wmp_copy,__wmp_indices,part.names,own,by_name)
else
]=],{})
        local declare=at_source("local items, item_of = {}, {}")
        add(plan,k,d,"replace",declare,"local item_of = {}; items = {}",{})
        add(plan,k,d,"after",loop,"end",{})
        add(plan,k,d,"after",publish,"__wmp_copy_shared = __wmp_copy and __wmp_copy.shared or false",{})
        add(plan,k,d,"before",entry,[=[
-- Do not carry read-only sharing into the optional mutable active writer.
if __wmp_copy_shared then
    for _,t in ipairs(K.targets) do
        if t.copy then
            local detached={}
            for i,it in ipairs(t.items) do detached[i]={key=it.key,idx=it.idx} end
            t.items=detached
        end
    end
    __wmp_copy_shared=false
end
]=],{})
    end
    M.features[#M.features+1]={id="sculpt_copy_rows",after_patches=true,
        modules={names.sculpt},requires={"sculpt_scan_indices"},patch=copies}
end
