local Policy = {}
Policy.__index = Policy
local REFRESH = 0.25

function Policy.new(options)
    assert(type(options.classify) == "function" and type(options.position) == "function"
        and type(options.origin) == "function", "NPC expression adapters required")
    local self = setmetatable({ options = options, now = options.now or os.clock,
        records = setmetatable({}, { __mode = "k" }), revision = 0,
        stats = { classifications = 0, origin_reads = 0, position_reads = 0, failures = 0, parked_position_waits = 0 } }, Policy)
    self:configure(options.settings or {}, true)
    return self
end

function Policy:configure(settings, enabled)
    self.distance = settings.npc_expression_distance or 20
    self.distance_squared = self.distance^2
    self.priority_enabled = settings.npc_expression_priority ~= false
    self.identify_npc = self.priority_enabled and self.options.priority_lookup ~= nil
    self.disable_sks = settings.disable_npc_sks == true
    self.screen_optimization = settings.npc_expression_view_optimization == true
    self.quest_optimization = settings.npc_quest_expression_optimization == true
    self.enabled = enabled ~= false
    self:scene()
    return true
end

function Policy:scene(keep_view)
    self.revision = self.revision + 1
    self.records = setmetatable({}, { __mode = "k" })
    self.origin_at, self.origin_x, self.origin_y, self.origin_z = nil, nil, nil, nil
    if self.options.view and not keep_view then self.options.view:reset() end
end

function Policy:_context()
    if not self.options.context then return "gameplay" end
    local ok, mode, generation, world = pcall(self.options.context)
    if not ok then mode, generation, world = "unknown", nil, nil end
    world = world or generation
    if self.context_mode ~= mode or self.context_generation ~= generation or self.context_world ~= world then
        local streaming = mode == "gameplay" and self.context_mode == mode and self.context_world == world
        self.context_mode, self.context_generation, self.context_world = mode, generation, world
        self:scene(streaming)
    end
    return mode
end

function Policy:game_context(stable, kind)
    if self.options.set_context then
        self.options.set_context(stable == true and "gameplay"
            or (kind == "playing" or kind == "load") and "cinematic" or "unknown")
    end
end

local function coordinate(x, y, z)
    return type(x) == "number" and x == x and x > -math.huge and x < math.huge
        and type(y) == "number" and y == y and y > -math.huge and y < math.huge
        and type(z) == "number" and z == z and z > -math.huge and z < math.huge
end

function Policy:_actor_record(subject, now)
    -- SKS can rebuild the rig table while keeping the same live face component.
    local actor = self.options.actor_subject and self.options.actor_subject(subject) or subject
    local record = self.records[actor]
    local identity_pending = record and record.kind == "npc" and self.identify_npc and record.npc_id == nil
    if not record or ((record.kind == nil or identity_pending) and now >= record.classified_at + REFRESH) then
        self.stats.classifications = self.stats.classifications + 1
        local ok, kind, root, id = pcall(self.options.classify, actor, self.identify_npc)
        record = { kind = ok and kind or nil, npc_root = ok and root or nil,
            npc_id = ok and id or nil, classified_at = now }
        if self.identify_npc and record.npc_id ~= nil then
            record.quest_priority, record.field_priority, record.support = self.options.priority_lookup(record.npc_id)
        end
        self.records[actor] = record
        if not ok then self.stats.failures = self.stats.failures + 1 end
    end
    return record, actor
end

function Policy:_quest_state(now)
    local reader = self.options.quest_state
    if reader then return reader(now) end
end

function Policy:quest_optimization_active(now)
    return self.enabled and self.quest_optimization and self:_context() == "gameplay"
        and self:_quest_state(now or self.now()) == true
end

function Policy:_quest_priority(record, now)
    if not record.support then return record.quest_priority end
    if self.options.quest_member then return self.options.quest_member(record.npc_root, record.npc_id, now) end
end

function Policy:_quest_paused(record, now)
    return self.quest_optimization and self:_quest_state(now) == true
        and (not self.priority_enabled or self:_quest_priority(record, now) == false)
end

function Policy:_is_priority(record, now)
    if not self.identify_npc then return false end
    local quest, field = record.quest_priority, record.field_priority
    if not record.support and quest == field then return quest == true end
    local playing = self:_quest_state(now)
    if playing == true then return self:_quest_priority(record, now) end
    if playing == false then return field end
    -- Preserve either table's priorities while the task state is unavailable.
    return quest or field
end

-- A retained BoneSystem fallback must stay silent while this subject has SKS priority.
function Policy:is_priority_npc(subject)
    if not self.enabled or not self.identify_npc or subject == nil or self:_context() ~= "gameplay" then
        return false
    end
    local now = self.now()
    local record = self:_actor_record(subject, now)
    return record.kind == "npc" and self:_is_priority(record, now) == true
end

function Policy:_allow(subject, sks, parked, skip_distance, phase)
    if not self.enabled or subject == nil then return nil end
    local now, recital
    if self.options.recital_target then
        now = self.now()
        recital = self.options.recital_target(now)
    end
    if not recital and self.distance == 0 and (sks and not self.disable_sks or not sks and not self.quest_optimization) then
        return true
    end
    local mode = self:_context()
    if not recital and mode == "cinematic" then return true end
    if not recital and mode ~= "gameplay" then return nil end
    -- 只有 SKS 筛选候选脸时仅关心明确拒绝。允许普通 NPC 且未隔离演出时，
    -- 这个阶段任一身份都可继续。实际登记、表情和权重批次仍按当前对象判断。
    if phase == "scan_face" and sks and skip_distance and not recital and not self.disable_sks then return true end
    now = now or self.now()
    local record = self:_actor_record(subject, now)
    if record.kind == "player" then return true end
    -- A live recital isolates the singer before distance and visibility decisions.
    if recital and record.npc_root then
        return record.npc_root == recital
            and (not sks or not self.disable_sks or self:_is_priority(record, now) == true)
    end
    if record.kind == "cinematic" then return true end
    if record.kind ~= "npc" then return nil end
    if self:_is_priority(record, now) then return true end
    if sks and self.disable_sks then return false end
    if not sks and self:_quest_paused(record, now) then return false end
    if skip_distance then return true end
    local allowed = self:_allow_distance(record, subject, now)
    -- Only a proven NPC coordinate miss may delay a parked admission. Other
    -- callers keep the fail-open result for incomplete or exceptional reads.
    if parked and allowed == nil and record.position_missing and self.origin_x
        and record.npc_root and (not self.priority_enabled or (record.npc_id ~= nil
            and record.support == false and record.quest_priority == false and record.field_priority == false)) then
        self.stats.parked_position_waits = self.stats.parked_position_waits + 1
        return false
    end
    return allowed
end

function Policy:_allow_distance(record, subject, now)
    if self.distance == 0 or self.distance_squared == math.huge then return true end
    if record.at and now - record.at >= 0 and now - record.at < REFRESH then return record.allowed end
    record.at, record.allowed, record.position_missing = now, nil, nil
    if not self.origin_at or now - self.origin_at < 0 or now - self.origin_at >= REFRESH then
        self.origin_at = now
        self.stats.origin_reads = self.stats.origin_reads + 1
        local ok, x, y, z = pcall(self.options.origin)
        self.origin_x, self.origin_y, self.origin_z = nil, nil, nil
        if ok and coordinate(x, y, z) then self.origin_x, self.origin_y, self.origin_z = x, y, z end
    end
    if not self.origin_x then return nil end
    self.stats.position_reads = self.stats.position_reads + 1
    local ok, x, y, z = pcall(self.options.position, subject)
    if not ok or not coordinate(x, y, z) then
        record.position_missing = true
        self.stats.failures = self.stats.failures + 1
        return nil
    end
    record.allowed = (x - self.origin_x)^2 + (y - self.origin_y)^2 + (z - self.origin_z)^2 <= self.distance_squared
    return record.allowed
end

function Policy:allow_sks(subject) return self:_allow(subject, true) end

function Policy:allow_parked_sks(subject) return self:_allow(subject, true, true) end

-- Admission continues to prepare the rig and its initial body form.
-- Only the companion's ongoing expressions pause. The optional native
-- query belongs to SKS and is evaluated after role, task and distance.
function Policy:allow_dynamic_sks(subject, screen_enabled, native_hidden)
    local view = screen_enabled ~= false and self.screen_optimization and self.options.view
    if not self.enabled or subject == nil or not (self.quest_optimization or view or native_hidden) then
        return true
    end
    local now = self.now()
    if self.options.recital_target and self.options.recital_target(now) then return true end
    if self:_context() ~= "gameplay" then return true end
    local record, actor = self:_actor_record(subject, now)
    if record.kind ~= "npc" or not record.npc_root then return true end
    local priority = self:_is_priority(record, now)
    if not priority and (self.disable_sks or self:_quest_paused(record, now)) then return false end
    if not (view or native_hidden) then return true end
    if not priority and self:_allow_distance(record, actor, now) == false then return false end
    if native_hidden and native_hidden(subject) == true then return false, "native_hidden" end
    if view and (not priority or self:_quest_state(now) ~= true) then
        return view:allow(actor, record.npc_root, now)
    end
    return true
end

-- SKS keeps admitted rigs registered across a soft pause. The initial
-- admission still honors the explicit no-SKS rule for ordinary NPCs.
function Policy:allow_native_sks_admission(subject, phase)
    return self:_allow(subject, true, false, true, phase)
end

-- 仅供 SKS 同一次原生批写判断。沿用本次准入查过的角色，不再次分类或持有实例。
local standard_admission, standard_allow = Policy.allow_native_sks_admission, Policy._allow
function Policy:cached_sks_player(subject)
    if not self.enabled or self.context_mode ~= "gameplay" or self._allow ~= standard_allow
        or self.allow_native_sks_admission ~= standard_admission then return false end
    local record = subject.face and self.records[subject.face]
    return record ~= nil and record.kind == "player"
end

-- 同一批次入口和提交仍重新核对。与联机猎人画外处理分开，不能借此暂停 NPC。
function Policy:cached_sks_weight_owner(subject)
    if not self.enabled or self.context_mode ~= "gameplay" or self._allow ~= standard_allow
        or self.allow_native_sks_admission ~= standard_admission then return false end
    local record = subject.face and self.records[subject.face]
    if not record then return false end
    if record.kind == "player" then return true end
    if record.kind ~= "npc" or not record.npc_root or self.disable_sks then return false end
    return not (self.options.recital_target and self.options.recital_target(self.now()))
end

-- nil leaves the rig to SKS (player, unknown owner, previews and cutscenes).
-- A soft pause keeps existing expression weights. Stop also suppresses the
-- first automatic frame and is independent of the distance/view settings.
function Policy:native_sks_mode(subject, screen_enabled)
    if not self.enabled or subject == nil then return nil end
    local now = self.now()
    local recital = self.options.recital_target and self.options.recital_target(now)
    if not recital and self:_context() ~= "gameplay" then return nil end
    local record, actor = self:_actor_record(subject, now)
    if record.kind ~= "npc" or not record.npc_root then return nil end
    local priority = self:_is_priority(record, now) == true
    if recital then
        -- 仅当原生观看事件指向当前根对象时传递演出状态，普通优先角色仍受 SKS 自己的距离限制。
        return record.npc_root == recital and (priority or not self.disable_sks) and "cinematic" or "stop"
    end
    if not priority and (self.disable_sks or self:_quest_paused(record, now)) then return "stop" end
    if not priority and self:_allow_distance(record, actor, now) == false then return "pause" end
    local view = screen_enabled and self.screen_optimization and self.options.view
    if view and (not priority or self:_quest_state(now) ~= true)
        and view:allow(actor, record.npc_root, now) == false then return "pause" end
    return "run"
end

function Policy:allow_expression(subject) return self:_allow(subject, false) end
function Policy:denial_epoch()
    if self:_context() ~= "gameplay" then return nil end
    -- The companion may cache a denial only when the switch applies to all NPCs.
    return self.enabled and self.disable_sks and not self.identify_npc and self.revision or nil
end
function Policy:close() self.enabled = false; self:scene(); return true end
function Policy:snapshot()
    local result = { enabled = self.enabled, npc_expression_distance = self.distance,
        disable_npc_sks = self.disable_sks, refresh_seconds = REFRESH,
        quest_optimization = self.quest_optimization, npc_expression_priority = self.priority_enabled }
    if self.quest_optimization then result.quest_optimization_active = self:quest_optimization_active() end
    for key, value in pairs(self.stats) do result[key] = value end
    if self.options.view then
        result.screen = self.options.view:snapshot()
        result.screen.enabled = self.screen_optimization
    end
    if self.options.context_status then
        local ok, context = pcall(self.options.context_status)
        if ok then result.context = context end
    end
    return result
end

return Policy
