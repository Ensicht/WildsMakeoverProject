local Backend = {}

function Backend.select(env)
    local installed = env.WMPStaticSession and env.WMPStaticSession.skeleton_installed
    if type(installed) ~= "function" then return nil, "skeleton_detection_unavailable" end
    local bs, ubs = installed("bonesystem"), installed("ubs")
    if bs and ubs then return nil, "skeleton_backend_conflict" end
    return bs and "bonesystem" or ubs and "ubs" or "none"
end

return Backend
