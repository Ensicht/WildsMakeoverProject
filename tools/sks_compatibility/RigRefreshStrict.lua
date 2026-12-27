-- SKS 1.26 calculates the sorted parameter list *before* its binding reuse
-- check. Keep recalculating it, but reuse the traversal bookkeeping only
-- inside one refresh. Each rig gets a fresh params list and a numeric pass token.
do
    local function rig_scratch(get,plan)
        local pk,ak=names.rig_profile,names.api
        local p,a=get(pk),get(ak)
        assert(not p.occurrences.__wmp_rig_batch and not a.occurrences.__wmp_rig_reader)
        local fn=assert(p:func("function P.needs("))
        find(p,"function P.needs(prog, slots)",{})
        local original=find(p,[=[
    local params, seen, eyes = {}, {}, false
    local visited = {}
    local function visit(s)
        if visited[s] then return end
        visited[s] = true
        local c = prog.channels[s]
        if not c or not c.fn then return end
        if c.is_eye then eyes = true end
        for _, p in ipairs(c.params) do
            if not seen[p] then seen[p] = true; params[#params + 1] = p end
        end
        for _, d in ipairs(c.deps) do visit(d) end
    end
    for s in pairs(slots) do visit(s) end
    table.sort(params)
    return params, eyes
]=],{},fn)
        assert(original.first==fn.first and original.last==fn.last)
        local refresh=assert(a:func("local function refresh_rig_params("))
        find(a,'local Profile = require("ShapeKeySystem_Core.Profile")',{})
        find(a,"local function refresh_rig_params(reuse)",{})
        local body=find(a,[=[
    local prog = C.prog
    if not prog then return end
    for _, rig in ipairs(C.rigs) do
        local slots = {}
        for _, t in ipairs(rig.targets) do for k = 1, t.count do slots[t.slots[k]] = true end end
        local params, eyes = Profile.needs(rig.__wmp_sks_outfit_plan and rig.__wmp_sks_outfit_plan.program or prog, slots)
        local union
        if rig.primary then
            local seen = {}
            union = {}
            for _, list in ipairs({ C.dict_params, params }) do
                for _, p in ipairs(list) do if not seen[p] then seen[p] = true; union[#union + 1] = p end end
            end
        end
        local key = table.concat(params, ",") .. "|" .. (union and table.concat(union, ",") or "")
        local ok, addr = pcall(rig.face.get_address, rig.face)
        local old = reuse and ok and reuse[addr]
        if old and old.params_key == key and old.psig == rig.psig and old.primary == rig.primary then
            rig.params, rig.dict_params, rig.n_bound = old.params, old.dict_params, old.n_bound
        else
            rig.params, rig.n_bound = bind_raw(rig.face, params)
            if union then rig.dict_params = bind_raw(rig.face, union) end
        end
        rig.params_key = key
        rig.use_eyes = eyes
        rig.n_reads = (rig.n_bound or 0) + (eyes and 2 or 0)
    end
]=],{},refresh)
        assert(body.first==refresh.first and body.last==refresh.last)
        local loop=find(a,"for _, rig in ipairs(C.rigs) do",{},refresh)
        local slots=find(a,"local slots = {}",{},refresh)
        local call=find(a,"local params, eyes = Profile.needs(rig.__wmp_sks_outfit_plan and rig.__wmp_sks_outfit_plan.program or prog, slots)",{},refresh)
        add(plan,pk,p,"after",at(fn.finish),[=[
local __wmp_rig_stock = P.needs
function P.__wmp_rig_batch()
    local seen,visited={},{}
    local prog,params,eyes
    local token=0
    local function visit(s)
        if visited[s]==token then return end
        visited[s]=token
        local c=prog.channels[s]
        if not c or not c.fn then return end
        if c.is_eye then eyes=true end
        for _,p in ipairs(c.params) do
            if seen[p]~=token then seen[p]=token; params[#params+1]=p end
        end
        for _,d in ipairs(c.deps) do visit(d) end
    end
    return __wmp_rig_stock,function(current,slots)
        token=token+1
        prog,params,eyes=current,{},false
        for s in pairs(slots) do visit(s) end
        table.sort(params)
        return params,eyes
    end
end
]=],{})
        add(plan,ak,a,"before",loop,[=[
local __wmp_rig_stock,__wmp_rig_batch,__wmp_rig_slots
if C.rigs[2] and Profile.__wmp_rig_batch then
    __wmp_rig_stock,__wmp_rig_batch=Profile.__wmp_rig_batch()
end
]=],{})
        add(plan,ak,a,"replace",slots,"local slots=__wmp_rig_slots or {}",{})
        add(plan,ak,a,"replace",call,[=[
local __wmp_rig_reader=Profile.needs
if __wmp_rig_stock and __wmp_rig_reader==__wmp_rig_stock then
    __wmp_rig_reader=__wmp_rig_batch
    __wmp_rig_slots=slots
else
    __wmp_rig_slots=nil
end
local params,eyes=__wmp_rig_reader(rig.__wmp_sks_outfit_plan and rig.__wmp_sks_outfit_plan.program or prog,slots)
if __wmp_rig_slots then for k in pairs(slots) do slots[k]=nil end end
]=],{})
    end
    M.features[#M.features+1]={id="rig_refresh_scratch",requires={"outfit_program_cache"},
        after_patches=true,modules={names.api,names.rig_profile},patch=rig_scratch}
end
