-- Do not keep a private snapshot or hold a mesh. On background scans the
-- existing public UI row can be kept only if the entire visible value matches.
do
    local function publish_sculpt(get,plan)
        local s=names.api
        local d=get(s)
        local f=d:func("local function build_sculpt_state(")
        local start=find(d,[=[
local sc = state.sculpt
local keys, groups, gi = {}, {}, {}
]=],{},f)
        -- Follow the publisher contract. A raw label is a visible row value;
        -- never reuse the earlier table when that field changed.
        local raw = find(d, "local label = label_of(k.raw_name or k.name)", {}, f, true)
        local sep = " "..string.char(194,183).." "
        local label_block = raw and ([=[
local label = label_of(k.raw_name or k.name)
if k.raw_name then
    label = label and (label .. "@sep" .. k.raw_name) or k.raw_name
end
]=]):gsub("@sep",sep) or ""
        local fields = raw and "raw_name = k.raw_name, label = label" or "label = label_of(k.name)"
        local row=find(d,[=[
for i, k in ipairs(Sculpt.K.keys) do
    local o = {}
    for p, v in pairs(k.overrides) do o[p] = v end
    local kg = Sculpt.group_of(k.name)
    local held_by = k.held ~= nil and kg and { group = kg.name, option = kg.options[kg.value].name } or nil
]=]..label_block..[=[
    keys[i] = { name = k.name, ]=]..fields..[=[, group = k.group, parts = U.copy(k.parts), part_labels = part_labels(k.parts),
                value = Sculpt.effective(k), free_value = k.value,
                default = k.default, overrides = held_by and {} or o, owner = k.owner,
                locked = held_by ~= nil, mixed = k.owner == "expression", in_preset = k.in_preset == true,
                in_group = kg ~= nil, key_group = kg and kg.name or nil, held_by = held_by,
                range = { Sculpt.RANGE[1], Sculpt.RANGE[2] }, section = k.section }
]=],{},f)
        local groups=find(d,([=[
local g = gi[k.group]
if not g then
    local name, slot = part_name(k.group)
    g = { key = k.group, name = name and (name .. (slot and ("@sep" .. slot) or "")) or k.group, key_indices = {} }
    gi[k.group] = g; groups[#groups + 1] = g
end
g.key_indices[#g.key_indices + 1] = i
end
for _, g in ipairs(groups) do
    local seen = {}
    for _, i in ipairs(g.key_indices) do
        local l = keys[i].label
        if l then seen[l] = (seen[l] or 0) + 1 end
    end
    for _, i in ipairs(g.key_indices) do
        local k = keys[i]
        if k.label and ]=]..(raw and "not k.raw_name and " or "")..[=[seen[k.label] > 1 then
]=]):gsub("@sep"," "..string.char(194,183).." "),{},f)
        local write=find(d,"k.label = I18n.f(",{},f)
        local done=find(d,"end end end sc.keys, sc.groups = keys, groups",{},f)
        local close=find(d,'I18n.tr(k.label), k.name)',{},f)
        assert(start.last+1==row.first and row.last+1==groups.first and groups.last+1==write.first
            and close.last+1==done.first and not d.occurrences.__wmp_view_matches)
        find(d,"state.runtime.ui_open = @open",{})
        local parts=d:func("local function part_labels(")
        find(d,"for i, p in ipairs(parts) do local name, slot = part_name(p)",{},parts)
        find(d,"if same and slots[i] then out[i] = slots[i]",{},parts)
        find(d,"else out[i] = p end end return out",{},parts)
        add(plan,s,d,"after",start,[=[
local __old = not state.runtime.ui_open and not C.edit_mode and not C.preview and
    not C.menu and not C.preview_open and type(sc.keys)=="table" and
    getmetatable(sc.keys)==nil and sc.keys
local __prev_parts, __prev_labels
local function __flat(a,b)
    if type(a)~="table" or getmetatable(a)~=nil then return false end
    local count=0
    for p,v in next,b do
        if a[p]~=v or type(v)=="table" then return false end
        count=count+1
    end
    for _ in next,a do count=count-1 end
    return count==0
end
local function __wmp_view_matches(r,k,kg,held,label,value)
    -- Leave edited, grouped and held rows to the normal publisher.
    if kg~=nil or held or type(r)~="table" or getmetatable(r)~=nil or
        r.name~=k.name or r.label~=label or ]=]..(raw and "r.raw_name~=k.raw_name or " or "")..[=[r.group~=k.group or
        r.value~=value or r.free_value~=k.value or r.default~=k.default or
        r.section~=k.section or r.owner~=k.owner or r.locked~=false or
        r.mixed~=(k.owner=="expression") or r.in_preset~=(k.in_preset==true) or
        r.in_group~=false or r.key_group~=nil or r.held_by~=nil then return false end
    if not __flat(r.parts,k.parts) or not __flat(r.range,Sculpt.RANGE) or
        not __flat(r.overrides,k.overrides) then return false end
    local n=0
    for _ in next,r do n=n+1 end
    if n~=14+]=]..(raw and "(k.raw_name~=nil and 1 or 0)+" or "")..[=[(label~=nil and 1 or 0)+(k.section~=nil and 1 or 0) then return false end
    if not __flat(__prev_parts,k.parts) then
        __prev_parts=k.parts
        __prev_labels=part_labels(k.parts)
    end
    return __flat(r.part_labels,__prev_labels)
end
]=],{})
        local make=find(d,"local o = {}",{}, {first=row.first,last=row.last})
        add(plan,s,d,"before",make,[=[
local __prior = __old and __old[i]
local __kg = Sculpt.group_of(k.name)
local __held = k.held ~= nil and __kg and {group=__kg.name,option=__kg.options[__kg.value].name} or nil
]=]..label_block..[=[
local __label, __value = ]=]..(raw and "label" or "label_of(k.name)")..[=[, Sculpt.effective(k)
if __prior and __wmp_view_matches(__prior,k,__kg,__held,__label,__value) then
    keys[i]=__prior
else
]=],{})
        add(plan,s,d,"replace",find(d,[=[
local kg = Sculpt.group_of(k.name)
local held_by = k.held ~= nil and kg and { group = kg.name, option = kg.options[kg.value].name } or nil
]=],{},row),"local kg, held_by = __kg, __held",{})
        if raw then
            add(plan,s,d,"replace",find(d,label_block,{},row),"",{})
        else
            add(plan,s,d,"replace",find(d,"label_of(k.name)",{},row),"__label",{})
        end
        add(plan,s,d,"replace",find(d,"Sculpt.effective(k)",{},row),"__value",{})
        add(plan,s,d,"before",at(groups.first),"end",{})
        add(plan,s,d,"before",at(write.first),[=[
if __old and rawequal(k,__old[i]) then k=U.copy(k);keys[i]=k end
]=],{})
    end
    M.features[#M.features+1]={id="sculpt_view_rows",after_patches=true,
        modules={names.api},patch=publish_sculpt}
end
