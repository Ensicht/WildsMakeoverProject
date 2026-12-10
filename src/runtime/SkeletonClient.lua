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
            client.dependency_issue = function() return reason end
        end
    end
    client.provider = provider or "none"
    return client
end

return Client
