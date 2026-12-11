-- Event-only orchestration. Frames live only from the native pre-Hook to post-Hook.
-- The entrypoint must supply thread-local Hook storage and forward original returns.
local HookDriver = {}
HookDriver.__index = HookDriver
local unavailable_face = {face_sources_unsupported=true, no_eligible_face_source=true}

-- Run only while an error stack is still available; never query native objects.
local function capture_failure(value)
    local ok, message = pcall(tostring, value)
    message = ok and message:sub(1, 512) or "unprintable native error"
    local trace = "Lua traceback unavailable"
    if debug and type(debug.traceback) == "function" then
        local traced, result = pcall(debug.traceback, message, 2)
        if traced and type(result) == "string" then trace = result:sub(1, 8192) end
    end
    return {message=message, traceback=trace}
end

function HookDriver.new(api, state, options)
    options = options or {}
    return setmetatable({ api = api, state = state, busy = {}, preparing = {}, faulted = false, transactions = {}, transaction_cursor = 0,
        passthroughs = {}, passthrough_cursor = 0,
        scene_guard = options.scene_guard == true,
        ensure_catalog = options.ensure_catalog or function() return true end,
        reconcile = options.reconcile or function() end,
        report = options.report or function() end,
        stats = { events = 0, prepared = 0, ignored = 0, errors = 0, nested = 0,
            by_event = {}, skipped = {}, recovered_reloads = 0 },
    }, HookDriver)
end

function HookDriver:failed(stage, error_text, detail)
    self.faulted = true
    self.stats.errors = self.stats.errors + 1
    -- Only the first fault disables entry. No retry/error loop on the same broken ABI.
    pcall(self.report, stage, tostring(error_text):sub(1, 512), detail)
end

function HookDriver:before(kind, control, incoming, thread_id, live)
    if self.faulted then return nil, "faulted" end
    self.stats.events = self.stats.events + 1
    local event_number = self.stats.events
    self.stats.by_event[kind] = (self.stats.by_event[kind] or 0) + 1
    if not live and kind == "reload" and not self.state.selection.enabled then
        self.stats.ignored = self.stats.ignored + 1
        self.stats.skipped.native_pending_passthrough = (self.stats.skipped.native_pending_passthrough or 0) + 1
        return nil, "native_pending_passthrough"
    end
    local frame = { kind = kind }
    local generation = self.state.selection.generation
    local checkpoint = "control_address"
    local diagnostic_owner, control_key, source_body_id, target_body_id, scene_stage, scene_rule
    local appearance_plan
    local ok, reason = xpcall(function()
        local key = tostring(control:get_address())
        control_key = key
        local busy_key = tostring(thread_id) .. ":" .. key
        if self.busy[busy_key] or self.preparing[key] then
            self.stats.nested = self.stats.nested + 1
            return "nested_same_control"
        end
        frame.busy_key = busy_key
        frame.control_key = key
        self.busy[busy_key], self.preparing[key] = frame, frame
        local paused = self.state.records[key]
        local reload_source
        if not live and kind == "reload" and paused and not paused.suspended and paused.applied then
            checkpoint = "reload_source"
            reload_source = self.api:source(incoming)
            local incoming_gender = reload_source and reload_source.gender
            if self.state.appearance then
                reload_source = self.state.appearance:source(key, reload_source, incoming, self.state, kind)
            end
            if reload_source and paused.source and reload_source.gender == paused.source.gender
                and self.state.slots.same(reload_source.slots, paused.applied) then
                local same_scene, stage
                if self.scene_guard then
                    same_scene, stage, scene_rule = self.api:scene_membership(nil, control)
                    scene_stage = stage
                end
                if generation ~= self.state.selection.generation then return "scene_changed_during_prepare" end
                if same_scene == false then
                    checkpoint = "reload_processing_gate"
                    local allowed, gate_reason = self.api:processing_gate(nil, control, incoming, kind)
                    if generation ~= self.state.selection.generation then return "scene_changed_during_prepare" end
                    if allowed ~= true then return gate_reason or "processing_unknown" end
                    self.state:leave(key)
                    return "different_stage"
                end
                local face_reload = (self.state.male_to_female or reload_source.gender == "female")
                    and self.state.appearance and self.state.appearance.needs_face_reload
                    and self.state.appearance:needs_face_reload(paused)
                -- Male and female armor can have identical numeric slot IDs.
                local unconverted = incoming_gender == "male" and paused.target_gender == "female"
                if not unconverted and not face_reload
                    and (stage == nil or paused.scene_stage == nil or stage == paused.scene_stage) then
                    return "native_pending_passthrough"
                end
            end
        end
        checkpoint = "identify"
        local owner, why = self.api:identify(control)
        if not owner then
            if why == "player_departing" then self.state:forget(key) end
            return why
        end
        if live then
            if owner.hunter_id ~= live.hunter_id or owner.control_key ~= live.control_key then
                return "live_owner_changed"
            end
            owner.assignment_id = owner.assignment_id or live.assignment_id
        end
        diagnostic_owner = owner
        local participates, disabled_reason = true, nil
        local selection = self.state.selection
        if selection.rule_scope then
            participates, disabled_reason = selection:admit(owner.hunter_id, owner.assignment_id)
            if not participates and not (paused and paused.hunter_id == owner.hunter_id and paused.applied)
                and not self.state.history[owner.hunter_id] then return disabled_reason end
        end
        self.state:observe_instance(owner)
        if kind ~= "request" and kind ~= "create" and kind ~= "reload" then error("invalid event kind") end
        local original = incoming
        checkpoint = "context_info"
        if kind == "create" then original = self.api:context_info(owner) end
        checkpoint = "processing_gate"
        local allowed, gate_reason = self.api:processing_gate(owner, control, original, kind)
        if generation ~= self.state.selection.generation then return "scene_changed_during_prepare" end
        if allowed ~= true then
            -- A separate fitting preview must not clear the real hunter's
            -- source/choice. Native tent visibility never pauses input mapping.
            return gate_reason or "processing_unknown"
        end
        if self.scene_guard then
            checkpoint = "scene_membership"
            local same_scene, stage
            same_scene, stage, scene_rule = self.api:scene_membership(owner, control)
            scene_stage = stage
            if generation ~= self.state.selection.generation then return "scene_changed_during_prepare" end
            if same_scene == false then
                self.state:suspend(owner, "different_stage", kind)
                self.state:leave(key)
                return "different_stage"
            end
            owner.scene_stage = stage
        end
        checkpoint = "resume_state"
        self.state:resume(owner)
        local current, source_reason
        checkpoint = "source"
        if reload_source then current = reload_source else current, source_reason = self.api:source(original) end
        if self.state.appearance and not reload_source then
            current, source_reason = self.state.appearance:source(key, current, original, self.state, kind, owner)
        end
        if generation ~= self.state.selection.generation then return "scene_changed_during_prepare" end
        if current and current.body_id and self.state.native_only
            and self.state.native_only[current.body_id:sub(1, 8)] then
            current, source_reason = nil, "full_body_armor_native_only"
        end
        if not current then
            if source_reason == "full_body_armor_native_only" then
                -- A special-set event supersedes ordinary pending work, even
                -- while replacement is disabled. Native input stays untouched.
                checkpoint = "special_native_only"
                self.state:forget(owner.control_key, true)
                self.state.history[owner.hunter_id] = nil
                checkpoint = "special_catalog"
                if self.state.selection.enabled and participates then self.ensure_catalog(owner) end
            end
            return source_reason
        end
        source_body_id = current.body_id
        checkpoint = "select_plan"
        local plan
        if not self.state.selection.enabled or not participates then
            if kind == "request" then
                self.state:request(owner, current)
                return disabled_reason or "disabled_native_packet"
            end
            plan = self.state:restore_plan(owner, current)
            frame.restoring = true
        else
            checkpoint = "catalog"
            if self.ensure_catalog(owner) ~= true then return "catalog_not_ready" end
            if generation ~= self.state.selection.generation then return "scene_changed_during_prepare" end
            checkpoint = "select_plan"
            if kind == "request" then plan, why = self.state:request(owner, current)
            elseif kind == "create" then
                plan, why = self.state:create(owner, current)
                frame.creation_receipt = self.state:creation_receipt(owner)
            else plan, why = self.state:reload(owner, current, live and not live.outfit) end
            if not plan and self.state.appearance
                and (current.gender == "male" and not self.state.male_to_female
                    or current.gender == "female" and self.state.appearance.has_owned_face
                        and self.state.appearance:has_owned_face(key, owner.hunter_id)) then
                -- Restore our appearance at the next native entry even when
                -- the now-excluded actor has no matching outfit.
                plan = self.state:restore_plan(owner, current)
                frame.restoring = plan ~= nil
            end
        end
        if not plan then return why or "no_plan" end
        if plan.record.source.gender ~= current.gender then return "source_gender_changed" end
        plan.live_face = live and live.face or nil
        target_body_id = plan.body_id
        -- A bounded scalar trail survives later recovery; it is not a render
        -- completion log and never retains a character or creation packet.
        self.transaction_cursor = self.transaction_cursor % 32 + 1
        frame.trace = {event_number=event_number, event=kind, thread_id=thread_id,
            generation=generation, control_key=key, hunter_id=owner.hunter_id, slot=owner.slot,
            source_body_id=source_body_id, target_body_id=target_body_id,
            source_gender=current.gender, target_gender=plan.target_gender, phase="clone"}
        self.transactions[self.transaction_cursor] = frame.trace
        checkpoint = "clone_with_slots"
        frame.replacement = self.api:clone_with_slots(original, plan.wanted)
        if self.state.appearance then
            checkpoint = "gender_appearance"
            frame.trace.phase = checkpoint
            appearance_plan = plan
            local converted, conversion_reason, failure = self.state.appearance:apply(owner, original, frame.replacement, plan, self.state, kind)
            if not converted then
                if self.state:is_current(plan) then plan.record.appearance_failure = failure end
                frame.trace.face_status = conversion_reason
                frame.replacement = nil
                -- An owned female packet can itself be the next native input.
                -- A pending source leaves that packet intact. Restore only if
                -- the selected pool has no eligible source.
                local restore = kind ~= "request" and unavailable_face[conversion_reason]
                    and self.state:restore_plan(owner, current)
                if not restore then return conversion_reason end
                checkpoint = "clone_with_slots"
                frame.replacement = self.api:clone_with_slots(original, restore.wanted)
                checkpoint, appearance_plan = "gender_appearance", restore
                local restored, restore_reason, restore_failure = self.state.appearance:apply(
                    owner, original, frame.replacement, restore, self.state, kind)
                if not restored then
                    if self.state:is_current(restore) then restore.record.appearance_failure = restore_failure end
                    frame.replacement = nil
                    return restore_reason
                end
                frame.restoring, plan = true, restore
                frame.trace.face_status, frame.trace.target_gender = conversion_reason, restore.target_gender
            end
        end
        -- Native calls above can re-enter lifecycle callbacks. Never return a
        -- prepared replacement belonging to a departed generation/occupant.
        checkpoint = "validate_plan"
        if not self.state:is_current(plan) then
            frame.replacement = nil
            return "superseded_before_native_submission"
        end
        checkpoint = "submission_current"
        frame.trace.phase = checkpoint
        local current_owner, owner_reason = self.api:submission_current(control, owner, original, kind)
        if not current_owner then
            frame.replacement = nil
            return owner_reason or "native_owner_changed"
        end
        if not self.state:is_current(plan) then
            frame.replacement = nil
            return "superseded_before_native_submission"
        end
        if plan.face_source_revision ~= nil and plan.face_source_revision ~= self.state.appearance.face_source_revision then
            frame.replacement = nil
            return "face_sources_changed_before_submission"
        end
        frame.identity = { hunter_id = owner.hunter_id, slot = owner.slot, control_key = owner.control_key }
        checkpoint = "swap_context"
        frame.trace.phase = checkpoint
        if kind == "create" then
            local context, swap_reason = self.api:swap_context(owner, frame.replacement, original, control)
            if not context then frame.replacement = nil; return swap_reason or "create_input_changed" end
            frame.context = context
        end
        frame.plan = plan
        checkpoint = "prepared"
        frame.trace.phase = "native_call"
        self.stats.prepared = self.stats.prepared + 1
        if kind == "reload" then self.stats.recovered_reloads = self.stats.recovered_reloads + 1 end
        return "prepared"
    end, capture_failure)
    -- Only preparation is control-wide. Original native calls on another
    -- thread may accept newer inputs while an older invocation returns.
    if frame.control_key and self.preparing[frame.control_key] == frame then self.preparing[frame.control_key] = nil end
    if not ok then
        if frame.trace then frame.trace.phase, frame.trace.outcome = checkpoint, "pre_error" end
        if frame.context then pcall(self.api.restore_context, self.api, frame.context) end
        if frame.busy_key and self.busy[frame.busy_key] == frame then self.busy[frame.busy_key] = nil end
        local captured = type(reason) == "table" and reason or capture_failure(reason)
        -- 私有外观副本尚未交给引擎。此处的失败不应停用其他角色的入口。
        if checkpoint == "gender_appearance" and appearance_plan and frame.replacement and not frame.context then
            local label = "native_appearance_prepare_failed"
            if self.state:is_current(appearance_plan) then
                appearance_plan.record.appearance_failure = {
                    step=checkpoint, reason=captured.message, traceback=captured.traceback}
            end
            frame.trace.face_status = label
            self.stats.ignored = self.stats.ignored + 1
            self.stats.skipped[label] = (self.stats.skipped[label] or 0) + 1
            return nil, label, captured.message
        end
        self:failed(kind .. "_pre", captured.message, {
            checkpoint=checkpoint, traceback=captured.traceback, event=kind,
            event_number=event_number, generation=generation, thread_id=thread_id,
            control_key=control_key, hunter_id=diagnostic_owner and diagnostic_owner.hunter_id,
            slot=diagnostic_owner and diagnostic_owner.slot, source_body_id=source_body_id,
            target_body_id=target_body_id, clone_returned=frame.replacement ~= nil,
            context_swap_returned=frame.context ~= nil,
        })
        return nil, "error"
    end
    if not frame.plan then
        if frame.trace then frame.trace.phase, frame.trace.outcome = checkpoint, reason end
        if frame.busy_key and self.busy[frame.busy_key] == frame then self.busy[frame.busy_key] = nil end
        self.stats.ignored = self.stats.ignored + 1
        local label = type(reason) == "string" and reason:sub(1, 80) or "unspecified"
        self.stats.skipped[label] = (self.stats.skipped[label] or 0) + 1
        if not frame.trace and control_key and (kind == "create" or kind == "reload")
            and label ~= "nested_same_control" then
            -- Keep early native pass-throughs separate so they do not evict
            -- submitted transactions. Ownership can still be unresolved.
            self.passthrough_cursor = self.passthrough_cursor % 32 + 1
            self.passthroughs[self.passthrough_cursor] = {event_number=event_number, event=kind,
                generation=generation, control_key=control_key, hunter_id=diagnostic_owner and diagnostic_owner.hunter_id,
                phase=checkpoint, outcome=label, scene_stage=scene_stage, scene_rule=scene_rule}
        end
        -- No clone is submitted on passthrough, but the original create
        -- still runs. Retain its scalar receipt until the existing post-Hook.
        if frame.creation_receipt then
            frame.replacement = nil
            return frame, reason
        end
        return nil, reason
    end
    return frame, reason
end

function HookDriver:after(frame, cancelled)
    if not frame then return end
    local ok, err = pcall(function()
        if cancelled then
            if frame.context then self.api:restore_context(frame.context) end
            return
        end
        if frame.creation_receipt then self.state:creation_returned(frame.creation_receipt) end
        if not frame.plan then return end
        -- Native LoadInfo retains the mapped clone asynchronously. Keep the local
        -- context consistent with it; only failed pre-Hooks roll back the swap.
        if frame.restoring then
            self.state:restored(frame.plan)
        else
            local accepted = self.state:completed(frame.plan)
            if accepted and self.state.appearance then
                frame.plan.record.appearance_failure = nil
                self.state.appearance:accepted(frame.plan)
            end
        end
    end)
    if frame.busy_key and self.busy[frame.busy_key] == frame then self.busy[frame.busy_key] = nil end
    if frame.trace and frame.plan then
        frame.trace.phase, frame.trace.outcome = "native_returned", cancelled and "cancelled" or (ok and "returned" or "post_error")
    end
    -- Do not leave strong references in reusable Hook storage.
    frame.context, frame.replacement, frame.plan, frame.identity, frame.busy_key, frame.trace, frame.control_key = nil, nil, nil, nil, nil, nil, nil
    frame.creation_receipt = nil
    if not ok then self:failed(frame.kind .. "_post", err) end
end

function HookDriver:lifecycle(kind, control)
    local ok, err = pcall(function()
        local key = tostring(control:get_address())
        if kind == "unbind" then self.state:unbind(key) else self.state:forget(key) end
    end)
    if not ok then self:failed("lifecycle", err) end
end

function HookDriver:submit_live(control, ticket, thread_id, request, is_current)
    local frame, reason, detail = self:before("reload", control, ticket.original, thread_id, request)
    if not frame or not frame.plan then return nil, reason, detail end
    -- The prepared frame already owns the matching control/thread. A nested
    -- native request on this control must consume the submitted input as-is.
    local called, receipt, native_reason = pcall(self.api.request_reload, self.api, control, ticket, frame.replacement,
        function()
            return is_current() and self.state:is_current(frame.plan)
                and (frame.plan.face_source_revision == nil
                    or frame.plan.face_source_revision == self.state.appearance.face_source_revision)
        end)
    if called and receipt then
        receipt.face_source = (frame.restoring or frame.plan.restore_female_face) and "original"
            or frame.plan.face_source_revision and frame.plan.record.template_kind or nil
    end
    self:after(frame, not called or not receipt)
    if not called then return nil, "native_reload_failed", tostring(receipt):sub(1, 256) end
    return receipt, native_reason
end

function HookDriver:with_bypass(control, thread_id, operation)
    local control_key = tostring(control:get_address())
    local key = tostring(thread_id) .. ":" .. control_key
    if self.busy[key] or self.preparing[control_key] then return false end
    self.busy[key] = true
    local ok, err = pcall(operation)
    self.busy[key] = nil
    if not ok then error(err) end
    return true
end

return HookDriver
