-- 基础装备与脸部替换继续使用游戏原生装配。没有前置时不装挂骨钩子。
local Optional = {}
Optional.__index = Optional
local Host = require("WildsMakeoverProject.SkeletonHost")

function Optional.new(provider)
    return setmetatable({ready=false, missing=true, provider=provider,
        response={ok=true, reason="optional_skeleton_not_installed",
            host={started=false}, backend={provider=provider, available=false, status="not_installed"}}}, Optional)
end

function Optional:request(operation, settings)
    if operation == "configure" then return nil, self.response.reason end
    if operation == "npc_reload" or operation == "npc_reload_status" or operation == "npc_reload_cancel" then
        local receipt, reason = Host.npc_reload_request(settings)
        if not receipt then return nil, reason end
        if receipt.variant_only then return nil, self.response.reason end
        receipt.status, receipt.reason = "native_unmodified", self.response.reason
        return {ok=true, reason=receipt.reason, host=self.response.host,
            backend=self.response.backend, npc_reload=receipt}
    end
    return self.response
end

return Optional
