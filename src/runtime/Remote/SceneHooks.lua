local SceneHooks = {}
local specs = {
    { "app.EnvironmentManager", "evSceneLoadBefore", 0, "start" },
    { "app.mcFastTravel", "setupLoadingEvent", 1, "black_start" },
    { "app.PlayerManager", "evSceneLoadEnd", 0, "end" },
    { "app.PlayerManager", "evSceneLoadEnd_FastTravel", 0, "end" },
    { "app.CameraManager", "onSceneLoadFadeIn", 0, "fade_end" },
}

function SceneHooks.install(sdk, handler)
    local methods = {}
    for _, spec in ipairs(specs) do
        local td = assert(sdk.find_type_definition(spec[1]), "missing lifecycle type " .. spec[1])
        local method = assert(td:get_method(spec[2]), "missing lifecycle method " .. spec[2])
        assert(method:get_num_params() == spec[3], "lifecycle signature changed: " .. spec[2])
        assert(method:get_return_type():get_full_name() == "System.Void", "lifecycle return changed")
        methods[#methods + 1] = { method = method, kind = spec[4], label = spec[1] .. "." .. spec[2] }
    end
    local active = false
    for _, item in ipairs(methods) do
        local result = sdk.hook(item.method, function()
            if active and (item.kind == "start" or item.kind == "black_start") then handler(item.kind, item.label) end
        end, function(retval)
            if active and item.kind ~= "start" and item.kind ~= "black_start" then handler(item.kind, item.label) end
            return retval
        end)
        assert(result ~= false, "lifecycle Hook registration failed")
    end
    active = true
    return #methods
end

return SceneHooks
