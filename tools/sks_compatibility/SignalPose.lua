-- The private signal evaluator consumes these fields synchronously. A public
-- pose call still receives ordinary engine values, with its own identity.
function M.signal_pose(holder, addr, name)
    local read = readers[holder.pose]
    local row = read and read(addr, name)
    if row and row[1] == pending then
        if not row[14] then row[14], row[15], row[16] = {}, {}, {} end
        local p, q, s = row[14], row[15], row[16]
        p.x, p.y, p.z = row[4], row[5], row[6]
        q.x, q.y, q.z, q.w = row[7], row[8], row[9], row[10]
        s.x, s.y, s.z = row[11], row[12], row[13]
        return p, q, s
    end
    return holder.pose(addr, name)
end
