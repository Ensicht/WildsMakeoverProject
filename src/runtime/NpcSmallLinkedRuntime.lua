-- Only completed small-Wyverian equipment plans enter this animation list.
local M = {}

function M.new(bind, current, stats)
    local active = {}
    local runtime = {}
    local closed = false
    stats.active, stats.bound, stats.retired, stats.applied = 0, 0, 0, 0
    stats.bind_errors, stats.tick_errors, stats.unreachable, stats.rebinds = 0, 0, 0, 0

    local function retire(entry, row, reason)
        if active[entry] ~= row then return end
        active[entry] = nil
        entry.retire_small_linked = nil
        stats.active, stats.retired = stats.active - 1, stats.retired + 1
        stats.last_retire = reason
    end

    local clear_pose

    function runtime.register(entry, root, transform, carrier, sockets, current_carrier, rebind, options)
        if closed then return false end
        if active[entry] then return true end
        local ok, tick, reset = pcall(bind, root, transform, carrier, sockets, current_carrier, options)
        if not ok or not tick then
            stats.bind_errors = stats.bind_errors + 1
            stats.last_error = not ok and tostring(tick) or "missing linked-leg plan"
            return false
        end
        local row = {tick=tick, reset=reset, rebind=rebind}
        active[entry] = row
        -- Keep the handles with the registered entry's existing scene quarantine.
        entry.small_linked_hold = row
        entry.retire_small_linked = function(restore)
            if restore and current(entry) then clear_pose(entry,row) end
            retire(entry,row,"entry")
        end
        stats.active, stats.bound = stats.active + 1, stats.bound + 1
        return true
    end

    clear_pose = function(entry, row)
        if not row.has_pose then return end
        row.has_pose = nil
        local ok, reason = pcall(row.reset)
        if not ok then
            stats.tick_errors = stats.tick_errors + 1
            stats.last_error = tostring(reason)
            retire(entry,row,"reset_error")
        end
    end

    function runtime.pause()
        for entry, row in pairs(active) do
            if current(entry) then clear_pose(entry,row) else retire(entry,row,"ownership") end
        end
    end

    function runtime.shutdown(restore)
        if closed then return end
        closed = true
        for entry, row in pairs(active) do
            if restore and current(entry) then clear_pose(entry, row) end
            retire(entry, row, "shutdown")
        end
    end

    function runtime.update(measure, now)
        if closed or stats.active == 0 then return end
        local start = measure and os.clock()
        for entry, row in pairs(active) do
            if not current(entry) then
                retire(entry,row,"ownership")
            else
                local ok, result = pcall(row.tick, now)
                if ok and result == "applied" then
                    row.has_pose = true
                    stats.applied = stats.applied + 1
                elseif ok and result == "rebind" then
                    retire(entry,row,"construction_epoch")
                    if row.rebind then
                        stats.rebinds = stats.rebinds + 1
                        row.rebind()
                    end
                elseif not ok or result == "retired" then
                    if not ok then
                        stats.tick_errors = stats.tick_errors + 1
                        stats.last_error = tostring(result)
                        pcall(row.reset)
                    end
                    retire(entry,row,ok and "root" or "tick_error")
                -- A motion frame still being published does not retire its live proxies.
                elseif result ~= "pending" then
                    if result == "unreachable" then stats.unreachable = stats.unreachable + 1 end
                    clear_pose(entry,row)
                end
            end
        end
        if start then
            local seconds = os.clock()-start
            stats.seconds = (stats.seconds or 0)+seconds
            stats.peak_seconds = math.max(stats.peak_seconds or 0,seconds)
            stats.measured = (stats.measured or 0)+1
        end
    end

    function runtime.has_active()
        return stats.active > 0
    end

    return runtime
end

return M
