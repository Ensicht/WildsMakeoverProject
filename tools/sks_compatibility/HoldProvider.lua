        -- Some adapters substitute a list of their own immediately before the
        -- loop. Only the caller's original list belongs to the spare batch.
        -- Leave the optional callback in place. Any other use may retain it.
        local list_uses = 1
        if h.occurrences.hold_faces then
            local source = find(h, [=[
if @adapter.hold_faces then @list = @adapter.hold_faces() end
local @seen = {}
]=], v, update)
            assert(source.first < mark.first and source.last < mark.last)
            list_uses = 2
        end
        count(h, update, v.list, list_uses)
