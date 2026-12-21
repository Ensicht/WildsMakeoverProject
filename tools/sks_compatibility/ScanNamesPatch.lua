-- Append this feature to SksMechanisms after the registered-face patch.
-- Never retain a parent beyond this one synchronous face_root call.
do
    local key = "ShapeKeySystem_Games.Wilds.Adapter"
    local function scan_names(get, plan)
        local d, v = get(key), {}
        local reader = find(d, [=[
local function @name(@transform)
    local @ok, @value = pcall(function() return @transform:call("get_GameObject"):call("get_Name") end)
    return @ok and @value or "?"
end
]=], v)
        local classifier = find(d, [=[
local function npc_actor(@face)
    local @parent = @face:call("get_Parent")
    local @actor = @parent and @aliases[@name(@parent)]
    if @actor then return @actor end
    local __wmp_actor, __wmp_root = __wmp_wilds.identify(@face, @aliases, @stage == "playing")
    if __wmp_actor then return __wmp_actor, __wmp_root end
    if @stage == "playing" or @matches(@name(@face)) then
        return @meshes[@resource(@mesh(@face))]
    end
end
]=], v)
        local resolve = find(d, [=[
function @api.face_root(@face)
    local @root = @face:call("get_Parent")
    local @actor, __wmp_owner
    if @root then @actor, __wmp_owner = npc_actor(@face) end
    @root = __wmp_owner or @root
    if @actor then @owners[@root] = { actor = @actor, face = @face:get_address() } end
    return @root
end
]=], v)
        assert(reader.last < classifier.first and classifier.last < resolve.first)
        assert(not d.occurrences.__wmp_first_parent and not d.occurrences.__wmp_read_object_name)
        -- Reject rebinding, escaping the private function, and callers supplying
        -- another argument (including calls which can expand multiple returns).
        for _, pos in ipairs(d.occurrences.npc_actor) do
            local ts = d.tokens
            assert(ts[pos-1].key ~= "function" or pos == classifier.first+2)
            assert(ts[pos+1].key == "(" and ts[pos+2].kind == "id" and ts[pos+3].key == ")")
        end
        local entry = find(d, [=[
local function npc_actor(@face)
    local @parent = @face:call("get_Parent")
]=], v, classifier)
        local call = find(d, "npc_actor(@face)", v, resolve)
        add(plan, key, d, "replace", reader, [=[
local function __wmp_read_object_name(@transform)
    return @transform:call("get_GameObject"):call("get_Name")
end
local function @name(@transform)
    local @ok, @value = pcall(__wmp_read_object_name, @transform)
    return @ok and @value or "?"
end
]=], v)
        add(plan, key, d, "replace", entry, [=[
local function npc_actor(@face, __wmp_first_parent)
    local @parent = __wmp_first_parent or @face:call("get_Parent")
]=], v)
        add(plan, key, d, "replace", call, "npc_actor(@face, @root)", v)
    end
    M.features[#M.features + 1] = {
        id = "wilds_scan_names", modules = {key}, after_patches = true,
        requires = {"wilds_registered_actor_faces"}, patch = scan_names,
    }
end
