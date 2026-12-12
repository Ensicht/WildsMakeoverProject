-- Original adult floor-sit playback on the small-Wyverian Ground Sit clock.
local M = {}
local data, attempted

local function track_data(metrics)
    if not attempted then
        attempted = true
        -- BoneSystem owns a separate Lua state with a different package path.
        -- Load the bundled timeline from the same directory as this module.
        local ok, result = pcall(function()
            return assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcSmallGroundSitData.lua"))()
        end)
        if ok then data = result
        elseif metrics then metrics.ground_data_error = tostring(result) end
    end
    return data
end

function M.bind(motion, read, metrics)
    local last, bridge, output, seated
    return function()
        local layer = read(motion, "getLayer(System.UInt32)", 0)
        local bank = layer and math.tointeger(read(layer, "get_MotionBankID"))
        -- Temporary read failures are not a native action change.
        if not bank then return output, seated end
        if bank ~= 1020 then
            last, bridge, output, seated = nil, nil, nil, nil
            return
        end
        local id = math.tointeger(read(layer, "get_MotionID"))
        if not id then return output, seated end
        local tracks = track_data(metrics)
        local route = tracks and tracks.primary[tostring(id)]
        if not route then
            last, bridge, output, seated = nil, nil, nil, nil
            return
        end
        seated = true
        local frame = read(layer, "get_Frame")
        if type(frame) ~= "number" or frame ~= frame or math.abs(frame) == math.huge then
            return output, true
        end
        local kind = route[1]
        local clip = data.clips[kind]
        local time = math.max(0, math.min(1, frame / route[2])) * (#clip.frames-1)
        local first = math.floor(time)
        local pose = {kind=kind, clip=clip, bones=data.bones, first=first, mix=time-first,
            lengths=data.clips.loop.lengths}
        -- A confirmed phase change always retires the old blend. If we joined
        -- after the transition interval, continue at the current adult frame.
        local frames = 10
        if last and last.kind ~= kind then
            bridge = frame < frames and {source=last, start=frame} or nil
        end
        last, output = pose, pose
        if bridge then
            local amount = (frame-bridge.start)/frames
            if amount < 0 or amount >= 1 then
                bridge = nil
            else
                output = {kind=pose.kind, clip=pose.clip, bones=pose.bones, first=pose.first, mix=pose.mix,
                    lengths=pose.lengths, source=bridge.source, weight=amount*amount*(3-2*amount)}
            end
        end
        return output
    end
end

-- 只在插值时接受本帧的临时值构造器。动作采样和跨帧过渡保留独立记录。
local function value(x, y, z, w)
    return {x=x, y=y, z=z, w=w}
end

local function components(data, offset)
    local x,y,z,w = string.unpack("<i2i2i2i2", data, offset)
    local norm = 1 / math.sqrt(x*x+y*y+z*z+w*w)
    -- Angles are compiled in the actor's original left/right orientation.
    return x*norm, y*norm, z*norm, w*norm
end

local function rotation(data, offset, make)
    return make(components(data,offset))
end

-- 只用于普通单段动作，不跨帧保存活动演员或采样后的姿态。
-- 与求解器的 blend_rotation 运算次序一致，保留整帧无插值分支。
function M.rotation_components(frame,index)
    local clip = frame.clip
    local span = clip.rotation_count * 8
    local offset = frame.first*span + (index-1)*8 + 1
    local ax,ay,az,aw = components(clip.rotations,offset)
    local weight = frame.mix
    if weight==0 then return ax,ay,az,aw end
    local bx,by,bz,bw = components(clip.rotations,offset+span)
    local sign = aw*bw + (ax*bx+ay*by+az*bz) < 0 and -1 or 1
    local l,r = 1-weight,sign*weight
    local x,y,z = ax*l+bx*r,ay*l+by*r,az*l+bz*r
    local w = aw*l + bw*sign*weight
    local norm = math.sqrt((x*x+y*y+z*z)+w*w)
    local inv = 1/norm
    return x*inv,y*inv,z*inv,w/norm
end

local function frame_rotation(frame, index, blend, make)
    local clip = frame.clip
    local span = clip.rotation_count * 8
    local offset = frame.first*span + (index-1)*8 + 1
    local a = rotation(clip.rotations, offset, make)
    return frame.mix == 0 and a or blend(a, rotation(clip.rotations, offset+span, make), frame.mix)
end

function M.rotation(frame, index, blend, make)
    make = make or value
    local q = frame_rotation(frame, index, blend, make)
    if not frame.source then return q end
    return blend(frame_rotation(frame.source, index, blend, make),q,frame.weight)
end

local function frame_point(frame, index, make, frames)
    frames = frames or frame.clip.frames
    local a = frames[frame.first+1]
    local b, mix = frames[frame.first+2], frame.mix
    if mix == 0 then return make(a[index], a[index+1], a[index+2]) end
    return make(a[index]+(b[index]-a[index])*mix,
        a[index+1]+(b[index+1]-a[index+1])*mix,
        a[index+2]+(b[index+2]-a[index+2])*mix)
end

function M.point(frame, index, make)
    make = make or value
    local point = frame_point(frame,index,make)
    if not frame.source then return point end
    local before, amount = frame_point(frame.source,index,make),frame.weight
    return make(before.x+(point.x-before.x)*amount,before.y+(point.y-before.y)*amount,
        before.z+(point.z-before.z)*amount)
end


-- Use the donor's own movement toward the ground to fade between the
-- original seated animation and the current native stance at either end.
function M.standing_weight(frame, make)
    if frame.kind == "loop" then return 0 end
    local frames = frame.clip.frames
    local high, low = frames[1], frames[#frames]
    if frame.kind == "exit" then high,low = low,high end
    local upright, seated = high[2]+high[14], low[2]+low[14]
    local height = M.point(frame,1,make).y + M.point(frame,13,make).y
    local weight = math.max(0,math.min(1,(height-seated)/(upright-seated)))
    if frame.source then weight = weight*frame.weight end
    return weight*weight*(3-2*weight)
end

-- Reuse the ordinary seated splice at both ends of the contact track.
function M.hand_target(frame, side, make)
    local points = data and data.seated_hands
    if not points then return end
    local seated, weight
    if frame.kind == "loop" then
        seated, weight = frame, frame.source and frame.weight or 1
    elseif frame.source and frame.source.kind == "loop" then
        seated, weight = frame.source, 1 - frame.weight
    end
    if seated then return frame_point(seated, side == "L" and 1 or 4, make or value, points), weight end
end

return M
