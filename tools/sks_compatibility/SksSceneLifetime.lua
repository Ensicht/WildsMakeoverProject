-- The caller owns native loading proof. This endpoint owns only SKS references.
local Lifetime = {}
local key = "__WMP_SksSceneLifetime_v1"

function Lifetime.install(env, callbacks)
    if rawget(env, key) ~= nil then return end
    local serial, ticket, generation, phase = 0
    local begun, drained, failed = 0, 0, 0
    local last_generation, last_reason
    local api = { schema = "wmp.sks.scene_lifetime.v1" }

    function api.begin(next_generation)
        if type(next_generation) ~= "number" or not callbacks.active() or not callbacks.can_defer() then
            return
        end
        ticket, generation, phase = nil, nil, nil
        if not callbacks.retained() then return 0 end
        serial, begun = serial + 1, begun + 1
        ticket, generation, phase = serial, next_generation, "pending"
        return ticket
    end

    function api.state(expected)
        if expected ~= nil and ticket == expected then return phase end
        return "unavailable"
    end

    function api.drain(expected)
        if api.state(expected) ~= "pending" then return end
        -- Mark the attempt before entering SKS cleanup, which can invoke native callbacks.
        phase = "draining"
        local ok, complete = pcall(function()
            if not callbacks.active() or not callbacks.can_defer() then return false end
            return callbacks.retire() == true and not callbacks.retained()
        end)
        if ticket ~= expected then return end
        last_generation = generation
        if ok and complete then
            drained, phase, last_reason = drained + 1, "drained", "retired"
        else
            failed, phase = failed + 1, "unavailable"
            last_reason = ok and "retirement_unconfirmed" or "retirement_failed"
        end
        return phase
    end

    function api.cancel(expected)
        if expected ~= nil and ticket == expected then
            ticket, generation, phase = nil, nil, nil
        end
    end

    function api.snapshot()
        return { begun = begun, drained = drained, failed = failed,
            generation = last_generation, reason = last_reason, pending = phase == "pending" }
    end

    rawset(env, key, api)
    return function()
        ticket, generation, phase = nil, nil, nil
        if rawget(env, key) == api then rawset(env, key, nil) end
    end
end

return Lifetime

