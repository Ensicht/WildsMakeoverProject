-- The normal native hooks still handle arrivals and natural changes. Work
-- here exists only after a saved rule or source change affecting live hunters.
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Reload = {}
Reload.__index = Reload

local STEP_INTERVAL = 0.05
local JOB_WINDOW = 15
local transient = {
    character_not_ready=true, catalog_not_ready=true, face_sources_pending=true,
    instance_not_ready=true, loading=true, model_not_ready=true, native_busy=true,
    reload_busy=true, reload_pending=true, nested_same_control=true,
    reload_context_pending=true, render_pending=true, scene_membership_unknown=true,
    native_scene_pending=true, input_pending=true, character_loading=true,
    request_pending=true, reload_not_ready=true, game_loading=true, scene_pending=true,
    equipment_not_ready=true, create_info_not_ready=true, fitting_unknown=true, source_changed=true,
    request_superseded=true, user_table_not_ready=true, hunter_context_missing=true, peer_user_identity_unproven=true,
}
local retired = {
    different_stage=true, not_quest_member=true, player_departing=true, hunter_changed=true,
    not_remote_context=true, npc_control_or_unknown=true, local_user=true,
    live_owner_changed=true, native_owner_changed=true, player_binding_changed=true,
    context_owner_changed=true, hunter_owner_changed=true, player_info_changed=true,
    scene_changed_during_prepare=true, control_replaced=true,
}
local unchanged = {
    native_no_change=true, unchanged=true, disabled=true, random_disabled=true,
    native_pending_passthrough=true, full_body_armor_native_only=true,
    no_plan=true, empty_gender_pool=true, assigned_outfit_unavailable=true,
    unassigned=true, excluded=true, npc_disabled=true, hunter_disabled=true,
}

local function merge(first, second)
    if first == true or second == true then return true end
    if not second then return first end
    first = first or {}
    for id in pairs(second) do first[id] = true end
    return first
end

local function affected(targets, owner)
    return targets == true or targets and (targets[owner.hunter_id] or targets[owner.assignment_id]) or false
end

local function targeted_alias(targets)
    if type(targets) ~= "table" then return false end
    for id in pairs(targets) do if not Rules.native_hunter_id(id) then return true end end
    return false
end

function Reload.new(runtime, queue)
    return setmetatable({owner=runtime, queue=queue, rows={}, revision=0,
        summary={counts={}, instances={}, pending=false}}, Reload)
end

function Reload:request(change)
    if not (change.outfits or change.faces) then return false end
    if not self.summary.pending then self.rows, self.missing = {}, 0 end
    local pending = self.requested or {}
    pending.outfits = merge(pending.outfits, change.outfits)
    pending.faces = merge(pending.faces, change.faces)
    self.requested = pending
    self.owner.api.live_needs_assignment_id = targeted_alias(pending.outfits) or targeted_alias(pending.faces)
    self.revision, self.due = self.revision + 1, 0
    self.deadline = self.owner.now() + JOB_WINDOW
    self.summary.pending = true
    return true
end

local function finish(row, status, reason)
    row.status, row.reason, row.receipt = status, reason, nil
end

function Reload:refresh()
    local counts = {queued=0, accepted=0, finishing=0, applied=0,
        failed=0, deferred=0, not_loaded=self.missing or 0}
    local first_failure, instances = nil, {}
    for key, row in pairs(self.rows) do
        if counts[row.status] ~= nil then counts[row.status] = counts[row.status] + 1 end
        instances[key] = {hunter_id=row.hunter_id, assignment_id=row.assignment_id, slot=row.slot,
            status=row.status, reason=row.reason, revision=row.revision,
            outfit=row.outfit, face=row.face, diagnostic=row.diagnostic, evidence=row.evidence}
        if row.status == "failed" and not first_failure then
            first_failure = {id=row.assignment_id or row.hunter_id, reason=row.reason}
        end
    end
    self.summary = {revision=self.revision, pending=self.requested ~= nil or self.queue:count() > 0,
        counts=counts, failure=first_failure, instances=instances}
end

function Reload:scene(generation)
    for _, row in pairs(self.rows) do
        if row.receipt or row.status == "queued" then finish(row, "not_loaded", "scene_changed") end
    end
    self.owner.api.live_needs_assignment_id = false
    self.requested = nil
    self.queue:reset(generation)
    self.rows, self.missing = {}, 0
    self:refresh()
end

function Reload:enumerate()
    local runtime, change = self.owner, self.requested
    local api, queue = runtime.api, self.queue
    local generation = runtime.selection.generation
    self.requested = nil
    api.live_needs_assignment_id = targeted_alias(change.outfits) or targeted_alias(change.faces)
    runtime.stats.enumerations = runtime.stats.enumerations + 1
    local matched = {}
    for _, slot in ipairs(api:loaded_slots()) do
        local owner, reason
        local control = api:control_at(slot)
        if control then owner, reason = api:identify(control) end
        if runtime.selection.generation ~= generation then return end
        if owner and (affected(change.outfits, owner) or affected(change.faces, owner)) then
            local key = owner.control_key
            local row = self.rows[key]
            if not row or row.hunter_id ~= owner.hunter_id or row.status == "applied" or row.status == "failed"
                or row.status == "not_loaded" or row.status == "deferred" then row = {} end
            row.hunter_id, row.control_key, row.assignment_id = owner.hunter_id, key, owner.assignment_id
            local outfit, face = affected(change.outfits, owner), affected(change.faces, owner)
            row.slot = slot
            if row.receipt then
                local follow = row.follow or {}
                follow.outfit, follow.face = follow.outfit or outfit, follow.face or face
                follow.revision, row.follow = self.revision, follow
            else
                row.outfit, row.face = row.outfit or outfit, row.face or face
                row.revision, row.status, row.reason = self.revision, "queued", nil
            end
            self.rows[key] = row
            if not queue:add(row) and queue:count() >= 512 then finish(row, "deferred", "queue_full") end
            matched[owner.hunter_id] = true
            if owner.assignment_id then matched[owner.assignment_id] = true end
        elseif not owner then
            local key = reason or "control_missing"
            local skips = runtime.stats.enumeration_skips
            skips[key] = (skips[key] or 0) + 1
        end
        runtime.stats.enumerated_slots = runtime.stats.enumerated_slots + 1
    end
    local next_request = self.requested
    api.live_needs_assignment_id = next_request ~= nil
        and (targeted_alias(next_request.outfits) or targeted_alias(next_request.faces))
    local missing = {}
    for _, targets in pairs(change) do
        if type(targets) == "table" then
            for id in pairs(targets) do if not matched[id] then missing[id] = true end end
        end
    end
    self.missing = 0
    for _ in pairs(missing) do self.missing = self.missing + 1 end
end

local function finish_readback(self, row, status, reason)
    local follow = row.follow
    if follow and status ~= "not_loaded" then
        row.outfit = follow.outfit or status ~= "applied" and row.outfit
        row.face = follow.face or status ~= "applied" and row.face
        row.revision, row.follow, row.evidence = follow.revision, nil, nil
        finish(row, "queued")
        self.queue:add(row)
        return
    end
    finish(row, status, reason)
end

local function retry_or_finish(self, row, reason)
    if retired[reason] then finish(row, "not_loaded", reason)
    elseif transient[reason] then
        row.reason = reason
        self.queue:add(row)
    elseif unchanged[reason] then finish(row, "deferred", reason)
    else finish(row, "failed", reason or "reload_unavailable") end
end

function Reload:visit(item, row)
    local runtime, api = self.owner, self.owner.api
    local control = api:control_at(item.slot)
    if not control or tostring(control:get_address()) ~= item.control_key then
        finish(row, "not_loaded", "control_replaced")
        return
    end
    if row.receipt then
        local status, detail = api:read_reload(control, row.hunter_id, row.receipt)
        local reason = type(detail) == "table" and detail.reason or detail
        if status == "ready" then
            row.evidence = detail
            if type(detail) == "table" then detail.face_source = row.receipt.face_source end
            finish_readback(self, row, "applied")
        elseif status == "pending" then
            row.status, row.reason = "finishing", reason
            self.queue:add(row)
        elseif status == "superseded" then
            finish(row, "not_loaded", reason)
        else
            row.evidence = detail
            finish_readback(self, row, "failed", reason or "render_readback_unverified")
        end
        return
    end
    local ticket, reason = api:reload_context(control, row.hunter_id)
    if not ticket then return retry_or_finish(self,row,reason) end
    if not ticket.owner or ticket.owner.hunter_id ~= row.hunter_id then
        finish(row, "not_loaded", "live_owner_changed")
        return
    end
    -- The adapter only proves this control; keep the saved short ID available
    -- while resolving face/outfit rules even when that rule was just cleared.
    local prior_alias = api.live_needs_assignment_id
    api.live_needs_assignment_id = prior_alias or row.assignment_id ~= nil
    local revision = self.revision
    local called, receipt, fallback, detail = pcall(runtime.driver.submit_live, runtime.driver,
        control, ticket, runtime.env.thread.get_id(), row, function()
            return self.revision == revision and self.rows[row.control_key] == row
        end)
    api.live_needs_assignment_id = prior_alias
    if not called then
        finish(row, "failed", tostring(receipt):sub(1,256))
    elseif receipt then
        row.receipt, row.status, row.reason = receipt, "accepted", nil
        runtime.stats.manual_requests = runtime.stats.manual_requests + 1
        self.queue:add(row)
    else
        row.diagnostic = detail
        retry_or_finish(self,row,fallback)
    end
end

function Reload:work()
    if not self.summary.pending then return end
    local runtime, api = self.owner, self.owner.api
    local now = runtime.now()
    if now < self.due then return end
    self.due = now + STEP_INTERVAL
    if now > self.deadline or runtime.driver.faulted then
        for _, row in pairs(self.rows) do
            if row.status == "queued" or row.receipt then
                finish(row, "failed", runtime.driver.faulted and "appearance_hook_faulted" or "reload_timeout")
                runtime.stats.timed_out = runtime.stats.timed_out + 1
            end
        end
        self.requested = nil
        api.live_needs_assignment_id = false
        self.queue:reset(runtime.selection.generation)
        self:refresh()
        return
    end
    if runtime.event_loading or runtime.wait_fade or api:loading() then return end
    if self.requested then self:enumerate() end
    self.queue:step(false, 1, function(item)
        local row = self.rows[item.control_key]
        if row and row.hunter_id == item.hunter_id and row.slot == item.slot then
            local ok, failure = pcall(self.visit, self, item, row)
            if not ok then finish(row, "failed", tostring(failure):sub(1,256)) end
        end
    end)
    self:refresh()
end

return Reload
