-- Keep validation on every frame. For the full NPC check, call the same
-- managed getters in the original pre-order without binding per-node closures.
do
 local function apply(get,plan)
    local k=names.wilds_adapter
    local d=get(k)
    local f=member(d,"signature",{})
    assert(not d.occurrences.__wmp_owner_parts and not d.occurrences.__wmp_owner_mesh)
    find(d,[=[
local function visit_parts(node, visit)
    visit(node)
    local child=node:call("get_Child")
    while child do
        visit_parts(child,visit)
        child=child:call("get_Next")
    end
end
]=],{})
    find(d,[=[
local function mesh_of(node)
    M_MESH_TYPE=M_MESH_TYPE or sdk.typeof("via.render.Mesh")
    return node:call("get_GameObject"):call("getComponent(System.Type)",M_MESH_TYPE)
end
]=],{})
    find(d,"local function __wmp_addr(o)",{})
    find(d,"local function __wmp_link(o,k)",{})
    local prev=find(d,[=[
visit_parts(root,function(node)
    local addr=node:get_address()
    if addr==owner.face then parts[#parts+1]="face@"..tostring(addr) end
    local mesh=mesh_of(node)
    local count=mesh and mesh:call("get_BlendShapeChannelNum")
    if count and count>0 then
        parts[#parts+1]=table.concat({addr,mesh:get_address(),count,mesh_path(mesh) or ""},":")
    end
end)
]=],{},f)
    add(plan,k,d,"before",f.header,[=[
local function __wmp_owner_mesh(node)
    M_MESH_TYPE=M_MESH_TYPE or sdk.typeof("via.render.Mesh")
    local go=__wmp_link(node,"get_GameObject")
    if __wmp_call and type(go)=="userdata" then
        return __wmp_call(go,"getComponent(System.Type)",M_MESH_TYPE)
    end
    return go:call("getComponent(System.Type)",M_MESH_TYPE)
end
local function __wmp_owner_parts(node,owner,parts)
    local addr=__wmp_addr(node)
    if addr==owner.face then parts[#parts+1]="face@"..tostring(addr) end
    local mesh=__wmp_owner_mesh(node)
    local count=mesh and __wmp_link(mesh,"get_BlendShapeChannelNum")
    if count and count>0 then
        parts[#parts+1]=table.concat({addr,__wmp_addr(mesh),count,mesh_path(mesh) or ""},":")
    end
    local child=__wmp_link(node,"get_Child")
    while child do
        __wmp_owner_parts(child,owner,parts)
        child=__wmp_link(child,"get_Next")
    end
end
]=],{})
    add(plan,k,d,"replace",prev,"__wmp_owner_parts(root,owner,parts)",{})
 end
 M.features[#M.features+1]={id="npc_part_dispatch",after_patches=true,modules={names.wilds_adapter},requires={"signature_class_calls"},patch=apply}
end
