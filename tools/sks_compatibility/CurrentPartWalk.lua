-- The signature and part list describe the same synchronous walk.
-- Only a successful, complete Wilds typed read can lend its current parts.
do
    local function current_read(get,plan)
        local k,s=names.wilds_adapter,names.scene
        local a,d=get(k),get(s)
        local v={}
        local sig=member(a,"signature",v)
        find(a,"function A.signature(root)",{})
        find(a,"function A.parts(root) if not npc_roots[root] then return end",{})
        find(a,"function A.part_id(part,root,face,mesh) local name = go_name(part) local owner = npc_roots[root] if not owner then return name end",{})
        find(a,[=[function A.is_part(name) return (name:find("ch02",1,true) or name:find("ch03",1,true)) ~= nil end]=],{})
        local names_fn=a:func("local function __wmp_read_names(")
        local try_fn=a:func("local function __wmp_try_names(")
        local entry=find(a,[=[
if npc_face_name(name) then
    names[#names + 1] = name .. "@" .. tostring(node:get_address())
elseif name:find("Player_Face", 1, true) == 1 then
    names[#names + 1] = name
elseif A.is_part(name) then
    local mesh = methods.mesh:call(go, methods.mesh_type)
    local count = mesh and methods.count:call(mesh)
    names[#names + 1] = count == 0 and (name .. "#0") or name
end
]=],{},names_fn)
        local take=find(a,'local count = mesh and methods.count:call(mesh)',{},names_fn)
        local call=find(a,'return pcall(__wmp_read_names, nodes, __wmp_methods, names)',{},try_fn)
        local use=find(a,'local read = __wmp_try_names(__wmp_nodes, parts)',{},sig)
        local done=find(a,'if __wmp_nodes then __wmp_done_nodes(__wmp_nodes) end local sig = table.concat(parts, "|")',{},sig)
        assert(take.first>entry.first and call.first<sig.header.first and not a.occurrences.__wmp_sink)
        for _,fn in ipairs({names_fn,try_fn,sig}) do add(plan,k,a,"before",at(fn.args_end),", __wmp_sink",{}) end
        add(plan,k,a,"before",entry,[=[
if __wmp_sink and (npc_face_name(name) or name:find("Player_Face",1,true)==1) and A.is_part(name) then
    __wmp_sink.bad=true
end
]=],{})
        add(plan,k,a,"after",take,[=[
if __wmp_sink and (not mesh or count==nil) then
    -- The original list walk may see an object that just became ready.
    __wmp_sink.bad=true
elseif __wmp_sink and count>0 then
    local t=__wmp_sink
    local j=#t
    t[j+1],t[j+2],t[j+3],t[j+4]=node,mesh,count,name
end
]=],{})
        add(plan,k,a,"before",at(call.last),", __wmp_sink",{})
        add(plan,k,a,"before",sig.header,[=[
local __wmp_parts0,__wmp_id0=A.parts,A.part_id
]=],{})
        add(plan,k,a,"before",use,[=[
if __wmp_sink and (type(__wmp_sink)~="table" or not __wmp_sink.borrow or
   A.parts~=__wmp_parts0 or A.part_id~=__wmp_id0) then __wmp_sink=nil end
]=],{})
        add(plan,k,a,"before",at(use.last),", __wmp_sink",{})
        add(plan,k,a,"after",use,'if __wmp_sink and read==true then __wmp_sink.typed=true end',{})
        add(plan,k,a,"before",done,[=[
if __wmp_nodes and type(__wmp_sink)=="table" and __wmp_sink.borrow and __wmp_sink.typed
    and not __wmp_sink.bad and __wmp_current_walk == __wmp_walk_generation
    and not npc_roots[root] and A.is_part==__wmp_original_part and A.parts==__wmp_parts0 and A.part_id==__wmp_id0 then
    __wmp_sink.complete=true
end
]=],{})
        add(plan,k,a,"after",at(sig.finish),"A.__wmp_current_signature=A.signature",{})
        local ss=member(d,"children_signature",{})
        find(d,'if S.adapter.signature then return S.adapter.signature(root) end',{},ss)
        local rp=d:func("local function read_parts(")
        local scan=member(d,"scan",{})
        local choose=find(d,'local candidates = S.adapter.parts and S.adapter.parts(parent, face)',{},rp)
        local label=find(d,'local cname = S.go_name(child)',{},rp)
        local body=find(d,[=[
local mesh
pcall(function() mesh = child:call("get_GameObject"):call("getComponent(System.Type)", W.MESH_TYPE) end)
local n = mesh and (M_CN:call(mesh) or 0) or 0
]=],{},rp)
        local key=find(d,'local id = A.part_id and A.part_id(child, parent, face, mesh) or cname',{},rp)
        local advance=find(d,'if candidates then ci = ci + 1',{},rp)
        local check=find(d,'local psig = (not primary) and S.children_signature(parent) or nil',{},scan)
        local read=find(d,'parts = read_parts(parent, opts.known, face, __wmp_scan_layouts)',{},scan)
        local loop=find(d,'for _, parent in ipairs(order) do',{},scan)
        assert(not d.occurrences.__wmp_loan and not d.occurrences.__wmp_read_mesh)
        add(plan,s,d,"after",at(ss.finish),"local __wmp_sig0, __wmp_name0=S.children_signature,S.go_name",{})
        add(plan,s,d,"before",rp.header,[=[
local function __wmp_read_mesh(child)
    return (child:call("get_GameObject"):call("getComponent(System.Type)", W.MESH_TYPE))
end
]=],{})
        add(plan,s,d,"before",at(rp.args_end),", __wmp_loan",{})
        add(plan,s,d,"replace",choose,'local candidates=__wmp_loan or S.adapter.parts and S.adapter.parts(parent,face)',{})
        add(plan,s,d,"replace",label,'local cname=__wmp_loan and __wmp_loan[ci+3] or S.go_name(child)',{})
        add(plan,s,d,"replace",body,[=[
local mesh,n
if __wmp_loan then mesh,n=__wmp_loan[ci+1],__wmp_loan[ci+2]
else
    local ok
    ok,mesh=pcall(__wmp_read_mesh,child)
    if not ok then mesh=nil end
    n=mesh and (M_CN:call(mesh) or 0) or 0
end
]=],{})
        add(plan,s,d,"replace",key,'local id=__wmp_loan and cname or A.part_id and A.part_id(child,parent,face,mesh) or cname',{})
        add(plan,s,d,"replace",advance,'if candidates then ci=ci+(__wmp_loan and 4 or 1)',{})
        add(plan,s,d,"before",loop,[=[
local __wmp_row
local __wmp_func=S.adapter.__wmp_current_signature
if __wmp_func and not opts.faces and not S.override then __wmp_row={borrow=true} end
]=],{})
        add(plan,s,d,"replace",check,[=[
local psig,__wmp_loan
if not primary then
    if __wmp_row and S.adapter.signature==__wmp_func and S.children_signature==__wmp_sig0 and S.go_name==__wmp_name0 then
        for i=#__wmp_row,1,-1 do __wmp_row[i]=nil end
        __wmp_row.typed,__wmp_row.complete,__wmp_row.bad=nil,nil,nil
        psig=__wmp_func(parent,__wmp_row)
        if __wmp_row.complete then __wmp_loan=__wmp_row end
    else psig=S.children_signature(parent) end
end
]=],{})
        add(plan,s,d,"replace",read,[=[
parts=read_parts(parent,opts.known,face,__wmp_scan_layouts,__wmp_loan)
]=],{})
    end
    M.features[#M.features+1]={id="current_part_walk",requires={"wilds_signature_addresses","native_weight_buffers"},
        after_patches=true, modules={names.scene,names.wilds_adapter},patch=current_read}
end
