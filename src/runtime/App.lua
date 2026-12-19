local Legacy = require("WildsMakeoverProject.App.LegacyCommands")
local Values = require("WildsMakeoverProject.Config.Values")
local App = {}
local copy = Values.copy
local FaceRules = require("WildsMakeoverProject.FaceRules")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local ReloadChanges = require("WildsMakeoverProject.NpcReloadChanges")

-- REF logs invalid UTF-8 and returns false. Preserve valid spans and spell
-- out the exact offending bytes, including an incomplete trailing sequence.
local utf8_len = utf8 and utf8.len
function App.report_text(text)
    if not utf8_len then
        return (text:gsub("[\128-\255]", function(c) return ("\\x%02X"):format(c:byte()) end))
    end
    local _, bad = utf8_len(text)
    if not bad then return text end
    local pieces, start = {}, 1
    repeat
        pieces[#pieces+1] = text:sub(start, bad-1)
        pieces[#pieces+1] = ("\\x%02X"):format(text:byte(bad))
        start = bad + 1
        _, bad = utf8_len(text, start)
    until not bad
    pieces[#pieces+1] = text:sub(start)
    return table.concat(pieces)
end

function App.failure_text(value)
    local ok, text = pcall(tostring, value)
    return ok and App.report_text(text:sub(1, 1024)) or ("unprintable_" .. type(value))
end

function App:skeleton_state()
    if not self.skeleton_configuration then
        self.skeleton_configuration = { desired = copy(self.store.value.skeleton), pending = true, applying = false }
    end
    return self.skeleton_configuration
end

function App.skeleton_confirmed(response, desired)
    local host = type(response) == "table" and response.host
    return type(response) == "table" and response.ok == true and type(host) == "table"
        and host.started == true and host.busy == false and host.last_error == nil
        and type(response.settings) == "table" and Values.matches(desired, response.settings, true)
end

function App:configure_skeleton(settings)
    if not self.store or not self.skeleton or self.closed then return false, "not_ready" end
    local saved, reason = self.store:set_skeleton(settings)
    if not saved then return false, reason end
    if reason == "unchanged" then return self:apply_skeleton() end
    local state = self:skeleton_state()
    state.desired, state.pending, state.last_error = copy(self.store.value.skeleton), true, nil
    return self:apply_skeleton()
end

function App:apply_skeleton()
    if not self.store or not self.skeleton or self.closed then return false, "not_ready" end
    local state = self:skeleton_state()
    if state.applying then state.last_error = "skeleton_busy"; return false, state.last_error end
    if not state.pending then return true, "unchanged" end
    local desired = state.desired
    state.applying = true
    -- One explicit settings submission only; no background status checks or model work.
    local called, response, reason = pcall(self.skeleton.request, self.skeleton, "configure", copy(desired))
    state.applying = false
    if self.closed then return false, "not_ready" end
    if state.desired ~= desired then return false, "skeleton_configuration_superseded" end
    if called and App.skeleton_confirmed(response, desired) then
        state.confirmed, state.pending, state.last_error = copy(response.settings), false, nil
        if self.last_error and self.last_error.stage == "skeleton_configuration" then self.last_error = nil end
        return true, "next_load"
    end
    state.last_error = not called and App.failure_text(response) or reason
        or type(response) == "table" and (response.ok and "skeleton_configuration_unconfirmed" or response.reason)
        or "skeleton_apply_failed"
    return false, state.last_error
end

function App:retry_skeleton()
    return self:apply_skeleton()
end

local function npc_reload_request(id, token, revision)
    return {npc_id=id, root=token.actor, input=token.input, outfit=token.outfit,
        revision=revision, variant_only=token.variant_only}
end

function App:cancel_npc_reload(id, token, revision)
    return self.skeleton:request("npc_reload_cancel", npc_reload_request(id, token, revision))
end

function App:complete_npc_reload(id, token, revision, submitted)
    local request = npc_reload_request(id, token, revision)
    local response, failure = self.skeleton:request(submitted and "npc_reload_status" or "npc_reload", request)
    local reason = failure or response and response.reason
    if not response or response.ok ~= true then
        return (reason == "skeleton_busy" or reason == "busy") and "retry" or "failed",reason or "npc_backend_unavailable"
    end
    local receipt = response.npc_reload
    if type(receipt) ~= "table" then return "failed","npc_reload_receipt_missing" end
    local status = receipt.status
    if status == "ready" or status == "native_restored" or status == "native_unmodified"
        or status == "motion_deferred" then
        if token.outfit and not token.variant_only and self.visibility then
            local accepted, reason = self.visibility:backend_ready(token)
            if accepted ~= true then return "failed", reason end
            local ready, reason = self.visibility:reload_status(token)
            if ready ~= true then return ready == false and "pending" or "failed",reason end
        end
        if status == "motion_deferred" then return "deferred",receipt.reason end
        return "ready"
    end
    if status == "queued" or status == "bone_pending" or status == "restore_pending" or status == "variant_pending" then
        return "pending",receipt.reason or status
    end
    return "failed",receipt.reason or status or "npc_reload_receipt_invalid"
end

function App:apply_performance()
    if not self.store or self.closed then return false, "not_ready" end
    local value = self.store.value
    local enabled = value.general.enabled
    if self.expression_policy then self.expression_policy:configure(value.performance, enabled) end
    local settings = copy(value.performance)
    settings.enabled = enabled
    local response, reason = self.skeleton:request("performance", settings)
    local applied = type(response) == "table" and response.ok == true
    self.performance_configuration = { pending = not applied,
        reason = not applied and (reason or response and response.reason or "performance_apply_failed") or nil }
    return applied, applied and "immediate" or self.performance_configuration.reason
end

-- One source service feeds both NPC faces and remote transformations. The UI only
-- asks for resident save-slot data when its source table is open.
function App:configure_face_sources(ids, matching)
    local runtime = self.hunters and self.hunters.runtime
    local appearance = runtime and runtime.state and runtime.state.appearance
    if appearance and appearance.configure_face_sources then
        self.face_sources = appearance:configure_face_sources(require("WildsMakeoverProject.Remote.FaceSources"),
            ids, self.pool.seed)
        if self.face_sources and matching then self.face_sources.matching = FaceRules.compile(matching) end
        local needs_alias = false
        for _, rule in ipairs(matching and matching.rules or {}) do
            local target = rule.target
            if target.kind == "hunter" and not Rules.native_hunter_id(target.id) then
                needs_alias = true
                break
            end
        end
        if runtime.api then runtime.api.needs_face_assignment_id = needs_alias end
    end
end

function App:configure_female_faces(enabled)
    local runtime = self.hunters and self.hunters.runtime
    local appearance = runtime and runtime.state and runtime.state.appearance
    if appearance and appearance.configure_female_faces then
        appearance:configure_female_faces(enabled, self.pool.compatibility_provider)
    end
end

function App:bind_replacement()
    local Controller = require("WildsMakeoverProject.ReplacementController")
    self.replacement = Controller.new(self.store,{
        admission = function(npc,general,disabled) return self:configure_admission(npc,general,disabled) end,
        pending = function(targets) if self.service then self.service:mark_pending(targets) end end,
        catalog = function()
            local runtime = self.hunters.runtime
            return not runtime.catalog_dirty and runtime.catalog or nil
        end,
        avm_presets = function(body)
            local runtime = self.hunters.runtime
            local variants = runtime.index and runtime.index.avm_presets
            if variants and runtime.catalog and not runtime.catalog_dirty and runtime.catalog.by_id[body] then
                return variants[body]
            end
        end,
        changed = function(before,old_index,value,index,catalog_changed)
            local old, new = before.replacement, value.replacement
            local faces_changed = before.general.face_sources ~= value.general.face_sources
                and not Values.same(before.general.face_sources, value.general.face_sources)
            if value.face_matching and not Values.same(before.face_matching,value.face_matching) then
                self:configure_face_sources(FaceRules.references(value.face_matching), value.face_matching, true)
            elseif not value.face_matching and faces_changed then
                self:configure_face_sources(value.general.face_sources)
            end
            if not value.face_matching and before.general.female_face_pool ~= value.general.female_face_pool then
                App.configure_female_faces(self, value.general.female_face_pool)
            end
            local master = before.general.enabled ~= value.general.enabled
            local npc_changed = before.npc ~= value.npc or index.npc ~= old_index.npc or old.random_mode ~= new.random_mode
            if index.npc ~= old_index.npc or old.weights ~= new.weights then
                self.pool:configure_replacement(index.npc,new.weights)
            end
            if master or npc_changed then self.service:refresh_configuration() end
            if master or before.general.language ~= value.general.language
                or before.hunters ~= value.hunters or index.hunter ~= old_index.hunter
                or old.random_mode ~= new.random_mode or old.weights ~= new.weights then
                self.hunters.runtime:apply_configuration(self.modules.Config.remote(value,self.modules.Settings,index))
            end
            if master or before.compatibility ~= value.compatibility then
                self.compatibility:configure(value.compatibility,value.general.enabled)
            end
            if before.performance ~= value.performance then return self:apply_performance() end
            if master then self:apply_performance() end
            local change = ReloadChanges.compare(before,old_index,value,index)
            if catalog_changed then change.outfits = true end
            local hunter_changes = ReloadChanges.hunters(before,old_index,value,index)
            if catalog_changed then hunter_changes.outfits = true end
            local hunter_queued = self.hunters.runtime:request_live(hunter_changes)
            local npc_queued = self.live_reload and self.live_reload:configure(change)
            if hunter_queued or npc_queued then
                return true, (hunter_queued or change.outfits or change.faces) and "reload_queued" or "avm_presets_saved"
            end
            return true, before.compatibility ~= value.compatibility and "immediate" or "next_load"
        end,
    })
end

function App:configure(section, change)
    if not self.ready or self.closed then return false, "not_ready" end
    if self.replacement then return self.replacement:configure(section,change) end
    return Legacy.configure(self, section, change)
end

function App:configure_admission(npc, general, disabled)
    local frozen = self.assembly and self.assembly.admission
    if frozen then
        if self.live_reload then
            -- Admit both the frozen actors still on screen and newly enabled
            -- selections. Accepted driver inputs decide which outfit is owned.
            local blocked = {}
            for id in pairs(frozen.disabled or {}) do
                if (disabled or npc.disabled_ids or {})[id] then blocked[id] = true end
            end
            npc = {wyverian_enabled=frozen.npc.wyverian_enabled or npc.wyverian_enabled,
                small_wyverian_enabled=frozen.npc.small_wyverian_enabled or npc.small_wyverian_enabled}
            general, disabled = {enabled=frozen.general.enabled or general.enabled}, blocked
        else npc, general, disabled = frozen.npc, frozen.general, frozen.disabled end
    end
    local response, reason = self.skeleton:request("admission", {
        enabled = general.enabled, wyverian_enabled = npc.wyverian_enabled,
        small_wyverian_enabled = npc.small_wyverian_enabled,
        disabled_ids = disabled or npc.disabled_ids,
    })
    return type(response) == "table" and response.ok == true, reason or (response and response.reason)
end

function App:configure_rule(id, change)
    if type(id) ~= "string" then return false, "unknown_outfit" end
    return self:configure_rules({ id }, change)
end

function App:configure_rules(ids, change)
    if not self.ready or self.closed then return false, "not_ready" end
    if self.replacement then
        if type(change) ~= "table" then return false, "invalid_pool" end
        if change.destination == "excluded" then return self.replacement:edit("exclude","both","all",nil,"list",ids) end
        if change.destination ~= "default" then return false, "retired_random_pool" end
        if type(ids) ~= "table" then return false, "invalid_outfit_id" end
        local selected = {}
        for _, id in ipairs(ids) do
            if not self.modules.Config.outfit_id(id) then return false, "invalid_outfit_id" end
            selected[id] = true
        end
        return self.replacement:remove({["exclude:both:all:list:"]=selected})
    end
    return Legacy.configure_rules(self, ids, change)
end

function App:search_hunter(id)
    if not self.ready or self.closed or not self.hunter_lookup then return false, "not_ready" end
    return self.hunter_lookup:search(id)
end

function App:hunter_search_status()
    if not self.hunter_lookup then
        return { rows = {}, status = "not_ready", pending = false, reason = "not_ready",
            scope = "native_hunter_id", serial = 0 }
    end
    local result = self.hunter_lookup:snapshot()
    local api = self.hunters and self.hunters.runtime and self.hunters.runtime.api
    if api and type(api.last_lookup_diagnostics) == "table" then
        result.native = copy(api.last_lookup_diagnostics)
    end
    return result
end

function App:assign_hunter(id, outfit, name)
    if not self.modules.Config.hunter_id(id) then return false, "invalid_hunter_id" end
    return self:assign_hunters({id}, outfit, name and {[id] = name} or nil)
end

function App:assign_hunters(ids, outfit, supplied_names)
    if not self.ready or self.closed then return false, "not_ready" end
    if self.replacement then return self.replacement:legacy_assign("hunter",ids,outfit,supplied_names) end
    return Legacy.assign_hunters(self, ids, outfit, supplied_names)
end

-- These views borrow published tables for the duration of a UI draw.
function App:settings_view()
    return self.store and self.store.value
end

local no_external_rules = {}
function App:external_rule_rows()
    return self.store and self.store.external and self.store.external.rows or no_external_rules
end

function App:replacement_index()
    return self.store.index
end

function App:set_outfit_source(source)
    if not self.ready or self.closed then return false, "not_ready" end
    if source ~= "avm" and source ~= "saved" then return false, "invalid_outfit_source" end
    return self.outfit_sources:request(source)
end

function App:catalog_view()
    local runtime = self.hunters.runtime
    return runtime.pool_rows, runtime.catalog_dirty, runtime.index
end

function App:hunter_generation()
    return self.hunters.runtime.selection.generation
end

function App:npc_rows()
    return self.service.rows
end

function App:search_npcs()
    return self.service:search()
end

-- 基础规则只借用附近查询，不重建套装目录，也不覆盖进阶表的搜索结果。
function App:closest_npcs(limit, radius)
    local origin, candidates = self.reader:nearby(radius)
    if not origin then return end
    local service = self.service
    local found = service.nearby.select(origin, candidates, service.policy.eligible)
    local rows, seen = {}, {}
    for _, item in ipairs(found or {}) do
        if item.distance > radius then break end
        local id = Rules.target_id("npc", item.npc_id)
        if id and not seen[id] then
            seen[id], rows[#rows+1] = true, item
            if #rows == limit then break end
        end
    end
    return rows
end

function App:nearby_hunters()
    local origin = self.reader:origin()
    if not origin then return nil, "search_origin_unavailable" end
    return self.hunters.runtime.api:nearby_hunters(origin)
end

function App:npc_name(id)
    return self.reader:name(id)
end

function App:hunter_lookup_view()
    return self.hunter_lookup
end

function App:resolve_catalog()
    return self.pool.resolve_catalog()
end

function App:refresh_catalog_index()
    if self.closed then return false, "not_ready" end
    if self.outfit_sources then return self.outfit_sources:refresh() end
    local runtime = self.hunters.runtime
    local ok, reason = runtime:refresh_index()
    if ok and runtime.env and runtime.env.saved_outfits and runtime:queue_catalog_warmup() then self.hunters:wake() end
    return ok, reason
end

function App:edit_replacement(...)
    if self.closed then return false, "not_ready" end
    return self.replacement:edit(...)
end

function App:remove_replacement(removals)
    if self.closed then return false, "not_ready" end
    return self.replacement:remove(removals)
end

function App:set_outfit_weights(ids, weight)
    if self.closed then return false, "not_ready" end
    return self.replacement:set_weights(ids, weight)
end

return App
