local Sources = require("WildsMakeoverProject.Remote.FaceSources")
local Codec = require("WildsMakeoverProject.StaticFaceCodec")
local Cache = {}
Cache.__index = Cache

local schema = "wmp.personal-face-cache.v1"
local max_size = 2 * 1024 * 1024
local function valid_time(value)
    return math.type(value) == "integer" and value > 0 and value <= 9999999999
end

-- 已捕获的完整外观里有不含字段的类型。REF 把空表写成 null，读回后
-- 缺少 fields 键。同类型节点只在这个位置接受空表与缺失等价。
local function matches_empty_node(a, b, key, value)
    return key == "fields" and type(a.type) == "string" and a.type == b.type
        and type(value) == "table" and not next(value)
end

local function same(a, b, whole)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, value in pairs(a) do
        if not same(value, b[k], whole)
            and not (whole and b[k] == nil and matches_empty_node(a, b, k, value)) then return false end
    end
    for k, value in pairs(b) do
        if a[k] == nil and not (whole and matches_empty_node(a, b, k, value)) then return false end
    end
    return true
end

local function matches(before, row)
    return type(before) == "table" and before.state == row.state and before.role_slot == row.role_slot
        and before.gender_identity == row.gender_identity and same(before.graph, row.graph)
        and same(before.full_appearance, row.full_appearance, true)
end

local function unchanged(entries, updates)
    for id, row in pairs(updates) do
        if not matches(entries[id], row) then return false end
    end
    return true
end

function Cache.normalize(entries, hash, selected)
    local out = {}
    if type(entries) ~= "table" then return out end
    for id, row in pairs(entries) do
        if Sources.is_personal(id) and type(row) == "table" and valid_time(row.observed_at) then
            local role = row.role_slot
            if math.type(role) ~= "integer" or role < 0 or role > 2 then role = nil end
            if row.state == "female" and Codec.validate_donor(row.graph) then
                local identity = Codec.gender_identity(row.gender_identity)
                local full
                if row.full_appearance and (not selected or selected[id]) then
                    local bytes, actual_face, actual_identity = Codec.replay_full_personal(row.full_appearance, hash)
                    if bytes and identity == actual_identity and same(row.graph, actual_face) then
                        full = row.full_appearance
                    end
                end
                out[id] = {state=row.state, graph=row.graph, observed_at=row.observed_at, role_slot=role,
                    gender_identity=identity, full_appearance=full}
            elseif row.state == "male" or row.state == "empty" and id ~= "local" then
                out[id] = {state=row.state, observed_at=row.observed_at, role_slot=role}
            end
        end
    end
    return out
end

local function read(api, json, selected, updates, frozen)
    if type(api.personal_cache_read) ~= "function" then return {}, "unavailable" end
    local bytes, digest
    if selected and type(api.personal_cache_full_version) == "function" and api.personal_cache_full_version() == 1 then
        bytes, digest = api.personal_cache_read(true)
    else
        bytes, digest = api.personal_cache_read()
    end
    if type(bytes) ~= "string" then
        if digest == "personal_cache_absent" then return {}, "absent" end
        if digest == "personal_cache_schema_unverified" or digest == "personal_cache_file_unverified" then return {}, "invalid" end
        return {}, "unavailable"
    end
    if #bytes == 0 or #bytes > max_size then return {}, "invalid" end
    -- 进场后的第一次确认仍然读取当前文件。文件内容和本轮实际采到的脸都与
    -- 启动快照一致，才复用已验证的状态。新存档、缺项和外部修改走完整校验。
    if frozen and frozen.digest == digest and unchanged(frozen.entries, updates) then
        return frozen.entries, "ready", digest, true, frozen.states
    end
    local ok, value = pcall(json.load_string, bytes)
    if not ok or type(value) ~= "table" or value.schema ~= schema or type(value.sources) ~= "table" then
        return {}, "invalid"
    end
    -- 仅在本轮采样与磁盘内容一致、不会写回时，跳过整套外观逐个重建。
    -- 仍核对全部基础图和文件身份。静态供脸、真实修改及缺失项照常完整验证。
    local no_change = updates and unchanged(value.sources, updates)
    local entries = Cache.normalize(value.sources, api.sha256, no_change and {} or selected)
    for id in pairs(value.sources) do
        if not entries[id] then return {}, "invalid" end
    end
    if type(digest) ~= "string" or #digest ~= 64 or not digest:match("^[a-f0-9]+$") then return {}, "invalid" end
    return entries, "ready", digest, no_change
end

local function native_empty_name()
    local ok, value = pcall(function()
        return sdk.find_type_definition("app.cNameHash"):get_field("EmptyHash"):get_data(nil)
    end)
    if ok and math.tointeger(value) then return math.tointeger(value) & 0xffffffff end
end

-- 缓存已经通过图谱校验。静态发布前单独筛掉含空槽或空名称的脸，
-- 其余缓存来源及用户规则可继续使用。这一步只在进程冻结缓存时执行。
local function has_named_edits(graph, empty)
    for _, node in ipairs(graph) do
        if node.type == "app.characteredit.cEditValues" then
            local refs = node.fields._Values
            if type(refs) == "table" then
                for _, index in ipairs(refs) do
                    local row = graph[index]
                    local key = row and graph[row.fields._Key]
                    local hash = key and math.tointeger(key.fields._Hash)
                    if not hash or (hash & 0xffffffff) == empty then return false end
                end
            end
        end
    end
    return true
end

function Cache.freeze(api, json, ids)
    local selected = {}
    for _, id in ipairs(ids or {}) do
        if Sources.is_personal(id) then selected[id] = true end
    end
    if next(selected) == nil then return nil, {initial_load="unused"} end
    local called, entries, status, digest = pcall(read, api, json, selected)
    if not called then return nil, {initial_load="unavailable"} end
    local states = {}
    for id, row in pairs(entries) do states[id] = row.state end
    local empty = next(entries) and native_empty_name()
    for id, row in pairs(entries) do
        if not selected[id] or row.state == "female" and not has_named_edits(row.graph, empty) then
            entries[id] = nil
        elseif row.full_appearance and not has_named_edits(row.full_appearance.graph, empty) then
            row.full_appearance = nil
        end
    end
    return entries, {initial_load=status, initial_sha256=digest, initial_states=states}
end

function Cache.new(api, json, assembly)
    if type(api) ~= "table" or type(api.personal_cache_read) ~= "function"
        or type(api.personal_cache_write) ~= "function" or type(api.sha256) ~= "function" then return end
    local initial = assembly and assembly.personal_face_initial
    local first
    if type(initial) == "table" and initial.initial_load == "ready" and type(initial.initial_states) == "table"
        and type(initial.initial_sha256) == "string" and #initial.initial_sha256 == 64
        and type(assembly.previous_personal_faces) == "table" then
        first = {digest=initial.initial_sha256, states=initial.initial_states, entries=assembly.previous_personal_faces}
    end
    return setmetatable({api=api, json=json, confirmed={}, first=first}, Cache)
end

local function personal_ids(ids)
    local selected = {}
    for _, id in ipairs(ids or {}) do
        if Sources.is_personal(id) then selected[#selected+1] = id end
    end
    return selected
end

local function sampler(self, appearance, selected)
    local can_capture_whole = type(self.api.personal_cache_full_version) == "function"
        and self.api.personal_cache_full_version() == 1
    return Sources.new(appearance, selected, 0, function(host, value, kind)
        if can_capture_whole then
            local full, projection, identity = Codec.capture_full_personal(host.sdk, value, kind, self.api.sha256)
            if full then return projection, nil, nil, identity, full end
        end
        return Codec.capture_donor_identity(host.sdk, value, kind)
    end, nil, true)
end

function Cache:arm(ids, appearance, now, force)
    self.job = nil
    if not appearance then return false end
    local selected = personal_ids(ids)
    if #selected == 0 then return false end
    local service = sampler(self, appearance, selected)
    self.job = {ids=selected, selected=selected, service=service, deadline=now + 20, due=now + 0.5, index=1, updates={},
        remaining={}, force=force}
    return true
end

local function current_slot(manager)
    local index = manager:get_field("CurrentUserDataIndex")
    if math.type(index) ~= "integer" or index < 0 or index > 2 then return end
    local slots = manager:call("get_UserSaveData")
    local size = slots and slots:get_size()
    if math.type(size) == "integer" and index < size then return index end
end

local function fingerprint(host)
    local sdk = host.sdk
    local manager = sdk.get_managed_singleton("app.SaveDataManager")
    if not manager or manager:call("get_IsSaveLoadFlowRunning") ~= false then return end
    local _, sex, hunter, create = host:local_appearance()
    if (sex ~= 0 and sex ~= 1) or math.type(hunter) ~= "integer" or hunter == 0
        or math.type(create) ~= "integer" or create == 0 then return end
    local has_role, role = pcall(current_slot, manager)
    return hunter, create, has_role and role or nil
end

function Cache:commit(updates)
    if next(updates) == nil then return end
    local frozen = self.first
    self.first = nil
    local entries, status, digest, no_change, states = read(self.api, self.json, nil, updates, frozen)
    if status ~= "absent" and status ~= "ready" then self.write_reason = status; return end
    if no_change then
        if states then self.cached_states = states else self:record_cached_states(entries) end
        self.write_reason = nil
        return
    end
    local changed = {}
    for id, row in pairs(updates) do
        local before = entries[id]
        if not matches(before, row) then
            entries[id] = row
            changed[id] = {state=row.state, observed_at=row.observed_at, role_slot=row.role_slot,
                full_appearance_captured=row.full_appearance and true or nil}
        end
    end
    if next(changed) == nil then
        self:record_cached_states(entries)
        self.write_reason = nil
        return
    end
    local bytes = self.json.dump_string({schema=schema, sources=entries})
    if type(bytes) == "string" and #bytes > max_size then
        for id, entry in pairs(changed) do
            entries[id].full_appearance = nil
            entry.full_appearance_captured = nil
        end
        bytes = self.json.dump_string({schema=schema, sources=entries})
    end
    if type(bytes) ~= "string" or #bytes > max_size then self.write_reason = "cache_serialization_failed"; return end
    local written, why = self.api.personal_cache_write(bytes, digest or false)
    if written ~= true then self.write_reason = why or "cache_commit_failed"; return end
    self.write_reason = nil
    self.last_write = {sha256=self.api.sha256(bytes), sources=changed}
    self:record_cached_states(entries)
end

function Cache:record_cached_states(entries)
    local states = {}
    for id, row in pairs(entries) do states[id] = row.state end
    self.cached_states = states
end

local function sample_record(service, id, role)
    local status, graph, identity, full = service:sample_personal(id)
    local observed = os.time()
    if valid_time(observed) and (status == "female" or status == "male" or status == "empty") then
        return {state=status, graph=graph, observed_at=observed, role_slot=role,
            gender_identity=Codec.gender_identity(identity), full_appearance=full}, status
    end
    return nil, status
end

function Cache:commit_sampled(updates)
    if not next(updates) then return end
    if not pcall(self.commit, self, updates) then self.write_reason = "cache_commit_failed" end
    if not self.write_reason then
        for id in pairs(updates) do self.confirmed[id] = true end
    end
end

function Cache:save_selection(ids, appearance)
    local selected = personal_ids(ids)
    if #selected == 0 then return end
    local service = sampler(self, appearance, selected)
    local checked, _, _, role = pcall(fingerprint, appearance)
    if not checked then role = nil end
    if role ~= nil and self.role ~= role then self.confirmed, self.role = {}, role end
    -- Saved recipes are in SystemSaveData. Each sample rechecks its source,
    -- including when the active hunter is not yet available.
    local updates = {}
    for _, id in ipairs(selected) do
        self.confirmed[id] = nil
        updates[id] = sample_record(service, id, role)
    end
    self:commit_sampled(updates)
end

function Cache:work(now, settled)
    local job = self.job
    if not job then return false end
    if now < job.due then return true end
    if not settled then
        if now >= job.deadline then self.job = nil; return false end
        job.due = now + 0.5
        return true
    end
    local checked, hunter, create, role = pcall(fingerprint, job.service.host)
    if not checked or not hunter or job.hunter and (job.hunter ~= hunter or job.create ~= create or job.role ~= role) then
        job.hunter, job.create, job.role, job.index, job.updates = nil, nil, nil, 1, {}
        job.ids, job.remaining = job.selected, {}
        if now >= job.deadline then self.job = nil; return false end
        job.due = now + 0.5
        return true
    end
    job.hunter, job.create, job.role = hunter, create, role
    if role ~= nil and self.role ~= role then self.confirmed, self.role = {}, role end
    local id = job.ids[job.index]
    while id and not job.force and self.confirmed[id] do
        job.index = job.index + 1
        id = job.ids[job.index]
    end
    if not id and #job.remaining > 0 and now < job.deadline then
        job.ids, job.index, job.remaining = job.remaining, 1, {}
        job.due = now + 0.5
        return true
    end
    if id and now < job.deadline then
        local entry, status = sample_record(job.service, id, role)
        if entry then
            job.updates[id] = entry
        elseif status == "pending" then
            job.remaining[#job.remaining+1] = id
        end
        job.index, job.due = job.index + 1, now + 0.075
        return true
    end
    self.job = nil
    self:commit_sampled(job.updates)
    -- Exhausted/unsupported sources can retry on a new verified save or an explicit refresh.
    for _, source in ipairs(job.selected) do
        if not job.updates[source] then self.confirmed[source] = true end
    end
    return false
end

function Cache:report(initial)
    return {initial_load=initial and initial.initial_load, initial_sha256=initial and initial.initial_sha256,
        last_write=self.last_write, write_reason=self.write_reason}
end

return Cache
