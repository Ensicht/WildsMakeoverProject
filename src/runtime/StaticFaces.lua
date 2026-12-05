local Codec = require("WildsMakeoverProject.StaticFaceCodec")
local Identity = require("WildsMakeoverProject.NpcIdentity")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Sources = require("WildsMakeoverProject.Remote.FaceSources")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local Faces = {}
Faces.__index = Faces
local schema = "wmp.static-face.v1"
local function publication_open(api)
    if type(api.peek) ~= "function" then return true end
    local state = api.peek()
    return type(state) == "table" and state.stage == "frozen" and state.publication == nil
end

function Faces.prepare_faces(assembly)
    local plan, api, json = assembly.plan, assembly.api, assembly.json
    local seed = type(plan) == "table" and type(plan.seed) == "number" and math.tointeger(plan.seed)
    if assembly.mode ~= "static" or type(plan) ~= "table" or plan.schema ~= "wmp.static-plan.v1"
        or not seed or seed < 0 or seed > 0xffffffff or seed ~= assembly.seed then
        return nil, "static_face_plan_unavailable"
    end
    if type(api) ~= "table" or type(api.face) ~= "function" or type(json) ~= "table"
        or type(json.load_string) ~= "function" or type(json.dump_string) ~= "function" then
        return nil, "static_face_store_unavailable"
    end
    local choices = plan.face_sources
    if choices == nil and plan.face_sources_empty == true then choices = {} end
    local fixed
    if type(api.early_face_source) == "function" then
        fixed = function(id)
            local bytes, reason, identity = api.early_face_source(id)
            if not bytes then return nil, reason end
            local graph = json.load_string(bytes)
            if not Codec.validate_donor(graph) then return nil, "early_face_graph_invalid" end
            if identity ~= nil and Codec.gender_identity(identity) == nil then return nil, "early_face_identity_invalid" end
            return graph, nil, Codec.gender_identity(identity)
        end
    end
    -- This route only consumes process-frozen personal records and compiled donors.
    local sources, why = Sources.new({sdk={}}, choices, seed, nil, fixed, nil, assembly.previous_personal_faces or {})
    if not sources then return nil, why end
    if plan.face_matching then sources.matching = FaceRules.compile(FaceRules.normalize(plan.face_matching)) end
    local allowed = {}
    for _, id in ipairs(sources.ids) do
        allowed[id] = true
    end
    return setmetatable({api=api, json=json, sources=sources, allowed=allowed, seed=seed,
        whole_personal={}}, Faces)
end

local function proof(receipt)
    return {resolution=receipt.resolution, source_observed_at=receipt.source_observed_at,
        source_role_slot=receipt.source_role_slot}
end

local function decode(self, bytes, actor)
    if type(bytes) ~= "string" then return nil, "invalid_static_face_receipt" end
    local ok, receipt = pcall(self.json.load_string, bytes)
    if not ok or type(receipt) ~= "table" or receipt.schema ~= schema or receipt.actor ~= actor
        or receipt.seed ~= self.seed or not self.allowed[receipt.source] or not Codec.validate_donor(receipt.graph)
        or receipt.gender_identity ~= nil and Codec.gender_identity(receipt.gender_identity) == nil
        or (receipt.resolution and receipt.resolution ~= "verified_stock" and receipt.resolution ~= "previous_session_cache")
        or (receipt.resolution == "previous_session_cache" and (not Sources.is_personal(receipt.source)
            or math.type(receipt.source_observed_at) ~= "integer" or receipt.source_observed_at <= 0
            or receipt.source_role_slot ~= nil and (math.type(receipt.source_role_slot) ~= "integer"
                or receipt.source_role_slot < 0 or receipt.source_role_slot > 2))) then
        return nil, "invalid_static_face_receipt"
    end
    return receipt
end

function Faces:freeze(actual_id, native_female)
    if not Rules.npc_id(actual_id) then return nil, "invalid_static_face_identity" end
    local actor = Identity.author_id(actual_id)
    local bytes, why = self.api.face(actor)
    if bytes then return decode(self, bytes, actor) end
    if why ~= "face_not_frozen" then return nil, why or "static_face_store_unavailable" end
    local graph, source, chosen = self.sources:choose("npc/" .. actor, nil, nil, native_female)
    if not graph then return nil, source, chosen end
    local ok, candidate = pcall(self.json.dump_string, {schema=schema, actor=actor, seed=self.seed,
        source=source, graph=graph, resolution=chosen.resolution,
        source_observed_at=chosen.source_observed_at, source_role_slot=chosen.source_role_slot,
        gender_identity=chosen.gender_identity})
    if not ok or type(candidate) ~= "string" then return nil, "static_face_serialization_failed" end
    if Sources.is_personal(source) and not publication_open(self.api) then
        return nil, "personal_face_publication_closed", {source=source}
    end
    bytes, why = self.api.face(actor, candidate)
    if not bytes then return nil, why or "static_face_store_unavailable" end
    -- Competing callers always consume the same first native receipt.
    local accepted, reason = decode(self, bytes, actor)
    local evidence = accepted and proof(accepted)
    return accepted, reason, evidence
end

-- Called before WMP exposes its private resources. The publisher verifies
-- the stock recipient and voice dependencies before revealing the redirect.
-- A pending result never reserves a path or redirects a VisualSetting.
function Faces:material(state, recipient)
    local asset = type(state) == "table" and Rules.visual_path(state.asset)
    if not asset or not Rules.npc_id(state.npc) or state.gender ~= 1
        or state.canonical and Identity.author_id(state.npc) ~= state.canonical then
        return nil, "invalid_static_face_identity"
    end
    if type(recipient) ~= "table" or recipient.voice_verified ~= true
        or recipient.actor ~= state.npc or Rules.visual_path(recipient.asset) ~= asset then
        return nil, "recipient_voice_unverified"
    end
    if recipient.donor and (#self.sources.ids ~= 1 or self.sources.ids[1] ~= recipient.donor) then
        return nil, "qualification_donor_unverified"
    end
    local receipt, why, detail = self:freeze(state.npc, state.same_gender_face == true or recipient.recipient_identity ~= nil)
    if not receipt then return nil, why, detail end
    if recipient.donor and receipt.source ~= recipient.donor then return nil, "qualification_donor_unverified" end
    if recipient.recipient_identity ~= nil then
        -- Same-sex cosmetic selection keeps the recipient's body and identity.
        -- Recipients without native edits have a verified neutral body graph.
        local ok, bytes = pcall(function()
            return Codec.encode(Codec.merge(receipt.graph, recipient.graph, recipient.recipient_identity))
        end)
        if not ok then return nil, "invalid_recipient_face_graph", detail or proof(receipt) end
        return bytes, receipt.source, detail or proof(receipt)
    end
    local needs_complete = recipient.age_stock_donor or recipient.independent_full_stock_donor
        or recipient.shared_full_stock_donor
    if receipt.resolution == "previous_session_cache" then
        local row = self.sources.previous_personal_faces[receipt.source]
        if needs_complete or row and row.full_appearance and type(self.api.stage_personal_whole_face) == "function" then
            if type(self.api.stage_personal_whole_face) ~= "function" or not row or not row.full_appearance
                or row.observed_at ~= receipt.source_observed_at or row.role_slot ~= receipt.source_role_slot then
                return nil, "native_whole_personal_complete_source_unavailable", detail or proof(receipt)
            end
            local replay = self.whole_personal[receipt.source]
            if not replay then
                local bytes, _, identity, has_body = Codec.replay_full_personal(row.full_appearance, self.api.sha256)
                replay = {bytes=bytes, identity=identity, has_body=has_body}
                self.whole_personal[receipt.source] = replay
            end
            if not replay.bytes or replay.identity ~= receipt.gender_identity then
                return nil, "native_whole_personal_complete_source_unavailable", detail or proof(receipt)
            end
            if not replay.has_body then
                return nil, "native_whole_personal_body_unavailable", detail or proof(receipt)
            end
            return replay.bytes, receipt.source, detail or proof(receipt), true
        end
    elseif receipt.resolution == "verified_stock" and (needs_complete or type(self.api.stage_face) == "function") then
        -- Early sources keep the selected source's full graph, including body
        -- data. The native stage resolves the exact official USER by token.
        return "", receipt.source, detail or proof(receipt)
    elseif needs_complete then
        local reason = recipient.shared_full_stock_donor and "native_shared_selected_donor_stock_unverified"
            or recipient.independent_full_stock_donor and "native_independent_selected_donor_stock_unverified"
            or "native_age_selected_donor_stock_unverified"
        return nil, reason, detail or proof(receipt)
    end
    local identity = Codec.gender_identity(receipt.gender_identity)
    local ok, bytes = pcall(function()
        if recipient.selected_donor_identity == true then
            if identity == nil then return nil end
            return Codec.encode(Codec.merge_selected(receipt.graph, recipient.body, identity))
        end
        return Codec.encode(Codec.merge(receipt.graph, recipient.graph, identity))
    end)
    if ok and bytes == nil then return nil, "selected_donor_gender_identity_unavailable", detail or proof(receipt) end
    if not ok then return nil, "invalid_recipient_face_graph" end
    return bytes, receipt.source, detail or proof(receipt)
end

-- Only after the caller binds the actual native VisualSetting, FixedID and generation.
-- The signed identity stays inside the process and never enters the public report.
function Faces.verify_instance_identity(assembly, row, state, appearance, sdk)
    -- The built-in male head uses one exact compiled source, with no per-actor draw.
    if row.fixed_face_source then return state.source == row.fixed_face_source end
    local recipients = assembly.face_recipients
    local required = row.face_selected_appearance_type or row.independent_full_stock_donor or row.shared_full_stock_donor
        or row.retained_native_age and row.retained_native_age.selected_face
        or recipients and type(recipients.selected_identity_required) == "function"
            and recipients.selected_identity_required(row.asset)
    local api = assembly.api
    local actor = Identity.author_id(row.npc)
    local raw = type(api.face) == "function" and api.face(actor)
    local receipt = type(raw) == "string" and assembly.json.load_string(raw)
    if type(receipt) ~= "table" or receipt.schema ~= schema or receipt.actor ~= actor
        or receipt.seed ~= assembly.seed or receipt.source ~= state.source then
        if required then return nil, "selected_donor_instance_source_unverified" end
        return true
    end
    local frozen = row.same_gender_face and row.face_recipient_identity or Codec.gender_identity(receipt.gender_identity)
    if frozen == nil then
        if required then return nil, "selected_donor_instance_identity_unavailable" end
        return true
    end
    local receiver_type = row.face_selected_appearance_type or row.face_selected_stock_type
    local actual = Codec.read_gender_identity(sdk, appearance,
        receiver_type == "app.characteredit.protagonist.cXXAppearance" and "preset" or "npc")
    if actual ~= frozen then return nil, "selected_donor_instance_identity_mismatch" end
    return true, nil, true
end

return Faces
