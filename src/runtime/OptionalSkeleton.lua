-- 基础装备与脸部替换继续使用游戏原生装配。没有前置时不装挂骨钩子。
local Optional = {}
Optional.__index = Optional

function Optional.new(provider)
    return setmetatable({ready=false, missing=true, provider=provider,
        response={ok=true, reason="optional_skeleton_not_installed",
            host={started=false}, backend={provider=provider, available=false, status="not_installed"}}}, Optional)
end

function Optional:request(operation)
    if operation == "configure" then return nil, self.response.reason end
    return self.response
end

return Optional
