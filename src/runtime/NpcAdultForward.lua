local Module = {}

local function valid_address(value)
    return math.type(value) == "integer" and value > 0
end

local function micrometers(value)
    if type(value) == "number" and math.abs(value) < math.huge then
        return math.tointeger(math.floor(value * 1000000 + .5))
    end
end

function Module.new(load)
    local bindings, bind, unbind, counts = {}

    local function retire(entry)
        local current = bindings[entry]
        if not current then return true end
        local ok, status = pcall(unbind, current.rig, current.ticket)
        if not ok or (status ~= 1 and status ~= -5) then return false end
        bindings[entry] = nil
        return true
    end

    local function reset()
        local clean = true
        for entry in pairs(bindings) do
            if not retire(entry) then clean = false end
        end
        return clean
    end

    local function sync(entry, target, shifts)
        local left = shifts and micrometers(shifts.L)
        local right = shifts and micrometers(shifts.R)
        if not (target and valid_address(target.rig) and valid_address(target.transform)
            and valid_address(target.motion) and valid_address(target.left) and valid_address(target.right)
            and target.left ~= target.right and left and right and (left ~= 0 or right ~= 0)) then
            return retire(entry) and "not_needed" or "retire_failed"
        end
        local current = bindings[entry]
        if current and current.resource == target.resource and current.rig == target.rig
            and current.transform == target.transform and current.motion == target.motion
            and current.left == target.left and current.right == target.right
            and current.left_um == left and current.right_um == right then return "bound" end
        if not retire(entry) then return "retire_failed" end
        if bind == nil then
            local ok, apply, release, observe = pcall(load)
            bind = ok and type(apply) == "function" and type(release) == "function" and apply or false
            unbind = bind and release or nil
            counts = bind and type(observe) == "function" and observe or nil
        end
        if not bind then return "native_unavailable" end
        local ok, ticket = pcall(bind, target.rig, target.transform, target.motion, target.left, target.right, left, right)
        if not ok or math.type(ticket) ~= "integer" then return "native_failed" end
        if ticket == -20 then return "retry" end
        -- Let the existing owner retire its own ticket.
        if ticket == -4 then return "rig_in_use" end
        if ticket <= 0 then return "native_" .. tostring(ticket) end
        bindings[entry] = {rig=target.rig,transform=target.transform,motion=target.motion,
            left=target.left,right=target.right,resource=target.resource,left_um=left,right_um=right,ticket=ticket,
            root=target.root,npc=entry.npc_id}
        return "bound"
    end

    local function snapshot()
        local rows = {}
        if not counts then return rows end
        for _,current in pairs(bindings) do
            local ok, status, left, right = pcall(counts,current.rig,current.ticket)
            if ok and status == 1 and math.type(left) == "integer" and math.type(right) == "integer" then
                rows[#rows+1] = {root=current.root,npc=current.npc,motion=current.motion,rig=current.rig,
                    left=left,right=right,left_um=current.left_um,right_um=current.right_um,ticket=current.ticket}
            end
        end
        return rows
    end

    return {sync=sync,retire=retire,reset=reset,snapshot=snapshot}
end

return Module
