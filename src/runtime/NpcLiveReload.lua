local Identity = require("WildsMakeoverProject.NpcIdentity")
local Changes = require("WildsMakeoverProject.NpcReloadChanges")
local Reload = {}
Reload.__index = Reload

function Reload.new(options)
    return setmetatable({driver=options.driver, reader=options.reader, now=options.now,
        ready=options.ready, complete=assert(options.complete,"NPC backend completion required"),
        wake=options.wake, overrides={}, jobs={}, rows={}, observed={}, revision=0}, Reload)
end

local function same_input(left, right)
    return left and right and left.owner == right.owner and left.actor == right.actor
        and left.input == right.input and left.outfit == right.outfit
end

function Reload:observe(entry)
    local info = entry and entry.info
    local job = info and self.jobs[info.npc_id]
    local prepared = job and entry.static_input and job.prepared
        and job.prepared.owner == info.key and job.prepared.actor == info.actor_key
    if not info or not info.context or not info.input_event or info.accept_field ~= "_VisualSetting"
        or info.generation ~= self.driver.generation or entry.disposed
        or not prepared and (entry.hide_native_face == true or entry.hide_native_hair == true)
        or type(info.npc_id) ~= "string" or type(info.key) ~= "string"
        or type(info.actor_key) ~= "string" or type(entry.root_key) ~= "string"
        or type(entry.outfit) ~= "string" then return false end
    local id = prepared and info.npc_id or Identity.rule_id(info.npc_id)
    local token = {owner=info.key, actor=info.actor_key, input=entry.root_key, outfit=entry.outfit}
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
    self.jobs[id] = {token=token, observed=true, revision=self.revision, due=0, deadline=self.now()+15}
    self.rows[id] = {status="accepted", revision=self.revision}
    if self.wake then self.wake() end
    return true
end

function Reload:queue_prepared(info, input)
    local id = info.npc_id
    if not info.context or not info.actor_key or not input or self:owns(id) or self.jobs[id] then return end
    self.revision = self.revision + 1
    self.jobs[id] = {prepared={owner=info.key, actor=info.actor_key, input=input},
        revision=self.revision, due=0, deadline=self.now()+15}
    self.rows[id] = {status="queued", reason="static_userdata_pending", revision=self.revision}
    if self.wake then self.wake() end
end

function Reload:retire(entry)
    local info = entry and entry.info
    local id = info and Identity.rule_id(info.npc_id)
    local token = info and {owner=info.key, actor=info.actor_key, input=entry.root_key, outfit=entry.outfit}
    if same_input(self.observed[id], token) then self.observed[id] = nil end
    local job = id and self.jobs[id]
    if job and job.observed and same_input(job.token, token) then
        self.jobs[id] = nil
        self.rows[id] = {status="superseded", reason="native_input_retired", revision=job.revision}
    end
end

function Reload:owns(id)
    return self.overrides[Identity.rule_id(id)] ~= nil
end

function Reload:outfit_changed(id)
    local value = self.overrides[Identity.rule_id(id)]
    return value and value.outfit == true
end

function Reload:configure(change)
    if not change.outfits and not change.faces then return false end
    self.revision = self.revision + 1
    local targets = {}
    for _, id in ipairs(self.reader.ordered_ids) do
        if Changes.affected(change.outfits,id) or Changes.affected(change.faces,id) then
            local canonical = Identity.rule_id(id)
            local state = self.overrides[canonical] or {}
            self.overrides[canonical] = state
            state.outfit = state.outfit or Changes.affected(change.outfits,id)
            state.face = state.face or Changes.affected(change.faces,id)
            if Changes.affected(change.outfits,id) then targets[canonical] = true end
            self.jobs[id] = {revision=self.revision, due=0, deadline=self.now()+15}
            self.rows[id] = {status="queued", revision=self.revision}
        end
    end
    if next(targets) then self.driver.service.policy:invalidate_npcs(targets) end
    if self.wake then self.wake() end
    return true
end

function Reload:scene()
    -- Overrides survive a scene transition; native inputs must keep using the
    -- edited rules. Only requests for the departing instances are cancelled.
    for id, job in pairs(self.jobs) do
        self.rows[id] = {status="scene_changed", revision=job.revision}
    end
    self.jobs, self.observed = {}, {}
end

local function step(self, id, job)
    local now = self.now()
    if now < job.due then return end
    if now >= job.deadline then return "deferred", job.reason or "reload_timed_out" end
    local ready = self.ready()
    if self.jobs[id] ~= job then return end
    if not ready then job.reason,job.due="scene_loading",now+0.1; return end
    local ok, token, reason
    if job.token then
        ok, reason = self.driver.native:reload_status(id,job.token)
        if self.jobs[id] ~= job then return end
        if ok then
            job.model_ready = true
            if job.token.unchanged and not job.token.needs_restore then return "applied","native_unmodified" end
            local status, detail = self.complete(Identity.rule_id(id),job.token,job.revision,job.backend_started == true)
            if self.jobs[id] ~= job then return end
            if status == "ready" then return "applied" end
            if status == "failed" then return "failed",detail end
            if status ~= "pending" and status ~= "retry" then return "failed","invalid_backend_completion" end
            if status == "pending" then job.backend_started = true end
            job.reason,job.due=detail,now+0.1
            self.rows[id] = {status="finishing", reason=detail, revision=job.revision, model_ready=true}
            return
        end
    else
        ok, token, reason = self.driver:reload(id, job.prepared)
        if self.jobs[id] ~= job then return end
        if ok then
            job.token,job.due=token,now+0.05
            self.rows[id] = {status="accepted", revision=job.revision}
            return
        end
    end
    job.reason,job.due=reason,now+0.1
    if reason == "npc_not_loaded" then
        if job.prepared then job.reason = "static_owner_pending"; return end
        return "not_loaded"
    end
    if reason == "reload_owner_changed" then return "deferred",reason end
    if reason and not reason:find("pending",1,true) and reason ~= "npc_busy" then return "failed",reason end
end

function Reload:work()
    local now, checked = self.now(), 0
    for id, job in pairs(self.jobs) do
        if now >= job.due then
            local called, status, reason = pcall(step,self,id,job)
            if not called then status,reason="failed",tostring(status) end
            -- A newer menu commit can supersede a request inside an SDK call.
            local current = self.jobs[id] == job
            if current and status then
                self.rows[id] = {status=status, reason=reason, revision=job.revision, model_ready=job.model_ready,
                    unchanged=job.token and job.token.unchanged or nil}
                self.jobs[id] = nil
            end
            checked = checked + 1
            -- Empty scene entries and verified native inputs should not put a
            -- visible NPC behind hundreds of frames. Submit one real rebuild.
            if not current or checked >= 8 or not (status == "not_loaded"
                or job.token and job.token.unchanged and not job.token.needs_restore) then break end
        end
    end
    return next(self.jobs) ~= nil
end

function Reload:report()
    return {revision=self.revision, pending=next(self.jobs)~=nil, instances=self.rows,
        static_overrides=self.driver.assembly and self.driver.assembly.mode=="static" and self.overrides or nil}
end

return Reload
