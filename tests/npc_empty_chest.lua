-- REF 可能为同一角色反复创建新的包装。只复用同一次登记中空胸甲的查找结果。
local function none() end
local hooks, callbacks, clock = {}, {}, 0
local address, actor = 8100
local scene = {get_address = function() return 10 end}
local function property(self, name) return self[name] end
local function model(name)
    local t = {call = property}
    local obj = {get_Name = name, get_Transform = t, call = property}
    t.get_GameObject = obj
    return obj, t
end
local function spawn()
    local id = "NPC101_00_001"
    local root, transform = model(id)
    local _, child = model("helper")
    transform.get_Child = child
    actor = {get_address = function() return 1 end, get_reference_count = function() return 2 end}
    function actor:get_type_definition() return {get_full_name = function() return "app.NpcCharacter" end} end
    function actor:get_field(k) if k == "_NpcID" then return id end end
    function actor:call(k)
        if k == "get_GameObject" then return self.root end
        if k == "getParts" then return self.chest end
    end
    root["getComponent(System.Type)"] = actor
    function actor:rewrap()
        local label = "wrapper-" .. clock
        self.root = setmetatable({get_address = function() return address end},
            {__index = root, __tostring = function() return label end})
    end
end
local env = setmetatable({
    os = {clock = function() return clock end, date = os.date},
    package = {loadlib = none}, Vector3f = {new = function(x,y,z) return {x=x,y=y,z=z} end},
    sdk = {
        find_type_definition = function(name)
            if name == "via.SceneManager" then return {} end
            if name == "app.NpcCharacter" or name == "app.EnvironmentManager" or name == "app.PlayerManager" then
                return {get_method = function(_, key) return key end}
            end
        end,
        typeof = function(name) return name end,
        get_native_singleton = function() return scene end, call_native_func = function() return scene end,
        get_managed_singleton = none,
        hook = function(key, pre, post) hooks[key] = post or pre end,
        to_int64 = function(x) return x end, to_managed_object = function() return actor end,
        is_managed_object = function(obj) return not obj.invalid end,
    },
    fs = {glob = function() return {} end, create_directory = none},
    json = {load_file = function(path)
        if path:find("Skeleton/Config.json", 1, true) then
            return {inspect_interval = 1, registered_entry_ttl = 3}
        end
    end, dump_file = none},
    log = {info = none, warn = none, error = none},
    re = {on_application_entry = function(name, cb) callbacks[name] = cb end}
}, {__index = _G})
env._G = env
env.loadfile = function(path, mode, target)
    path = path:gsub("^reframework/autorun/WildsMakeoverProject/", "src/runtime/")
    return loadfile(path, mode, target or env)
end
local backend = {initialize_skeleton = none, fix_bone = none, load_data = none, outfit_profile = none}
assert(loadfile("src/runtime/Skeleton.lua", "t", env))(backend)
local entries = backend.npc_update_entries
local function cycle()
    clock = clock + 1.1
    actor:rewrap()
    hooks.update({[2] = 1})
    callbacks.UpdateMotion()
    return env.WMPSkeleton.performance.fallback_scans
end
spawn()
cycle()
local first = assert(entries[1])
first.wmp_owned_family = true
for i = 1, 100 do cycle() end
assert(env.WMPSkeleton.performance.fallback_scans == 3 and first.match_status == "unmatched_session_cache")

-- 根、实际胸甲、空槽和同地址复用的角色要分别重新确认。
address = address + 1
assert(cycle() == 4 and cycle() == 5 and cycle() == 6 and cycle() == 6)
actor.chest = model("ch03_123_0002")
assert(cycle() == 7 and first.chest_name == actor.chest.get_Name)
actor.chest.get_Name = "ch03_035_0002"
assert(cycle() == 8 and first.chest_name == actor.chest.get_Name)
actor.chest = nil
assert(cycle() == 9 and cycle() == 10 and cycle() == 11 and cycle() == 11)
actor.invalid = true
clock = clock + 5
callbacks.UpdateMotion()
assert(not entries[1])
spawn()
assert(cycle() == 12 and entries[1] ~= first)
entries[1].wmp_owned_family = true
assert(cycle() == 13 and cycle() == 14 and cycle() == 14)
print("PASS empty chest: 3 searches for 101 inspections, refresh on model, chest and actor changes")
