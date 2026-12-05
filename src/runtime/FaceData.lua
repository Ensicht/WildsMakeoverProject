-- Once per stock call; never changes author JSON or searches the scene.
local Module = {}
local hashes = { 3471977595, 2156620752, 639293466, 1274174449 }

function Module.prepare(root, data, component, call, selector)
    if type(data) ~= "table" or data.BindFace ~= true or data.Enable == false then return data, "authored" end
    local region = component(root, "app.CharacterEditRegionRoot")
    if not region then
        local ok, value = call(component(root, "app.CharacterEditRegion"), "getRoot")
        if ok then region = value end
    end
    if not region then return data, "region_not_ready" end
    local hash = hashes[data.BindPart or 1]
    if not hash then return data, "authored" end
    local found, part = call(region, "getPartsObject", hash)
    if found and part and (component(part, "via.motion.Motion") or component(part, "via.motion.ChildSecondary")) then
        return data, "authored"
    end
    local read, face = call(region, "getPartsObject", 935285574)
    if not read or not face then return data, "face_not_ready" end
    local selected, reason = selector.choose(region, face, component, call)
    if not selected then return data, reason end
    local output = {}
    for key, value in pairs(data) do output[key] = value end
    output.BindPart = selected
    return output, "fallback_" .. selected
end

return Module
