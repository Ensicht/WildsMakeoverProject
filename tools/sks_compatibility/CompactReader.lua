-- A resume pose exists only while the initial neutral face is being prepared.
-- Keep its exact values, not a joint pointer or actor. Cleanup can fail on just
-- one channel, so partial retirement always uses the original per-channel loop.
local function list_addresses(list,count)
    local indices={}
    for i=1,count do
        indices[i]=pointer(list[i].joint:get_address())
        if not indices[i] then return end
    end
    if not native.validate(indices) then return end
    return indices
end

local function read_packed(entry,resume)
    local list=entry.joints
    local count=#list
    local fn=bind or (rawget(_G,"sks_void_setter") or {}).bind_animated_pose_batch
    -- The same native constructors as initialize() are checked by numeric_reader().
    -- Reading a bound .new property can return distinct closures on each access.
    if not (count>0 and fn and pointer and vector and quaternion) then return end
    local api=native or fn()
    if not (api and api.validate and api.from_vectors and api.near and api.capture and api.at) then return end
    if resume and type(api.apply)~="function" then return end
    native=api
    if not numeric_reader() then return end
    if not resume then
        local sample=entry.resume
        if not entry.__wmp_capture and not (sample and (sample.__wmp_initial or
           api.from_vectors(count,sample[1],sample[2],sample[3]))) then return end
    end
    local indices=list_addresses(list,count)
    if not indices then return end
    local values=api.capture(indices)
    if values and #list==count and entry.joints==list then return values,count end
end

function M.initial_sample(entry)
    local ok,sample,n=pcall(read_packed,entry,true)
    if ok and sample then return {__wmp_initial=sample,n=n} end
end

function M.expand_initial(row)
    local raw=row and row.__wmp_initial
    if not raw then return end
    local p,q,s={},{},{}
    for i=1,row.n do p[i],q[i],s[i]=unpack_pose(raw,i) end
    row[1],row[2],row[3]=p,q,s
    row.n,row.__wmp_initial=nil,nil
end

function M.restore_initial(entry,consume)
    local row=entry.resume
    if not consume and type(native.apply)=="function" and #entry.joints==row.n then
        local ok,indices=pcall(list_addresses,entry.joints,row.n)
        if ok and indices then
            -- The fourth argument requests all fields even after an error.
            -- Native nil is a refusal before the first write.
            local wrote=native.apply(indices,row.__wmp_initial,nil,true)
            if wrote~=nil then return wrote end
        end
    end
    M.expand_initial(row)
end

local function compact_origin(entry,epsilon)
    local prior=entry.__wmp_capture
    if prior and prior.count~=#entry.joints then return end
    local values,count=read_packed(entry,false)
    if not values then return end
    local settled=false
    if prior then
        settled=native.near(prior.neutral,values,epsilon)
        if settled==nil then return end
    end
    entry.__wmp_capture={neutral=values,count=count}
    return settled
end

function M.expose_neutral(entry)
    local prior=entry.__wmp_capture
    if not prior then return end
    local pos,rot,scale={},{},{}
    for i=1,prior.count do
        pos[i],rot[i],scale[i]=unpack_pose(prior.neutral,i)
    end
    entry.pos,entry.rot,entry.scale=pos,rot,scale
    entry.__wmp_capture=nil
end

function M.capture_neutral(entry,epsilon)
    local ok,value=pcall(compact_origin,entry,epsilon)
    if ok and value~=nil then return value end
    M.expose_neutral(entry)
end

function M.near_neutral(entry, pose, epsilon)
    local prior=entry.__wmp_capture
    if prior then
        local values=pose.__wmp_initial or native.from_vectors(prior.count,pose[1],pose[2],pose[3])
        if values then
            local result=native.near(prior.neutral,values,epsilon)
            if result~=nil then return result end
        end
        M.expose_neutral(entry)
    end
end
