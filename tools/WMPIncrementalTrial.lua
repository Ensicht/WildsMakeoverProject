-- 可选试验，单独安装到 reframework/autorun。请只在默认的 REF 托管分步模式下测试。
-- 一次影响同一个主 Lua 内的所有 Mod，移除此脚本并重新启动即可还原。
-- 不要求安装 WMP，不注册回调或改写 REF 设置，不启动或停止 Lua 自主回收。
local function apply(gc)
    if type(gc) ~= "function" then return "unavailable" end
    if gc("isrunning") ~= false then return "skipped" end
    -- 大厅实测参数。0 沿用当前步长。仍由宿主决定在哪一帧发起每一步。
    local previous = gc("incremental", 104, 4, 0)
    return "initialized", previous
end
-- REF 会在 autorun 后再应用一次设置。等原生场景加载入口，只在这里尝试一次。
local key = "WMPIncrementalTrialStatus"
if rawget(_G, key) ~= nil then return end
local function note(status, previous)
    rawset(_G, key, status)
    if log and log.info then
        log.info("[WMP GC trial] " .. status .. ", previous=" .. tostring(previous))
    end
end

local function on_loading()
    if rawget(_G, key) ~= "armed" then return end
    rawset(_G, key, "starting")
    local ok, status, previous = pcall(apply, collectgarbage)
    note(ok and status or "unavailable", previous)
end
local function arm()
    local owner = sdk.find_type_definition("app.EnvironmentManager")
    local entry = owner and owner:get_method("evSceneLoadBefore")
    if not entry or entry:get_num_params() ~= 0
        or entry:get_return_type():get_full_name() ~= "System.Void" then return false end
    return sdk.hook(entry, on_loading, function(retval) return retval end) ~= false
end
local ok, ready = pcall(arm)
note(ok and ready and "armed" or "unavailable")
