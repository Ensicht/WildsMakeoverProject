-- Read only the current mesh. Check each source contract, never a release
-- number. Keep the author's checks for new targets, strict bounds and UI work.
do
    local gk=core.."Guard"
    M.status_readers={ready_mesh_status=gk}
    local function gate(get,plan)
        local d=get(gk)
        assert(not d.occurrences.__wmp_still)
        find(d,"local function call(m,obj)",{})
        find(d,"function G.mesh_still_ready(mesh)",{})
        find(d,[=[
local W=require("ShapeKeySystem_Core.Writer")
local G={}
]=],{})
        find(d,[=[
local T_RMESH = sdk.find_type_definition("via.render.Mesh")
local M_READY = T_RMESH:get_method("get_MeshReady")
local M_BS_ON = T_RMESH:get_method("get_BlendShapeEnable")
local M_BS_REL = T_RMESH:get_method("get_BlendShapeReleasedBuffers")
]=],{})
        local function contract(f,pattern)
            local match=find(d,pattern,{},f)
            assert(match.first==f.first and match.last==f.last)
        end
        contract(d:func("local function call("),[=[
if not m then return nil end
local ok,v=pcall(m.call,m,obj)
if ok then return v end
return nil
]=])
        local known=d:func("function G.mesh_still_ready(")
        contract(known,[=[
if W.adapter.strict_bounds then return G.mesh_ready(mesh) end
return call(M_READY,mesh)==true and call(M_BS_REL,mesh)~=true
]=])
        local slot=find(d,"return call(M_READY,mesh)==true and call(M_BS_REL,mesh)~=true",{},known)
        add(plan,gk,d,"before",known.header,[=[
local __wmp_still
do
    local m=rawget(_G,"sks_void_setter")
    local function setup()
        if M_READY and M_BS_REL and type(m)=="table" and type(m.bind_mesh_ready)=="function" then
            local read=m.bind_mesh_ready()
            if type(read)=="function" then __wmp_still=read end
        end
    end
    pcall(setup)
end
]=],{})
        add(plan,gk,d,"before",slot,[=[
if __wmp_still then
    local ready=__wmp_still(mesh)
    if ready~=nil then return ready end
end
]=],{})
    end
    M.features[#M.features+1]={id="ready_mesh_status",modules={gk},after_patches=true,patch=gate}
end
