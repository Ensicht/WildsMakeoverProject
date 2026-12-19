-- 不提供动态库加载器，跨两次新建脚本环境检查函数归属和能力缺失。
local client = assert(loadfile("src/runtime/BoneSystemClient.lua"))()
local guard = assert(loadfile("src/runtime/Compatibility/LifetimeGuard.lua"))()
local function prepare(label)
    local command, count, calls = nil, 0, 0
    local session = {bindings = {}, skeleton_installed = function(id) return id == "bonesystem" end}
    local env = {WMPStaticSession=session, json={
        dump_file=function(_, value) command=value end,
        load_file=function() return {id=command.id, ok=true, reason=label, host={started=true}} end,
    }, package={loadlib=function() calls=calls+1;error("library load") end}}
    local c=client.new(env)
    local result, reason=c:request("status")
    assert(not result and reason=="bonesystem_bridge_unavailable" and c.allow_degraded_startup)
    assert(not command and not c.ready and c:dependency_issue()==reason)
    session.bindings.wmp_bonesystem_bootstrap=function() count=count+1 end
    session.lifetimeguard_status=function() return {loaded=true,available=true} end
    local g=guard.new(env)
    assert(g:start() and g:snapshot().external_loaded)
    return function()
        local response=assert(c:request("status"))
        assert(response.reason==label and c.ready and not c.last_error and not c:dependency_issue() and calls==0)
        return count
    end
end
local first, second=prepare("original"),prepare("reset")
assert(first()==1 and second()==1 and first()==2 and second()==2)
print("PASS isolated native registrations, transient capability loss and recovery")

-- 文件接口不可用时也能通信。收到过期结果、宿主报错或空结果都不能重放请求。
do
    local payload, response, calls, legacy = nil, nil, 0, 0
    local function forbidden() error("unexpected file IO") end
    local bindings = {wmp_bonesystem_bootstrap=function() legacy=legacy+1 end}
    local env={WMPStaticSession={bindings=bindings}, json={load_file=forbidden,dump_file=forbidden,
        dump_string=function(command) payload=command;return "request" end,
        load_string=function(raw) assert(raw=="reply");return response end}}
    local c=client.new(env)
    bindings.wmp_bonesystem_exchange=function(request)
        assert(request=="request")
        calls=calls+1
        if calls==1 then return nil,"bonesystem_not_loaded" end
        if calls==2 then return nil end
        response={id=calls==3 and "old" or payload.id,ok=true,reason="ready",host={started=true}}
        return "reply"
    end
    assert(select(2,c:request("status"))=="bonesystem_not_loaded")
    assert(select(2,c:request("status"))=="skeleton_response_missing")
    assert(select(2,c:request("configure"))=="skeleton_response_missing")
    assert(c:request("report").ok and c.ready and payload.operation=="report")
    assert(c.transport=="memory" and legacy==0 and calls==4)
    assert(c:stop_for_uninstall() and legacy==1 and calls==4)
    assert(select(2,c:request("status"))=="uninstall_pending")
end
print("PASS state-local exchange, stale reply rejection, no file fallback or duplicate dispatch")
