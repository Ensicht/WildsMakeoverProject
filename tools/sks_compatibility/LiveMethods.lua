-- Cache the public method handles, never the managed objects or their references.
do
 local function patch_owner(get,plan)
    local k=names.wilds_adapter
    local d=get(k)
    local f=member(d,"signature",{})
    assert(not d.occurrences.__wmp_live_parts)
    find(d,"local function __wmp_owner_parts(node,owner,parts)",{})
    find(d,"local function __wmp_addr(o)",{})
    find(d,"local function __wmp_link(o,k)",{})
    find(d,[=[
local function mesh_path(mesh)
    local resource = mesh and mesh:call("getMesh")
    return resource and resource:call("get_ResourcePath")
end
]=],{})
    add(plan,k,d,"before",f.header,[==[
local __wmp_live_methods
local __wmp_live_rows=setmetatable({},{__mode="k"})
local function __wmp_find_methods()
    local function method(class,what)
        local ty=assert(sdk.find_type_definition(class))
        local result=assert(ty:get_method(what))
        assert(type(result.call)=="function")
        return result
    end
    return {
        object=method("via.Component","get_GameObject"),
        mesh=method("via.GameObject","getComponent(System.Type)"),
        count=method("via.render.Mesh","get_BlendShapeChannelNum"),
        child=method("via.Transform","get_Child"),
        next=method("via.Transform","get_Next"),
        mesh_type=assert(sdk.typeof("via.render.Mesh")),
    }
end
local function __wmp_live_visit(node,owner,parts,r,rows)
    local addr=__wmp_addr(node)
    if addr==owner.face then parts[#parts+1]="face@"..tostring(addr) end
    local go=assert(r.object:call(node))
    local mesh=r.mesh:call(go,r.mesh_type)
    local count=mesh and r.count:call(mesh)
    if count and count>0 then
        local id=__wmp_addr(mesh)
        local path=mesh_path(mesh) or ""
        local i=#parts+1
        local old=rows[i]
        -- Only the final concatenation is reusable. Read the live node, mesh,
        -- channel count and resource path even for a known actor.
        if math.type(addr)=="integer" and math.type(id)=="integer" and math.type(count)=="integer" and type(path)=="string" then
            if not old or old[1]~=addr or old[2]~=id or old[3]~=count or old[4]~=path then
                old={addr,id,count,path}
                old[5]=table.concat(old,":")
                rows[i]=old
            end
            parts[i]=old[5]
        else
            parts[i]=table.concat({addr,id,count,path},":")
        end
    end
    local child=r.child:call(node)
    while child do
        __wmp_live_visit(child,owner,parts,r,rows)
        child=r.next:call(child)
    end
end
local function __wmp_live_parts(root,owner,parts)
    if __wmp_call and __wmp_address and type(root)=="userdata" and type(owner)=="table" then
        if __wmp_live_methods==nil then
            local ok,m=pcall(__wmp_find_methods)
            __wmp_live_methods=ok and m or false
        end
        if __wmp_live_methods then
            local rows=__wmp_live_rows[owner]
            if not rows then rows={};__wmp_live_rows[owner]=rows end
            local first=#parts
            local ok=pcall(__wmp_live_visit,root,owner,parts,__wmp_live_methods,rows)
            if ok then
                for j=rows.last or 0,#parts+1,-1 do rows[j]=nil end
                rows.last=#parts
                return true
            end
            for j=#parts,first+1,-1 do parts[j]=nil end
            __wmp_live_rows[owner]=nil
            __wmp_live_methods=false
        end
    end
    __wmp_owner_parts(root,owner,parts)
    return false
end
]==],{})
    add(plan,k,d,"replace",find(d,"__wmp_owner_parts(root,owner,parts)",{},f),
        "__wmp_live_parts(root,owner,parts)",{})
 end
 M.features[#M.features+1]={id="live_part_methods",modules={names.wilds_adapter},
     after_patches=true,requires={"npc_part_dispatch"},patch=patch_owner}
end
