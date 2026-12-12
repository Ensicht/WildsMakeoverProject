    local prefix, typed = '', '    @child = __wmp_nodes[1]\n'
    -- Only substitute verified read-only helpers. A changed getter or a
    -- different signature format keeps the regular ordered walk above.
    if v.mesh_of and find(d, [=[
local function @get_name(@tr)
    local @good, @result = pcall(function() return @tr:call("get_GameObject"):call("get_Name") end)
    return @good and @result or "?"
end
]=], v, nil, true) and find(d, [=[
local function @mesh_of(@obj)
    @type_mesh = @type_mesh or sdk.typeof("via.render.Mesh")
    return @obj:call("get_GameObject"):call("getComponent(System.Type)", @type_mesh)
end
]=], v, nil, true) then
        -- This is a lexical helper, not an SDK detour. It runs only on the
        -- original full reads; the six-hit cache and the NPC owner stay intact.
        prefix = [=[
local __wmp_methods
local function __wmp_resolve()
    local function method(ty, key)
        local def = sdk.find_type_definition(ty)
        local m = def and def:get_method(key)
        assert(m and type(m.call) == "function")
        return m
    end
    return { object = method("via.Component", "get_GameObject"),
        name = method("via.GameObject", "get_Name"),
        mesh = method("via.GameObject", "getComponent(System.Type)"),
        count = method("via.render.Mesh", "get_BlendShapeChannelNum"),
        mesh_type = assert(sdk.typeof("via.render.Mesh")) }
end
local function __wmp_read_names(nodes, methods, names)
    for i = 1, #nodes do
        local node = nodes[i]
        local go = methods.object:call(node)
        local name = methods.name:call(go) or "?"
        if @is_face(name) then
            names[#names + 1] = name .. "@" .. tostring(node:get_address())
        elseif name:find("Player_Face", 1, true) == 1 then
            names[#names + 1] = name
        elseif @api.is_part(name) then
            local mesh = methods.mesh:call(go, methods.mesh_type)
            local count = mesh and methods.count:call(mesh)
            names[#names + 1] = count == 0 and (name .. "#0") or name
        end
    end
end
local function __wmp_try_names(nodes, names)
    if __wmp_methods == nil then
        local ok, methods = pcall(__wmp_resolve)
        __wmp_methods = ok and methods or false
    end
    if not __wmp_methods then return nil end
    return pcall(__wmp_read_names, nodes, __wmp_methods, names)
end
]=]
        typed = [=[
    local base = #@parts
    local read = __wmp_try_names(__wmp_nodes, @parts)
    if read == nil then
        @child = __wmp_nodes[1]
    elseif not read or __wmp_current_walk ~= __wmp_walk_generation or @api.is_part ~= __wmp_original_part then
        -- Never publish partial results or retain a possibly stale node.
        for i = #@parts, base + 1, -1 do @parts[i] = nil end
        __wmp_nodes = nil
        @child = @root:call("get_Child")
    end
]=]
    end
