-- Align the same outfit's hunter shoe chain at the live Wyverian ankle.
-- Inputs are transforms in the same world basis after their native solves.
local Sole = {}

local function heading(q)
    local lateral_x = 1 - 2*(q.y*q.y + q.z*q.z)
    local lateral_z = 2*(q.x*q.z - q.y*q.w)
    local length = math.sqrt(lateral_x*lateral_x + lateral_z*lateral_z)
    if length <= 1e-8 then
        -- At a vertical side axis the forward axis defines the ground heading.
        lateral_x = 1 - 2*(q.x*q.x + q.y*q.y)
        lateral_z = -2*(q.x*q.z + q.y*q.w)
        length = math.sqrt(lateral_x*lateral_x + lateral_z*lateral_z)
    end
    if length > 0 and length < math.huge then
        return lateral_x/length, lateral_z/length
    end
end

local function multiply(a, b)
    return {
        x=a.w*b.x+a.x*b.w+a.y*b.z-a.z*b.y,
        y=a.w*b.y+a.y*b.w+a.z*b.x-a.x*b.z,
        z=a.w*b.z+a.z*b.w+a.x*b.y-a.y*b.x,
        w=a.w*b.w-a.x*b.x-a.y*b.y-a.z*b.z,
    }
end

local function translate(frame, offset)
    local q, p = frame.q, frame.p
    local x, y, z = offset.x, offset.y, offset.z
    local a,b,c = 2*(q.y*z-q.z*y),2*(q.z*x-q.x*z),2*(q.x*y-q.y*x)
    return {x=p.x+x+q.w*a+q.y*c-q.z*b,
            y=p.y+y+q.w*b+q.z*a-q.x*c,
            z=p.z+z+q.w*c+q.x*b-q.y*a}
end

-- The evaluated Hunter targets own the orientation. These two motion tracks
-- preserve the authored outfit's Instep/Toe translations at full weight.
function Sole.reference(profile, instep, toe)
    local foot = {p={x=0,y=0,z=0},q=profile.foot}
    local front = {p=translate(foot,instep),q=multiply(foot.q,profile.instep)}
    local tip = {p=translate(front,toe),q=multiply(front.q,profile.toe)}
    return {foot,front,tip}
end

-- Compute the heel proxy's rotation relative to the live native ankle.
-- Instep and Toe already carry the source frame in their private binds.
function Sole.local_heel(reference, driven)
    local ax, az = heading(reference)
    local bx, bz = heading(driven)
    if not ax or not bx then return end
    local half = math.atan(az*bx-ax*bz, ax*bx+az*bz)*.5
    local yaw = {x=0,y=math.sin(half),z=0,w=math.cos(half)}
    local inverse = {x=-driven.x,y=-driven.y,z=-driven.z,w=driven.w}
    return multiply(inverse,multiply(yaw,reference))
end

function Sole.fit(reference, ankle)
    local first = reference[1]
    local ax, az = heading(first.q)
    local bx, bz = heading(ankle.q)
    if not ax or not bx then return end
    local c, s = ax*bx + az*bz, az*bx - ax*bz
    local half = math.atan(s,c)*.5
    local ch, sh = math.cos(half), math.sin(half)
    local base, dest = first.p, ankle.p
    local fitted = {}
    for i, source in ipairs(reference) do
        local p, q = source.p, source.q
        local x, z = p.x - base.x, p.z - base.z
        fitted[i] = {
            p = {x=dest.x+c*x+s*z, y=dest.y+p.y-base.y, z=dest.z-s*x+c*z},
            q = {x=ch*q.x+sh*q.z, y=ch*q.y+sh*q.w, z=ch*q.z-sh*q.x, w=ch*q.w-sh*q.y},
        }
    end
    return fitted
end

-- Each value is the lowest point of the reconstructed shoe geometry. A common
-- translation keeps both shoes above their respective contact planes without
-- moving either ankle relative to the solved body.
function Sole.placement(left_floor, left_lowest, right_floor, right_lowest)
    return math.max(left_floor-left_lowest,right_floor-right_lowest)
end

return Sole
