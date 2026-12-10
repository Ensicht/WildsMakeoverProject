-- Owned by one synchronous variant application; never retained between actors or frames.
local Pass = {}
Pass.__index = Pass

function Pass.new(collect_children, collect_meshes, call)
    return setmetatable({ collect_children = collect_children, collect_meshes = collect_meshes,
        call = call, child_rows = {}, part_rows = {}, identity_rows = {} }, Pass)
end

function Pass:identity(object, resolve_object, object_name)
    local key = tostring(object)
    local cached = self.identity_rows[key]
    if cached and cached.owner == object then return cached.actual, cached.name end
    local actual = resolve_object(object) or object
    local name = object_name(actual)
    if type(name) == "string" and name ~= "" then
        self.identity_rows[key] = { owner = object, actual = actual, name = name }
    end
    return actual, name
end

function Pass:children(root)
    local key = tostring(root)
    local cached = self.child_rows[key]
    if cached and cached.owner == root then return cached.rows end
    local rows, complete = self.collect_children(root)
    if complete == true and #rows > 0 then self.child_rows[key] = { owner = root, rows = rows } end
    return rows
end

function Pass:matches(object, data)
    local result = { mesh_count = 0, materials_checked = 0, material_matches = 0 }
    if not object or type(data) ~= "table" then return result end
    local key = tostring(object)
    local cached = self.part_rows[key]
    if cached and cached.owner ~= object then cached = nil end
    local names, checked
    if cached then
        result.mesh_count, names, checked = cached.mesh_count, cached.names, cached.checked
    else
        local meshes, complete = self.collect_meshes(object)
        result.mesh_count = #meshes
        if type(data.materials) ~= "table" then return result end
        names, checked = {}, 0
        local reusable = complete == true and #meshes > 0
        for _, mesh in ipairs(meshes) do
            local ok_count, raw_count = self.call(mesh, "get_MaterialNum")
            local count = tonumber(raw_count) or 0
            if not ok_count or count <= 0 or count % 1 ~= 0 then reusable = false end
            if ok_count and count > 0 then
                for index = 0, count - 1 do
                    checked = checked + 1
                    local ok_name, name = self.call(mesh, "getMaterialName", index)
                    if ok_name and name ~= nil then names[#names + 1] = tostring(name)
                    else reusable = false end
                end
            end
        end
        if reusable then
            self.part_rows[key] = { owner = object, meshes = meshes, mesh_count = #meshes, names = names, checked = checked }
        end
    end
    if type(data.materials) ~= "table" then return result end
    result.materials_checked = checked
    for _, name in ipairs(names) do
        if data.materials[name] ~= nil then result.material_matches = result.material_matches + 1 end
    end
    return result
end

-- Only a complete, readable inventory from this actor can be reused for application.
function Pass:matched_meshes(object)
    local cached = self.part_rows[tostring(object)]
    if cached and cached.owner == object then return cached.meshes end
end

return Pass
