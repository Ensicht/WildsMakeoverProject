-- 在原生场景加载中回收上一场景已放弃的 REF 包装对象。
local Reclamation = {}
Reclamation.__index = Reclamation

local function bind_loading_state(sdk)
    local ok, read = pcall(function()
        local definition = sdk.find_type_definition("app.GameFlowManager")
        local current = definition:get_field("_CurrentGameState")
        local get_loading = definition:get_method("get_Loading")
        if not current or not get_loading then return end
        return function()
            local flow = sdk.get_managed_singleton("app.GameFlowManager")
            local state = flow and current:get_data(flow)
            if state and state:get_type_definition():get_full_name() == "app.IngameState" then
                return get_loading:call(flow)
            end
        end
    end)
    return ok and read or false
end

local function loading_state(self)
    if self.read_loading == nil then self.read_loading = bind_loading_state(self.sdk) or false end
    if not self.read_loading then return nil end
    local ok, loading = pcall(self.read_loading)
    if ok and type(loading) == "boolean" then return loading end
end

local function native_transition(kind, label)
    return kind == "start" and label == "app.EnvironmentManager.evSceneLoadBefore"
        or kind == "black_start" and label == "app.mcFastTravel.setupLoadingEvent"
end

function Reclamation.new(sdk, collect)
    if type(collect) ~= "function" then return nil end
    return setmetatable({sdk = sdk, collect = collect, generation = 0, collections = 0}, Reclamation)
end

local function finish(self, task, status, reason)
    if self.pending == task then self.pending = nil end
    self.last = {generation = task.generation, trigger = task.trigger,
        old_visibility_refs = task.old_visibility_refs, status = status, reason = reason}
end

function Reclamation:cancel(reason)
    if self.pending then finish(self, self.pending, "skipped", reason) end
end

function Reclamation:prepare(driver, generation, kind, label)
    if generation <= self.generation then return nil end
    self:cancel("scene_superseded")
    self.generation = generation
    if self.collecting or not native_transition(kind, label) or not driver
        or driver.generation + 1 ~= generation then return nil end
    local visibility = driver.visibility
    local manager = visibility and visibility.manager
    -- 只排入确实退场的 NPC 引用批次，不为隐藏、热切换或空场景触发全量回收。
    if not manager or driver.count == 0 or manager.held_refs == 0
        or loading_state(self) == nil or generation ~= self.generation then return nil end
    local task = {generation = generation, trigger = label, old_visibility_refs = manager.held_refs}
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

local function drained(driver, remote, generation)
    local visibility = driver.visibility
    local manager = visibility.manager
    if driver.explicit_reload or next(driver.static_inflight)
        or visibility.generation ~= generation or manager.generation ~= generation
        or visibility.busy or manager.busy or visibility.pending_scene or visibility.orphan_cleanup
        or next(remote.driver.busy) or next(remote.driver.preparing) then return false end

    -- 新场景可能已经装配首批角色。只确认退场代次的引用已经收尾。
    for _, entry in ipairs(driver.cleanup) do
        if not entry.disposed and predates(entry.info and entry.info.generation, generation) then return false end
    end
    for record in pairs(visibility.retiring) do
        if predates(record.generation, generation) then return false end
    end
    for _, entry in pairs(manager.entries) do
        if predates(entry.generation, generation) then return false end
    end
    return true
end

function Reclamation:work(driver, remote)
    local task = self.pending
    if not task or not task.armed or self.collecting then return false end
    if remote.selection.generation ~= task.generation or driver.generation ~= task.generation then
        finish(self, task, "skipped", "native_scene_changed")
        return false
    end
    local loading = loading_state(self)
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
    if not drained(driver, remote, task.generation) then return true end

    -- 先消费请求。析构可能进入原生回调，发生异常也不能重试同一场景。
    self.pending, self.collecting = nil, true
    local ok = pcall(self.collect, "collect")
    self.collecting = false
    if ok then self.collections = self.collections + 1 end
    finish(self, task, ok and "collected" or "unknown", not ok and "collection_outcome_unknown" or nil)
    return false
end

function Reclamation:report()
    return {collections = self.collections, last = self.last}
end

return Reclamation