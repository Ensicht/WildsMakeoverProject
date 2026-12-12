-- The early host uses the same static planner and process session as normal startup.
local Config = require("WildsMakeoverProject.Config")
local FileStorage = require("WildsMakeoverProject.Config.FileStorage")
local Settings = require("WildsMakeoverProject.Remote.Settings")
local SavedOutfits = require("WildsMakeoverProject.SavedOutfits")
local Catalog = require("WildsMakeoverProject.Remote.Catalog")
local EarlyCatalog = require("WildsMakeoverProject.EarlyArmorCatalog")
local Compatibility = require("WildsMakeoverProject.NpcCompatibility")
local FaceCodec = require("WildsMakeoverProject.StaticFaceCodec")
local Assembly = require("WildsMakeoverProject.NpcAssembly")
local Inventory = require("WildsMakeoverProject.StaticInventory")
local Timing = require("WildsMakeoverProject.StartupTiming")

local Startup = {}

local function equip_index(env, saved, paths, native_only)
    if saved then return saved:index(native_only.prefixes) end
    if not paths or type(paths.avm) ~= "table" then return nil, "early_avm_paths_unavailable" end
    local index, issue = Catalog.read_index(paths.avm, env.json.load_file, native_only.prefixes)
    return index, issue and issue.scan_error
end

local function prepare(env, options)
    local api = env.WMPStaticSession
    if type(api) ~= "table" or type(api.peek) ~= "function"
        or type(api.activate) ~= "function" or type(api.outfit_source) ~= "function" then
        return {status="deferred", reason="early_static_session_unavailable"}
    end
    if type(api.uninstall_pending) == "function" and api.uninstall_pending() then
        return {status="not_required", reason="uninstall_pending"}
    end
    local state = api.peek()
    if type(state) ~= "table" or type(state.stage) ~= "string" then
        return {status="deferred", reason="early_static_session_unreadable"}
    end
    if state.stage ~= "empty" then return {status="already_started", mode=state.mode, stage=state.stage} end

    local clock = api.startup_clock_us
    local entry = type(clock) == "function" and clock() or nil
    local storage = options.storage or FileStorage.new(env)
    local config_start = entry and clock()
    local store, reason, _, config_timing, paths = Config.open_rules(storage, Settings, entry and clock or nil,
        api.outfit_source)
    if not store then return {status="deferred", reason=reason or "early_settings_unavailable"} end
    local mode = store.value.npc.replacement_mode
    if mode ~= "static" or store.value.general.enabled == false then
        return {status="not_required", reason=mode ~= "static" and "dynamic_mode" or "master_disabled", mode=mode}
    end

    local saved = store.outfit_source == "saved" and SavedOutfits.new(env.sdk, storage) or nil
    if saved and not saved.cached_at_start then
        return {status="deferred", reason="waiting_for_saved_outfits", mode=mode}
    end
    -- A failed discovery must not turn external restrictions into an empty rule set.
    if not paths or type(paths.rules) ~= "table" or type(paths.bones) ~= "table" then
        return {status="deferred", reason="early_startup_paths_unavailable", mode=mode}
    end
    local native_only = Catalog.discover_native_only(env.sdk or {})
    local live_types = FaceCodec.live_resource_types(env.sdk)
    if options.require_live_metadata ~= false and (native_only.source ~= "game_enum" or not live_types) then
        return {status="deferred", reason="early_resource_types_unavailable", mode=mode}
    end
    local index, issue = equip_index(env, saved, paths, native_only)
    if not index then return {status="deferred", reason=issue or "early_outfit_index_unavailable", mode=mode} end
    local external = store.index and store.index.npc.external
    local author_ids = Catalog.author_candidates(index, external and external.author_native_ids, native_only)
    local catalog, source, proof = EarlyCatalog.resolve(index, env, api.early_catalog, author_ids)
    -- If the official catalog proof is incomplete, let normal startup use the
    -- mature game catalog. An early attempt must not freeze a partial pool.
    if not catalog then return {status="deferred", reason=source or "early_catalog_unavailable", mode=mode} end

    local compatibility = Compatibility.new(Compatibility.environment(env, paths and paths.bones))
    compatibility:prepare()
    local assembly = Assembly.open(env, store, saved)
    if assembly.mode ~= "static" or assembly.stage ~= "selected" then
        return {status="failed", reason=assembly.reason or "early_assembly_not_selected", mode=assembly.mode,
            stage=assembly.stage}
    end
    assembly.early_catalog = {source=source, proof=proof}
    assembly.live_face_types = live_types
    local timing = config_timing and entry and Timing.new(api, env.json, entry, config_start, config_timing)
    if timing then
        timing.data.scope = "early_static_startup"
        timing:advance("early_inputs_ready")
    end
    assembly:prepare(function() return catalog end, function() return Inventory end, compatibility,
        nil, nil, timing, true)
    if timing then
        timing:advance(nil, nil, assembly.publication and "published" or assembly.reason)
        timing:save()
    end
    local published = assembly.publication and assembly.publication.published
    local status = "deferred"
    if type(published) == "number" and published > 0 then status = "published"
    elseif assembly.stage == "failed" or assembly.stage == "unavailable" then status = "failed"
    elseif assembly.reason == "all_targets_retain_original" or assembly.reason == "encounter_runtime" then status = "not_required" end
    return {status=status, reason=assembly.reason, mode=mode, stage=assembly.stage, published=published,
        source=source}
end

function Startup.run(env, options)
    local ok, outcome = pcall(prepare, env, options or {})
    if ok then return outcome end
    return {status="failed", reason="early_static_startup_exception", detail=tostring(outcome)}
end

return Startup

