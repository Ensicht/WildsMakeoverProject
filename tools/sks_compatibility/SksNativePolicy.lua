-- "pause" preserves the last expression while native sculpt/drivers keep running.
-- "stop" disables automatic expression even before a rig's first sample.
local Policy = {}
local bridge_key = "__WMP_SksCompatibility_v1"
local scanned_revision, pending

local function active_bridge()
    local bridge = rawget(_G, bridge_key)
    if type(bridge) == "table" and bridge.schema == "wmp.sks.compatibility.v1" then return bridge end
end

function Policy.mode(rig)
    if rig.primary then return nil end
    local bridge = active_bridge()
    if bridge and type(bridge.native_sks_mode) == "function" then
        return bridge.native_sks_mode(rig)
    end
end

function Policy.visible_paused(mode, upstream, rig)
    if mode ~= nil then return mode == "pause" end
    return upstream ~= nil and upstream(rig)
end

function Policy.wake()
    local bridge = active_bridge()
    local revision = bridge and bridge.native_face_revision and bridge.native_face_revision()
    if revision == scanned_revision or pending then return false end
    pending = true
    return true
end

function Policy.append_faces(add, filter)
    local bridge = active_bridge()
    local revision = bridge and bridge.native_face_revision and bridge.native_face_revision()
    local faces = revision and bridge.native_faces and bridge.native_faces()
    if faces then
        for _, face in ipairs(faces) do
            -- Each retired or late face is local to one actor.
            pcall(add, face, filter)
        end
    end
    scanned_revision, pending = revision, nil
end

return Policy
