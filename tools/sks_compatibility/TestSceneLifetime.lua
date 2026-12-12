local lifetime = assert(loadfile(arg[1] or "tools/sks_compatibility/SksSceneLifetime.lua"))()
local env, active, compatible, retained, calls = {}, true, true, true, 0
local step
local unpublish = lifetime.install(env, {
    active = function() return active end,
    can_defer = function() return compatible end,
    retained = function() return retained end,
    retire = function()
        calls = calls + 1
        local proof = not step or step() ~= false
        retained = false
        return proof
    end,
})
local api = assert(env.__WMP_SksSceneLifetime_v1)
assert(not lifetime.install(env, {}))
local first = assert(api.begin(19))
assert(api.state(first) == "pending" and calls == 0)
assert(api.drain(first + 1) == nil and calls == 0)
assert(api.drain(first) == "drained" and api.state(first) == "drained" and calls == 1)
assert(api.drain(first) == nil and calls == 1)
assert(api.snapshot().generation == 19 and api.snapshot().drained == 1)
assert(api.begin(20) == 0 and api.state(first) == "unavailable")
retained, compatible = true, false
assert(api.begin(21) == nil and calls == 1)
compatible = true
local second = assert(api.begin(21))
compatible = false
assert(api.drain(second) == "unavailable" and calls == 1 and api.snapshot().failed == 1)
compatible = true
local third = assert(api.begin(22))
step = function()
    assert(api.drain(third) == nil)
    api.cancel(third)
end
assert(api.drain(third) == nil and api.state(third) == "unavailable" and calls == 2)
retained = true
local fourth = assert(api.begin(23))
step = function() error("model lifetime changed") end
assert(api.drain(fourth) == "unavailable" and api.drain(fourth) == nil)
assert(calls == 3 and api.snapshot().reason == "retirement_failed")
retained = true
local fifth = assert(api.begin(24))
step = function() return false end
assert(api.drain(fifth) == "unavailable" and calls == 4 and not retained)
assert(api.snapshot().reason == "retirement_unconfirmed")
active = false
assert(api.begin(25) == nil)
unpublish()
assert(env.__WMP_SksSceneLifetime_v1 == nil)
print("SKS scene lifetime replay passed")

