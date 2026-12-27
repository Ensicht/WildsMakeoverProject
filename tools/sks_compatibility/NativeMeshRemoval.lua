        -- The author can now retire meshes directly. This index depends on the
        -- lifetime of the items, not on who removes an expired target.
        if not d.occurrences.__wmp_save_warm then
            local api=get(names.api)
            local retire=api:func("local function retire_rig(")
            find(api,"Sculpt.forget_meshes(meshes)",{},retire)
            find(api,"if other.face == rig.face then return false end",{},retire)
            find(d,[=[
for i = #K.targets, 1, -1 do
    if meshes[K.targets[i].mesh] then table.remove(K.targets, i) end
end
]=],{},d:func("function S.forget_meshes("))
        end
