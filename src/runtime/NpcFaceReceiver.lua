local Receiver = {}
local parts = { 3471977595, 2156620752, 639293466, 1274174449 }
local anchors = { "L_UpEyeLidJ_LOD02", "R_UpEyeLidJ_LOD02", "C_upLip_LOD02" }

-- Only an absent authored receiver uses this bounded, instance-local alternative.
-- Root and attachment children are never candidates for stock's all-name copier.
function Receiver.choose(region_root, face, get_component, call)
    local ok, source = call(face, "get_Transform")
    if not ok or not source then return nil, "HC face source joints pending" end
    for _, name in ipairs(anchors) do
        local found, joint = call(source, "getJointByName", name)
        local valid, value = false, false
        if found and joint then valid, value = call(joint, "get_Valid") end
        if not valid or value ~= true then return nil, "HC face source joints pending" end
    end
    local selected, selected_part, selected_driver
    for index, hash in ipairs(parts) do
        local found, part = call(region_root, "getPartsObject", hash)
        local driver
        if found and part and part ~= face and get_component(part, "via.render.Mesh") then
            driver = get_component(part, "via.motion.Motion") or get_component(part, "via.motion.ChildSecondary")
        end
        if driver then
            local read, transform = call(part, "get_Transform")
            local matches = read and transform ~= nil
            if matches then
                for _, name in ipairs(anchors) do
                    local has, joint = call(transform, "getJointByName", name)
                    local valid, value = false, false
                    if has and joint then valid, value = call(joint, "get_Valid") end
                    if not valid or value ~= true then matches = false; break end
                end
            end
            if matches then
                if selected then return nil, "HC face receiver ambiguous" end
                selected, selected_part, selected_driver = index, part, driver
            end
        end
    end
    return selected, selected and "HC face receiver selected" or "HC face receiver pending", selected_part, selected_driver
end

-- Keep the selected slot, object and driver together across reentrant SDK reads.
-- The caller supplies its action/owner/root lifetime proof; no state is retained.
function Receiver.resolve(region_root, face, get_component, call, current)
    local selected, reason, part, driver = Receiver.choose(region_root, face, get_component, call)
    if current(part, selected and parts[selected], driver) ~= true then
        return nil, nil, nil, "HC face receiver context changed"
    end
    if not selected or not part or not driver then
        return nil, nil, nil, selected and "HC face receiver pending" or reason
    end
    return selected, part, driver, reason
end

return Receiver
