-- Reconstruct the current matching decisions before reusing any numeric data.
-- No private references survive a scan. Only the existing public inventory
-- can lend pure one-element arrays or read-only normalized index maps.
do
    local function reuse_shape(get,plan)
        local key=names.sculpt
        local d=get(key)
        local f=d:func("function S.rebuild(")
        local maps=d:func("local function __wmp_dynamic_maps(")
        local function lookup(pattern,scope)
            return find(d,pattern,{},scope or f)
        end
        local function edit(mode,at,body) add(plan,key,d,mode,at,body,{}) end
        local first=lookup("local __wmp_copy = __wmp_indices and rawget(parts,3) and {} or nil")
        local rows=lookup("for _, t in ipairs(targets) do local n = #t.items",maps)
        local tag=lookup("if #item.idx > 0 then label = Ext.norm(item.key.name) end",maps)
        local make=lookup("local buckets = {}",maps)
        local finish=lookup("previous, count = buckets, n",maps)
        local original=lookup("parts = {}, default = dv, preset_value = av")
        local extend=lookup("key.parts[#key.parts + 1] = part.id")
        local no_groups=lookup("for _, g in ipairs(m or {}) do",d:func("function refresh_held("))
        lookup("K.keys, K.by_name, K.targets = keys, by_name, targets")
        assert(not d.occurrences.__wmp_lend_single and count_fields(d,"parts")==4
            and count_fields(d,"idx")==13 and count_fields(d,"dyn_by_norm")==6)
        local short=d:func("function S.key_of(")
        local body=lookup([=[
local short = channel_name:match("([^%.]+)$") or channel_name
return (short:gsub("_[Ll][Oo][Dd]%d+$", ""))
]=],short)
        assert(body.first==short.first and body.last==short.last)
        local first_name=lookup('local sep = cn ~= "" and Labels.separator_title(S.key_of(cn))')
        local second_name=lookup('local name = S.key_of(cn)')
        local copies=d:func("local function __wmp_copy_rows(")
        local copy_name=lookup('local key=cn~="" and not Labels.separator_title(S.key_of(cn)) and by_name[S.key_of(cn)]',copies)
        lookup("for _, p in ipairs(k.parts) do if p == part then found = true end end", d:func("function S.set_override("))
        lookup("for _, p in ipairs(k.parts) do local o = lookup(preset.overrides[p], k.name)", d:func("function S.apply_preset("))
        edit("before",maps.header,[=[
local __wmp_short_fn=S.key_of
local __wmp_empty_members={}
local function __wmp_lend_single(v)
    if type(v)=="table" and not getmetatable(v) and next(v)==1 and next(v,1)==nil then
        return v[1]
    end
end
local function __wmp_seed_numeric(pool,targets)
    local previous
    for _,t in ipairs(targets) do
        if previous~=t.items then
            for _,row in ipairs(t.items) do
                local v=row.idx
                local i=type(v)=="table" and rawget(v,1)
                if i and not pool[i] and math.type(i)=="integer" and i>=0
                    and __wmp_lend_single(v)==i then pool[i]=v end
            end
            previous=t.items
        end
    end
end
local function __wmp_part_ids(enabled,prev,id)
    if not enabled or type(id)~="string" then return {} end
    if prev and __wmp_lend_single(prev.parts)==id then
        return prev.parts
    end
    return {id}
end
local function __wmp_checked_map(old,tags,n,needed,pool)
    local map=old and old.dyn_by_norm
    if type(map)~="table" or getmetatable(map) then return end
    local count=0
    for name,bucket in next,map do
        if type(name)~="string" then return end
        local i=__wmp_lend_single(bucket)
        if math.type(i)~="integer" or i<1 or i>n or tags[i]~=name then return end
        if pool[i] and pool[i]~=bucket then return end
        pool[i]=bucket
        count=count+1
    end
    if count==needed then return map end
end
]=])
        edit("replace",first_name,[=[
local __read=S.key_of
local __name=cn~="" and __read(cn)
local sep=cn~="" and Labels.separator_title(__name)
]=])
        edit("replace",second_name,[=[
local name=__read==__wmp_short_fn and S.key_of==__read and __name or S.key_of(cn)
]=])
        edit("replace",copy_name,[=[
local __read=S.key_of
local __name=cn~="" and __read(cn)
local key=cn~="" and not Labels.separator_title(__name)
    and by_name[__read==__wmp_short_fn and S.key_of==__read and __name or S.key_of(cn)]
]=])
        edit("before",first,"if __wmp_indices then __wmp_seed_numeric(__wmp_indices,K.targets) end")
        edit("replace",rows,[=[
for position,t in ipairs(targets) do
    local n = #t.items
    local needed=0
]=])
        edit("replace",tag,"if #item.idx>0 then label=Ext.norm(item.key.name); needed=needed+1 end")
        edit("replace",make,[=[
local buckets=__wmp_checked_map(K.targets[position],tags,n,needed,pool)
if not buckets then
    buckets={}
]=])
        edit("before",finish,"end")
        edit("replace",original,"parts=__wmp_part_ids(__wmp_indices,prev,part.id),default=dv,preset_value=av")
        edit("replace",extend,[=[
if not __wmp_indices or type(part.id)~="string" then key.parts[#key.parts+1]=part.id
elseif key.group~=part.id then
    if #key.parts==1 then key.parts={key.group,part.id}
    else key.parts[#key.parts+1]=part.id end
end
]=])
        edit("replace",no_groups,"for _,g in ipairs(m or __wmp_empty_members) do")
    end
    M.features[#M.features+1]={id="sculpt_scalar_inventory",after_patches=true,
        modules={names.sculpt},requires={"sculpt_copy_rows"},patch=reuse_shape}
end
