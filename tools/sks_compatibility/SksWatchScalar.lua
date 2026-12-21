    local read = reuse_watched == "scalar" and numeric_reader()
    for i, index in ipairs(saved.watched) do
        local key = saved.names[i]
        local prior = reuse_watched and p[key]
        if read then
            if not prior then prior = {}; p[key] = prior end
            local x, y, z, qx, qy, qz, qw, sx, sy, sz = read(animated, index)
            prior[4], prior[5], prior[6] = x, y, z
            prior[7], prior[8], prior[9], prior[10] = qx, qy, qz, qw
            prior[11], prior[12], prior[13] = sx, sy, sz
            prior[1], prior[2], prior[3] = x and pending or nil, nil, nil
        elseif prior then prior[1], prior[2], prior[3] = unpack_pose(animated, index)
        else p[key] = { unpack_pose(animated, index) } end
    end