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
