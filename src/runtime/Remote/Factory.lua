local Factory = {}

function Factory.new(env, native_override)
    local prefix = "WildsMakeoverProject.Remote."
    local modules = {}
    for _, name in ipairs({ "Settings", "Selection", "Catalog", "State", "NativeApi", "HookDriver", "HookInstaller", "SceneHooks", "UI", "GenderAppearance" }) do
        modules[name] = require(prefix .. name)
    end
    modules.Slots = require(prefix .. "VisualSlots")
    modules.Queue = require(prefix .. "ActionQueue")
    local Runtime = require(prefix .. "Runtime")
    return Runtime.new(env, modules, native_override)
end

return Factory
