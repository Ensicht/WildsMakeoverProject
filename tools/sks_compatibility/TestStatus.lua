local original_guard,current_guard=...
local function init(text, mesh)
    local api,mesh_class={adapter={},M_CN="cn",M_WC="wc"},{}
    local env=setmetatable({},{__index=_G})
    env._G=env
    local n=0
    local methods={}
    for _,k in ipairs({"cn","wc","get_MeshReady","get_BlendShapeReleasedBuffers","get_BlendShapeEnable"})do
        methods[k]={call=function(_,row)
            n=n+1
            if row.fails==k then error("read") end
            return row[k]
        end}
    end
    api.M_CN,api.M_WC=methods.cn,methods.wc
    env.require=function(name) if name=="ShapeKeySystem_Core.Writer" then return api end;return {} end
    function mesh_class:get_method(k) return methods[k] end
    env.sdk={find_type_definition=function()return mesh_class end}
    env.sks_void_setter={bind_mesh_ready=function()return mesh end}
    return assert(load(text,"=input","t",env))(),api,env,function()return n end
end
local fast=0
local function check(o)
    fast=fast+1
    if o.fails then return end
    return o.get_MeshReady==true and o.get_BlendShapeReleasedBuffers~=true
end
local ref,rp=init(original_guard)
local active,ap,_,calls=init(current_guard,check)
local stock=init(current_guard)
for k=1,24 do
    local row={get_MeshReady=k%3~=1,get_BlendShapeEnable=true,cn=81,wc=81,get_BlendShapeReleasedBuffers=k%4<2}
    if k%3==0 then row.fails=k%2==0 and "get_MeshReady" or "get_BlendShapeReleasedBuffers" end
    local valid=ref.mesh_still_ready(row)
    local n=calls()
    assert(active.mesh_still_ready(row)==valid and stock.mesh_still_ready(row)==valid)
    if not row.fails then assert(calls()==n) end
    local prev=fast
    local ok,reason=active.mesh_ready(row)
    local ok2,why=ref.mesh_ready(row)
    assert(ok==ok2 and reason==why and fast==prev)
    ap.adapter.strict_bounds=true
    ap.limit=function()return 2 end
    local ok,detail=active.mesh_still_ready(row)
    assert(not ok and (detail==why or detail=="weight list not allocated") and fast==prev)
    ap.adapter.strict_bounds=false
end
assert(fast==24)
print("PASS mesh validation, strict bounds and unsupported reader cases")
