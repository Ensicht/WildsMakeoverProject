-- Optional script is independent of WMP. No file writes or frame hooks.
local function run(gc, mismatch)
    local env = {collectgarbage=gc, rawget=rawget, rawset=rawset, pcall=pcall, type=type, tostring=tostring}
    env._G = env
    local pre, post
    local method = {
        get_num_params=function() return mismatch and 1 or 0 end,
        get_return_type=function() return {get_full_name=function() return "System.Void" end} end
    }
    env.sdk = {
        find_type_definition=function(t)
            assert(t=="app.EnvironmentManager")
            return {get_method=function(_, name)
                assert(name=="evSceneLoadBefore")
                return method
            end}
        end,
        hook=function(v,a,b)
            assert(v==method and not pre)
            pre,post=a,b
        end,
    }
    local boot = assert(loadfile("tools/WMPIncrementalTrial.lua", "t", env))
    boot()
    boot()
    if mismatch then assert(not pre) else
        assert(env.WMPIncrementalTrialStatus=="armed")
        assert(pre()==nil and post(91)==91)
        pre()
    end
    return env.WMPIncrementalTrialStatus
end
local calls = 0
assert(run(function(op,a,b,c)
    calls = calls + 1
    if op=="isrunning" then return false end
    assert(op=="incremental" and a==104 and b==4 and c==0)
    return "generational"
end)=="initialized")
assert(calls==2, "duplicate execution changed shared state")
assert(run(function(op) assert(op=="isrunning") return true end)=="skipped")
assert(run(function() error("missing") end)=="unavailable")
assert(run(nil)=="unavailable")
assert(run(function() error("unused") end,true)=="unavailable")
assert(run(function(op)
    if op=="isrunning" then return false end
    error("incremental not available")
end)=="unavailable")
print("PASS opt-in GC trial, once only, host management check, no periodic hooks")
