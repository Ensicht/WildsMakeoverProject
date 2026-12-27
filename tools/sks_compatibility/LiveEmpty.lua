-- Confirm a previous empty result against the *live* direct children.
-- No per-actor state is added. The original hit, expiry and insertion policy
-- stay with the adapter. Newly populated channels take the original slow path.
do
    local function negative(get,plan)
        local k,q=names.wilds_adapter,names.scene
        local d,s=get(k),get(q)
        assert(not d.occurrences.__wmp_verify_empty and not s.occurrences.__wmp_empty_result)
        local probe=member(d,"signature",{})
        local scan=member(s,"scan",{})
        local sig=member(s,"children_signature",{})
        local check=find(d,'function A.signature(root)',{})
        find(d,'local owner = npc_roots[root]',{},probe)
        find(d,'function A.is_part(name) return (name:find("ch02", 1, true) or name:find("ch03", 1, true)) ~= nil end',{})
        find(d,'local NPC_FACE_GROUP = {}',{})
        find(d,'local function npc_face_name(name) return NPC_FACE_GROUP[name:match("^ch00_(%d%d%d)_%d%d%d%d$")] == true end',{})
        find(d,[=[
local function mesh_of(node)
    M_MESH_TYPE = M_MESH_TYPE or sdk.typeof("via.render.Mesh")
    return node:call("get_GameObject"):call("getComponent(System.Type)", M_MESH_TYPE)
end]=],{})
        find(d,[=[
local function __wmp_read_object_name(transform)
    return transform:call("get_GameObject"):call("get_Name")
end
local function go_name(transform)
    local ok,n=pcall(__wmp_read_object_name,transform)
    return ok and n or "?"
end]=],{})
        find(d,[=[
else
    local child = root:call("get_Child")
    while child do
        local name = go_name(child)
        if npc_face_name(name) then
            parts[#parts + 1] = name .. "@" .. tostring(child:get_address())
        elseif name:find("Player_Face", 1, true) == 1 then
            parts[#parts + 1] = name
        elseif A.is_part(name) then
            local mesh = mesh_of(child)
            local count = mesh and mesh:call("get_BlendShapeChannelNum")
            parts[#parts + 1] = count == 0 and (name .. "#0") or name
        end
        child = child:call("get_Next")
    end
end
local sig = table.concat(parts, "|")]=],{},probe)
        local open=find(d,"local parts = {} if owner then",{},probe)
        local close=find(d,'local sig = table.concat(parts, "|")',{},probe)
        local entry=find(s,'function S.children_signature(root)',{})
        local invoke=find(s,'if S.adapter.signature then return S.adapter.signature(root) end',{},sig)
        local step=find(s,'local psig = (not primary) and S.children_signature(parent) or nil',{},scan)
        find(s,'if psig and S.no_targets[parent] == psig then',{},scan)
        find(s,'if #parts == 0 and psig then S.no_targets[parent] = psig end',{},scan)
        add(plan,k,d,"replace",check,[=[
local __wmp_verify_empty, __wmp_ptr
local __wmp_part = A.is_part
pcall(function()
    local lib=rawget(_G,"sks_void_setter")
    if type(lib)~="table" or type(lib.bind_no_targets)~="function" or
        type(sdk)~="table" or type(sdk.to_ptr)~="function" then return end
    local f=lib.bind_no_targets()
    if type(f)=="function" then __wmp_verify_empty,__wmp_ptr=f,sdk.to_ptr end
end)
function A.signature(root,__wmp_prior)
]=],{})
        add(plan,k,d,"before",open,[=[
    local sig
    if not owner and root_addr and __wmp_verify_empty and type(__wmp_prior)=="string"
        and type(root)=="userdata" and A.is_part==__wmp_part and sdk.to_ptr==__wmp_ptr then
        local matched,same=pcall(__wmp_verify_empty,root,root_addr,__wmp_prior,NPC_FACE_GROUP)
        if matched and same==true and not npc_roots[root] and A.is_part==__wmp_part then
            sig=__wmp_prior
        end
    end
    if sig==nil then
]=],{})
        add(plan,k,d,"replace",close,[=[
        sig = table.concat(parts, "|")
    end
]=],{})
        add(plan,q,s,"replace",entry,'function S.children_signature(root,__wmp_empty_result)',{})
        add(plan,q,s,"replace",invoke,[=[
    if S.adapter.signature then
        if __wmp_empty_result~=nil then return S.adapter.signature(root,__wmp_empty_result) end
        return S.adapter.signature(root)
    end
]=],{})
        add(plan,q,s,"replace",step,[=[
        local __wmp_empty_result = not primary and not opts.faces and not S.override and opts.scene_search
            and S.adapter.id=="mhwilds" and S.no_targets[parent] or nil
        local psig = (not primary) and S.children_signature(parent,__wmp_empty_result) or nil
]=],{})
    end
    M.features[#M.features+1]={id="sks_live_empty",modules={names.scene,names.wilds_adapter},
        after_patches=true,patch=negative}
end
