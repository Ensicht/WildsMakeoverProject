local Event = {}

-- Gallery actors have no ContextHolder. Their real lifetime is the exact
-- Setupper -> VisualController -> accepted input graph, not a synthetic context.
local function prove(root, controller, setupper, input, token, env, retiring)
    local function id(value)
        assert(value and env.valid(value), "event object unavailable")
        return env.identity(value)
    end
    local function same(a, b) return a ~= nil and b ~= nil and id(a) == id(b) end
    local function field(object, name)
        assert(object and env.valid(object), "event field owner unavailable")
        return object:get_field(name)
    end
    if id(root) ~= token.root or id(controller) ~= token.owner or id(input) ~= token.input then
        return false, "event_identity_changed"
    end
    local function destroy_state()
        local destroyed = field(controller, "_IsDestroy")
        return destroyed == false or retiring and destroyed == true
    end
    local function current()
        return same(env.component(root, "app.EventModelSetupper"), setupper)
            and same(field(setupper, "_VisualController"), controller)
            and same(field(setupper, "_NPCVisualSetting"), input)
            and destroy_state() and field(controller, "_Access") == nil
            and same(field(controller, "_Owner"), root)
            and same(field(controller, "_VisualSetting"), input)
    end
    if not current() then return false, "event_owner_or_input_changed" end
    if id(root) ~= token.root or id(controller) ~= token.owner or id(input) ~= token.input or not current() then
        return false, "event_owner_or_input_changed"
    end
    return true, nil, { root = root, controller = controller, setupper = setupper }
end

function Event.prove(root, controller, setupper, input, token, env)
    return prove(root, controller, setupper, input, token, env, false)
end

-- Retirement-only authority permits a controller already marked for destruction.
-- It never authorizes binding/setters and still requires the full exact graph.
function Event.prove_retirement(root, controller, setupper, input, token, env)
    return prove(root, controller, setupper, input, token, env, true)
end

return Event
