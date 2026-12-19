local Backend = require("WildsMakeoverProject.SkeletonBackend")
local Client = {}

function Client.new(env, initial)
    local provider, reason = Backend.select(env)
    local client
    if provider == "bonesystem" then
        client = require("WildsMakeoverProject.BoneSystemClient").new(env, initial)
    elseif provider == "ubs" then
        client = require("WildsMakeoverProject.UbsClient").new(env, initial)
    else
        client = require("WildsMakeoverProject.OptionalSkeleton").new("none")
        if reason then
            client.response.reason, client.response.backend.status = reason, reason
            local detail
            local probe = env.wmp_visibility_predicate_v1
            if reason == "skeleton_detection_unavailable" and probe and type(probe.session_status) == "function" then
                local ok, status, code = pcall(probe.session_status)
                if ok and type(status) == "string" then
                    detail = status
                    local backend = client.response.backend
                    backend.native_status, backend.win32 = status, code
                    if env.log and env.log.warn then
                        pcall(env.log.warn, "[WMP] WMPStaticSession.dll: " .. status .. " (" .. tostring(code) .. ")")
                    end
                end
            end
            client.dependency_issue = function() return detail or reason end
        end
    end
    client.provider = provider or "none"
    return client
end

return Client
