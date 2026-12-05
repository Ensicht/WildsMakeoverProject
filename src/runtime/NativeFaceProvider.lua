-- The native session stages detached material and admits the corresponding
-- private descendants before exposing their public VisualSetting.
local Provider = {}

function Provider.available(api)
    return type(api.face_inputs) == "function" and type(api.stage_face) == "function"
end

local function stage_row(assembly, faces, row)
    local api = assembly.api
    if row.fixed_face_source then
        local staged, reason = api.stage_face(row.asset, row.fixed_face_source, "")
        if not staged then return nil, reason end
        return row.fixed_face_source
    end
    local bytes, reason = api.face_inputs(row.asset)
    if type(bytes) ~= "string" then return nil, reason or "native_face_recipient_unverified" end
    local proof = assembly.json.load_string(bytes)
    local recipient
    recipient, reason = assembly.face_recipients.stage(row, proof)
    if not recipient then return nil, reason end
    local donor, detail, personal
    bytes, donor, detail, personal = faces:material(row, recipient)
    if not bytes then return nil, donor, detail end
    local staged
    local stage = personal and api.stage_personal_whole_face or api.stage_face
    staged, reason = stage(row.asset, donor, bytes)
    if staged ~= true then return nil, reason or "native_face_material_refused", detail end
    return donor, nil, detail
end

function Provider.stage(assembly, coverage, appearance)
    local diagnostics, faces, unavailable = {}
    for _, row in ipairs(coverage.states) do
        if row.status == "materialized" and row.private_face then
            if not row.fixed_face_source and not faces and not unavailable then
                faces, unavailable = assembly.face_service.prepare_faces(assembly, appearance)
            end
            local source, reason, detail
            if row.fixed_face_source or faces then
                local ok
                ok, source, reason, detail = pcall(stage_row, assembly, faces, row)
                if not ok then source, reason = nil, "native_face_material_failed" end
            else reason = unavailable end
            diagnostics[#diagnostics+1] = {asset=row.asset, npc=row.npc, source=source, reason=reason, detail=detail}
        elseif row.status == "unsupported" and (row.material_reason == "face_lookup_window_unverified"
                or row.material_reason == "face_candidate_qualification_required") then
            diagnostics[#diagnostics+1] = {asset=row.asset, npc=row.npc, reason=row.material_reason,
                qualification=row.face_qualification}
        end
    end
    return diagnostics
end

return Provider
