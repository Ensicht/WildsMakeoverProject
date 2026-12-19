-- 在原生场景加载中回收上一场景已放弃的 REF 包装对象。
local Reclamation = {}
Reclamation.__index = Reclamation

local function bind_loading_state(sdk)
    local ok, read = pcall(function()
        local definition = sdk.find_type_definition("app.GameFlowManager")
        local current = definition:get_field("_CurrentGameState")
        local get_loading = definition:get_method("get_Loading")
        if not current or not get_loading then return end
        return function(setup)
            local flow = sdk.get_managed_singleton("app.GameFlowManager")
            local state = flow and current:get_data(flow)
            local phase = setup and "app.IngameSetupState" or "app.IngameState"
            if state and state:get_type_definition():get_full_name() == phase then
                return get_loading:call(flow)
            end
        end
    end)
    return ok and read or false
end

local function loading_state(self, setup)
    if self.read_loading == nil then self.read_loading = bind_loading_state(self.sdk) or false end
    if not self.read_loading then return nil end
    local ok, loading = pcall(self.read_loading, setup)
    if ok and type(loading) == "boolean" then return loading end
end

function Reclamation:loading_first_roster()
    return loading_state(self, true) == true
end

local function native_transition(kind, label)
    return kind == "start" and label == "app.EnvironmentManager.evSceneLoadBefore"
        or kind == "black_start" and label == "app.mcFastTravel.setupLoadingEvent"
end

function Reclamation.new(sdk, collect, sks_lifetime, skeleton_lifetime)
    if type(collect) ~= "function" then return nil end
    return setmetatable({sdk = sdk, collect = collect, sks_lifetime = sks_lifetime,
        skeleton_lifetime = skeleton_lifetime,
        generation = 0, collections = 0, coordinated_collections = 0}, Reclamation)
end

local function cancel_sks(task)
    if task.sks_ticket then pcall(task.sks.cancel, task.sks_ticket) end
end

local function finish(self, task, status, reason)
    if self.pending == task then self.pending = nil end
    if not self.last or self.last.generation <= task.generation then
        self.last = {generation = task.generation, trigger = task.trigger,
            old_visibility_refs = task.old_visibility_refs, status = status, reason = reason, window = task.window,
            sks_status = task.sks_status, sks_ticket = task.sks_ticket,
            sks_drain_requested = task.sks_drain_requested, skeleton_retired = task.skeleton_retired}
    end
    cancel_sks(task)
end

function Reclamation:cancel(reason, task)
    local pending = self.pending
    if pending and (not task or task == pending) then finish(self, pending, "skipped", reason) end
end

function Reclamation:prepare(driver, generation, kind, label)
    if generation <= self.generation then return nil end
    self.generation = generation
    self:cancel("scene_superseded")
    if self.collecting or self.sks_draining or not native_transition(kind, label) or not driver
        or driver.generation + 1 ~= generation or generation ~= self.generation then return nil end
    local visibility = driver.visibility
    local manager = visibility and visibility.manager
    local old_refs = manager and manager.held_refs or 0
    local sks = self.sks_lifetime and self.sks_lifetime()
    local skeleton = self.skeleton_lifetime
    local has_skeleton_refs = skeleton and skeleton:has_scene_references()
    -- 只排入确实退场的引用批次，不为隐藏、热切换或空场景触发全量回收。
    if (old_refs == 0 and not sks and not has_skeleton_refs) or loading_state(self) == nil
        or generation ~= self.generation then return nil end
    local task = {generation = generation, trigger = label, old_visibility_refs = old_refs,
        sks = sks, sks_status = "not_attached"}
    if sks then
        local ok, ticket = pcall(sks.begin, generation)
        ticket = ok and type(ticket) == "number" and math.tointeger(ticket) or nil
        if ticket and ticket > 0 then
            task.sks_ticket, task.sks_status = ticket, "pending"
        elseif ticket == 0 then
            task.sks_status = "empty"
        else
            task.sks_status = "unavailable"
        end
        if generation ~= self.generation then cancel_sks(task); return nil end
        if task.sks_status == "unavailable" then
            finish(self, task, "skipped", "sks_scene_lifetime_unavailable")
            return nil
        end
    end
    if old_refs == 0 and not task.sks_ticket and not has_skeleton_refs then return nil end
    self.pending = task
    return task
end

function Reclamation:arm(task)
    if not task or self.pending ~= task then return false end
    task.armed = true
    return true
end

local function predates(value, generation)
    return type(value) ~= "number" or value < generation
end

local function drained(driver, remote, task)
    local generation = task.generation
    if driver.explicit_reload or next(driver.static_inflight)
        or next(remote.driver.busy) or next(remote.driver.preparing) then return false end

    -- 新场景可能已经装配首批角色。只确认退场代次的引用已经收尾。
    for _, entry in ipairs(driver.cleanup) do
        if not entry.disposed and predates(entry.info and entry.info.generation, generation) then return false end
    end
    local visibility = driver.visibility
    if not visibility then return task.old_visibility_refs == 0 end
    local manager = visibility.manager
    if not manager or visibility.generation ~= generation or manager.generation ~= generation
        or visibility.busy or manager.busy or visibility.pending_scene or visibility.orphan_cleanup then return false end
    for record in pairs(visibility.retiring) do
        if predates(record.generation, generation) then return false end
    end
    for _, entry in pairs(manager.entries) do
        if predates(entry.generation, generation) then return false end
    end
    return true
end

local function same_generation(task, driver, remote)
    return driver.generation == task.generation and remote.selection.generation == task.generation
end

local function sks_state(self, task)
    if self.sks_lifetime() == task.sks then
        local ok, status = pcall(task.sks.state, task.sks_ticket)
        if ok and (status == "pending" or status == "drained") then return status end
    end
    return "unavailable"
end

-- 快速移动时 GameFlowManager.Loading 可一直为 false。只在原生装载前后两个
-- 事件之间接受同一代次的快速移动，不用黑屏请求、经过时长或地图编号推断。
local function in_window(self, task, remote)
    local loading = loading_state(self)
    if loading == nil then return end
    if loading then
        task.window = "game_loading"
        return true
    end
    if task.trigger == "app.mcFastTravel.setupLoadingEvent"
        and remote.event_loading and remote.wait_fade
        and remote.travel_load_generation == task.generation then
        task.window = "fast_travel"
        return true
    end
    return false
end

function Reclamation:work(driver, remote)
    local task = self.pending
    if not task or not task.armed or self.collecting then return false end
    if self.sks_draining then return true end
    if not same_generation(task, driver, remote) then
        finish(self, task, "skipped", "native_scene_changed")
        return false
    end
    local loading = in_window(self, task, remote)
    if self.pending ~= task then return self.pending and self.pending.armed == true or false end
    if loading == nil then
        finish(self, task, "skipped", "gameplay_loading_unverified")
        return false
    end
    if loading == false then
        if not task.saw_loading and (remote.event_loading or remote.wait_fade) then return true end
        finish(self, task, "skipped", "loading_ended")
        return false
    end
    task.saw_loading = true
    if not drained(driver, remote, task) then return true end
    local skeleton = self.skeleton_lifetime
    if skeleton and not task.skeleton_retired then
        -- UBS 的 WMP 实例修正在主 Lua。仅在其旧登记已隔离后释放这批引用。
        local ok, retired = pcall(skeleton.retire_loading_scene, skeleton, task.window)
        if self.pending ~= task then return self.pending and self.pending.armed == true or false end
        if not ok then
            finish(self, task, "skipped", "skeleton_scene_cleanup_failed")
            return false
        end
        if retired ~= true then return true end
        task.skeleton_retired = true
        loading = in_window(self, task, remote)
        if self.pending ~= task then return self.pending and self.pending.armed == true or false end
        if loading ~= true then
            finish(self, task, "skipped", loading == false and "loading_ended" or "gameplay_loading_unverified")
            return false
        end
    end
    if task.sks_ticket then
        local status = sks_state(self, task)
        if self.pending ~= task then return self.pending and self.pending.armed == true or false end
        if status == "pending" then
            if task.sks_drain_requested then return true end
            task.sks_drain_requested, self.sks_draining = true, true
            local ok = pcall(task.sks.drain, task.sks_ticket)
            self.sks_draining = false
            if self.pending ~= task then return self.pending and self.pending.armed == true or false end
            if not ok then
                task.sks_status = "unavailable"
                finish(self, task, "skipped", "sks_scene_cleanup_failed")
                return false
            end
            status = sks_state(self, task)
            if self.pending ~= task then return self.pending and self.pending.armed == true or false end
        end
        task.sks_status = status
        if status == "unavailable" then
            finish(self, task, "skipped", "sks_scene_lifetime_unavailable")
            return false
        end
        -- 确认对端之后再次读取原生窗口，迟到的确认不能触发游玩中的全量回收。
        loading = in_window(self, task, remote)
        if self.pending ~= task then return self.pending and self.pending.armed == true or false end
        if loading ~= true then
            finish(self, task, "skipped", loading == false and "loading_ended" or "gameplay_loading_unverified")
            return false
        end
        if status == "pending" or not drained(driver, remote, task) then return true end
    end
    if not same_generation(task, driver, remote) then
        finish(self, task, "skipped", "native_scene_changed")
        return false
    end

    -- 先消费请求。析构可能进入原生回调，发生异常也不能重试同一场景。
    self.pending, self.collecting = nil, task
    local ok = pcall(self.collect, "collect")
    self.collecting = nil
    if ok then
        self.collections = self.collections + 1
        if task.sks_ticket then self.coordinated_collections = self.coordinated_collections + 1 end
    end
    finish(self, task, ok and "collected" or "unknown", not ok and "collection_outcome_unknown" or nil)
    return false
end

function Reclamation:report()
    return {collections = self.collections, coordinated_collections = self.coordinated_collections, last = self.last}
end

return Reclamation