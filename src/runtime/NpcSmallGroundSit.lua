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

local ground_bank = 1020
function M.bind(motion, read, metrics, private_sample, managed_read, managed_type, sample, pointer)
    -- 动作组件仅限当前绑定。每次向组件重取动作层并确认本次对象，不缓存上一帧。
    local get_layer = managed_type and type(motion)=="userdata" and managed_type(motion) and managed_read or read
    local active
    if type(sample) == "function" and type(pointer) == "function" then
        local ok, handle = pcall(pointer, motion)
        if ok and handle then active = handle end
    end
    local last, bridge, output, seated
    return function()
        local layer, fetch, bank, id, frame
        if active then
            local ok, group, motion_id, clock = pcall(sample, active, ground_bank)
            if ok and math.type(group) == "integer"
                and (group ~= ground_bank or (math.type(motion_id) == "integer" and type(clock) == "number")) then
                bank, id, frame = group, motion_id, clock
            end
        end
        if not bank then
            layer = get_layer(motion, "getLayer(System.UInt32)", 0)
            fetch = managed_type and type(layer)=="userdata" and managed_type(layer) and managed_read or read
            bank = layer and math.tointeger(fetch(layer, "get_MotionBankID"))
        end
        -- Temporary read failures are not a native action change.
        if not bank then return output, seated end
        if bank ~= ground_bank then
            last, bridge, output, seated = nil, nil, nil, nil
            return
        end
        if not id then id = math.tointeger(fetch(layer, "get_MotionID")) end
        if not id then return output, seated end
        local tracks = track_data(metrics)
        local route = tracks and tracks.primary[tostring(id)]
        if not route then
            last, bridge, output, seated = nil, nil, nil, nil
            return
        end
        seated = true
        if frame == nil then frame = fetch(layer, "get_Frame") end
        if type(frame) ~= "number" or frame ~= frame or math.abs(frame) == math.huge then
            return output, true
        end
        local kind = route[1]
        local clip = data.clips[kind]
        local time = math.max(0, math.min(1, frame / route[2])) * (#clip.frames-1)
        local first = math.floor(time)
        -- 同一绑定同步消费的时钟可复用上一帧。换段必须新建，保证过渡源冻结。
        -- 观察工具和其他调用方继续拿到独立快照。
        local pose
        if private_sample and last and last.kind==kind and last.clip==clip then
            pose = last
            pose.first,pose.mix = first,time-first
        else
            pose = {kind=kind, clip=clip, bones=data.bones, first=first, mix=time-first,
                lengths=data.clips.loop.lengths}
        end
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


-- 只绑定项目自带的坐定轨道。布局固化本次绑定的骨序、父子关系和静止方向，
-- 采样每次仍用当前动画帧、朝向及父骨读数。暂存不保存任何游戏对象或地址。
local original_components, original_point = M.rotation_components, M.point
-- 原生批算与标量版本消费同一行数据。混合时两份时钟不同，交给原路径。
function M.loop_rows(frame)
    local loop = data and data.clips.loop
    if not loop or frame.source or frame.kind ~= "loop" or frame.clip ~= loop
        or M.point ~= original_point or M.rotation_components ~= original_components then return end
    local n = frame.first + 1
    local a = loop.frames[n]
    local b = frame.mix == 0 and a or loop.frames[n+1]
    if not a or not b then return end
    local lengths = frame.lengths
    return a,b,loop.rotations,loop.rotation_count,frame.first,frame.mix,
        lengths.L[1]+lengths.L[2]+lengths.R[1]+lengths.R[2]
end

-- 循环坐姿只对外提供躯干和手臂会用到的中间值。切回 Lua、起身或离场时，
-- 先交还每行的原始值和已写入的值。交还时不操作游戏关节。
local function bind_loop(rows,options,clip,track,spec,dirs,temps,owner,limit)
    if not (owner and rows.handles and rows.world_slots and rows.hip == rows[1] and rows.hip.sampled_parent) then return end
    local editable = rows.arm_slots or rows.world_slots
    local evaluate,commit,restore = options.seated_loop(rows.handles,spec,clip.rotations,
        clip.rotation_count,rows.world_slots,owner,limit,editable)
    if not (evaluate and commit and restore) then return end
    local targets,slots,parent = {},{},{}
    for i=1,#rows do
        targets[i] = temps[i]
        if editable & (1 << (i-1)) ~= 0 then slots[#slots+1]=i end
    end
    local own=false
    local function leave(failed)
        if not own then return end
        for i=1,#rows do
            local a,b,c,d,e,f,g,h,x,y,z,w=restore(i)
            local row=rows[i]
            local orig,last=row.saved_original,row.last_rotation
            orig.x,orig.y,orig.z,orig.w=a,b,c,d
            last.x,last.y,last.z,last.w=e,f,g,h
            row.original,row.written=a and orig,e and last
            if failed and editable & (1 << (i-1)) == 0 then
                local q=targets[i]
                q.x,q.y,q.z,q.w=x,y,z,w
            end
        end
        own=false
    end
    local function step(sample,heading)
        if sample.clip~=clip or sample.source or track.rotation_components~=original_components then return end
        local entering
        if not own then entering=rows end
        local success=evaluate(sample.first,sample.mix,heading,dirs,temps,parent,entering)
        if not success then return success end
        own=true
        for _,i in ipairs(slots) do targets[i]=temps[i] end
        return targets,dirs[1],dirs,parent
    end
    local function write(rotations)
        if not own or rotations~=targets then return false end
        local done=commit(rotations)
        if done then return true end
        leave(true)
        if done==false then error("Invoke threw an exception",0) end
        return false
    end
    return {step=step,commit=write,leave=leave}
end

function M.prepare_seated_rows(rows, options)
    local track = options.ground_track or M
    local compute = options.seated_sample
    if type(compute)~="function" or not data or #rows==0 then return end
    local layout, inputs, directions, rotations = {}, {}, {}, {}
    local clip = data.clips.loop
    for i,row in ipairs(rows) do
        local parent = row.ancestor and row.ancestor.slot or 0
        if not row.direct_parent then
            if not row.sampled_parent then return end
            parent = -parent
            inputs[2*i-1] = row.sampled_parent
            inputs[2*i] = row.sampled_before
        end
        local b = row.base
        layout[i] = string.pack("<I4i4dddd", row.index, parent, b.x,b.y,b.z,b.w)
        directions[i] = {x=0,y=0,z=0,w=0}
        rotations[i] = {x=0,y=0,z=0,w=0}
    end
    local spec = table.concat(layout)
    if rows.handles and type(options.seated_loop)=="function" then
        rows.bind_loop=function(owner,limit)
            return bind_loop(rows,options,clip,track,spec,directions,rotations,owner,limit)
        end
    end
    return function(sample,heading)
        if sample.clip~=clip or sample.source or track.rotation_components~=original_components then return end
        inputs[0] = heading
        local ok,done
        if rows.world_slots then
            ok,done = pcall(compute,spec,clip.rotations,clip.rotation_count,sample.first,
                sample.mix,inputs,directions,rotations,rows.world_slots)
        else
            ok,done = pcall(compute,spec,clip.rotations,clip.rotation_count,sample.first,
                sample.mix,inputs,directions,rotations)
        end
        inputs[0] = nil
        if ok and done==true then return directions,rotations end
    end
end

return M
