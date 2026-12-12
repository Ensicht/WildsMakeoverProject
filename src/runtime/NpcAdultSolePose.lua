-- Align the same outfit's hunter shoe chain at the live Wyverian ankle.
-- Inputs are transforms in the same world basis after their native solves.
local Sole = {}

local function axes(x, y, z, w)
    local lateral_x = 1 - 2*(y*y + z*z)
    local lateral_z = 2*(x*z - y*w)
    local length = math.sqrt(lateral_x*lateral_x + lateral_z*lateral_z)
    if length <= 1e-8 then
        -- At a vertical side axis the forward axis defines the ground heading.
        lateral_x = 1 - 2*(x*x + y*y)
        lateral_z = -2*(x*z + y*w)
        length = math.sqrt(lateral_x*lateral_x + lateral_z*lateral_z)
    end
    if length > 0 and length < math.huge then
        return lateral_x/length, lateral_z/length
    end
end

local function heading(q)
    return axes(q.x,q.y,q.z,q.w)
end

-- 保留原来的乘加顺序和零项，贴近竖直或含负零时也得到相同的旋转。
local function product(ax,ay,az,aw,bx,by,bz,bw)
    return aw*bx+ax*bw+ay*bz-az*by,
           aw*by+ay*bw+az*bx-ax*bz,
           aw*bz+az*bw+ax*by-ay*bx,
           aw*bw-ax*bx-ay*by-az*bz
end

local function multiply(a, b)
    local x,y,z,w = product(a.x,a.y,a.z,a.w,b.x,b.y,b.z,b.w)
    return {x=x,y=y,z=z,w=w}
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
local function heel_values(driven, rx,ry,rz,rw, ax,az)
    local dx,dy,dz,dw = driven.x,driven.y,driven.z,driven.w
    local bx,bz = axes(dx,dy,dz,dw)
    if not ax or not bx then return end
    local half = math.atan(az*bx-ax*bz, ax*bx+az*bz)*.5
    local x,y,z,w = product(0,math.sin(half),0,math.cos(half),rx,ry,rz,rw)
    return product(-dx,-dy,-dz,dw,x,y,z,w)
end

function Sole.local_heel(reference, driven)
    local rx,ry,rz,rw = reference.x,reference.y,reference.z,reference.w
    local x,y,z,w = heel_values(driven,rx,ry,rz,rw,axes(rx,ry,rz,rw))
    if x then return {x=x,y=y,z=z,w=w} end
end

local function same(a,kind,b)
    return a == b and kind == math.type(b) and (a ~= 0 or 1/a == 1/b)
end

-- 每只鞋只预计算参考朝向。调用方原地改动参考四元数时重新计算，
-- 整数零与浮点零相乘的符号规则不同，正负零也会影响 atan 方向。驱动脚踝始终逐帧求解。
function Sole.bind_heel(reference)
    local rx,ry,rz,rw = reference.x,reference.y,reference.z,reference.w
    local ax,az = axes(rx,ry,rz,rw)
    local tx,ty,tz,tw = math.type(rx),math.type(ry),math.type(rz),math.type(rw)
    return function(driven)
        local x,y,z,w = reference.x,reference.y,reference.z,reference.w
        if not (same(rx,tx,x) and same(ry,ty,y) and same(rz,tz,z) and same(rw,tw,w)) then
            rx,ry,rz,rw = x,y,z,w
            ax,az = axes(x,y,z,w)
            tx,ty,tz,tw = math.type(x),math.type(y),math.type(z),math.type(w)
        end
        return heel_values(driven,rx,ry,rz,rw,ax,az)
    end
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
