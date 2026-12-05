-- Early NPC-only selection over the typed, hash-verified official registrations.
local Catalog = require("WildsMakeoverProject.Remote.Catalog")
local Early = {}
-- Main already checks at quarter-second intervals. Re-read only outstanding
-- rows, up to seven times over about 16 seconds per registration or settled scene.
local prefab_retry_delays = {0.25, 0.5, 1, 2, 4, 4, 4}

local function read_part(proof, package, part, want_hint)
    local path = package[part]
    assert(type(path) == "string", "unverified armor package slot")
    if path == "" then return nil, "empty_prefab_" .. part end
    if proof.unproven_models[path] then
        return want_hint and path or nil, "prefab_not_existing_" .. part
    end
    return path
end

function Early.resolve(index, env, guard, author_ids)
    if type(index) ~= "table" then return nil, "early_catalog_avm_index_unavailable" end
    if not next(index.valid) and (not author_ids or #author_ids == 0) then
        return Catalog.resolve_index(index, function() end), "empty_installed_avm_index"
    end
    if type(guard) ~= "function" or type(env.json.load_string) ~= "function" then
        return nil, "early_catalog_provider_unavailable"
    end
    local raw, reason = guard()
    if type(raw) ~= "string" then return nil, reason or "early_catalog_mount_unverified" end
    local proof = env.json.load_string(raw)
    if type(proof) ~= "table" or proof.model_evidence ~= "verified_official_pak_index"
        or type(proof.packages) ~= "table" or type(proof.unproven_models) ~= "table" then
        return nil, "early_catalog_scalar_proof_unavailable"
    end
    local function lookup(id) return proof.packages[id] end
    local function prefab(package, part, hint) return read_part(proof, package, part, hint) end
    local unproven
    local result = Catalog.resolve_index(index, function(id, hints)
        local function missing(part)
            unproven = "hint_prefab_not_existing_" .. part
        end
        if hints and hints.slot then return Catalog.resolve_saved(hints, lookup, prefab, missing) end
        local package = lookup(id)
        if not package then return nil, "outfit_not_registered" end
        local profile, why = Catalog.resolve_prefabs(id, hints, package, lookup, prefab, missing)
        if not profile and why:match("^prefab_not_existing_") then unproven = why end
        return profile, why
    end)
    -- An unproved stock resource may be supplied by an installed model mod.
    -- That candidate must go through the matured engine catalog.
    if unproven then return nil, "early_catalog_stock_model_unverified:" .. unproven end
    Catalog.resolve_author_profiles(result, author_ids, function(id)
        local package = lookup(id)
        if package then return Catalog.resolve_prefabs(id, nil, package, lookup, prefab) end
    end)
    return result, "guarded_official_armor_scalars", {steam_build=proof.steam_build,
        native_verification_us=proof.verification_us, profiles=#result.profiles,
        stock_model_paths=proof.stock_model_paths, source_files=proof.source_files}
end

local function resolve_native(index, native)
    return Catalog.resolve_index(index, function(id, hints)
        local pending
        local profile, reason = native:resolve_outfit(id, hints, function(part)
            pending = pending or "hint_prefab_not_existing_" .. part
        end)
        if pending then return nil, pending end
        return profile, reason
    end)
end

local function unresolved(index, result)
    local pending, missing, prefabs = {}, 0, 0
    for id, reason in pairs(result.rejected) do
        if index.valid[id] then
            if reason:match("^prefab_not_existing_") or reason:match("^hint_prefab_not_existing_") then
                pending[id] = index.valid[id]
                prefabs = prefabs + 1
            elseif reason == "outfit_not_registered" or reason == "package_missing" then
                missing = missing + 1
            end
        end
    end
    return pending, missing + prefabs, prefabs
end

-- Recovery uses the matured normal catalog without publishing into the remote
-- hunter cache or allowing a still-empty registration table into this plan.
function Early.resolve_late(index, native, previous, now, settled_generation)
    if not index then return nil, "waiting_for_outfit_catalog" end
    if not next(index.valid) then return Catalog.resolve_index(index, function() end) end
    if type(native.catalog_registration) ~= "function" then return nil, "late_native_registration_unavailable" end
    local registration = native:catalog_registration()
    local stamp = {female_count=registration.female_count, male_count=registration.male_count,
        female_id=registration.female_id, male_id=registration.male_id}
    if not registration.usable or not stamp.female_id or stamp.female_id == 0
        or not stamp.male_id or stamp.male_id == 0 then return nil, "waiting_for_outfit_catalog", stamp end
    local key = table.concat({stamp.female_id, stamp.female_count, stamp.male_id, stamp.male_count}, ":")
    now = now or os.clock()
    local new_scene = settled_generation ~= nil and settled_generation ~= previous.settled_generation
    if new_scene then previous.settled_generation = settled_generation end
    local refreshed
    if previous.key ~= key then
        previous.result = resolve_native(index, native)
        previous.key, previous.prefab_rechecks = key, 0
        previous.retry_at = now + prefab_retry_delays[1]
        refreshed = true
    elseif next(previous.pending) then
        if new_scene then previous.prefab_rechecks, previous.retry_at = 0, now end
        if previous.retry_at and now >= previous.retry_at then
            local retry = resolve_native({valid=previous.pending, rejected={}, ignored=0, equipment_hints=index.equipment_hints,
                saved=index.saved, source=index.source}, native)
            local result = previous.result
            for id in pairs(previous.pending) do
                result.by_id[id], result.rejected[id] = retry.by_id[id], retry.rejected[id]
                if retry.by_id[id] then result.profiles[#result.profiles+1] = retry.by_id[id] end
            end
            if #retry.profiles > 0 then table.sort(result.profiles, function(a,b) return a.body_id < b.body_id end) end
            previous.prefab_rechecks = previous.prefab_rechecks + 1
            local delay = prefab_retry_delays[previous.prefab_rechecks + 1]
            previous.retry_at = delay and now + delay
            refreshed = true
        end
    end
    local result = previous.result
    if refreshed then previous.pending, previous.unknown, previous.prefabs = unresolved(index, result) end
    local unknown, prefabs = previous.unknown, previous.prefabs
    stamp.unresolved_outfits, stamp.profiles = unknown, #result.profiles
    stamp.deferred_prefabs, stamp.prefab_rechecks = prefabs, previous.prefab_rechecks
    if unknown > 0 and not (index.saved and not previous.retry_at) then
        local exhausted = prefabs > 0 and not previous.retry_at
        return nil, exhausted and "late_native_prefab_recheck_window_exhausted" or "late_native_catalog_incomplete", stamp
    end
    return result, nil, stamp
end

return Early

