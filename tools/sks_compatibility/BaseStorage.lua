-- A discarded, newly created buffer is private. Never borrow a table owned by
-- a target, and never retain a mesh, a sculpt key or a previous weight.
do
    local function apply(get,plan)
        local key=names.api
        local doc=get(key)
        local body=doc:func("local function refresh_base(")
        local drive=doc:func("local function drive(")
        assert(not doc.occurrences.__wmp_empty_base)
        find(doc,"local function refresh_base(t)",{})
        find(doc,[=[if t.base_keys and t.base_ver ~= Sculpt.version then refresh_base(t) end]=],{},drive)
        local code=find(doc,[=[
    local base, any = t.base or {}, false
    for k = 1, t.count do
        local key = t.base_keys[k]
        local b = key and Sculpt.base_value(key, t.name, C.preview) or 0
        base[k] = b
        if b > 0 then any = true end
    end
    t.base = any and base or nil
    t.base_ver = Sculpt.version
]=],{},body)
        add(plan,key,doc,"before",body.header,"local __wmp_empty_base",{})
        add(plan,key,doc,"replace",code,[=[
    local base, any = t.base, false
    local own = not base
    if own then base, __wmp_empty_base = __wmp_empty_base or {}, nil end
    for k = 1, t.count do
        local key = t.base_keys[k]
        local b = key and Sculpt.base_value(key, t.name, C.preview) or 0
        base[k] = b
        if b > 0 then any = true end
    end
    if own and not any then
        for k = 1, #base do base[k] = nil end
        __wmp_empty_base = base
    end
    t.base = any and base or nil
    t.base_ver = Sculpt.version
]=],{})
    end
    M.features[#M.features+1]={id="private_base_storage",modules={names.api},after_patches=true,
        requires={"rebuild_workspace"},patch=apply}
end
