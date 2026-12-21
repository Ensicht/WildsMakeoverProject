-- Hold captures into the spare native buffer. On a successful capture, the
-- owner swaps it with the completed one. Readers therefore never see a
-- partially written pose. This marker belongs only to the private pre table.
-- If the live observer falls back, its three raw fields replace the marker.
local packed_pose = {}
local function read_channels(row)
    if not row or row[1] ~= packed_pose then return row end
    local x, y, z, qx, qy, qz, qw, sx, sy, sz = row[4](row[2],row[3])
    row[4], row[5], row[6] = x, y, z
    row[7], row[8], row[9], row[10] = qx, qy, qz, qw
    row[11], row[12], row[13] = sx, sy, sz
    row[1], row[2], row[3] = x and pending or nil, nil, nil
    return row
end

-- Revision changes are infrequent. Resolve the last result of any removed
-- name before its numeric data can return to the spare pool.
local function finish_rows(values)
    for _, row in pairs(values) do
        if type(row) == "table" then read_channels(row) end
    end
end
