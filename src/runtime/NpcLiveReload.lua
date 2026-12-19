local Identity = require("WildsMakeoverProject.NpcIdentity")
local Changes = require("WildsMakeoverProject.NpcReloadChanges")
local Reload = {}
Reload.__index = Reload

function Reload.new(options)
    return setmetatable({driver=options.driver, reader=options.reader, now=options.now,
        ready=options.ready, complete=assert(options.complete,"NPC backend completion required"), cancel=options.cancel,
        variant_outfits=options.variant_outfits, wake=options.wake, overrides={}, jobs={}, rows={}, observed={},
        variant_jobs={}, variant_rows={}, variant_inputs={}, revision=0, variant_revision=0}, Reload)
end

local function same_input(left, right)
    return left and right and left.owner == right.owner and left.actor == right.actor
        and left.input == right.input and left.outfit == right.outfit
end

local function cancel_backend(self, id, job)
    if not job or not job.backend_started then return end
    job.backend_started = nil
    if self.cancel then
        local backend_id = job.token.variant_only and id or Identity.rule_id(id)
        pcall(self.cancel, backend_id, job.token, job.revision)
    end
end

local function complete(self, id, job)
    local variant = job.token.variant_only
    local backend_id = variant and id or Identity.rule_id(id)
    local status, detail = self.complete(backend_id, job.token, job.revision, job.backend_started == true)
    if status == "pending" then job.backend_started = true end
    -- If acceptance re-entered save or scene handling, the ticket can have
    -- arrived after the old job was removed. Cancel that exact receipt too.
    if (variant and self.variant_jobs or self.jobs)[id] ~= job then
        cancel_backend(self, id, job)
        return
    end
    return status, detail
end

function Reload:has_variants()
    local outfits = self.variant_outfits and self.variant_outfits()
    return outfits and next(outfits) ~= nil
end

function Reload:queue_variant(id, outfits, loading)
    local previous = self.variant_jobs[id]
    local bodies = {}
    for body in pairs(previous and previous.outfits or {}) do bodies[body] = true end
    for body in pairs(outfits) do bodies[body] = true end
    self.variant_revision = self.variant_revision + 1
    self.variant_jobs[id] = {outfits=bodies, revision=self.variant_revision, due=0,
        loading=loading or previous and previous.loading}
    self.variant_rows[id] = {status="queued", revision=self.variant_revision}
    cancel_backend(self, id, previous)
    if self.wake then self.wake() end
end

function Reload:observe_variant(info, input, body)
    if not self.variant_outfits or not info.context or not info.input_event or info.accept_field ~= "_VisualSetting"
        or not info.npc_id or not info.actor_key or not input then return end
    local id = info.npc_id
    local choices = self.variant_outfits(Identity.rule_id(id))
    if not choices or (body and not choices[body]) then return end
    local token = {owner=info.key, actor=info.actor_key, input=input, outfit=body}
    if not same_input(self.variant_inputs[id],token) then
        self.variant_inputs[id] = token
        self:queue_variant(id,body and {[body]=true} or choices,true)
    end
end

function Reload:observe(entry)
    local info = entry and entry.info
    local job = info and self.jobs[info.npc_id]
    local prepared = job and job.prepared and (entry.static_input or job.prepared.live)
        and job.prepared.owner == info.key and job.prepared.actor == info.actor_key
    if not info or not info.context or not info.input_event or info.accept_field ~= "_VisualSetting"
        or info.generation ~= self.driver.generation or entry.disposed
        or type(info.npc_id) ~= "string" or type(info.key) ~= "string"
        or type(info.actor_key) ~= "string" or type(entry.root_key) ~= "string"
        or type(entry.outfit) ~= "string" then return false end
    local id = prepared and info.npc_id or Identity.rule_id(info.npc_id)
    local token = {owner=info.key, actor=info.actor_key, input=entry.root_key, outfit=entry.outfit}
    self:observe_variant(info, entry.root_key, entry.outfit)
    if not prepared and (entry.hide_native_face == true or entry.hide_native_hair == true) then return false end
    if self.driver.explicit_reload then
        self.observed[id] = token
        return false
    end
    for _, member in ipairs(Identity.members(id)) do
        local job = self.jobs[member]
        if job and not job.observed and (not prepared or member ~= id) then return false end
    end
    if same_input(self.observed[id], token) then return false end
    self.observed[id] = token
    self.revision = self.revision + 1
    local previous = self.jobs[id]
    self.jobs[id] = {token=token, observed=true, revision=self.revision, due=0}
    self.rows[id] = {status="accepted", revision=self.revision}
    cancel_backend(self, id, previous)
    if self.wake then self.wake() end
    return true
end

function Reload:queue_publication(ids)
    if self.publication_queued or not ids or not next(ids) then return end
    self.publication_queued = true
    local revision = self.revision + 1
    local queued = false
    for id in pairs(ids) do
        if not self:owns(id) and not self.jobs[id] then
            self.jobs[id] = {prepared={late_publication=true}, revision=revision, due=0}
            self.rows[id] = {status="queued", reason="static_publication_revisit", revision=revision}
            queued = true
        end
    end
    if queued then
        self.revision = revision
        if self.wake then self.wake() end
    end
end

function Reload:queue_prepared(info, input, live, reason)
    local id = info.npc_id
    if not info.context or not info.actor_key or not input or self.jobs[id] or self:owns(id) ~= (live == true) then return end
    self.revision = self.revision + 1
    local rule = live and self.overrides[Identity.rule_id(id)]
    self.jobs[id] = {prepared={owner=info.key, actor=info.actor_key, input=input, live=live}, face=rule and rule.face,
        revision=self.revision, due=0}
    self.rows[id] = {status="queued", reason=reason or "static_userdata_pending", revision=self.revision}
    if self.wake then self.wake() end
end

function Reload:retire(entry)
    local info = entry and entry.info
    if not info or not info.npc_id then return end
    local actual, id = info.npc_id, Identity.rule_id(info.npc_id)
    local token = {owner=info.key, actor=info.actor_key, input=entry.root_key, outfit=entry.outfit}
    if same_input(self.observed[id], token) then self.observed[id] = nil end
    if same_input(self.variant_inputs[actual], token) then self.variant_inputs[actual] = nil end
    local function retire_job(queue, rows, key)
        local job = queue[key]
        if job and same_input(job.token, token) then
            queue[key] = nil
            rows[key] = {status="superseded", reason="native_input_retired", revision=job.revision}
            cancel_backend(self, key, job)
        end
    end
    retire_job(self.jobs, self.rows, actual)
    if id ~= actual then retire_job(self.jobs, self.rows, id) end
    retire_job(self.variant_jobs, self.variant_rows, actual)
end

function Reload:owns(id)
    return self.overrides[Identity.rule_id(id)] ~= nil
end

function Reload:outfit_changed(id)
    local value = self.overrides[Identity.rule_id(id)]
    return value and value.outfit == true
end

function Reload:configure(change)
    for id, outfits in pairs(change.variants or {}) do
        for _, member in ipairs(Identity.members(id)) do self:queue_variant(member,outfits) end
    end
    if not change.outfits and not change.faces then return change.variants ~= nil end
    self.revision = self.revision + 1
    local targets = {}
    for _, id in ipairs(self.reader.ordered_ids) do
        local outfit, face = Changes.affected(change.outfits,id), Changes.affected(change.faces,id)
        if outfit or face then
            local canonical = Identity.rule_id(id)
            local state = self.overrides[canonical] or {}
            self.overrides[canonical] = state
            state.outfit = state.outfit or outfit
            state.face = state.face or face
            if outfit then targets[canonical] = true end
            local previous = self.jobs[id]
            self.jobs[id] = {revision=self.revision, due=0,
                face=face or previous and previous.face}
            self.rows[id] = {status="queued", revision=self.revision}
            cancel_backend(self, id, previous)
        end
    end
    if next(targets) then self.driver.service.policy:invalidate_npcs(targets) end
    if self.wake then self.wake() end
    return true
end

function Reload:scene()
    -- Overrides survive a scene transition; native inputs must keep using the
    -- edited rules. Only requests for the departing instances are cancelled.
    local jobs, variant_jobs = self.jobs, self.variant_jobs
    for id, job in pairs(jobs) do
        self.rows[id] = {status="scene_changed", revision=job.revision}
    end
    for id, job in pairs(variant_jobs) do
        self.variant_rows[id] = {status="scene_changed", revision=job.revision}
    end
    self.jobs, self.observed, self.rebuilding = {}, {}, nil
    self.variant_jobs, self.variant_inputs = {}, {}
    for id, job in pairs(jobs) do cancel_backend(self, id, job) end
    for id, job in pairs(variant_jobs) do cancel_backend(self, id, job) end
end

-- 等待场景和前一名角色装配的时间不占用本次重试预算。
-- 第一次能查询游戏时才开始计时，之后的忙碌、缺少部件和等待后端都共用同一期限。
local function begin_attempt(self, queue, id, job, now, timeout)
    if job.deadline and now >= job.deadline then return false, "deferred", job.reason or timeout end
    local ready, reason = self.ready()
    -- 查询就绪状态本身也可能触发新配置或离场。
    if queue[id] ~= job then return false end
    if not ready then
        if reason == "driver_faulted" then return false, "deferred", reason end
        job.reason, job.due = "scene_loading", now + 0.1
        return false
    end
    job.deadline = job.deadline or now + 15
    return true
end

local function step(self, id, job)
    local now = self.now()
    if now < job.due then return end
    local run, outcome, message = begin_attempt(self, self.jobs, id, job, now, "reload_timed_out")
    if not run then return outcome, message end
    local ok, token, reason
    if job.token then
        ok, reason = self.driver.native:reload_status(id,job.token)
        if self.jobs[id] ~= job then return end
        if ok then
            job.model_ready = true
            if job.token.unchanged and not job.token.needs_restore then return "applied","native_unmodified" end
            local status, detail = complete(self, id, job)
            if self.jobs[id] ~= job then return end
            if status == "ready" then return "applied" end
            if status == "deferred" then
                job.backend_started = nil
                return "deferred",detail
            end
            if status == "failed" then return "failed",detail end
            if status ~= "pending" and status ~= "retry" then return "failed","invalid_backend_completion" end
            job.reason,job.due=detail,now+0.1
            self.rows[id] = {status="finishing", reason=detail, revision=job.revision, model_ready=true}
            return
        end
    else
        ok, token, reason = self.driver:reload(id, job.prepared, function() return self.jobs[id] == job end, job.face)
        if self.jobs[id] ~= job then return end
        if ok then
            job.token,job.due=token,now+0.05
            if not token.unchanged and not token.passive then self.rebuilding = {id=id, job=job} end
            self.rows[id] = {status="accepted", revision=job.revision}
            return
        end
    end
    job.reason,job.due=reason,now+0.1
    if reason == "npc_not_loaded" then
        if job.prepared and not job.prepared.late_publication then job.reason = "static_owner_pending"; return end
        return "not_loaded"
    end
    if reason == "static_revisit_not_current" then return "skipped", reason end
    if reason == "reload_owner_changed" then return "deferred",reason end
    if reason and not reason:find("pending",1,true) and reason ~= "npc_busy" then return "failed",reason end
end

local function retry_variant(self, id, job)
    cancel_backend(self, id, job)
    self.variant_revision = self.variant_revision + 1
    job.revision, job.token = self.variant_revision, nil
end

local function step_variant(self, id, job)
    local now = self.now()
    local run, outcome, message = begin_attempt(self, self.variant_jobs, id, job, now, "avm_refresh_timed_out")
    if not run then return outcome, message end
    if not job.token then
        local ok, token, reason = self.driver.native:variant_target(id,job.outfits)
        if not ok then
            if reason == "npc_not_loaded" and not job.loading then return "not_loaded" end
            if reason == "variant_outfit_not_worn" then return "not_worn" end
            job.reason, job.due = reason, now+0.1
            return
        end
        if self.variant_jobs[id] ~= job then return end
        job.token = token
    end
    local ok, reason = self.driver.native:reload_status(id,job.token)
    if self.variant_jobs[id] ~= job then return end
    if not ok then
        if reason == "npc_not_loaded" and not job.loading then return "not_loaded" end
        if reason == "reload_owner_changed" then retry_variant(self, id, job) end
        job.reason, job.due = reason, now+0.1
        return
    end
    if self.variant_jobs[id] ~= job then return end
    local status, detail = complete(self, id, job)
    if self.variant_jobs[id] ~= job then return end
    if status == "ready" then return "applied" end
    if detail == "request_superseded" or detail == "npc_owner_or_input_changed" or detail == "scene_changed" then
        retry_variant(self, id, job)
    elseif status == "failed" then return "failed", detail end
    job.reason, job.due = detail, now+0.1
    self.variant_rows[id] = {status="finishing", revision=job.revision, reason=detail, outfit=job.token and job.token.outfit}
end

local function advance(self, id, job)
    local called, status, reason = pcall(step,self,id,job)
    if not called then status,reason="failed",tostring(status) end
    -- A newer menu commit can supersede a request inside an SDK call.
    local current = self.jobs[id] == job
    if current and status then
        self.rows[id] = {status=status, reason=reason, revision=job.revision, model_ready=job.model_ready,
            unchanged=job.token and job.token.unchanged or nil}
        self.jobs[id] = nil
        if status ~= "applied" then cancel_backend(self, id, job) end
    end
    return current, status
end

function Reload:work()
    local now, checked = self.now(), 0
    local rebuilding = self.rebuilding
    if rebuilding then
        local id, job = rebuilding.id, rebuilding.job
        if self.jobs[id] == job and now >= job.due and not advance(self, id, job) then
            return next(self.jobs) ~= nil or next(self.variant_jobs) ~= nil
        end
        if self.rebuilding == rebuilding and (self.jobs[id] ~= job or job.model_ready) then
            self.rebuilding = nil
        end
    end
    for id, job in pairs(self.jobs) do
        if now >= job.due and (not rebuilding or rebuilding.job ~= job)
            and (job.token or not self.rebuilding) then
            local current, status = advance(self, id, job)
            checked = checked + 1
            -- Skip unloaded targets without waiting another frame. Wait for
            -- the accepted native model before submitting another rebuild.
            if not current or checked >= 8 or not (status == "not_loaded" or status == "skipped"
                or job.token and job.token.unchanged and not job.token.needs_restore) then break end
        end
    end
    for id, job in pairs(self.variant_jobs) do
        local rebuilding
        for _, member in ipairs(Identity.members(id)) do rebuilding = rebuilding or self.jobs[member] end
        if now >= job.due and not rebuilding then
            local called, status, reason = pcall(step_variant,self,id,job)
            if not called then status,reason="failed",tostring(status) end
            if self.variant_jobs[id] == job and status then
                self.variant_rows[id] = {status=status, revision=job.revision, reason=reason, outfit=job.token and job.token.outfit}
                self.variant_jobs[id] = nil
                if status ~= "applied" then cancel_backend(self, id, job) end
            end
            break
        end
    end
    return next(self.jobs) ~= nil or next(self.variant_jobs) ~= nil
end

function Reload:report()
    return {revision=self.revision, pending=next(self.jobs)~=nil or next(self.variant_jobs)~=nil, instances=self.rows,
        variants=self.variant_rows,
        static_overrides=self.driver.assembly and self.driver.assembly.mode=="static" and self.overrides or nil}
end

return Reload
