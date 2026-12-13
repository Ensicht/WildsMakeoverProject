-- Publish a private support curve from the same native template as test110.
local Placement = {}
local path_prefix = "WMPSkeleton/Constraints/WMPAdultSupport"
-- 固定模板随安装包管理，按鞋底计算的曲线只在当前进程中使用。
local template = "$natives/STM/WildsMakeoverProject/Constraints/WMPAdultSupportPlace48.jcns.102"
local curve_offset, curve_end = 0x254, 0x260
local template_key = "cd99e1bbc4f8bc6e"

function Placement.new(files, resource)
    local original
    local published = {}

    return function(lift_m)
        if type(lift_m) ~= "number" or math.abs(lift_m) >= math.huge or lift_m ~= lift_m then return end

        -- The native curve unit is centimetres; use its exact stored float
        -- bits in the private resource name to avoid collisions or rounding.
        local knot = string.pack("<f", lift_m*100)
        local cm = string.unpack("<f", knot)
        if math.abs(cm) >= math.huge then return end
        local token = string.unpack("<I4", knot)
        local existing = published[token]
        if existing then return existing end

        if not original then
            local raw = files.read(template, 816)
            if not raw or #raw ~= 816 or resource.key(raw) ~= template_key then return end
            original = raw
        end
        local name = ("Geometry%08x.jcns"):format(token)
        local path = "$natives/STM/" .. path_prefix .. name .. ".102"
        local bytes = original:sub(1,curve_offset) .. knot:rep(3) .. original:sub(curve_end+1)
        local current = files.read(path, #bytes)
        if current == nil and files.write_new(path, bytes) then current = files.read(path, #bytes) end
        if current ~= bytes then return end
        local plan = {token=token, suffix=name:lower(), metres=cm/100}
        published[token] = plan
        return plan
    end
end

return Placement
