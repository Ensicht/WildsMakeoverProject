-- WMP owns policy and the numeric ownership table used by BoneSystem's
-- private Lua state. SKS owns discovery, signals, weights and capture.
local M, current = {}, nil

local function capability(key, ...)
    local lease = current and current.lease
    local value = lease and lease[key]
    if type(value) ~= "table" then return end
    for i = 1, select("#", ...) do
        if type(value[select(i, ...)]) ~= "function" then return end
    end
    return value
end

function M.scene_lifetime()
    return capability("lifetime", "begin", "state", "drain", "cancel")
end

function M.scene_face_hold()
    return capability("hold", "capturing", "active")
end

-- 发布集合只在配对变化时重建。原生层只存整数，私有脚本不能操作主 Lua 的对象。
function M.publisher(bindings)
    local publish = bindings and bindings.wmp_sks_publish_face_owners
    if type(publish) ~= "function" then return end
    local active = {}
    return function(face, meshes)
        if not face then active = {} else active[face] = meshes end
        local rows = {}
        for source, receivers in pairs(active) do
            for mesh in pairs(receivers) do
                rows[#rows + 1] = string.pack("<I8I8", source, mesh)
            end
        end
        if publish(table.concat(rows)) ~= true then
            active = {}
            pcall(publish, "")
            error("SKS receiver publication failed")
        end
    end
end

function M.new(env, options)
    local Client = require("WildsMakeoverProject.Extensions.Sks")
    local session = env.WMPStaticSession
    return Client.new(env, options, M.publisher(session and session.bindings), function(owner, on)
        if on and current and current ~= owner then return false end
        if on then current = owner elseif current == owner then current = nil end
        return true
    end)
end

return M
