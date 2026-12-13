-- Only the published ActorInstances debug rows live across this call.
-- The driver, actual source options, registration and queue are not cached.
do
 local function debug_rows(get,plan)
    local k=names.actors
    local d=get(k)
    local f=d:func("local function publish(")
    local u=get("ShapeKeySystem_Core.Util")
    local clone=u:func("function U.copy(")
    local core=find(u,[=[
if type(v)~="table" then return v end
local t={}
for k,x in pairs(v) do t[k]=U.copy(x) end
return t
]=],{},clone)
    assert(core.first==clone.first and core.last==clone.last)
    assert(not d.occurrences.__wmp_copy_gains and not d.occurrences.__wmp_snapshot_array
        and not d.occurrences.__wmp_snapshot_copy and not d.occurrences.__wmp_snapshot_unpack)
    find(d,"if frame % 15 == 0 then publish() end",{},d:func("function M.tick("))
    find(d,"local rows={} for _,rig in ipairs(rigs) do",{},f)
    local entry=find(d,"gains=U.copy(rig.gains)",{},f)
    find(d,[=[
rows[#rows+1]={id=rig.id,label=rig.label,profile=rig.prog.id,
    binding=rig.binding and rig.binding.hit,channels=count,ready=stable,
    status=rig.status,warnings=U.copy(rig.warnings),eyes=U.copy(rig.eye_settings),gains=U.copy(rig.gains)}
]=],{},f)
    find(d,"M.state.instances,M.state.rev=rows,M.state.rev+1",{},f)
    add(plan,k,d,"before",f.header,[=[
local __wmp_snapshot_copy=U.copy
local __wmp_snapshot_unpack=table.unpack
local function __wmp_snapshot_array(a,n)
    return {__wmp_snapshot_unpack(a,1,n)}
end
local function __wmp_copy_gains(a)
    -- A debug client can retain and edit any published row. Keep a fresh
    -- array on every update and only size it directly for a flat vector.
    if type(a)=="table" and getmetatable(a)==nil and U.copy==__wmp_snapshot_copy
        and __wmp_snapshot_unpack and table.unpack==__wmp_snapshot_unpack then
        local n=rawlen(a)
        -- Unexpected iteration order uses the standard recursive copy.
        local seen=0
        for i,value in next,a do
            seen=seen+1
            if i~=seen or type(value)~="number" then
                return U.copy(a)
            end
        end
        if n==seen and n>0 then
            local ok,values=pcall(__wmp_snapshot_array,a,n)
            if ok then return values end
        end
    end
    return U.copy(a)
end
]=],{})
    add(plan,k,d,"replace",entry,"gains=__wmp_copy_gains(rig.gains)",{})
 end
 M.features[#M.features+1]={id="actor_debug_rows",after_patches=true,
   modules={names.actors},patch=debug_rows}
end
