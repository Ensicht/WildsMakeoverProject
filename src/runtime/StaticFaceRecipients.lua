-- Qualification recipients are copied from the fixed official resources.
-- The proof of installed resolution and the lookup window comes from the
-- resource provider. The resulting file contains no hunter voice nodes.
local Identity = require("WildsMakeoverProject.NpcIdentity")
local data = require("WildsMakeoverProject.StaticFaceRecipientData")
local Recipients = {}

local function matches_private_generation(row, proof)
    if type(proof) ~= "table" then return false end
    local token = row.face_generation
    local face, equipment = proof.private_face, proof.private_equipment
    return row.gender == 1 and type(token) == "string" and #token == 32 and token:match("^[%da-f]+$")
        and proof.asset == row.asset and proof.npc == row.npc and proof.canonical == row.canonical
        and proof.fixed_id == row.face_fixed_id and proof.source_visual_sha256 == row.source_visual_sha256
        and proof.template_visual_sha256 == row.face_template_visual_sha256
        and type(face) == "string" and type(equipment) == "string"
        and face == row.face_template_path and equipment == row.face_template_equipment
        and row.private_face == face:gsub("_Face%.user%.3$", "_" .. token .. "_Face.user.3")
        and row.private_equipment == equipment:gsub("_Equip%.user%.3$", "_" .. token .. "_Equip.user.3")
end

local function matches_hunter_head(row, proof)
    return type(proof) == "table" and type(row.hunter_face_prefab) == "string"
        and row.hunter_face_prefab == proof.hunter_face_prefab
end

local function independent_recipient(row, proof)
    local selected = row.independent_head_policy == "selected_donor_hidden_driver" and row.native_head_hidden == true
        or (row.independent_head_policy == "selected_visible_donor" or row.independent_head_policy == "selected_hunter_donor")
            and matches_hunter_head(row, proof)
    if not selected or not matches_private_generation(row, proof)
        or proof.fixed_id ~= row.preserved_native_fixed_id or type(proof.inputs) ~= "table"
        or proof.package_policy ~= row.retained_head_package_policy or proof.native_package ~= row.retained_head_package
        or proof.native_appearance ~= (row.preserved_native_appearance_uri or "") then
        return nil, "independent_face_recipient_unverified"
    end
    local head = "natives/STM/" .. row.preserved_native_face_uri .. ".18"
    local sources = {head,row.retained_head_package}
    if row.independent_core_prefab then
        sources[#sources+1] = "natives/STM/" .. row.independent_core_prefab .. ".18"
    end
    if row.preserved_native_appearance_uri then
        sources[#sources+1] = "natives/STM/" .. row.preserved_native_appearance_uri .. ".3"
    end
    for _, path in ipairs(sources) do
        local digest = proof.inputs[path]
        if type(digest) ~= "string" or #digest ~= 64 or not digest:match("^[%da-f]+$") then
            return nil, "independent_face_input_unverified"
        end
    end
    local whole = row.independent_full_stock_donor == true
    if whole ~= (proof.independent_full_stock_donor == true) then
        return nil, "independent_stock_donor_route_unverified"
    end
    if whole then
        return {actor=row.npc, asset=row.asset, independent_full_stock_donor=true, voice_verified=true}
    end
    local body = proof.recipient_body
    if type(body) ~= "table" or math.type(body.root) ~= "integer"
        or (body.root > 0) ~= (row.preserved_native_appearance_uri ~= nil) then
        return nil, "native_head_recipient_body_unverified"
    end
    if body.root == 0 and (body.nodes == nil or type(body.nodes) == "table" and not next(body.nodes)) then body.nodes = {} end
    if type(body.nodes) ~= "table" or body.root ~= #body.nodes then
        return nil, "native_head_recipient_body_unverified"
    end
    return {actor=row.npc,asset=row.asset,selected_donor_identity=true,body=body,voice_verified=true}
end

local function age_recipient(row, proof)
    local retained = row.retained_native_age
    if type(retained) ~= "table" or not retained.selected_face
        or proof.fixed_id ~= retained.fixed_id or not matches_private_generation(row, proof) then
        return nil, "native_age_face_recipient_unverified"
    end
    return {actor=row.npc, asset=row.asset, age_stock_donor=true, voice_verified=true}
end

function Recipients.stage(row, proof)
    if type(row) == "table" and row.same_gender_face then
        if not matches_private_generation(row, proof) or not matches_hunter_head(row, proof)
            or type(proof.recipient_graph) ~= "table" or math.type(row.face_recipient_identity) ~= "integer" then
            return nil, "female_face_recipient_unverified"
        end
        return {actor=row.npc, asset=row.asset, graph=proof.recipient_graph, voice_verified=true,
            recipient_identity=row.face_recipient_identity}
    end
    if type(row) == "table" and row.small_wyverian and row.hunter_face_prefab then
        local small = row.small_wyverian
        if type(small) ~= "table" or row.independent_full_stock_donor ~= true
            or not matches_private_generation(row, proof) or not matches_hunter_head(row, proof)
            or proof.fixed_id ~= small.fixed_id or proof.independent_full_stock_donor ~= true then
            return nil, "small_wyverian_hunter_face_recipient_unverified"
        end
        return {actor=row.npc, asset=row.asset, independent_full_stock_donor=true, voice_verified=true}
    end
    if type(row) == "table" and type(proof) == "table" and proof.age_stock_donor == true then
        return age_recipient(row, proof)
    end
    if type(row) == "table" and row.retained_head_package_policy and type(proof) == "table"
        and proof.retained_head_face == true then
        return independent_recipient(row,proof)
    end
    local entry = type(row) == "table" and data[row.asset]
    -- The receiver is state-specific. A person may share the selected donor across native IDs.
    if not entry or entry.actor ~= row.npc or row.canonical ~= Identity.author_id(entry.actor) or row.gender ~= 1
        or row.source_visual_sha256 ~= entry.source_visual_sha256 then
        return nil, "native_face_recipient_unverified"
    end
    local visible = row.shared_native_head_policy == "selected_visible_donor"
        and matches_hunter_head(row, proof) and matches_private_generation(row, proof)
    if row.face_generation then
        local generation = row.face_generation
        if type(generation) ~= "string" or #generation ~= 32 or not generation:match("^[%da-f]+$")
            or row.face_fixed_id ~= entry.fixed_id or row.face_template_equipment ~= entry.private_equipment
            or row.face_template_path ~= entry.private_face
            or (not visible and row.face_template_visual_sha256 ~= entry.visual_sha256)
            or row.private_equipment ~= entry.private_equipment:gsub("_Equip%.user%.3$", "_" .. generation .. "_Equip.user.3")
            or row.private_face ~= entry.private_face:gsub("_Face%.user%.3$", "_" .. generation .. "_Face.user.3") then
            return nil, "native_face_generation_unverified"
        end
    elseif row.private_face ~= entry.private_face or row.private_equipment ~= entry.private_equipment
        or row.visual_sha256 ~= entry.visual_sha256 then
        return nil, "native_face_recipient_unverified"
    end
    if type(proof) ~= "table" or proof.asset ~= row.asset or proof.fixed_id ~= entry.fixed_id
        or proof.source_visual_sha256 ~= entry.source_visual_sha256 then
        return nil, "native_face_recipient_unverified"
    end
    if type(proof.inputs) ~= "table" then return nil, "face_recipient_inputs_unverified" end
    for path, digest in pairs(entry.inputs) do
        if proof.inputs[path] ~= digest then return nil, "face_recipient_inputs_unverified" end
    end
    if entry.shared_full_stock_donor or row.shared_full_stock_donor or proof.shared_full_stock_donor then
        local hidden = row.native_head_hidden == true and row.shared_native_head_policy == "selected_donor_with_native_head_hidden"
        if entry.shared_full_stock_donor ~= true or row.shared_full_stock_donor ~= true
            or proof.shared_full_stock_donor ~= true or not row.face_generation or not (hidden or visible)
            or not entry.body or entry.body.root ~= 0 then return nil, "shared_face_body_route_unverified" end
        return {actor=entry.actor, asset=row.asset, shared_full_stock_donor=true, voice_verified=true}
    end
    -- Inputs retain the original FixedID, dialogue catalog/container and bank.
    -- A paired in-game voice readback is still required for qualification.
    return {actor=entry.actor, asset=row.asset, graph=entry.graph, body=entry.body,
        selected_donor_identity=entry.selected_donor_identity, voice_verified=true}
end

function Recipients.selected_identity_required(asset)
    local entry = data[asset]
    return entry ~= nil and entry.selected_donor_identity == true
end

function Recipients.read(row, proof)
    if type(proof) ~= "table" or proof.lookup_unread ~= true then return nil, "face_lookup_window_unverified" end
    local recipient, reason = Recipients.stage(row, proof)
    if recipient then recipient.lookup_unread = true end
    return recipient, reason
end

return Recipients
