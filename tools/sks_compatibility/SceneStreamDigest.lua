-- The original metrics and FNV-1a bytes are unchanged. Restrict this to the
-- complete, private channel list of the native Wilds reader in this scan.
do
    local function stream(get,plan)
        local k=names.scene
        local d,u=get(k),get("ShapeKeySystem_Core.Util")
        for token in pairs(d.occurrences) do
            assert(not token:find("^__wmp_fnv50"),"reserved digest name in use")
        end
        local fn=assert(u:func("function U.fnv("))
        find(u,"function U.fnv(s)",{})
        local body=find(u,[=[
local h = 0x811C9DC5
for i = 1, #s do
    h = ((h ~ s:byte(i)) * 0x01000193) & 0xFFFFFFFF
end
return string.format("%08x", h)
]=],{},fn)
        assert(body.first==fn.first and body.last==fn.last and #u.occurrences.fnv==2)
        find(u,'.. U.fnv(s)',{})
        find(u,'function U.path(...)',{})
        local function source_line(token)
            local prefix=u.source:sub(1,u.tokens[token].lo-1):gsub("\r\n","\n"):gsub("\n\r","\n")
            return 1+select(2,prefix:gsub("[\r\n]",""))
        end
        local span={first_line=tostring(source_line(fn.header.first)),last_line=tostring(source_line(fn.finish))}
        find(d,'local U = require("ShapeKeySystem_Core.Util")',{})
        find(d,'local W = require("ShapeKeySystem_Core.Writer")',{})
        local cn=assert(d:func("local function channel_names("))
        local reader=find(d,[=[
local M_CNAME = W.M_CNAME
if M_CNAME and not S.adapter.hash_names then
    local names = {}
    for i = 0, n - 1 do names[i + 1] = M_CNAME:call(mesh, i) or "" end
    return names
end
return NameHash.names_of(mesh, n, known or {}, S.adapter.hash_item_only)
]=],{},cn)
        assert(cn.first==reader.first and cn.last==reader.last)
        assert(#d.occurrences.channel_names==2)
        local read=assert(d:func("local function read_parts("))
        local scan=assert(d:func("function S.scan("))
        find(d,"local function read_parts(parent, known, face, __wmp_scan_layouts, __wmp_loan)",{})
        find(d,"local __wmp_scan_layouts = __wmp_mesh_layouts.begin(S.adapter, W.M_CNAME)",{},scan)
        find(d,"parts=read_parts(parent,opts.known,face,__wmp_scan_layouts,__wmp_loan)",{},scan)
        find(d,[=[
local A = S.adapter
local stamp = A.cache_channels and A.channel_stamp(mesh)
local entry = stamp and channel_cache[mesh]
local __wmp_layout_group = __wmp_mesh_layouts.group(__wmp_scan_layouts, mesh, n)
if __wmp_layout_group and __wmp_layout_group.entry then entry = __wmp_layout_group.entry end
if not entry or entry.n ~= n or entry.stamp ~= stamp or entry.known ~= known or entry.adapter ~= A then
    local names = channel_names(mesh, n, known)
    local writable, any = A.channel_writable, false
    local context = A.write_context and A.write_context(mesh)
    for i, name in ipairs(names) do
        if writable and not writable(name, mesh, i - 1, context) then names[i] = ""
        elseif name ~= "" then any = true end
    end
    local sorted = {}
    for i, name in ipairs(names) do sorted[i] = name end
    table.sort(sorted)
    entry = {names = names, n = n, stamp = stamp, known = known, adapter = A,
        fingerprint = U.fnv(table.concat(sorted, "\n")), layout = U.fnv(table.concat(names, "\n")), has_writable = any,
        matches = setmetatable({}, {__mode = "k"})}
    if stamp then channel_cache[mesh] = entry end
    if __wmp_layout_group then __wmp_layout_group.entry = entry end
end
]=],{},read)
        local prep=find(d,[=[
local sorted = {}
for i, name in ipairs(names) do sorted[i] = name end
table.sort(sorted)
]=],{},read)
        local fields=find(d,[=[
fingerprint = U.fnv(table.concat(sorted, "\n")), layout = U.fnv(table.concat(names, "\n"))
]=],{},read)
        assert(cn.finish<read.header.first and read.finish<scan.header.first)
        add(plan,k,d,"replace",find(d,"return names",{},cn),"return names,true",{})
        add(plan,k,d,"replace",find(d,"return NameHash.names_of(mesh,n,known or {},S.adapter.hash_item_only)",{},cn),
            "return (NameHash.names_of(mesh,n,known or {},S.adapter.hash_item_only))",{})
        add(plan,k,d,"replace",find(d,"local names=channel_names(mesh,n,known)",{},read),
            "local names,__wmp_fnv50_native=channel_names(mesh,n,known)",{})
        add(plan,k,d,"before",cn.header,[=[
local __wmp_fnv50
do
    local original,byte,format,sort,concat,iter = U.fnv,string.byte,string.format,table.sort,table.concat,ipairs
    local function eligible()
        if not debug or type(debug.getinfo)~="function" or getmetatable(U)~=nil then return false end
        local info=debug.getinfo(original,"S")
        if not info or info.what~="Lua" or info.linedefined~=@first_line or info.lastlinedefined~=@last_line
            or info.source~=debug.getinfo(U.path,"S").source then return false end
        local function builtin(f) return type(f)=="function" and debug.getinfo(f,"S").what=="C" end
        return builtin(byte) and builtin(format) and builtin(sort) and builtin(concat) and builtin(iter)
    end
    local ok,ready=pcall(eligible)
    local function digest(list,n)
        local h=0x811C9DC5
        for i=1,n do
            if i>1 then h=((h ~ 10)*0x01000193)&0xFFFFFFFF end
            local s=list[i]
            local p,length=1,#s
            while p+7<=length do
                local a,b,c,d,e,f,g,j=byte(s,p,p+7)
                h=((h ~ a)*0x01000193)&0xFFFFFFFF
                h=((h ~ b)*0x01000193)&0xFFFFFFFF
                h=((h ~ c)*0x01000193)&0xFFFFFFFF
                h=((h ~ d)*0x01000193)&0xFFFFFFFF
                h=((h ~ e)*0x01000193)&0xFFFFFFFF
                h=((h ~ f)*0x01000193)&0xFFFFFFFF
                h=((h ~ g)*0x01000193)&0xFFFFFFFF
                h=((h ~ j)*0x01000193)&0xFFFFFFFF
                p=p+8
            end
            if p+3<=length then
                local a,b,c,d=byte(s,p,p+3)
                h=((h ~ a)*0x01000193)&0xFFFFFFFF
                h=((h ~ b)*0x01000193)&0xFFFFFFFF
                h=((h ~ c)*0x01000193)&0xFFFFFFFF
                h=((h ~ d)*0x01000193)&0xFFFFFFFF
                p=p+4
            end
            if p+1<=length then
                local a,b=byte(s,p,p+1)
                h=((h ~ a)*0x01000193)&0xFFFFFFFF
                h=((h ~ b)*0x01000193)&0xFFFFFFFF
                p=p+2
            end
            if p<=length then h=((h ~ byte(s,p))*0x01000193)&0xFFFFFFFF end
        end
        return format("%08x",h)
    end
    __wmp_fnv50=function(work,A,names,n,native)
        if not native or not ok or not ready or not work or getmetatable(work)~=nil or type(A)~="table"
            or getmetatable(A)~=nil or A.id~="mhwilds" or A.cache_channels or A.hash_names
            or A.hash_item_only or A.channel_writable or A.write_context or A.capture_layout
            or not W.M_CNAME or getmetatable(U)~=nil or U.fnv~=original
            or getmetatable(string)~=nil or getmetatable(table)~=nil
            or string.byte~=byte or string.format~=format or table.sort~=sort or table.concat~=concat
            or ipairs~=iter or type(names)~="table" or getmetatable(names)~=nil
            or math.type(n)~="integer" or n<1 or #names~=n then return end
        local mt=getmetatable("")
        if type(mt)~="table" or not rawequal(rawget(mt,"__index"),string) then return end
        for i=1,n do if type(names[i])~="string" then return end end
        -- This workspace belongs to a single S.scan invocation. Discard the
        -- tail before sorting so an earlier, longer mesh cannot contribute.
        local sorted=work.__wmp_fnv50_sorted
        if not sorted then sorted={}; work.__wmp_fnv50_sorted=sorted end
        for i=#sorted,n+1,-1 do sorted[i]=nil end
        for i=1,n do sorted[i]=names[i] end
        sort(sorted)
        return digest(sorted,n),digest(names,n)
    end
end
]=],span)
        add(plan,k,d,"replace",prep,[=[
local __wmp_fnv50_fp,__wmp_fnv50_layout=__wmp_fnv50(__wmp_scan_layouts,A,names,n,__wmp_fnv50_native)
local sorted
if not __wmp_fnv50_fp then
    sorted={}
    for i,name in ipairs(names) do sorted[i]=name end
    table.sort(sorted)
end
]=],{})
        add(plan,k,d,"replace",fields,[=[
fingerprint = __wmp_fnv50_fp or U.fnv(table.concat(sorted, "\n")),
layout = __wmp_fnv50_layout or U.fnv(table.concat(names, "\n"))
]=],{})
    end
    M.features[#M.features+1]={id="scene_stream_digest",modules={names.scene},
        after_patches=true,requires={"current_part_walk","scene_channel_keys"},patch=stream}
end
