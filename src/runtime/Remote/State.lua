-- Scalar-only hunter records/history. Owned native data stays in adapter services.
local State = {}
local resolve_variant = require("WildsMakeoverProject.ArmorProfile").resolve
State.__index = State
local fields = { "_Helm", "_Body", "_Arm", "_Waist", "_Leg", "_Slinger" }
local parts = { "Helm", "Body", "Arm", "Waist", "Leg" }

local function copy_slots(slots)
    local copy = {}
    for _, field in ipairs(fields) do copy[field] = { id = slots[field].id, sub_id = slots[field].sub_id } end
    return copy
end

local function signature(source)
    local values = { source.gender }
    for _, field in ipairs(fields) do
        values[#values + 1] = source.slots[field].id .. ":" .. source.slots[field].sub_id
    end
    return table.concat(values, "/")
end

function State.new(selection, slots)
    return setmetatable({ selection = selection, slots = slots, records = {}, history = {}, profiles = {}, serial = 0 }, State)
end

function State:set_catalog(catalog)
    self.selection:set_profiles(catalog.profiles)
    self.profiles, self.saved_source = catalog.by_id, catalog.source == "saved"
end

function State:reset_generation()
    if self.appearance then self.appearance:reset() end
    self.selection:begin_generation(self.selection.generation + 1)
    self.records = {}
end

function State:record(owner)
    local record = self.records[owner.control_key]
    if not record or record.hunter_id ~= owner.hunter_id then
        if record then
            if self.appearance then self.appearance:forget(owner.control_key) end
            self.selection:forget_instance(record.instance_key, self.selection.generation)
            self.selection:end_encounter(record.hunter_id, record.instance_key)
        end
        self.serial = self.serial + 1
        record = { hunter_id = owner.hunter_id, key = owner.control_key, slot = owner.slot,
                   instance_key = tostring(self.serial), load_sequence = 0 }
        self.records[owner.control_key] = record
    end
    record.scene_stage = owner.scene_stage or record.scene_stage
    record.assignment_id = owner.assignment_id
    local entry = self.selection:bind_encounter(record.hunter_id, record.instance_key, record.scene_stage)
    if entry then
        -- This belongs to the encounter, not a replaceable control record.
        if owner.has_instance == true then entry.started = true end
        record.encounter_started = entry.started
    end
    return record
end

-- These receipts contain scalar records only and live for one native call.
function State:observe_instance(owner)
    local record = self.records[owner.control_key]
    local entry = record and self.selection.encounters[record.hunter_id]
    if record and record.hunter_id == owner.hunter_id and owner.has_instance == true
        and entry and entry.instance_key == record.instance_key then
        entry.started = true
        record.encounter_started = true
    end
end

function State:creation_receipt(owner)
    local record = self.records[owner.control_key]
    local entry = record and self.selection.encounters[record.hunter_id]
    if not record or record.hunter_id ~= owner.hunter_id or not entry
        or entry.instance_key ~= record.instance_key or record.suspended then return end
    return {record=record, generation=self.selection.generation, encounter=entry.serial}
end

function State:creation_returned(receipt)
    local record = receipt.record
    local entry = self.selection.encounters[record.hunter_id]
    if receipt.generation ~= self.selection.generation or self.records[record.key] ~= record
        or not entry or entry.serial ~= receipt.encounter or entry.instance_key ~= record.instance_key
        or record.suspended then return false end
    -- A Void return confirms native submission, not successful rendering.
    entry.started = true
    record.encounter_started = true
    return true
end

function State:save_source(record, source, revision)
    record.source = { gender = source.gender, body_id = source.body_id, slots = copy_slots(source.slots) }
    record.source_revision = revision or signature(source)
end

function State:suspend(owner, reason, kind)
    local record = self:record(owner)
    if not record.suspended then
        record.pause_serial = (record.pause_serial or 0) + 1
        -- Forget stale input, not the hunter's encounter choice.
        record.source, record.source_revision, record.applied = nil, nil, nil
        record.applied_body_id, record.applied_outfit_id = nil, nil
        record.created, record.precreate_request, record.deferred_request = false, nil, nil
    end
    -- A skipped native packet supersedes the saved source. A creation event can
    -- still contain our old mapped context, so preserve its original provenance.
    if kind ~= "create" then self.history[owner.hunter_id] = nil end
    record.suspended, record.suspended_reason = true, reason
end

function State:resume(owner)
    local record = self.records[owner.control_key]
    if record and record.hunter_id == owner.hunter_id then
        record.suspended, record.suspended_reason = nil, nil
    end
end

function State:select(record)
    local source = record.source
    local target_gender = self.male_to_female and source.gender == "male" and "female" or source.gender
    local source_body_id = source.body_id
    if target_gender ~= source.gender then
        local counterpart = source.body_id and ("ch03" .. source.body_id:sub(5))
        source_body_id = counterpart and (self.saved_source or self.profiles[counterpart]) and counterpart or nil
    end
    local id, reason = self.selection:choose({ kind = "remote_player", hunter_id = record.hunter_id,
        assignment_id = record.assignment_id,
        instance_key = record.instance_key, generation = self.selection.generation, load_sequence = record.load_sequence,
        gender = target_gender, source_revision = record.source_revision, source_body_id = source_body_id, source_ready = true,
        scene_stage = record.scene_stage })
    local profile = id and resolve_variant(self.profiles[id], target_gender)
    if not profile then return nil, reason end
    -- The selected five pairs and the independent slinger below supply all six slots.
    local wanted = {}
    for i, name in ipairs(parts) do
        local part = profile.parts[name]
        wanted[fields[i]] = { id = part.id, sub_id = part.sub_id }
    end
    -- Verified cPlayerManageControl.setSlingerModelID copies Arm (2) to Slinger (5).
    wanted._Slinger = { id = wanted._Arm.id, sub_id = wanted._Arm.sub_id }
    return { wanted = wanted, body_id = profile.body_id, outfit_id = id, reason = reason, record = record, target_gender=target_gender,
             generation = self.selection.generation, source_revision = record.source_revision,
             load_sequence = record.load_sequence, selection_revision = self.selection.revision,
             encounter_serial = self.selection.encounters[record.hunter_id].serial }
end

function State:request(owner, original)
    local enabled, reason = self.selection.enabled, "disabled"
    if enabled and self.selection.rule_scope then enabled, reason = self.selection:admit(owner.hunter_id, owner.assignment_id) end
    if not enabled then
        -- A newer native packet supersedes our saved source even while replacement is off.
        self:forget(owner.control_key)
        self.history[owner.hunter_id] = nil
        return nil, reason
    end
    local record = self:record(owner)
    local revision = record.source and signature(original)
    local changed = not record.source or revision ~= record.source_revision
    self:save_source(record, original, revision)
    local first_precreate_request = not owner.has_instance and not record.created and not record.precreate_request
    -- Requests during creation enter the native pending slot as well. Map them
    -- now, and reuse this transaction's random choice at startCreateInstance.
    if not owner.has_instance and not record.created then record.precreate_request = true end
    record.deferred_request = nil
    if changed or record.load_sequence == 0 or first_precreate_request then record.load_sequence = record.load_sequence + 1 end
    return self:select(record)
end

function State:create(owner, current)
    local record = self:record(owner)
    local saved = self.history[owner.hunter_id]
    if not record.source then
        if saved and saved.source.gender == current.gender and self.slots.same(current.slots, saved.applied) then
            self:save_source(record, saved.source)
        else
            self:save_source(record, current)
        end
    elseif not record.created and (not record.applied or not record.precreate_request) then
        -- A recreated control may carry a newer native context without a request
        -- observed here. Do not supersede an already mapped pending request.
        local mapped = record.applied and record.source.gender == current.gender
            and self.slots.same(current.slots, record.applied)
        local revision = not mapped and signature(current)
        if not mapped and revision ~= record.source_revision then
            self:save_source(record, current, revision)
        end
    end
    if not record.created then
        if not record.precreate_request then record.load_sequence = record.load_sequence + 1 end
        record.created = true
    end
    record.precreate_request = nil
    record.deferred_request = nil
    return self:select(record)
end

function State:reload(owner, current, preserve_outfit)
    local record = self:record(owner)
    local mapped = record.applied and record.source and record.source.gender == current.gender
        and self.slots.same(current.slots, record.applied)
    local revision = record.source and signature(current)
    local same_source = record.source and revision == record.source_revision
    if not record.source then
        local saved = self.history[owner.hunter_id]
        if saved and saved.source.gender == current.gender and self.slots.same(current.slots, saved.applied) then
            self:save_source(record, saved.source)
        else
            self:save_source(record, current)
        end
        record.load_sequence = record.load_sequence + 1
    elseif not mapped and not same_source then
        self:save_source(record, current, revision)
        record.load_sequence = record.load_sequence + 1
    elseif record.deferred_request or record.load_sequence == 0 then
        record.load_sequence = record.load_sequence + 1
    end
    record.deferred_request = nil
    if preserve_outfit and record.applied and (mapped or same_source) then
        return {wanted=copy_slots(record.applied), body_id=record.applied_body_id, outfit_id=record.applied_outfit_id,
            reason="face_only", record=record, target_gender=record.target_gender,
            generation=self.selection.generation, source_revision=record.source_revision,
            load_sequence=record.load_sequence, selection_revision=self.selection.revision,
            encounter_serial=self.selection.encounters[record.hunter_id].serial}
    end
    return self:select(record)
end

function State:is_current(plan, allow_configuration_change)
    if not plan or plan.generation ~= self.selection.generation
        or (not allow_configuration_change and plan.selection_revision ~= self.selection.revision) then return false end
    local record = plan.record
    local encounter = self.selection.encounters[record.hunter_id]
    if plan.encounter_serial and (not encounter or encounter.serial ~= plan.encounter_serial
        or encounter.instance_key ~= record.instance_key) then return false end
    return self.records[record.key] == record and record.source_revision == plan.source_revision
        and record.load_sequence == plan.load_sequence and not record.suspended
end

function State:accepted(plan)
    if not self:is_current(plan) then return false end
    local record = plan.record
    record.applied = copy_slots(plan.wanted)
    record.applied_body_id, record.applied_outfit_id = plan.body_id, plan.outfit_id
    record.target_gender = plan.target_gender or record.source.gender
    self.history[record.hunter_id] = { source = { gender = record.source.gender, body_id = record.source.body_id,
        slots = copy_slots(record.source.slots) }, applied = copy_slots(plan.wanted) }
    return true
end

function State:completed(plan)
    if not self:is_current(plan, true) then return false, false end
    -- Historical name: applied records submitted visual slots, not native load
    -- completion. Settings changes wait for the next native creation/request.
    local changed = plan.selection_revision ~= self.selection.revision
    local revision = plan.selection_revision
    plan.selection_revision = self.selection.revision
    local accepted = self:accepted(plan)
    plan.selection_revision = revision
    return accepted, accepted and changed
end

function State:unbind(control_key)
    local record = self.records[control_key]
    if record then record.created, record.precreate_request = false, nil end
end

-- Always release off-stage inputs/native owners. A request-only choice is
-- provisional until creation starts; cached packet stages cannot end it early.
function State:leave(control_key)
    if self.appearance then self.appearance:forget(control_key) end
    local record = self.records[control_key]
    if not record then return end
    if record.encounter_started then
        self.selection:end_encounter(record.hunter_id, record.instance_key)
        record.encounter_started = nil
    end
    self.selection:forget_instance(record.instance_key, self.selection.generation)
    record.pause_serial = (record.pause_serial or 0) + 1
    record.source, record.source_revision, record.applied = nil, nil, nil
    record.applied_body_id, record.applied_outfit_id = nil, nil
    record.created, record.precreate_request, record.deferred_request = false, nil, nil
    record.suspended, record.suspended_reason = true, "different_stage"
end

function State:forget(control_key, preserve_encounter)
    if self.appearance then self.appearance:forget(control_key, preserve_encounter) end
    local record = self.records[control_key]
    if record then
        self.selection:forget_instance(record.instance_key, self.selection.generation)
        if not preserve_encounter then self.selection:end_encounter(record.hunter_id, record.instance_key) end
    end
    self.records[control_key] = nil
end

function State:restore_plan(owner, current)
    local record = self.records[owner.control_key]
    if not record then
        local saved = self.history[owner.hunter_id]
        if saved and saved.source.gender == current.gender and self.slots.same(current.slots, saved.applied) then
            record = self:record(owner)
            self:save_source(record, saved.source)
            record.applied = copy_slots(saved.applied)
        end
    end
    if not record or record.hunter_id ~= owner.hunter_id or not record.source or not record.applied then return nil end
    if record.source.gender ~= current.gender then return nil end
    -- Restore only our visual slots at the next native creation boundary.
    if not self.slots.same(current.slots, record.applied)
        and not self.slots.same(current.slots, record.source.slots) then return nil end
    return { wanted = copy_slots(record.source.slots), record = record, generation = self.selection.generation,
             target_gender=record.source.gender, restore=true,
             source_revision = record.source_revision, load_sequence = record.load_sequence,
             selection_revision = self.selection.revision }
end

function State:restored(plan)
    if not self:is_current(plan) then return false end
    local record = plan.record
    record.applied = nil
    record.applied_body_id, record.applied_outfit_id = nil, nil
    record.target_gender, record.template_kind, record.face_source_revision = record.source.gender, nil, nil
    if self.appearance then self.appearance:forget(record.key, true, record.hunter_id) end
    self.history[record.hunter_id] = nil
    return true
end

return State
