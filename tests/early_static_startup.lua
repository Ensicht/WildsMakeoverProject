-- The isolated preflight must leave normal startup untouched until a complete
-- catalog and real resource type metadata are available.
local prefix = "WildsMakeoverProject."
local config_reads, starts, index_reads, publishes
local mode, choose, current, has_saved, has_metadata, has_catalog
local avm, saved, compatibility, storage = {}, {}, {}, {}
local function reset()
    config_reads, starts, index_reads, publishes = 0, 0, 0, 0
    mode, choose, current = "static", "avm", "empty"
    has_saved, has_metadata, has_catalog = true, true, true
end
local function stub(name, value) package.loaded[prefix .. name] = value end

stub("Config", {open_rules=function(found, _, _, source)
    assert(found == storage and source(choose) == choose)
    config_reads = config_reads + 1
    return {value={npc={replacement_mode=mode}, general={enabled=true}}, outfit_source=choose,
        index={npc={external={author_native_ids={custom="hunter_equip"}}}}}, nil, nil, nil,
        {rules={}, avm={"ArmorVariantManager/ch03_035_0012.json"}, bones={"BoneSystem/ch03_035_0012.json"}}
end})
stub("Config.FileStorage", {new=function() return storage end})
stub("Remote.Settings", {})
stub("SavedOutfits", {new=function(_, found)
    assert(found == storage)
    return {cached_at_start=has_saved,index=function(_, prefixes)
        assert(type(prefixes) == "table")
        return saved
    end}
end})
stub("Remote.Catalog", {
    discover_native_only=function() return {source=has_metadata and "game_enum" or "verified_fallback", prefixes={}} end,
    read_index=function(paths, _, prefixes, ...)
        assert(#paths == 1 and type(prefixes) == "table" and select("#", ...) == 0)
        index_reads = index_reads + 1
        return avm
    end,
    author_candidates=function(index, ids)
        assert(index == (choose == "avm" and avm or saved) and ids.custom == "hunter_equip")
        return {"custom"}
    end,
})
stub("EarlyArmorCatalog", {resolve=function(index, _, guard, author_ids)
    assert(index == (choose == "avm" and avm or saved) and author_ids[1] == "custom")
    assert(type(guard) == "function" and starts == 0)
    if not has_catalog then return nil, "early_catalog_stock_model_unverified" end
    return {input=index}, "guarded_official_armor_scalars", {profiles=1}
end})
stub("NpcCompatibility", {new=function() return compatibility end,
    environment=function(_, paths) assert(#paths == 1); return {} end})
compatibility.prepare = function(self) assert(self == compatibility and starts == 0) end
stub("StaticFaceCodec", {live_resource_types=function() if has_metadata then return {[1]=2} end end})
stub("StaticInventory", {"npc inventory"})
stub("StartupTiming", {})
stub("NpcAssembly", {open=function(_, store, saved_cache)
    assert(store.outfit_source == choose and (choose ~= "saved" or saved_cache.cached_at_start))
    starts = starts + 1
    current = "selected"
    return {mode="static",stage="selected",prepare=function(self, select_outfits, read_inventory, policy, _, _, _, initial)
        assert(self.early_catalog.source == "guarded_official_armor_scalars")
        assert(select_outfits().input == (choose == "avm" and avm or saved))
        assert(read_inventory()[1] == "npc inventory" and policy == compatibility and initial == true)
        assert(self.live_face_types[1] == 2 and publishes == 0)
        publishes = publishes + 1
        current, self.stage, self.publication = "active", "published", {published=3}
    end}
end})

local path = "src/runtime/EarlyStaticStartup.lua"
local Startup = assert(loadfile(path))()
local env = {json={},sdk={},WMPStaticSession={
    peek=function() return {mode=mode, stage=current} end,
    activate=function() end,
    outfit_source=function(wanted) return wanted end,
    early_catalog=function() end,
}}
local function inspect(expected, reason)
    local result = Startup.run(env)
    assert(result.status == expected and (not reason or result.reason == reason), result.detail or result.reason)
    return result
end

reset(); mode = "dynamic"
inspect("not_required", "dynamic_mode")
assert(starts == 0 and index_reads == 0 and publishes == 0)

reset(); choose, has_saved = "saved", false
inspect("deferred", "waiting_for_saved_outfits")
assert(starts == 0 and index_reads == 0 and publishes == 0)

reset(); has_metadata = false
inspect("deferred", "early_resource_types_unavailable")
assert(starts == 0 and index_reads == 0 and publishes == 0)

reset(); has_catalog = false
inspect("deferred", "early_catalog_stock_model_unverified")
assert(starts == 0 and index_reads == 1 and publishes == 0)

reset()
assert(inspect("published").published == 3)
assert(starts == 1 and index_reads == 1 and publishes == 1)
inspect("already_started")
assert(starts == 1 and index_reads == 1 and publishes == 1 and config_reads == 1)

reset(); choose = "saved"
inspect("published")
assert(starts == 1 and index_reads == 0 and publishes == 1)

print("early static startup policy: 6 cases passed")


-- Load the isolated actual module graph too: the native early host has no
-- global package table or ordinary autorun module search path.
for _, variant in ipairs({"BoneSystem", "UBS"}) do
    local sandbox, loaded = {}, {}
    for _, name in ipairs({"assert", "error", "ipairs", "next", "pairs", "pcall", "rawget", "rawset",
        "select", "setmetatable", "getmetatable", "tonumber", "tostring", "type", "xpcall",
        "math", "string", "table", "utf8", "_VERSION"}) do sandbox[name] = _G[name] end
    sandbox._G, sandbox.os = sandbox, {clock=os.clock, time=os.time}
    sandbox.debug = {getinfo=function() return {source="@" .. path} end}
    sandbox.loadfile = function(filename) return loadfile(filename, "t", sandbox) end
    sandbox.require = function(name)
        if loaded[name] then return loaded[name] end
        local relative = assert(name:match("^WildsMakeoverProject%.(.+)$")):gsub("%.", "/") .. ".lua"
        local loader
        if variant == "UBS" then loader = loadfile("variants/UBS/src/runtime/" .. relative, "t", sandbox) end
        loader = loader or assert(loadfile("src/runtime/" .. relative, "t", sandbox))
        local value = loader()
        loaded[name] = value == nil and true or value
        return loaded[name]
    end
    local actual = sandbox.require("WildsMakeoverProject.EarlyStaticStartup")
    local result = actual.run({WMPStaticSession={
        peek=function() return {mode="static", stage="published"} end,
        activate=function() error("early session was republished") end,
        outfit_source=function() error("early settings were reselected") end,
    }})
    assert(result.status == "already_started" and result.stage == "published", result.detail or result.reason)
    assert(loaded["WildsMakeoverProject.NpcAssembly"] and sandbox.package == nil)
end
print("PASS BoneSystem/UBS early module graph and already-published session under isolated globals")
