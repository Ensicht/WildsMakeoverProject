-- Face source IDs are portable WMP configuration. Native objects only live in the
-- current appearance service; neither save data nor preset resources are edited.
local Sources = {}
Sources.__index = Sources
-- Fields shared by hunter and tribal appearances. The recipient supplies
-- physique, body proportions, identity and voice when applying a face alone.
Sources.face_nodes = {"_HairStyle","_EyebrowStyle","_BeardStyle","_MoustacheStyle",
    "_FacialTextureStyle","_WrinkleTextureStyle","_WrinkleExpression","_PaintStyles","_Hair","_Eyebrow",
    "_Beard","_Moustache","_Eyes","_LeftEye","_RightEye","_Mouth","_Skin","_Paints","_EyeDetail",
    "_NoseDetail","_MouthDetail","_ContourDetail","_FaceDetails"}

local entries, index = {}, {}
local function add(id, kind, slot, npc_id)
    local row = {id=id, kind=kind, slot=slot, npc_id=npc_id}
    entries[#entries+1], index[id] = row, row
end
add("local", "local")
add("npc:NPC112_01_002", "npc", nil, "NPC112_01_002")
add("npc:NPC112_00_040", "npc", nil, "NPC112_00_040")
add("npc:NPC112_01_040", "npc", nil, "NPC112_01_040")
add("npc:NPC102_00_041", "npc", nil, "NPC102_00_041")
-- Only Olivia's _03 VisualSetting references the editable appearance.
add("npc:NPC102_00_007", "npc", nil, "NPC102_00_007")
add("npc:NPC112_00_021", "npc", nil, "NPC112_00_021")
add("npc:NPC112_00_014", "npc", nil, "NPC112_00_014")
add("npc:NPC112_00_024", "npc", nil, "NPC112_00_024")
for i=1,36 do add("saved:" .. i, "saved", i) end
for i=13,24 do add("preset:" .. i, "preset", i) end

function Sources.known(id)
    return index[id] ~= nil
end

function Sources.is_personal(id)
    local row = index[id]
    return row ~= nil and (row.kind == "local" or row.kind == "saved")
end

function Sources.defaults()
    return {"npc:NPC112_01_002", "npc:NPC112_00_040", "npc:NPC112_01_040", "npc:NPC102_00_041",
        "preset:16", "preset:17", "preset:19", "preset:20", "local"}
end

-- Preserve an intentionally empty selection. Reject malformed arrays rather
-- than silently admitting a source the user did not select.
function Sources.normalize(ids)
    if type(ids) ~= "table" then return nil, "expected a face source array" end
    local seen, count, high = {}, 0, 0
    for key, id in pairs(ids) do
        if math.type(key) ~= "integer" or key < 1 or not index[id] then
            return nil, "invalid face source"
        end
        count, high, seen[id] = count+1, math.max(key, high), true
    end
    if count ~= high then return nil, "sparse face source array" end
    local result = {}
    local function emit(row)
        if seen[row.id] then result[#result+1] = row.id end
    end
    -- Keep the seeded replay order used by earlier builds and frozen fixtures.
    for _, row in ipairs(entries) do if row.kind == "npc" or row.kind == "preset" then emit(row) end end
    emit(index["local"])
    for _, row in ipairs(entries) do if row.kind == "saved" then emit(row) end end
    return result
end

function Sources.new(host, ids, seed, snapshot, fixed_snapshot, verify_personal, previous_personal_faces)
    local selection, reason = Sources.normalize(ids)
    if not selection then return nil, reason end
    return setmetatable({host=host, ids=selection, seed=tostring(seed), chosen={}, snapshots={}, capabilities={},
        snapshot=snapshot, fixed_snapshot=fixed_snapshot, verify_personal=verify_personal, proofs={},
        previous_personal_faces=previous_personal_faces}, Sources)
end

-- Only inspect the filled flag once the save and its actual array exist.
-- Text, thumbnails and zero-valued facial parameters are not occupancy flags.
local function recipes(sdk)
    local manager = sdk.get_managed_singleton("app.SaveDataManager")
    if not manager then return nil, "saved_manager_unavailable" end
    if manager:call("get_IsSaveLoadFlowRunning") ~= false then return nil, "saved_system_load_pending" end
    local system = manager:call("get_SystemSaveData")
    if not system then return nil, "saved_system_data_unavailable" end
    local common = system:call("get_SystemCommon")
    local catalog = common and common:call("get_CharaMakeRecipes")
    local slots = catalog and catalog:call("get_HunterRecipes")
    if not slots then return nil, "saved_recipe_slots_unavailable" end
    return slots
end

local function source_address(object)
    local address = object and object:get_address()
    if math.type(address) == "integer" and address ~= 0 then return address end
end

local function recipe_data(list, slot, read_name)
    local size = list:get_size()
    if math.type(size) ~= "integer" or slot > size then return nil, "pending", "saved_slot_not_loaded" end
    local recipe = list:get_element(slot-1)
    local metadata = recipe and recipe:call("get_Metadata")
    local filled_flag = metadata and metadata:call("get_IsFilled")
    local filled = filled_flag and filled_flag:call("any")
    if filled == false then return nil, "empty" end
    if filled ~= true then return nil, "pending", "saved_slot_occupancy_unavailable" end
    local name
    if read_name then
        local ok, candidate = pcall(metadata.get_field, metadata, "Name")
        if ok and type(candidate) == "string" and candidate ~= "" then
            name = candidate:gsub("[%c]", " ")
        end
    end
    local data = recipe:call("get_Data")
    if not data then return nil, "pending", "saved_slot_data_unavailable", name, true end
    return data, nil, nil, name, true
end

local function inspect_personal(host, row, batch, need_face, verify_personal)
    local sdk = host.sdk
    local face, style, guard
    if row.kind == "saved" then
        local list = batch.recipes
        if list == nil then
            -- A menu with 36 slots shares this lookup even when the save is pending.
            local ok, value, reason = pcall(recipes, sdk)
            list = ok and value or false
            batch.recipes = list
            batch.recipes_reason = ok and reason or "saved_recipes_read_pending"
        end
        if not list then return "pending", nil, nil, batch.recipes_reason end
        local data, status, reason, name, occupied = recipe_data(list, row.slot, batch.catalog)
        batch.name, batch.occupied = name, occupied
        if not data then return status, nil, nil, reason end
        style = data:get_field("PhysiqueStyle")
        if style == nil or style == 0 then return "pending", nil, nil, "saved_slot_physique_unavailable" end
        if need_face and style == 2 then
            local ok, value = pcall(function() return data:call("convertFromSave") end)
            face = ok and value and value:get_field("Item1")
            if not face then return "pending", nil, nil, "saved_face_conversion_unavailable" end
            if verify_personal then
                local list_id, data_id = source_address(list), source_address(data)
                if not list_id or not data_id then return "pending", nil, nil, "saved_slot_identity_unavailable" end
                guard = function()
                    local current = recipes(sdk)
                    if not current or source_address(current) ~= list_id then return false end
                    local saved = recipe_data(current, row.slot)
                    return saved and source_address(saved) == data_id and saved:get_field("PhysiqueStyle") == 2
                end
            end
        end
    elseif row.kind == "local" then
        local ok, input, gender, hunter_id, create_id = pcall(host.local_appearance, host)
        if not ok or not input then return "pending", nil, nil, "local_hunter_not_ready" end
        if gender == 0 then return "male", nil, "male" end
        if gender ~= 1 then return "pending", nil, nil, "local_hunter_gender_unavailable" end
        face = input
        if verify_personal and need_face then
            local face_id = source_address(face)
            if not face_id or math.type(hunter_id) ~= "integer" or hunter_id == 0
                or math.type(create_id) ~= "integer" or create_id == 0 then
                return "pending", nil, nil, "local_hunter_identity_unavailable"
            end
            guard = function()
                local current, sex, hunter, create = host:local_appearance()
                return sex == 1 and hunter == hunter_id and create == create_id
                    and source_address(current) == face_id and current:call("get_PhysiqueStyle") == 2
            end
        end
    end
    style = style or face:call("get_PhysiqueStyle")
    if style == 1 then return "male", nil, "male" end
    if style == nil or style == 0 then return "pending" end
    if style ~= 2 then return "unsupported" end
    if need_face and (not face or face:call("get_PhysiqueStyle") ~= 2) then return "pending" end
    return "ready", face, "female", nil, guard
end

local function read(service, row, batch, need_face)
    local host = service.host
    if row.kind == "npc" or row.kind == "preset" then
        if not need_face then
            -- Menu availability is a constant lookup. No native appearance
            -- is created until a fixed donor is actually selected.
            if host.fixed_face_available and host:fixed_face_available(row.id) then
                return "ready", nil, "female"
            end
            return "unsupported", nil, nil, "fixed_face_source_unavailable"
        end
        local ok, face, why = pcall(host.fixed_face, host, row.id)
        if face and ok then return "ready", face, "female" end
        return "pending", nil, nil, (ok and why) or "fixed_face_materialization_pending"
    end
    if host.face_source_support then
        local supported = service.capabilities[row.kind]
        if supported == nil then
            local ok, result = pcall(host.face_source_support, host, row.kind)
            if not ok or result == nil then return "pending", nil, nil, "managed_contract_pending" end
            supported = result
            service.capabilities[row.kind] = supported
        end
        if not supported then return "unsupported", nil, nil, "managed_contract_unavailable" end
    end
    local ok, status, face, physique, step, guard = pcall(inspect_personal, host, row, batch, need_face, service.verify_personal)
    if not ok then return "pending", nil, nil, row.kind .. "_managed_read_pending" end
    return status, face, physique, step, guard
end

-- Called on menu open/refresh. Conversion is deliberately deferred until selection.
function Sources:catalog(confirmed_only)
    local rows, batch = {}, {catalog=confirmed_only}
    for _, row in ipairs(entries) do
        batch.name, batch.occupied = nil, nil
        local status, _, physique = read(self, row, batch, false)
        if status ~= "empty" and (not confirmed_only or row.kind ~= "saved" or batch.occupied) then
            rows[#rows+1] = {id=row.id, kind=row.kind, slot=row.slot, npc_id=row.npc_id, name=batch.name,
                status=status, available=status=="ready", physique=physique}
        end
    end
    return rows
end

-- Persist only independently rechecked native negatives or detached female data.
-- A pending value during conversion/transition keeps the earlier cache entry.
function Sources:sample_personal(id)
    assert(self.verify_personal and Sources.is_personal(id))
    local row = index[id]
    local status, value, _, _, guard = read(self, row, {}, true)
    if status == "male" or status == "empty" then
        return read(self, row, {}, false) == status and status or "pending"
    end
    if status == "unsupported" then return status end
    if status ~= "ready" or not guard then return "pending" end
    local captured, graph, _, _, identity, full = pcall(self.snapshot, self.host, value, row.kind)
    local checked, current = pcall(guard)
    if captured and graph and checked and current == true then return "female", graph, identity, full end
    return "pending"
end

-- A private seeded permutation is independent of encounter order, global random
-- draws and unavailable slots. Remember the first successful choice per actor.
local function ordered(ids, seed, actor)
    local state = 2166136261
    for i=1,#actor do state = ((state ~ actor:byte(i))*16777619) & 0xffffffff end
    for i=1,#seed do state = ((state ~ seed:byte(i))*16777619) & 0xffffffff end
    local out = {table.unpack(ids)}
    for i=#out,2,-1 do
        state = (1664525*state + 1013904223) & 0xffffffff
        local j = (state >> 8) % i + 1
        out[i], out[j] = out[j], out[i]
    end
    return out
end

-- Live detached objects can stop being managed after a native transition.
-- Static snapshots are serialized and stay valid for the frozen plan.
function Sources:discard_snapshot(id, face)
    local proof = self.proofs[id]
    if self.snapshot or not proof or not rawequal(self.snapshots[id], face) then return false end
    if proof.resolution == "fixed" then
        if self.host.discard_fixed_face then self.host:discard_fixed_face(id) end
    elseif proof.resolution ~= "managed_capture" then
        return false
    end
    self.snapshots[id], self.proofs[id] = nil, nil
    return true
end

local function cached_source(service, id)
    local face, proof = service.snapshots[id], service.proofs[id]
    local is_managed = not service.snapshot and service.host.sdk.is_managed_object
    if face and is_managed then
        local checked, valid = pcall(is_managed, face)
        if not checked or valid ~= true then
            service:discard_snapshot(id, face)
            return
        end
    end
    return face, proof
end

-- Rank each pool independently. Exponential race keys let an unavailable
-- source yield to the next weighted candidate without consuming the outfit RNG.
local function weighted_order(pools, seed, actor)
    local state = 2166136261
    local key = actor .. "/" .. seed
    for i=1,#key do state = ((state ~ key:byte(i))*16777619) & 0xffffffff end
    local out = {}
    for _, pool in ipairs(pools) do
        local ranked = {}
        for i, id in ipairs(pool.ids) do
            state = (1664525*state + 1013904223) & 0xffffffff
            local draw = (state+1) / 4294967297
            ranked[i] = {id=id, rank=math.log(-math.log(draw)) - math.log(pool.weights[id] or 1)}
        end
        table.sort(ranked, function(a,b)
            if a.rank == b.rank then return a.id < b.id end
            return a.rank < b.rank
        end)
        for _, item in ipairs(ranked) do out[#out+1] = item.id end
    end
    return out
end

function Sources:choose(actor, prefer_ready, capture_private, native_female, alias, wait_for_preferred)
    assert(type(actor) == "string" and actor ~= "", "missing face recipient")
    local pools, original, personal_key
    if self.matching then
        local canonical
        pools, original, canonical, personal_key = self.matching:layers(actor, native_female == true, alias)
        if original and #pools == 0 then return nil, "original_face" end
        actor = canonical or actor
        -- A role's female and male recipients can have different eligibility.
        if native_female then actor = actor .. "/female" end
    end
    -- 网络对象先可按原生 ID 读取，短 ID 可能稍后到达。默认池之前
    -- 的结果只在无个人规则时沿用，不能盖过后来解析出的个人规则。
    local choice_key = self.matching and (#actor .. ":" .. actor .. (personal_key or "")) or actor
    local chosen = self.chosen[choice_key]
    if chosen and not capture_private then
        local face, proof = cached_source(self, chosen)
        if face then return face, chosen, proof end
    end
    local batch, unsupported, missing, pending = {}, false, nil, nil
    local candidates = chosen and {chosen}
        or (pools and weighted_order(pools, self.seed, actor) or ordered(self.ids, self.seed, actor))
    local visited = {}
    for _, id in ipairs(candidates) do
        if visited[id] then goto continue end
        visited[id] = true
        local face, proof
        if not capture_private then face, proof = cached_source(self, id) end
        if not face and self.previous_personal_faces and Sources.is_personal(id) then
            local row = self.previous_personal_faces[id]
            if row and row.state == "female" then
                face, proof = row.graph, {resolution="previous_session_cache",
                    source_observed_at=row.observed_at, source_role_slot=row.role_slot, gender_identity=row.gender_identity}
            elseif not row then
                missing = missing or {source=id, managed_step="previous_session_cache_no_record"}
            end
        elseif not face then
            local row = index[id]
            local fixed = row.kind == "npc" or row.kind == "preset"
            local status, step, snapshot_error
            if fixed and self.fixed_snapshot then
                local ok, graph, reason, identity = pcall(self.fixed_snapshot, id)
                if ok and graph then
                    face, proof = graph, {resolution="verified_stock", gender_identity=identity}
                else
                    status, step = "pending", (ok and reason) or "fixed_face_graph_unavailable"
                end
            else
                local value, physique, guard
                if fixed and capture_private and self.host.fixed_face_available
                    and self.host:fixed_face_available(id) then
                    -- NPC projections materialize fixed graphs themselves.
                    -- Do not make their next input depend on a cached native donor.
                    status = "ready"
                else
                    status, value, physique, step, guard = read(self, row, batch, true)
                end
                if status == "ready" then
                    local capture = capture_private or (not fixed and (self.snapshot or self.host.snapshot_face_source))
                    local ok, detached, reason, detail, identity = true, value
                    if capture then
                        -- Fixed NPC parameters already use the hunter type.
                        ok, detached, reason, detail, identity = xpcall(capture, debug.traceback,
                            self.host, value, fixed and "hunter" or row.kind, id)
                    end
                    if ok and detached and guard then
                        local checked, still_same = pcall(guard)
                        if not checked or still_same ~= true then
                            detached, reason, detail = nil, "pending", row.kind .. "_source_changed_during_capture"
                        end
                    end
                    if ok and detached then
                        face, proof = detached, {resolution=fixed and "fixed" or "managed_capture", gender_identity=identity}
                    else
                        status = ok and reason == "unsupported" and "unsupported" or "pending"
                        step = detail or (capture_private and "npc_private_face_unavailable" or "managed_face_graph_unavailable")
                        if not ok and capture_private then snapshot_error = tostring(detached):sub(1, 1024) end
                    end
                end
            end
            if not face and status == "pending" then
                local detail = {source=id, managed_step=step or (row.kind .. "_read_pending"),
                    error=snapshot_error}
                -- NPC setup needs a ready source at the native input boundary.
                -- Once chosen, only that source can be refreshed for this actor.
                if chosen or wait_for_preferred or not (prefer_ready or self.previous_personal_faces or self.matching) then
                    return nil, "face_sources_pending", detail
                end
                pending = pending or detail
            elseif not face and status == "unsupported" then
                unsupported = true
            end
        end
        if face then
            -- Retry a temporarily unreadable preferred source on the next
            -- natural input. Static publication still consumes one receipt.
            if not (self.matching and pending and not self.snapshot) then self.chosen[choice_key] = id end
            -- An NPC projection owns its wrapper. Only detached donor templates
            -- and frozen graph values are reusable.
            if not capture_private then self.snapshots[id], self.proofs[id] = face, proof end
            return face, id, proof
        end
        ::continue::
    end
    if original and not (chosen and pending) then return nil, "original_face" end
    if pending then return nil, "face_sources_pending", pending end
    if missing then return nil, "previous_session_personal_face_unavailable", missing end
    return nil, unsupported and "face_sources_unsupported" or "no_eligible_face_source"
end

return Sources
