-- REFramework adapter. Hunter lookup hooks are armed only on explicit search.
local NativeApi = {}
NativeApi.__index = NativeApi
local Catalog = require("WildsMakeoverProject.Remote.Catalog")
local FaceCodec = require("WildsMakeoverProject.StaticFaceCodec")

local function required(value, message)
    assert(value, message)
    return value
end
local function address(object) return object and object:get_address() or 0 end
local function int32(value)
    return type(value) == "number" and value % 1 == 0 and value >= -2147483648 and value <= 2147483647
end

function NativeApi.new(sdk_api, value_constructor, slots, trace)
    local self = setmetatable({ sdk = sdk_api, value_constructor = value_constructor, slots = slots, types = {},
        trace = trace or function() end, identity_diagnostics = {} }, NativeApi)
    for _, name in ipairs({ "System.Object", "app.cHunterCreateInfo", "app.ARMOR_SET_ID", "app.ARMOR_SET_ID_WHOLE_BODY",
        "app.cPlayerManageControl", "app.cPlayerManageInfo", "app.cPlayerContextHolder", "app.cHunterContext",
        "app.cPlayerContext", "app.cPlayerModuleNpcJack.STATE", "app.net_session_manager.SESSION_TYPE",
        "app.PlayerDef.NETWORK_POSITION",
        "app.cPlayerManageControl.INSTANTIATE_PHASE" }) do
        self.types[name] = required(sdk_api.find_type_definition(name), "missing type " .. name)
    end
    self.clone_method = required(self.types["System.Object"]:get_method("MemberwiseClone"), "missing MemberwiseClone")
    required(self.types["app.cHunterCreateInfo"]:get_field("ArmorSetID_WholeBody"), "missing visual armor value")
    required(self.types["app.cHunterContext"]:get_field("<CreateInfo>k__BackingField"), "missing context create info")
    for _, name in ipairs({ "_Helm", "_Body", "_Arm", "_Waist", "_Leg", "_Slinger" }) do
        required(self.types["app.ARMOR_SET_ID_WHOLE_BODY"]:get_field(name), "missing slot " .. name)
    end
    self.sessions = {}
    for _, name in ipairs({ "LOBBY", "QUEST", "LINK", "MEMORIES" }) do
        local field = required(self.types["app.net_session_manager.SESSION_TYPE"]:get_field(name), "missing session enum")
        self.sessions[#self.sessions + 1] = field:get_data(nil)
    end
    self.quest_session = self.sessions[2]
    self.no_npc_jack = required(self.types["app.cPlayerModuleNpcJack.STATE"]:get_field("NONE"), "missing NPC state"):get_data(nil)
    self.quest_position = required(self.types["app.PlayerDef.NETWORK_POSITION"]:get_field("QUEST"), "missing quest position"):get_data(nil)
    required(int32(self.quest_position), "invalid quest position")
    self.instance_ready = required(required(self.types["app.cPlayerManageControl.INSTANTIATE_PHASE"]:get_field("EXIST_INSTANCE"), "missing instance state"):get_data(nil), "missing instance enum value")
    return self
end

function NativeApi:make_value(name)
    self.trace("value_begin_" .. name)
    local definition = required(self.types[name], "unsupported value type")
    local value = self.value_constructor(definition)
    self.trace("value_end_" .. name)
    return value
end

function NativeApi:managed(object, name)
    return object ~= nil and self.sdk.is_managed_object(object)
        and object:get_type_definition():get_full_name() == name
end

function NativeApi:guid_key(value)
    self.trace("guid_read_begin")
    if not value or value:get_type_definition():get_full_name() ~= "System.Guid" then return nil end
    -- The binding returns an owned 16-byte ValueType copy, not a live pointer.
    local bytes, any = {}, false
    for i = 0, 15 do
        local byte = value:read_byte(i)
        if byte ~= 0 then any = true end
        bytes[#bytes + 1] = string.format("%02x", byte)
    end
    self.trace("guid_read_end")
    return any and table.concat(bytes) or nil
end

function NativeApi:unbox_int32(value)
    if int32(value) then return value end
    local kind = type(value)
    if kind ~= "userdata" and kind ~= "table" then return nil end
    if not self:managed(value, "System.Int32") then return nil end
    -- SystemArray.get_element calls GetValue, which boxes Int32 elements.
    local number = value:get_field("m_value")
    if int32(number) then return number end
    return nil
end

function NativeApi:identify(control)
    if not self:managed(control, "app.cPlayerManageControl") then return nil, "not_player_control" end
    local info = control:call("get_PlayerInfo")
    if not self:managed(info, "app.cPlayerManageInfo") or info:call("get_IsRequestedDestroy")
        or info:call("get_IsReqeustedUnregister") then return nil, "player_departing" end
    local holder = info:call("get_ContextHolder")
    if not self:managed(holder, "app.cPlayerContextHolder") or holder:call("get_IsDestroyed")
        or holder:call("get_IsMaster") ~= false then return nil, "not_remote_context" end
    local pl = holder:call("get_Pl")
    if not self:managed(pl, "app.cPlayerContext") then
        local detail = type(pl)
        if pl and self.sdk.is_managed_object(pl) then detail = pl:get_type_definition():get_full_name() end
        return self:identity_rejected("not_player_context", control, detail)
    end
    -- IsMasterRow is also true for real remote lobby players. Local ownership
    -- is checked on the holder above and on the matched network user below.
    local member_valid = pl:call("get_MemberIndexValid")
    if member_valid ~= true then
        return self:identity_rejected("member_index_not_valid", control, member_valid)
    end
    local jack = pl:get_field("NpcJack")
    if not jack or jack:get_field("_State") ~= self.no_npc_jack then return nil, "npc_control_or_unknown" end
    local peer_id = self:guid_key(pl:call("get_UniqueID"))
    if not peer_id then return nil, "peer_identity_missing" end
    local network = self.sdk.get_managed_singleton("app.NetworkManager")
    local users = network and network:call("get_UserInfoManager")
    local indices = pl:call("get_MemberIndex")
    if not users or not indices then return nil, "user_table_not_ready" end
    local count = indices:get_size()
    if count < 1 or count > 16 then return nil, "invalid_session_indices" end
    local hunter_id, quest_user, matched_user
    for _, session in ipairs(self.sessions) do
        if type(session) == "number" and session >= 0 and session < count then
            local element = indices:get_element(session)
            local index = self:unbox_int32(element)
            if index == nil then
                return self:identity_rejected("invalid_session_member_value", control, type(element))
            end
            if index >= 0 then
                local user = users:call("searchUser", session, index)
                if user and user:call("get_IsValid") == true then
                    local hid = self:guid_key(user:call("get_HunterId"))
                    local uid = self:guid_key(user:call("get_UserId"))
                    if hid and (peer_id == hid or peer_id == uid) then
                        -- Another session's stale index may refer to a different
                        -- user. Reject self-ownership only for the matched GUID.
                        if user:call("get_IsSelf") ~= false then return nil, "local_user" end
                        if hunter_id and hunter_id ~= hid then return nil, "identity_conflict" end
                        hunter_id = hid
                        matched_user = user
                        if session == self.quest_session then quest_user = user end
                    end
                end
            end
        end
    end
    if not hunter_id then return nil, "peer_user_identity_unproven" end
    local hunter = holder:call("get_Hunter")
    if not self:managed(hunter, "app.cHunterContext") then return nil, "hunter_context_missing" end
    local assignment_id
    if self.needs_assignment_id or self.needs_face_assignment_id or self.live_needs_assignment_id
        or (self.fixed_hunters and next(self.fixed_hunters)) then
        local short = matched_user:call("get_ShortHunterId")
        assignment_id = type(short) == "string" and short:upper() or nil
    end
    return { kind = "remote_player", hunter_id = hunter_id, peer_id = peer_id,
             user = matched_user,
             assignment_id = assignment_id,
             control_key = tostring(address(control)), slot = pl:call("get_StableMemberIndex"),
             info = info, holder = holder, hunter = hunter, player = pl, quest_user = quest_user,
             has_instance = info:call("get_CharacterValid") == true }
end

-- Explicit menu search. No retained players and no per-frame roster scan.
function NativeApi:nearby_hunters(origin)
    local rows, seen = {}, {}
    for _, slot in ipairs(self:loaded_slots()) do
        local ok, row = pcall(function()
            local control = self:control_at(slot)
            local owner = control and self:identify(control)
            if not owner or seen[owner.hunter_id] or self:scene_membership(owner, control) ~= true then return nil end
            local character = owner.info:call("get_Character")
            local root = character and character:call("get_GameObject")
            local transform = root and root:call("get_Transform")
            local p = transform and transform:call("get_Position")
            if not p then return nil end
            local short_id = owner.user:call("get_ShortHunterId")
            local name = owner.user:call("get_PlName")
            if type(short_id) ~= "string" or short_id == "" then return nil end
            seen[owner.hunter_id] = true
            return {hunter_id = short_id:upper(), identity = owner.hunter_id, name = name,
                distance = math.sqrt((p.x-origin.x)^2 + (p.y-origin.y)^2 + (p.z-origin.z)^2)}
        end)
        if ok and row then rows[#rows + 1] = row end
    end
    table.sort(rows, function(a, b)
        if a.distance == b.distance then return a.hunter_id < b.hunter_id end
        return a.distance < b.distance
    end)
    for i = #rows, 11, -1 do rows[i] = nil end
    return rows
end

local LOOKUP_CLOSURE = "app.net_context_manager.cContextManager.<>c__DisplayClass190_0"

local function lookup_method(definition, name, parameters)
    local method = required(definition:get_method(name), "hunter_lookup_contract_unavailable")
    local actual = method:get_param_types()
    required(not method:is_static() and #actual == #parameters, "hunter_lookup_contract_changed")
    for index, expected in ipairs(parameters) do
        required(actual[index]:get_full_name() == expected, "hunter_lookup_contract_changed")
    end
    return method
end

local function lookup_diagnostic_count(diagnostic, key)
    if diagnostic and diagnostic[key] < 255 then diagnostic[key] = diagnostic[key] + 1 end
end

-- Borrow PresenceNative's owned native-handler/delegate correlation. REF Lua
-- delegates receive only a synthetic target; the surrounding native frame
-- supplies the actual response/error and this request's context, never a name.
function NativeApi:prepare_hunter_lookup(thread)
    if self.lookup_contract then return self.lookup_contract end
    local sdk = self.sdk
    required(type(sdk.create_delegate) == "function" and type(sdk.hook) == "function"
        and thread and type(thread.get_id) == "function", "hunter_lookup_callback_unavailable")
    local request_type = required(sdk.find_type_definition("app.NetworkRequestManager"), "hunter_lookup_contract_unavailable")
    local request = required(request_type:get_method("reqSearchUser"), "hunter_lookup_contract_unavailable")
    local params = request:get_param_types()
    required(not request:is_static() and #params == 2 and params[1]:get_full_name() == "System.String",
        "hunter_lookup_contract_changed")
    local action = params[2]
    lookup_method(action, "Invoke", { "System.Boolean", "app.NETWORK_ERROR_CODE" })
    local closure = required(sdk.find_type_definition(LOOKUP_CLOSURE), "hunter_lookup_contract_unavailable")
    for _, name in ipairs({ "callback", "shortId", "<>4__this" }) do
        required(closure:get_field(name), "hunter_lookup_contract_changed")
    end
    local response = required(closure:get_method("<searchUserbyShortId>b__0"), "hunter_lookup_contract_unavailable")
    local types = response:get_param_types()
    required(#types == 3 and types[1]:get_full_name() == "System.Boolean"
        and types[2]:get_full_name() == "System.Int32", "hunter_lookup_contract_changed")
    local failure = lookup_method(closure, "<searchUserbyShortId>b__1", { "app.NETWORK_ERROR_CODE" })
    local errors = required(sdk.find_type_definition("app.NETWORK_ERROR_CODE"), "hunter_lookup_contract_unavailable")
    local not_found = {}
    for _, name in ipairs({ "COMMON_USER_NOT_FOUND", "SERVER_HUNTER_INFO_NOT_FOUND" }) do
        not_found[required(errors:get_field(name), "hunter_lookup_contract_changed"):get_data(nil)] = true
    end
    local utility = required(sdk.find_type_definition("app.NETWORK_REQUEST_LISTTYPE"), "hunter_lookup_contract_unavailable")
        :get_field("UTILITY"):get_data(nil)
    local ended = required(sdk.find_type_definition("app.NETWORK_REQUEST_SEQUENCE"), "hunter_lookup_contract_unavailable")
        :get_field("END"):get_data(nil)
    local frames = {}
    local function install(method, kind)
        local result = sdk.hook(method, function(args)
            local job = self.lookup_job
            local active = job and not job.completed and (job.stage == "waiting" or job.stage == "unknown")
            if not active and next(frames) == nil then return end
            local tid = thread.get_id()
            local stack = frames[tid]
            -- Mask nested calls only inside an already-owned outer boundary.
            if stack then stack[#stack + 1] = false end
            if not active then return end
            local ok, frame = pcall(function()
                local receiver = sdk.to_managed_object(args[2])
                if not receiver or receiver:get_type_definition() ~= closure then return end
                local callback = receiver:get_field("callback")
                if not callback or callback:get_address() ~= job.delegate:get_address() then return end
                local short = receiver:get_field("shortId")
                if type(short) ~= "string" or short:upper() ~= job.id then return end
                return { job = job, kind = kind, context = receiver:get_field("<>4__this"),
                    error_code = kind == "error" and (sdk.to_int64(args[3]) & 0xffffffff) or nil,
                    api_failed = kind == "response" and (sdk.to_int64(args[3]) & 0xff) ~= 0 or false }
            end)
            if ok and frame then
                if not stack then
                    stack = {}
                    frames[tid] = stack
                    stack[1] = frame
                else
                    stack[#stack] = frame
                end
            end
        end, function(value)
            if next(frames) == nil then return value end
            local tid = thread.get_id()
            local stack = frames[tid]
            if stack then
                stack[#stack] = nil
                if #stack == 0 then frames[tid] = nil end
            end
            return value
        end)
        required(result ~= false, "hunter_lookup_hook_failed")
    end
    -- b__1/b__2/b__3 share the same native error body in the inspected build.
    -- Resolve their actual functions; only one hook may own a shared address.
    local error_function = required(failure:get_function(), "hunter_lookup_callback_unavailable")
    for _, name in ipairs({ "<searchUserbyShortId>b__2", "<searchUserbyShortId>b__3" }) do
        required(lookup_method(closure, name, { "app.NETWORK_ERROR_CODE" }):get_function() == error_function,
            "hunter_lookup_error_handler_changed")
    end
    required(not self.lookup_prepare_attempted, "hunter_lookup_callback_unavailable")
    self.lookup_prepare_attempted = true
    install(response, "response")
    install(failure, "error")
    local contract = { request = request, action = action, frames = frames, thread = thread,
        not_found = not_found, utility = utility, ended = ended, boundaries = 2 }
    self.lookup_contract = contract
    return contract
end

function NativeApi:lookup_hunter(id, complete, env)
    if self.lookup_closed then return nil, "closed" end
    if self.lookup_job then return nil, "lookup_busy" end
    if type(id) ~= "string" or id == "" or #id > 128 or id:find("[%c%s]") then return nil, "invalid_hunter_id" end
    required(type(complete) == "function" and type(env) == "table", "hunter_lookup_callback_unavailable")
    local diagnostic = { id = id:upper(), stage = "arming", reason = "pending",
        request_threw = false, receive_count = 0, receive_frame = "none",
        unframed_count = 0, unframed_requesting = false }
    self.last_lookup_diagnostics = diagnostic
    local ok, contract = pcall(self.prepare_hunter_lookup, self, env.thread)
    if not ok then
        diagnostic.stage, diagnostic.reason = "prepare_failed", "hunter_lookup_callback_unavailable"
        return nil, diagnostic.reason
    end
    local job = { id = diagnostic.id, complete = complete, wake = env.wake, stage = "arming",
        requesting = false, diagnostics = diagnostic }
    self.lookup_job = job
    if not contract.delegate then
        local made, delegate = pcall(function()
            local value = required(self.sdk.create_delegate(contract.action, 1), "hunter_lookup_delegate_unavailable"):add_ref()
            value:add(0, function() self:receive_hunter_lookup() end)
            return value
        end)
        if not made then self.lookup_job = nil; return nil, "hunter_lookup_delegate_unavailable" end
        contract.delegate = delegate
    end
    job.delegate = contract.delegate
    return nil, "pending"
end

function NativeApi:receive_hunter_lookup()
    local job, contract = self.lookup_job, self.lookup_contract
    if not job or (job.stage ~= "waiting" and job.stage ~= "unknown") or job.completed then return end
    local tid = contract.thread.get_id()
    local stack = contract.frames[tid]
    local frame = stack and stack[#stack]
    local diagnostic = job.diagnostics
    lookup_diagnostic_count(diagnostic, "receive_count")
    diagnostic.receive_frame = frame and frame.kind or (frame == false and "masked" or "none")
    if not frame or frame.job ~= job then
        lookup_diagnostic_count(diagnostic, "unframed_count")
        diagnostic.unframed_requesting = job.requesting == true
    end
    local read, rows, reason = pcall(function()
        if not frame or frame.job ~= job then return nil, "hunter_lookup_callback_unowned" end
        if frame.kind == "error" then
            if contract.not_found[frame.error_code] then return {}, "not_found" end
            return nil, "native_error_" .. tostring(frame.error_code)
        end
        if frame.api_failed or not frame.context then return nil, "hunter_lookup_response_failed" end
        -- Native b__0 commits SearchResult before invoking our delegate.
        -- Copy it now: another request may overwrite that shared slot later.
        local user = frame.context:call("get_SearchResult")
        if not user then return nil, "hunter_lookup_result_unavailable" end
        local short = user:call("get_RawShortId")
        if type(short) ~= "string" or short:upper() ~= job.id then return nil, "hunter_lookup_id_mismatch" end
        local name = user:call("get_RawHunterName")
        return {{ hunter_id = job.id, name = type(name) == "string" and name or nil }}, "found"
    end)
    job.rows, job.reason = read and rows or nil, read and reason or "hunter_lookup_result_failed"
    job.completed = true
    diagnostic.stage, diagnostic.reason = "completed", job.reason
    if job.wake then job.wake() end
end

-- Only hook arming and completion need scheduled work; waiting does not poll.
function NativeApi:hunter_lookup_has_work()
    local job = self.lookup_job
    return job ~= nil and (job.stage == "arming" or job.completed == true)
end

function NativeApi:update_hunter_lookup()
    local job, contract = self.lookup_job, self.lookup_contract
    if not job then return false end
    if job.completed then
        self.lookup_job = nil
        job.complete(job.rows, job.reason)
        return false
    end
    if job.stage ~= "arming" then return false end
    if contract.boundaries > 0 then contract.boundaries = contract.boundaries - 1; return true end
    local ok, reason = pcall(function()
        local network = self.sdk.get_managed_singleton("app.NetworkManager")
        if not network then return "network_not_ready" end
        local local_network = network:call("get_IsLocalNetwork")
        if local_network ~= false then
            return local_network == true and "local_network_lookup_unsupported" or "network_not_ready"
        end
        local context = network:get_field("_ContextManager")
        if not context or context:call("IsLoginServer") ~= true then return "network_not_ready" end
        local manager = network:call("get_RequestManager")
        if not manager then return "network_not_ready" end
        local other = manager:call("FindTargetRequest", contract.utility)
        if other and other:call("get_Sequence") ~= contract.ended then return "native_queue_busy" end
        job.stage = "waiting"
        job.dispatched = true
        job.diagnostics.stage = "waiting"
        job.requesting = true
        contract.request:call(manager, job.id, job.delegate)
        job.requesting = false
    end)
    if job.requesting then
        job.requesting, job.diagnostics.request_threw = false, true
    end
    if not ok then
        if not job.dispatched then
            self.lookup_job = nil
            job.complete(nil, "hunter_lookup_admission_failed")
            return false
        end
        -- A throwing native invocation may already have submitted. Keep its
        -- delegate and suppress further requests until completion or reset.
        job.stage, job.reason = "unknown", "hunter_lookup_dispatch_unknown"
        job.diagnostics.stage, job.diagnostics.reason = job.stage, job.reason
        job.complete(nil, job.reason)
        return false
    elseif reason then
        self.lookup_job = nil
        job.complete(nil, reason)
        return false
    end
    return job.completed == true
end

function NativeApi:close_hunter_lookup()
    self.lookup_closed, self.lookup_job = true, nil
end

function NativeApi:identity_rejected(reason, control, value)
    -- Bounded scalar evidence from existing calls; never retain a scene object.
    local entry = self.identity_diagnostics[reason]
    if not entry then
        entry = { count = 0, samples = {} }
        self.identity_diagnostics[reason] = entry
    end
    entry.count = entry.count + 1
    if #entry.samples < 4 then
        entry.samples[#entry.samples + 1] = { control = tostring(address(control)),
            value_type = type(value), value = tostring(value):sub(1, 120) }
    end
    return nil, reason
end

function NativeApi:source(info)
    if not self:managed(info, "app.cHunterCreateInfo") then return nil, "invalid_create_info" end
    if info:call("get_IsFittingMode") then return nil, "fitting_mode" end
    local sex = info:call("get_Gender")
    local gender = sex == 1 and "female" or (sex == 0 and "male" or nil)
    if not gender then return nil, "unknown_gender" end
    local snapshot = self.slots.read(info)
    local chest = snapshot._Body
    local body_id
    if chest.id >= 0 and chest.id <= 999 and chest.sub_id >= 0 and chest.sub_id <= 999 then
        body_id = string.format("%s_%03d_%03d2", gender == "female" and "ch03" or "ch02", chest.id, chest.sub_id)
    end
    return { gender = gender, body_id = body_id, slots = snapshot }
end

-- Native outfit events own loading even while their character is hidden/in a
-- tent. Only separate fitting inputs are excluded; do not query render state.
function NativeApi:processing_gate(owner, control, incoming, boundary)
    if self:managed(incoming, "app.cHunterCreateInfo") then
        local fitting = incoming:call("get_IsFittingMode")
        if fitting ~= false then return false, fitting == true and "fitting_mode" or "fitting_unknown" end
    end
    return true
end

-- Match PlayerManager's native branches: quests use the stable member list;
-- field/lobby replicas use MasterFieldManager's stage, not the master's packet
-- context. Quest packet stages may differ without ending the encounter.
function NativeApi:scene_membership(owner, control)
    if not owner and not self:managed(control, "app.cPlayerManageControl") then return nil end
    local info = owner and owner.info or control:call("get_PlayerInfo")
    if not self:managed(info, "app.cPlayerManageInfo") then return nil end
    local holder = owner and owner.holder or (info and info:call("get_ContextHolder"))
    if not self:managed(holder, "app.cPlayerContextHolder")
        or holder:call("get_IsDestroyed") ~= false then return nil end
    local remote = owner and owner.player or (holder and holder:call("get_Pl"))
    if not self:managed(remote, "app.cPlayerContext") then return nil end
    local manager = self.sdk.get_managed_singleton("app.PlayerManager")
    if not manager then return nil, nil, "player_manager_not_ready" end
    local position = manager:call("get_CurrentNetworkPosition")
    if not int32(position) then return nil, nil, "network_position_unknown" end
    if self.quest_position ~= nil and position == self.quest_position then
        local slot = owner and owner.slot or remote:call("get_StableMemberIndex")
        if not int32(slot) or slot < 0 then return nil, nil, "member_index_unknown" end
        local member = manager:call("isQuestMember", slot)
        if type(member) ~= "boolean" then return nil, nil, "quest_membership_unknown" end
        return member, nil, member and "quest_member" or "not_quest_member"
    end
    local stage = remote:call("get_CurrentStage")
    if not int32(stage) or stage < 0 then return nil, nil, "remote_stage_unknown" end
    local field = self.sdk.get_managed_singleton("app.MasterFieldManager")
    local local_stage = field and field:call("get_CurrentStage")
    if not int32(local_stage) or local_stage < 0 then return nil, stage, "field_stage_unknown" end
    return local_stage == stage, stage, "field_stage"
end

function NativeApi:resolve_saved_outfit(row, pending)
    local manager = self.sdk.get_managed_singleton("app.PlayerManager")
    local catalog = manager and manager:call("get_Catalog")
    if not catalog then return nil, "catalog_missing" end
    local lists, lookup = {}, {}
    local key = self:make_value("app.ARMOR_SET_ID")
    return Catalog.resolve_saved(row, function(body, id, sub)
        local family = body:sub(1,4)
        local cached = lookup[body]
        if cached ~= nil then return cached or nil end
        local packages = lists[family]
        if packages == nil then
            local list = catalog:get_field(family == "ch03" and "_FemaleArmorList" or "_MaleArmorList")
            packages = list and list:call("get_ArmorPackages") or false
            lists[family] = packages
        end
        local result
        if packages then
            key:set_field("_ID", id)
            key:set_field("_SubID", sub)
            if packages:call("ContainsKey", key) == true then result = packages:call("get_Item", key) end
        end
        lookup[body] = result or false
        return result
    end, nil, pending)
end

function NativeApi:resolve_outfit(body_id, saved, pending_hint)
    if saved then return self:resolve_saved_outfit(saved, pending_hint) end
    local family, id, sub = body_id:match("^(ch0[23])_(%d%d%d)_(%d%d%d)2$")
    if not family then return nil, "invalid_body_id" end
    local manager = self.sdk.get_managed_singleton("app.PlayerManager")
    local catalog = manager and manager:call("get_Catalog")
    if not catalog then return nil, "catalog_missing" end
    local female = family == "ch03"
    local list = catalog:get_field(female and "_FemaleArmorList" or "_MaleArmorList")
    local packages = list and list:call("get_ArmorPackages")
    if not packages then return nil, "gender_catalog_missing" end
    local pair = self:make_value("app.ARMOR_SET_ID")
    self.trace("catalog_key_fields_begin", body_id)
    pair:set_field("_ID", tonumber(id)); pair:set_field("_SubID", tonumber(sub))
    self.trace("catalog_key_fields_end")
    self.trace("catalog_dictionary_begin")
    if packages:call("ContainsKey", pair) ~= true then return nil, "outfit_not_registered" end
    local package = packages:call("get_Item", pair)
    self.trace("catalog_dictionary_end")
    if not package then return nil, "package_missing" end
    return Catalog.resolve_prefabs(body_id, package)
end

local function registered_packages(catalog, field)
    local list = catalog and catalog:get_field(field)
    local packages = list and list:call("get_ArmorPackages")
    local count = packages and packages:call("get_Count")
    return packages, int32(count) and count >= 0 and count or nil
end

local function native_catalog(api)
    local manager = api.sdk.get_managed_singleton("app.PlayerManager")
    return manager and manager:call("get_Catalog")
end

function NativeApi:catalog_available()
    local catalog = native_catalog(self)
    local _, female = registered_packages(catalog, "_FemaleArmorList")
    local _, male = registered_packages(catalog, "_MaleArmorList")
    -- Both list objects may exist while the dictionaries are still empty.
    return female ~= nil and female > 0 and male ~= nil and male > 0
end

function NativeApi:catalog_registration()
    local catalog = native_catalog(self)
    local female, female_count = registered_packages(catalog, "_FemaleArmorList")
    local male, male_count = registered_packages(catalog, "_MaleArmorList")
    local usable = female_count ~= nil and female_count > 0 and male_count ~= nil and male_count > 0
    return {female_count=female_count, male_count=male_count, female_id=female and address(female),
            male_id=male and address(male), usable=usable}
end

function NativeApi:loading()
    local manager = self.sdk.get_managed_singleton("app.GameFlowManager")
    if not manager then return true end
    return manager:call("get_Loading") ~= false
end

function NativeApi:manual_ready(control)
    if not self:managed(control, "app.cPlayerManageControl") then return false end
    if control:get_field("_InstantiatePhase") ~= self.instance_ready
        or control:get_field("_IsRequestedReloadCreating") ~= false then return false end
    local loader = control:get_field("_HunterLoader")
    return self:managed(loader, "app.cHunterLoader") and loader:get_field("_NowLoading") == false
end

-- 只在菜单产生的显式任务中解析当前复制体。原生请求只换本机模型，
-- 不调用网络分发，也不使用上一次创建留下的 CreateOption。
function NativeApi:reload_context(control, hunter_id)
    local owner, reason = self:identify(control)
    if not owner then return nil, reason end
    if owner.hunter_id ~= hunter_id then return nil, "hunter_changed" end
    if self:loading() then return nil, "game_loading" end
    local same_scene = self:scene_membership(owner, control)
    if same_scene ~= true then return nil, same_scene == false and "different_stage" or "scene_pending" end
    if not owner.has_instance or not self:manual_ready(control) then return nil, "instance_not_ready" end

    local character = owner.info:get_field("<Character>k__BackingField")
    if not self:managed(character, "app.HunterCharacter")
        or address(character:call("get_HunterContext")) ~= address(owner.hunter)
        or character:get_field("_IsFirstEquipBuildEnd") ~= true then return nil, "equipment_not_ready" end
    local root = character:call("get_GameObject")
    if not self:managed(root, "via.GameObject") then return nil, "equipment_not_ready" end

    local original = self:context_info(owner)
    if not self:managed(original, "app.cHunterCreateInfo") then return nil, "create_info_not_ready" end
    local allowed, gate = self:processing_gate(owner, control, original)
    if allowed ~= true then return nil, gate or "fitting_unknown" end
    local source, why = self:source(original)
    if not source then return nil, why end
    if not self:submission_current(control, owner, original, "create")
        or address(owner.info:get_field("<Character>k__BackingField")) ~= address(character)
        or address(character:call("get_GameObject")) ~= address(root) then return nil, "source_changed" end
    return { owner=owner, original=original, source=source, character=character, root=root,
        appearance_key=address(original:call("get_Appearance")) }
end

-- Resolve the stock overload once, on the first explicit refresh. The original
-- arguments and ordinary game hooks are left to the existing native pipeline.
local function reload_method(api)
    if api.explicit_reload_method == nil then
        local ok, method = pcall(function()
            local definition = api.types["app.cPlayerManageControl"]
            local entry = definition:get_method("requestStartReload")
            local option = definition:get_field("_CreateOption")
            if not entry or entry:is_static() or not option or option:is_static()
                or entry:get_return_type():get_full_name() ~= "System.Void" then return nil end
            local parameters = entry:get_param_types()
            if #parameters ~= 2 or parameters[1]:get_full_name() ~= "app.cHunterCreateInfo" then return nil end
            local option_type = parameters[2]:get_full_name()
            if option_type ~= option:get_type():get_full_name() or not option_type:match("^ace%.Bitset`1") then return nil end
            return entry
        end)
        api.explicit_reload_method = ok and method or false
    end
    return api.explicit_reload_method
end

function NativeApi:request_reload(control, ticket, clone, is_current)
    if not ticket or not self:managed(clone, "app.cHunterCreateInfo")
        or address(ticket.original) == address(clone) or clone:call("get_IsFittingMode") ~= false then
        return nil, "invalid_reload_input"
    end
    local method = reload_method(self)
    if not method then return nil, "reload_contract_unavailable" end

    local target, reason = self:source(clone)
    if not target then return nil, reason end
    local appearance = clone:call("get_Appearance")
    local face_required = address(appearance) ~= ticket.appearance_key or target.gender ~= ticket.source.gender
    local desired_face = face_required and FaceCodec.capture_live_face(self.sdk, appearance) or nil

    -- SDK calls while assembling a clone may reenter the lifecycle. Reacquire
    -- the exact owner/input and do not submit an older input for a recycled slot.
    local current, why = self:reload_context(control, ticket.owner.hunter_id)
    if not current then return nil, why end
    if current.owner.control_key ~= ticket.owner.control_key or current.owner.peer_id ~= ticket.owner.peer_id
        or address(current.owner.holder) ~= address(ticket.owner.holder)
        or address(current.original) ~= address(ticket.original)
        or address(current.character) ~= address(ticket.character) or address(current.root) ~= address(ticket.root)
        or current.appearance_key ~= ticket.appearance_key or current.source.gender ~= ticket.source.gender
        or not self.slots.same(current.source.slots, ticket.source.slots)
        or not self:equipment_unchanged(current.original, clone) then return nil, "source_changed" end

    local receipt = { control_key=current.owner.control_key, peer_id=current.owner.peer_id,
        holder_key=address(current.owner.holder), hunter_key=address(current.owner.hunter),
        character_key=address(current.character), root_key=address(current.root),
        gender=target.gender, slots=target.slots, face_required=face_required, face=desired_face }
    if not self:submission_current(control, current.owner, current.original, "create")
        or not self:manual_ready(control) or self:loading() then return nil, "source_changed" end
    if is_current and is_current() ~= true then return nil, "request_superseded" end
    -- A native Void return records submission only. If a binding throws after
    -- entry, its effects are unknown and the caller must not repeat this request.
    local ok = pcall(method.call, method, control, clone, nil)
    if not ok then return nil, "native_reload_outcome_unknown" end
    return receipt
end

local reload_slot_names = { "_Helm", "_Body", "_Arm", "_Waist", "_Leg", "_Slinger" }
local reload_part_codes = { 3, 2, 1, 5, 4, 6 }
-- 仅在显式换装的读回中确认真正的空位。零号装配包也可能含有其他部件。
local function empty_native_slot(api, gender, slot)
    local ok, empty = pcall(function()
        local field = gender == "female" and "_FemaleArmorList" or "_MaleArmorList"
        local packages, count = registered_packages(native_catalog(api), field)
        if not count or count <= 0 then return false end

        local pair = api:make_value("app.ARMOR_SET_ID")
        pair:set_field("_ID", 0)
        pair:set_field("_SubID", 0)
        local contains = packages:call("ContainsKey", pair)
        if contains == false then return true end
        if contains ~= true then return false end

        local package = packages:call("get_Item", pair)
        local getter = package and package:get_type_definition():get_method("get_" .. slot:sub(2))
        if not getter then return false end
        local prefab = getter:call(package)
        if prefab == nil then return true end
        if prefab:call("get_IsEmpty") ~= true then return false end
        local path_getter = prefab:get_type_definition():get_method("get_ResourcePath")
        if not path_getter then return false end
        local path = path_getter:call(prefab)
        return path == nil or path == ""
    end)
    return ok and empty == true
end

local function reload_parts(api, character, slots, gender)
    local parts, known, empty_parts = {}, true, nil
    for index, slot in ipairs(reload_slot_names) do
        local armor = slots[slot]
        local part = character:call("getParts", index-1)
        local name = part and part:call("get_Name")
        parts[slot] = name
        local id, sub, code
        if type(name) == "string" then
            id, sub, code = name:match("^[cm]h0[23]_(%d%d%d)_(%d%d%d)(%d)$")
        end
        if id then
            if tonumber(id) ~= armor.id or tonumber(sub) ~= armor.sub_id or tonumber(code) ~= reload_part_codes[index] then
                return false, parts
            end
        elseif part == nil and armor.id == 0 and armor.sub_id == 0 and empty_native_slot(api, gender, slot) then
            empty_parts = empty_parts or {}
            empty_parts[slot] = true
        elseif part or armor.id >= 0 then
            -- Unknown/custom names are evidence gaps and do not imply wrong equipment.
            known = nil
        end
    end
    return known, parts, empty_parts
end

-- Scalar evidence only. The stock reload may replace the root and character
-- while retaining the same PlayerControl, peer, context and scene.
function NativeApi:read_reload(control, hunter_id, submitted)
    if address(control) == 0 or tostring(address(control)) ~= submitted.control_key then
        return "superseded", {reason="slot_reused"}
    end
    local ticket, why = self:reload_context(control, hunter_id)
    if not ticket then
        local terminal = why == "hunter_changed" or why == "player_departing" or why == "different_stage"
            or why == "not_remote_context" or why == "npc_control_or_unknown" or why == "local_user"
        return terminal and "superseded" or "pending", {reason=why}
    end
    local owner, character, root = ticket.owner, ticket.character, ticket.root
    if owner.peer_id ~= submitted.peer_id or address(owner.holder) ~= submitted.holder_key
        or address(owner.hunter) ~= submitted.hunter_key then return "superseded", {reason="context_owner_changed"} end
    if ticket.source.gender ~= submitted.gender or not self.slots.same(ticket.source.slots, submitted.slots) then
        return "pending", {reason="current_input_unmatched"}
    end
    local part_match, parts, empty_parts = reload_parts(self, character, submitted.slots, submitted.gender)
    local rendered = self:rendered_appearance(character)
    local style = rendered and rendered:call("get_PhysiqueStyle")
    local expected_style = submitted.gender == "female" and 2 or 1
    local face = "unchanged"
    if submitted.face_required then
        if not submitted.face or not rendered then face = "unverified"
        else
            local actual = FaceCodec.capture_live_face(self.sdk, rendered)
            if not actual then face = "unverified"
            else face = FaceCodec.same_live_face(submitted.face, actual) and "matched" or "pending" end
        end
    end
    if not self:submission_current(control, owner, ticket.original, "create")
        or address(owner.info:get_field("<Character>k__BackingField")) ~= address(character)
        or address(character:call("get_GameObject")) ~= address(root)
        or not self:manual_ready(control) then return "pending", {reason="readback_changed"} end
    local evidence = { parts=parts, empty_parts=empty_parts, rendered_physique_style=style, face=face,
        character_changed=address(character) ~= submitted.character_key, root_changed=address(root) ~= submitted.root_key }
    if part_match == false or style and style ~= expected_style or face == "pending" then
        evidence.reason = "render_pending"
        return "pending", evidence
    end
    if not part_match or style == nil or face == "unverified" then
        evidence.reason = "render_readback_unavailable"
        return "unverified", evidence
    end
    return "ready", evidence
end

function NativeApi:clone_with_slots(original, wanted)
    self.trace("clone_begin")
    self.slots.validate(wanted)
    required(self:managed(original, "app.cHunterCreateInfo"), "invalid clone source")
    self.armor_layout = self.armor_layout or self.slots.resolve_layout(self.types)
    local clone = required(self.clone_method:call(original), "clone failed")
    required(self:managed(clone, "app.cHunterCreateInfo") and address(clone) ~= address(original), "clone is not independent")
    clone:add_ref()
    local source = self.slots.read(original)
    required(self.slots.same(source, self.slots.read(clone)), "clone slot mismatch")
    required(address(original:get_field("_Appearance")) == address(clone:get_field("_Appearance")), "clone appearance mismatch")
    for _, name in ipairs({ "_WpID", "_ReserveWpID", "_WpType", "_ReserveWpType" }) do
        required(original:get_field(name) == clone:get_field(name), "clone weapon mismatch")
    end
    self.slots.write_clone(clone, source, wanted, self.armor_layout)
    required(self.slots.same(self.slots.read(clone), wanted), "clone visual write failed")
    for _, name in ipairs({ "_WpID", "_ReserveWpID", "_WpType", "_ReserveWpType", "_AmuletType" }) do
        required(original:get_field(name) == clone:get_field(name), "post-write protected field mismatch " .. name)
    end
    self.trace("clone_end")
    return clone
end

function NativeApi:context_info(owner)
    return owner.hunter:get_field("<CreateInfo>k__BackingField")
end

-- Recheck only the native chain used by this transaction, not the whole roster.
function NativeApi:submission_current(control, owner, expected, kind)
    if not self:managed(control, "app.cPlayerManageControl")
        or address(control:call("get_PlayerInfo")) ~= address(owner.info) then return false, "player_info_changed" end
    if owner.info:call("get_IsRequestedDestroy") ~= false
        or owner.info:call("get_IsReqeustedUnregister") ~= false then return false, "player_departing" end
    if address(owner.info:call("get_ContextHolder")) ~= address(owner.holder)
        or owner.holder:call("get_IsDestroyed") ~= false
        or owner.holder:call("get_IsMaster") ~= false then return false, "context_owner_changed" end
    if address(owner.holder:call("get_Pl")) ~= address(owner.player)
        or address(owner.holder:call("get_Hunter")) ~= address(owner.hunter)
        or owner.player:call("get_MemberIndexValid") ~= true
        or self:guid_key(owner.player:call("get_UniqueID")) ~= owner.peer_id then return false, "hunter_owner_changed" end
    local jack = owner.player:get_field("NpcJack")
    if not jack or jack:get_field("_State") ~= self.no_npc_jack
        or owner.player:call("get_StableMemberIndex") ~= owner.slot then return false, "player_binding_changed" end
    if kind == "create" and address(self:context_info(owner)) ~= address(expected) then
        return false, "create_input_changed"
    end
    return true
end

-- set_Gender runs after the armor byte guard. Verify its protected values too.
function NativeApi:equipment_unchanged(original, clone)
    for _, name in ipairs({ "_WpID", "_ReserveWpID", "_WpType", "_ReserveWpType", "_AmuletType" }) do
        if original:get_field(name) ~= clone:get_field(name) then return false end
    end
    return true
end

function NativeApi:swap_context(owner, clone, expected, control)
    local original = self:context_info(owner)
    if expected and address(original) ~= address(expected) then return nil, "create_input_changed" end
    original:add_ref(); owner.hunter:add_ref()
    owner.hunter:set_field("<CreateInfo>k__BackingField", clone)
    return { hunter = owner.hunter, original = original, replacement = clone, owner = owner, control = control }
end

function NativeApi:restore_context(frame)
    local current = frame.hunter:get_field("<CreateInfo>k__BackingField")
    if address(current) ~= address(frame.replacement) then return false end
    if frame.control and not self:submission_current(frame.control, frame.owner, frame.replacement, "create") then return false end
    frame.hunter:set_field("<CreateInfo>k__BackingField", frame.original)
    return true
end

function NativeApi:control_at(index)
    if not int32(index) or index < 0 then return nil end
    local manager = self.sdk.get_managed_singleton("app.PlayerManager")
    local list = manager and manager:get_field("_PlayerList")
    if not list or index >= list:get_size() then return nil end
    return list:get_element(index)
end

function NativeApi:loaded_slots()
    local result = {}
    local manager = self.sdk.get_managed_singleton("app.PlayerManager")
    local list = manager and manager:get_field("_PlayerList")
    if not list then return result end
    local count = list:get_size()
    required(count <= 512, "unexpected player list size")
    for i = 0, count - 1 do
        local control = list:get_element(i)
        local info = control and control:call("get_PlayerInfo")
        if info and info:call("get_CharacterValid") == true then result[#result + 1] = i end
    end
    return result
end

-- Manual report only. Sampling the current roster prevents an old scalar cache
-- from hiding untracked hunters or the new occupant of a reused control slot.
function NativeApi:report_subjects(records)
    local subjects, summary = {}, {source="current_native_player_list", skipped={}, cached_records=0}
    for _ in pairs(records) do summary.cached_records = summary.cached_records + 1 end
    local manager = self.sdk.get_managed_singleton("app.PlayerManager")
    local list = manager and manager:get_field("_PlayerList")
    if not list then return subjects, summary end
    local count = list:get_size()
    required(count <= 512, "unexpected player list size")
    summary.native_slots = count
    for index=0,count-1 do
        local ok, subject, why = pcall(function()
            local control = list:get_element(index)
            if not control then return nil, "empty_slot" end
            local owner, reason = self:identify(control)
            if not owner then return nil, reason end
            local cached = records[owner.control_key]
            local same = cached and cached.hunter_id == owner.hunter_id
            return {slot=index, key=owner.control_key, hunter_id=owner.hunter_id,
                source=same and cached.source or nil, applied=same and cached.applied or nil,
                suspended=same and cached.suspended or nil,
                suspended_reason=same and cached.suspended_reason or nil,
                tracking_state=not cached and "not_recorded" or (same and "same_hunter" or "different_cached_hunter")}
        end)
        if ok and subject then subjects[#subjects+1] = subject
        else
            local reason = ok and tostring(why or "unknown") or "read_error"
            summary.skipped[reason] = (summary.skipped[reason] or 0) + 1
        end
    end
    return subjects, summary
end

-- Inspect only the already selected mesh. No hierarchy scan or visibility writes.
function NativeApi:mesh_visibility_record(mesh, setting_runtime_type)
    local result = { errors = {} }
    local function read_scalar(object, key, method, field)
        local ok, value = pcall(function()
            if field then return object:get_field(field) end
            return object:call(method)
        end)
        local kind = type(value)
        if ok and (kind == "boolean" or kind == "number" or kind == "string") then
            result[key] = value
        else
            result.errors[#result.errors + 1] = key .. ": " .. (ok and "unavailable" or tostring(value):sub(1, 160))
        end
    end
    local ok, err = pcall(function()
        if not setting_runtime_type then result.skipped = "setting_type_unavailable"; return end
        local go = mesh:call("get_GameObject")
        if not go or not self.sdk.is_managed_object(go) then result.skipped = "mesh_owner_unavailable"; return end
        local setting = go:call("getComponent(System.Type)", setting_runtime_type)
        if not setting or not self.sdk.is_managed_object(setting) then result.skipped = "setting_not_on_mesh_owner"; return end
        result.setting_address = tostring(address(setting))
        result.setting_type = setting:get_type_definition():get_full_name()
        local owned_mesh = setting:call("get_Mesh")
        result.same_mesh = owned_mesh ~= nil and address(owned_mesh) == address(mesh)
        if not result.same_mesh then result.skipped = "setting_owns_different_mesh"; return end
        read_scalar(setting, "visible", "get_Visible")
        read_scalar(setting, "visible_overall", "get_VisibleOverall")
        read_scalar(setting, "visible_manager", "get_VisibleManager")
        read_scalar(setting, "visible_off_trigger", "get_VisibleOffTrigger")
        read_scalar(setting, "visible_off_trigger_temp", nil, "_VisibleOffTriggerTemp")
        read_scalar(setting, "is_visible_state", "get_IsVisibleState")
        read_scalar(setting, "registered", "get_IsRegistMeshSettingController")
        local controller = setting:call("get_Controller")
        result.controller_present = controller ~= nil
        if controller and self.sdk.is_managed_object(controller) then
            result.controller_address = tostring(address(controller))
            result.controller_type = controller:get_type_definition():get_full_name()
            read_scalar(controller, "controller_visible_off_trigger", "get_VisibleOffTrigger")
            read_scalar(controller, "controller_visible", "get_Visible")
            read_scalar(controller, "controller_visible_overall", "get_VisibleOverall")
        end
        result.same_mesh_after = address(setting:call("get_Mesh")) == address(mesh)
        result.mesh_owner_still_same = address(mesh:call("get_GameObject")) == address(go)
    end)
    if not ok then result.errors[#result.errors + 1] = tostring(err):sub(1, 160) end
    return result
end

-- Non-atomic observations are evidence, never proof of an on-screen visibility leak.
function NativeApi.classify_visibility_record(row)
    if row.character_still_same == false or row.control_still_same == false
        or row.player_info_still_same == false or row.hunter_still_same == false then
        return "identity_changed_during_sample"
    end
    if row.is_local and type(row.native_character_visible)=="boolean" and type(row.native_character_visible_after)=="boolean"
        and row.native_character_visible~=row.native_character_visible_after then
        return "visibility_changed_during_sample"
    end
    if type(row.native_draw_off) == "boolean" and type(row.native_draw_off_after) == "boolean"
        and row.native_draw_off ~= row.native_draw_off_after then
        return "visibility_changed_during_sample"
    end
    if type(row.native_in_all_tent) == "boolean" and type(row.native_in_all_tent_after) == "boolean"
        and row.native_in_all_tent ~= row.native_in_all_tent_after then
        return "visibility_changed_during_sample"
    end
    local incomplete = row.character_still_same ~= true or row.control_still_same ~= true
        or row.player_info_still_same ~= true or row.hunter_still_same ~= true
        or type(row.native_draw_off) ~= "boolean" or type(row.native_draw_off_after) ~= "boolean"
        or type(row.native_in_all_tent) ~= "boolean" or type(row.native_in_all_tent_after) ~= "boolean"
        or #(row.errors or {}) > 0 or #row.parts ~= 6
    local enabled = false
    for _, part in ipairs(row.parts) do
        if part.part_still_same == false then return "identity_changed_during_sample" end
        if type(part.mesh_enabled) == "boolean" and type(part.mesh_enabled_after) == "boolean"
            and part.mesh_enabled ~= part.mesh_enabled_after then
            return "visibility_changed_during_sample"
        end
        if part.mesh_found then
            incomplete = incomplete or part.part_still_same ~= true
                or type(part.mesh_enabled) ~= "boolean" or type(part.mesh_enabled_after) ~= "boolean"
            enabled = enabled or part.mesh_enabled == true or part.mesh_enabled_after == true
        end
        incomplete = incomplete or part.read_error ~= nil or part.children_truncated == true or part.child_cycle == true
        local native = part.native_visibility
        if native then
            if native.same_mesh == false or native.same_mesh_after == false or native.mesh_owner_still_same == false then
                return "identity_changed_during_sample"
            end
            incomplete = incomplete or native.skipped ~= nil or #(native.errors or {}) > 0
        end
    end
    if incomplete then return "incomplete_sample" end
    if row.native_draw_off == true and enabled then return "hidden_enabled_observed" end
    return "no_hidden_enabled_observed"
end

-- 仅由手动报告调用；本机与联机共用部位采样，不改变替换资格或显隐。
function NativeApi:sample_character_visibility(row, character, inspect_visible, physique_only)
    row.character_address = tostring(address(character))
    local function sample(output, label, operation)
        local ok, value = pcall(operation)
        if ok and (type(value) == "boolean" or type(value) == "number" or type(value) == "string") then
            output[label] = value
        else
            row.errors[#row.errors + 1] = label .. ": " .. (ok and "unavailable" or tostring(value):sub(1,160))
        end
    end
    sample(row, "native_draw_off", function() return character:call("get_IsDrawOff") end)
    if physique_only then
        local root = character:call("get_GameObject")
        if root then sample(row, "game_object_draw", function() return root:call("get_Draw") end) end
        return
    end
    sample(row, "native_in_all_tent", function() return character:call("get_IsInAllTent") end)
    sample(row, "first_equip_build_end", function() return character:get_field("_IsFirstEquipBuildEnd") end)
    sample(row, "weapon_on", function() return character:get_field("_IsWeaponOn") end)
    if row.first_equip_build_end ~= true then row.skipped_meshes = "equipment_not_ready"; return end
    local go = character:call("get_GameObject")
    if go then sample(row, "game_object_draw", function() return go:call("get_Draw") end) end
    local mesh_type = self.sdk.find_type_definition("via.render.Mesh")
    if not mesh_type then row.skipped_meshes = "mesh_type_unavailable"; return end
    local runtime_type = mesh_type:get_runtime_type()
    local setting_runtime_type
    if inspect_visible or row.native_draw_off == true then
        local ok, value = pcall(function()
            local definition = self.sdk.find_type_definition("app.MeshSetting")
            return definition and definition:get_runtime_type()
        end)
        if ok then setting_runtime_type = value end
        row.mesh_control_diagnostics = inspect_visible and "manual_local_player" or "manual_hidden_only"
    end
    for index = 0, 5 do
        local part = { index = index, mesh_found = false }
        row.parts[#row.parts + 1] = part
        local ok, err = pcall(function()
            local obj = character:call("getParts", index)
            if not obj or not self.sdk.is_managed_object(obj) then part.missing = true; return end
            sample(part, "name", function() return obj:call("get_Name") end)
            sample(part, "draw", function() return obj:call("get_Draw") end)
            local mesh = obj:call("getComponent(System.Type)", runtime_type)
            if not mesh then
                local transform = obj:call("get_Transform")
                local child = transform and transform:call("get_Child")
                local seen = {}
                for _ = 1, 8 do
                    if not child then break end
                    local key = tostring(address(child))
                    if seen[key] then part.child_cycle = true; break end
                    seen[key] = true
                    local child_go = child:call("get_GameObject")
                    mesh = child_go and child_go:call("getComponent(System.Type)", runtime_type)
                    if mesh then break end
                    child = child:call("get_Next")
                end
                if child and not mesh then part.children_truncated = true end
            end
            if mesh then
                part.mesh_found = true
                part.mesh_address = tostring(address(mesh))
                sample(part, "mesh_enabled", function() return mesh:call("get_Enabled") end)
                if inspect_visible or row.native_draw_off == true then
                    part.native_visibility = self:mesh_visibility_record(mesh, setting_runtime_type)
                end
                sample(part, "mesh_enabled_after", function() return mesh:call("get_Enabled") end)
                part.part_still_same = address(character:call("getParts", index)) == address(obj)
            end
        end)
        if not ok then part.read_error = tostring(err):sub(1,160) end
    end
    sample(row, "native_draw_off_after", function() return character:call("get_IsDrawOff") end)
    sample(row, "native_in_all_tent_after", function() return character:call("get_IsInAllTent") end)
end

-- 本机只在写报告时读取，不加入联机状态、随机池、音效或替换流程。
function NativeApi:local_visibility_record()
    local row = { is_local = true, manual_only = true, sample_atomic = false,
        sample_consistency = "incomplete_sample", errors = {}, parts = {} }
    local ok, err = pcall(function()
        if self:loading() ~= false then row.skipped = "loading_or_unknown"; return end
        local manager = self.sdk.get_managed_singleton("app.PlayerManager")
        if not manager then row.skipped = "player_manager_unavailable"; return end
        local info = manager:call("getMasterPlayer")
        if not self:managed(info,"app.cPlayerManageInfo") then row.skipped = "master_unavailable"; return end
        if info:call("get_IsRequestedDestroy") ~= false or info:call("get_IsReqeustedUnregister") ~= false then
            row.skipped = "master_departing"; return
        end
        local holder = info:call("get_ContextHolder")
        if not self:managed(holder,"app.cPlayerContextHolder") or holder:call("get_IsDestroyed") ~= false
            or holder:call("get_IsMaster") ~= true then row.skipped = "master_owner_unconfirmed"; return end
        local character = info:call("get_Character")
        if not self:managed(character,"app.HunterCharacter") then row.skipped = "character_unavailable"; return end
        row.player_info_address, row.holder_address = tostring(address(info)), tostring(address(holder))
        local function optional(label, operation)
            local success, value = pcall(operation)
            if success and (type(value)=="string" or type(value)=="number" or type(value)=="boolean") then row[label]=value
            else row.errors[#row.errors+1]=label..": "..(success and "unavailable" or tostring(value):sub(1,160)) end
        end
        optional("player_name",function() return holder:call("get_Pl"):call("get_PlayerName") end)
        optional("native_character_visible",function() return character:call("isVisible") end)
        local context_ok,context_error=pcall(function()
            local hunter = holder:call("get_Hunter")
            if self:managed(hunter,"app.cHunterContext") then
                local create = self:context_info({hunter=hunter})
                if self:managed(create,"app.cHunterCreateInfo") then
                    local read, slots = pcall(self.slots.read,create)
                    if read then row.current_armor=slots end
                    optional("current_gender_value",function() return create:call("get_Gender") end)
                    optional("fitting_mode",function() return create:call("get_IsFittingMode") end)
                    optional("weapon_type",function() return create:get_field("_WpType") end)
                    optional("weapon_id",function() return create:get_field("_WpID") end)
                end
            end
        end)
        if not context_ok then row.errors[#row.errors+1]="create_context: "..tostring(context_error):sub(1,160) end
        self:sample_character_visibility(row,character,true)
        optional("native_character_visible_after",function() return character:call("isVisible") end)
        row.character_still_same = address(info:call("get_Character"))==address(character)
        row.control_still_same = address(manager:call("getMasterPlayer"))==address(info)
        row.player_info_still_same = row.control_still_same and info:call("get_IsRequestedDestroy")==false
            and info:call("get_IsReqeustedUnregister")==false
        row.hunter_still_same = address(info:call("get_ContextHolder"))==address(holder)
            and holder:call("get_IsDestroyed")==false and holder:call("get_IsMaster")==true
        row.sample_consistency = NativeApi.classify_visibility_record(row)
    end)
    if not ok then row.errors[#row.errors+1]=tostring(err):sub(1,256) end
    return row
end

-- A native input can already be female while its live render controller still
-- holds the previous male body. Observe the controller without requiring a WMP record.
function NativeApi:rendered_appearance(character)
    local controller = character:call("get_CharaMakeController")
    if not self:managed(controller, "app.mcCharaMakeController") then return nil end
    local root = address(character:call("get_GameObject"))
    if root == 0 or address(controller:call("get_Owner")) ~= root then return nil end
    local appearance = controller:call("get_HunterAppearance")
    if not appearance or not self.sdk.is_managed_object(appearance) then return nil end
    if address(character:call("get_CharaMakeController")) ~= address(controller)
        or address(controller:call("get_HunterAppearance")) ~= address(appearance)
        or address(controller:call("get_Owner")) ~= root then return nil end
    return appearance
end

function NativeApi:read_rendered_physique(character)
    local appearance = self:rendered_appearance(character)
    local style = appearance and appearance:call("get_PhysiqueStyle")
    if style == 1 or style == 2 then return style end
end

-- Called only by the user's report action. No writes, cache ownership or hooks.
function NativeApi:visibility_record(record, physique_only)
    local row = { slot = record.slot, control_key = record.key, hunter_id = record.hunter_id,
        tracking_state=record.tracking_state, suspended=record.suspended, suspended_reason=record.suspended_reason,
        replacement = record.applied, errors = {}, parts = {},
        sample_consistency = "incomplete_sample", sample_atomic = false }
    local function sample(output, label, operation)
        local ok, value = pcall(operation)
        if ok then
            local kind = type(value)
            if kind == "boolean" or kind == "number" or kind == "string" then
                output[label] = value
            elseif value == nil then
                row.errors[#row.errors + 1] = label .. ": unavailable"
            else
                row.errors[#row.errors + 1] = label .. ": non-scalar result"
            end
        else
            row.errors[#row.errors + 1] = label .. ": " .. tostring(value):sub(1, 160)
        end
    end
    local control = self:control_at(record.slot)
    if not control or tostring(address(control)) ~= record.key then row.skipped = "slot_reused"; return row end
    local owner, reason = self:identify(control)
    if not owner or owner.hunter_id ~= record.hunter_id then row.skipped = reason or "hunter_changed"; return row end
    -- Manual report only. Keep scene evidence separate from mesh consistency.
    local ok_scene, same_scene, scene_stage, scene_rule = pcall(self.scene_membership, self, owner, control)
    row.scene_membership = ok_scene and { same_scene = same_scene, stage = scene_stage, rule = scene_rule }
        or { error = tostring(same_scene):sub(1, 160) }
    if not physique_only then
        sample(row, "player_name", function() return owner.holder:call("get_Pl"):call("get_PlayerName") end)
    end
    row.source_gender = record.source and record.source.gender
    row.source_body_id = record.source and record.source.body_id
    local create = self:context_info(owner)
    if create then
        sample(row, "current_gender_value", function() return create:call("get_Gender") end)
        if not physique_only then
            local ok, slots = pcall(function() return self.slots.read(create) end)
            if ok then row.current_armor = slots end
            sample(row, "fitting_mode", function() return create:call("get_IsFittingMode") end)
            sample(row, "weapon_type", function() return create:get_field("_WpType") end)
            sample(row, "weapon_id", function() return create:get_field("_WpID") end)
        end
    end
    local info = control:call("get_PlayerInfo")
    if not physique_only then
        sample(row, "network_visible", function() return info:get_field("_IsVisibleUserInNetwork") end)
        sample(row, "instantiate_phase", function() return control:get_field("_InstantiatePhase") end)
    end
    if not owner.has_instance or not self:manual_ready(control) then row.skipped = "instance_not_ready"; return row end
    local character = info:get_field("<Character>k__BackingField")
    if not self:managed(character, "app.HunterCharacter") then row.skipped = "character_unavailable"; return row end
    self:sample_character_visibility(row, character, false, physique_only)
    if row.skipped_meshes then return row end
    local physique_ok, physique = pcall(self.read_rendered_physique, self, character)
    if physique_only then
        sample(row, "native_draw_off_after", function() return character:call("get_IsDrawOff") end)
    end
    row.character_still_same = address(info:get_field("<Character>k__BackingField")) == address(character)
    row.control_still_same = address(self:control_at(record.slot)) == address(control)
    row.player_info_still_same = address(control:call("get_PlayerInfo")) == address(info)
    if row.control_still_same and row.player_info_still_same and row.character_still_same then
        local final_owner = self:identify(control)
        row.hunter_still_same = final_owner ~= nil and final_owner.hunter_id == record.hunter_id
    end
    if row.hunter_still_same then
        row.rendered_physique_style = physique_ok and physique or nil
        row.rendered_physique_status = row.rendered_physique_style and "observed" or "unavailable"
    else
        row.rendered_physique_status = "identity_changed"
    end
    row.sample_consistency = NativeApi.classify_visibility_record(row)
    return row
end

return NativeApi
