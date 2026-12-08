-- 结算差分待办随 action 生灭。一次尝试的托管对象只在这次调用内存在。
local Variant = {}

function Variant.new(services)
    local result = {}

    function result.cancel(state, reason)
        if state.variant_finished then return false end
        state.variant_finished = true
        state.variant = {ok = false, status = reason, attempts = state.variant_attempts or 0}
        return true
    end

    function result.pending(state)
        return not state.variant_finished and services.enabled()
    end

    function result.advance(action, state)
        if state.variant_finished then return false end
        if not services.enabled() or not services.current_scene(state) then
            return result.cancel(state, "result_variant_suspended")
        end

        local now = services.clock()
        if now - state.started > 15 then return result.cancel(state, "result_variant_wait_expired") end
        local phase = services.phase(action)
        if phase == nil or phase == 0 then return false end
        if phase ~= 1 and phase ~= 2 and phase ~= 3 then
            return result.cancel(state, "result_variant_phase_ended")
        end
        if state.variant_next and now < state.variant_next then return false end
        state.variant_next = now + services.interval()

        local actor, reason, terminal = services.observe(action, state)
        if not actor then
            if terminal then return result.cancel(state, reason) end
            return false
        end

        state.variant_attempts = (state.variant_attempts or 0) + 1
        local ok, status, source = services.apply(actor)
        local detail = {ok = ok == true, status = tostring(status), attempts = state.variant_attempts,
            body_id = actor.body_id, avm_source = actor.avm_source, config_source = source, actor = actor.identity}
        if state.variant_attempts == 1 and state.variant_first == nil then state.variant_first = detail end
        state.variant = detail
        if ok or state.variant_attempts >= services.max_attempts() then
            state.variant_finished = true
            return true
        end
        return false
    end

    return result
end

return Variant
