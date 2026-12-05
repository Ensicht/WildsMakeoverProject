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

local function rotation(data, offset)
    local x,y,z,w = string.unpack("<i2i2i2i2", data, offset)
    local norm = 1 / math.sqrt(x*x+y*y+z*z+w*w)
    -- Angles are compiled in the actor's original left/right orientation.
    return {x=x*norm, y=y*norm, z=z*norm, w=w*norm}
end

local function frame_rotation(frame, index, blend)
    local clip = frame.clip
    local span = clip.rotation_count * 8
    local offset = frame.first*span + (index-1)*8 + 1
    local a = rotation(clip.rotations, offset)
    return frame.mix == 0 and a or blend(a, rotation(clip.rotations, offset+span), frame.mix)
end

function M.rotation(frame, index, blend)
    local q = frame_rotation(frame, index, blend)
    if not frame.source then return q end
    return blend(frame_rotation(frame.source, index, blend),q,frame.weight)
end

local function frame_point(frame, index, frames)
    frames = frames or frame.clip.frames
    local a = frames[frame.first+1]
    local b, mix = frames[frame.first+2], frame.mix
    if mix == 0 then return {x=a[index], y=a[index+1], z=a[index+2]} end
    return {x=a[index]+(b[index]-a[index])*mix,
        y=a[index+1]+(b[index+1]-a[index+1])*mix,
        z=a[index+2]+(b[index+2]-a[index+2])*mix}
end

function M.point(frame, index)
    local value = frame_point(frame,index)
    if not frame.source then return value end
    local before, amount = frame_point(frame.source,index),frame.weight
    return {x=before.x+(value.x-before.x)*amount,y=before.y+(value.y-before.y)*amount,
        z=before.z+(value.z-before.z)*amount}
end


-- Use the donor's own movement toward the ground to fade between the
-- original seated animation and the current native stance at either end.
function M.standing_weight(frame)
    if frame.kind == "loop" then return 0 end
    local frames = frame.clip.frames
    local high, low = frames[1], frames[#frames]
    if frame.kind == "exit" then high,low = low,high end
    local upright, seated = high[2]+high[14], low[2]+low[14]
    local height = M.point(frame,1).y + M.point(frame,13).y
    local weight = math.max(0,math.min(1,(height-seated)/(upright-seated)))
    if frame.source then weight = weight*frame.weight end
    return weight*weight*(3-2*weight)
end

-- Reuse the ordinary seated splice at both ends of the contact track.
function M.hand_target(frame, side)
    local points = data and data.seated_hands
    if not points then return end
    local seated, weight
    if frame.kind == "loop" then
        seated, weight = frame, frame.source and frame.weight or 1
    elseif frame.source and frame.source.kind == "loop" then
        seated, weight = frame.source, 1 - frame.weight
    end
    if seated then return frame_point(seated, side == "L" and 1 or 4, points), weight end
end

return M
