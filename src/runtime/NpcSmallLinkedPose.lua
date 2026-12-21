-- 按当前 Lua 状态发现可选入口。原生闭包只绑定元数据，关节由已有 sides 保持存活。
-- 只复用构造函数。每个关节每次写入都新建自己的向量和四元数。
local new_vector = Vector3f and Vector3f.new or function(...) return Vector3f.new(...) end
local new_rotation = Quaternion and Quaternion.new or function(...) return Quaternion.new(...) end
-- 当前挂接的静止参数只打包一次。使用数值副本，不给计算端保存任何关节引用。
local function prepare_legs(bind, sides, ankle, seated)
    local data = {}
    local function point(p)
        data[#data+1] = p.x
        data[#data+1] = p.y
        data[#data+1] = p.z
    end
    local function orientation(q)
        point(q)
        data[#data+1] = q.w
    end
    for _,side in ipairs(sides) do
        local rig = side.rig
        point(side.socket)
        orientation(side.heel_basis)
        for _,joint in ipairs(rig.bind) do point(joint.p) orientation(joint.q) end
        for i=1,3 do point(rig.lateral[i]) end
        for i=1,3 do point(rig.bind_axes[i]) end
        point(rig.lower)
        point(rig.distal)
        orientation(rig.rest_foot or side.heel_basis)
        data[#data+1] = rig.heel_height or 0
        for i=1,3 do data[#data+1] = rig.lengths[i] end
    end
    if not seated then return bind(data,ankle==true) end
    local supports = {}
    for _,side in ipairs(sides) do
        local rest = side.rig.sit
        point(rest.socket)
        orientation(rest.thigh)
        orientation(rest.knee)
        orientation(rest.instep)
        orientation(rest.toe)
        for _,n in ipairs({1,2,3,4,6}) do data[#data+1] = side.sit_under_hip[n] and 1 or 0 end
        for _,name in ipairs({"Foot","Instep","Toe"}) do
            local bounds = {}
            for _,part in ipairs(rest.supports or {}) do
                local box = part[name]
                if box then
                    for _,edge in ipairs({box.lo,box.hi}) do
                        bounds[#bounds+1] = edge.x
                        bounds[#bounds+1] = edge.y
                        bounds[#bounds+1] = edge.z
                    end
                end
            end
            supports[#supports+1] = bounds
        end
    end
    return bind(data,supports)
end

-- 同一实例的驱动和代理只在绑定时列出。原有的 sides 和 hip 持有全部托管引用。
local function prepare_drive_step(bind, sdk_api, transform, hip, sides, ankle, lift)
    local source, target = {sdk_api.to_ptr(hip)}, {}
    for _, side in ipairs(sides) do
        for _, i in ipairs({1,2,3,4,6}) do source[#source+1] = sdk_api.to_ptr(side.driven[i]) end
        for _, joint in ipairs(side.proxies) do target[#target+1] = sdk_api.to_ptr(joint) end
    end
    if #source ~= 11 or #target ~= 12 then return end
    local compute, apply, raise, layout = prepare_legs(function(values, use_ankle)
        if lift then
            return bind(target, sdk_api.to_ptr(transform), source, values, use_ankle, true, sdk_api.to_ptr(lift))
        end
        return bind(target, sdk_api.to_ptr(transform), source, values, use_ankle, false)
    end, sides, ankle, false)
    if type(compute) ~= "function" or type(apply) ~= "function" then return end
    -- 新接口已记住绑定时的关节排列，逐帧仍重新检查并读写关节。
    if layout == true then source, target = true, true end
    local position = {}
    return function(scale, previous, offset)
        local height, x, y, z = compute(source, scale, previous, offset)
        if height and x then
            position.x, position.y, position.z = x, y, z
            return height, position
        end
        return height
    end, function(poses) return apply(target, poses) end, type(raise)=="function" and raise or nil
end

local function prepare_proxy_writer(sdk_api, options, owner, sides)
    if type(sdk_api.to_ptr) ~= "function" then return end
    local bind = options.joint_write_bind
    if type(bind) ~= "function" then return end
    local joints = {}
    for _,side in ipairs(sides) do
        for _,proxy in ipairs(side.proxies) do
            local ptr = sdk_api.to_ptr(proxy)
            if type(ptr) ~= "userdata" then return end
            joints[#joints+1] = ptr
        end
    end
    local submit = bind(joints,sdk_api.to_ptr(owner))
    if type(submit) ~= "function" then return end
    return function(poses)
        -- 只有明确未调用任何代理 setter 才能回原路。未知状态与写入异常均向外抛出。
        local complete,stage = submit(joints,poses)
        if complete == true then return true end
        if complete == false and stage == "preflight" then return false end
        error("Unknown proxy write status",0)
    end
end

-- joints 与 out 从 1 开始，fields 的第 i 个 ASCII 字符描述第 i 项。
-- P/R/p/r 分别为世界位置、世界旋转、局部位置、局部旋转。
local function joint_batches(sdk_api,options,owner,call)
    local read,check = options.joint_read_batch, options.joint_read_bind
    if type(read)~="function" or type(check)~="function" or type(sdk_api.to_ptr)~="function" then return end

    -- 这些数组只属于当前绑定。调用者仍持有对应关节，且每次提交前核实根和构建代次。
    -- 读取端只借用当前调用的输入，完整写入预建的普通数值表，不创建 SDK 值对象。
    local function plan()
        local joints, fields, out = {hold={}}, {}, {}
        local function add(joint, field)
            local pointer = sdk_api.to_ptr(joint)
            assert(type(pointer) == "userdata")
            local value = {x=0, y=0, z=0}
            if field == "R" or field == "r" then value.w = 0 end
            local n = #joints + 1
            joints[n],fields[n],out[n] = pointer,field,value
            joints.hold[n] = joint
            return value
        end
        local function finish()
            local spec = table.concat(fields)
            local valid, prepared = check(joints,spec,out,sdk_api.to_ptr(owner))
            if valid ~= true then return end
            -- 预绑定只保存本角色的表和字段布局，实际骨点仍在这一帧重新读取。
            if type(prepared) == "function" then
                return function()
                    local ok,complete = pcall(prepared)
                    return ok and complete == true
                end
            end
            return function()
                local ok,complete = pcall(read,joints,spec,out)
                return ok and complete == true
            end
        end
        return add,finish,out,joints
    end

    local function drive(sides, hip, local_hip)
        local add,finish,values = plan()
        local poses = {}
        local function world(joint)
            local pair = {p=add(joint,"P"),q=add(joint,"R")}
            poses[joint] = pair
            return pair
        end
        local h = hip and world(hip)
        local current = local_hip and add(hip,"p")
        for _,side in ipairs(sides) do
            for _,i in ipairs({1,2,3,4,6}) do world(side.driven[i]) end
        end
        local invoke = finish()
        if not invoke then return end
        local function get(joint) return poses[joint] end
        return function()
            if invoke() then return get,h,current,values end
        end
    end

    local function upper(rows)
        local add,finish,_,handles = plan()
        for _,row in ipairs(rows) do
            row.sampled = add(row.joint,"r")
            row.saved_original = {}
            if not row.direct_parent then
                if row.parent then row.sampled_parent = add(row.parent,"R") end
                if row.ancestor then row.sampled_before = add(row.ancestor.joint,"R") end
            end
        end
        if options.seated_loop then rows.handles=handles end
        return finish()
    end


    -- 仅把关节序号交给数值解算器。每次都使用刚读完的两条腕链，不缓存实际姿势。
    local function hand_solver(arms, points, inputs)
        local layout, slots, result = {}, {}, {}
        for _,node in ipairs(points) do
            local i = #layout
            layout[i+1],layout[i+2],layout[i+3] = node.parent and node.parent.index or 0, node.slot, node.child
        end
        for _,arm in ipairs(arms) do
            for _,row in ipairs({arm.upper,arm.forearm,arm.hand}) do
                layout[#layout+1] = points[row].index
                slots[#slots+1] = row.slot
                result[#result+1] = {x=0,y=0,z=0,w=0}
            end
        end
        local compute = options.seated_hands(layout)
        if type(compute) ~= "function" then return end
        return function(target, world, rotations, heading, legs, left, wl, right, wr)
            if not compute(inputs,world,rotations,target,heading,
                           legs[1][2].p,left,wl,legs[2][2].p,right,wr,result) then return end
            for i=1,6 do rotations[slots[i]]=result[i] end
            return true
        end
    end

    -- 按 position_in_pose 的顺序收集两条腕链。正槽是位置，负槽是旋转。
    local function hands(arms)
        local add,finish = plan()
        local inputs, points = {}, {}
        local function visit(row)
            if row.name == "Hip" then return true end
            if points[row] then return true end
            local parent = row.ancestor
            if not parent or not visit(parent) then return false end
            local slot = parent.slot
            inputs[row.slot] = inputs[row.slot] or add(row.joint,"P")
            inputs[slot] = inputs[slot] or add(parent.joint,"P")
            inputs[-slot] = inputs[-slot] or add(parent.joint,"R")
            local dest = {offset=inputs[row.slot], origin=inputs[slot], rotation=inputs[-slot],
                parent=points[parent], slot=slot, child=row.slot,index=#points+1}
            points[row],points[#points+1] = dest,dest
            return true
        end
        if not visit(arms[1].hand) or not visit(arms[2].hand) then return end
        local sample = finish()
        if not sample then return end
        if type(options.seated_hands)=="function" then
            local ok, solver = pcall(hand_solver,arms,points,inputs)
            if ok then arms.solve = solver end
        end
        return function()
            if sample() then return points end
        end
    end

    local function prepare(builder,...)
        local ok,invoke = pcall(builder,...)
        if ok then return invoke end
    end
    return function(...) return prepare(drive,...) end,
           function(rows) return prepare(upper,rows) end,
           function(arms) return prepare(hands,arms) end
end

-- Linked render-only leg pose; the caller owns admission and retirement.
-- 每个绑定各有一套临时值。按实际姿态的最高用量增长，下一帧从头使用。
-- 暂存仅供同一帧的解算与局部变换，不把这些表交给 SDK 或留到下一帧。
local function frame_storage()
    local values, transforms = {}, {}
    local value_count, transform_count = 0, 0
    local function value(x, y, z, w)
        value_count = value_count + 1
        local v = values[value_count]
        if not v then
            v = {x=x, y=y, z=z, w=w}
            values[value_count] = v
        else
            v.x, v.y, v.z, v.w = x, y, z, w
        end
        return v
    end
    local function transform(p, q)
        transform_count = transform_count + 1
        local t = transforms[transform_count]
        if not t then
            t = {p=p, q=q}
            transforms[transform_count] = t
        else
            t.p, t.q = p, q
        end
        return t
    end
    local function begin_frame()
        value_count, transform_count = 0, 0
    end
    return value, transform, begin_frame
end

local function keep_point(dest, source)
    dest.x, dest.y, dest.z = source.x, source.y, source.z
    return dest
end

local function keep_rotation(dest, source)
    dest.x, dest.y, dest.z, dest.w = source.x, source.y, source.z, source.w
    return dest
end

-- 地坐写入仅替换上身逐行旋转。关节列表按实际 body 排列，行数可少于时间线的 41 条。
-- 原生端借用当前绑定的指针，不保存对象。现有 body 持有关节，根和构建代次逐帧核实。
local function prepare_rotation_writer(sdk_api,options,owner,rows)
    if #rows==0 or #rows>41 or type(sdk_api.to_ptr)~="function" then return end
    local bind=options.joint_rotation_bind
    if type(bind)~="function" then return end
    local joints={}
    for i,row in ipairs(rows) do
        local ptr=sdk_api.to_ptr(row.joint)
        if type(ptr)~="userdata" then return end
        joints[i]=ptr
    end
    local submit=bind(joints,sdk_api.to_ptr(owner))
    if type(submit)~="function" then return end
    return function(rotations)
        local complete,stage,count=submit(joints,rotations)
        if complete==false and stage=="preflight" and count==nil then return false end
        if complete==true and stage==nil and count==nil then
            count=#rows
        elseif complete~=false or stage~="partial" or math.type(count)~="integer" or count<0 or count>=#rows then
            error("Unknown body rotation status",0)
        end
        -- 仅登记已经确认成功的行，失败行和后续行保留旧归属。不可把本帧临时表当作历史值。
        for i=1,count do
            local row, q = rows[i], rotations[i]
            local out = row.last_rotation
            out.x,out.y,out.z,out.w = q.x,q.y,q.z,q.w
            row.written = out
        end
        if not complete then error("Invoke threw an exception",0) end
        return true
    end
end

-- 公开数学接口和带观察器的绑定向调用方交付独立结果。
-- 普通绑定完成后仅替换本实例的临时值构造器，骨架和初始姿势不占用暂存。
local sqrt,abs,min,max = math.sqrt,math.abs,math.min,math.max
local function new_solver()
local M = {}
local identity = {x=0,y=0,z=0,w=1}

local function vec(x, y, z, w) return {x=x, y=y, z=z, w=w} end
local function transform(p, q) return {p=p, q=q} end
local function add(a, b) return vec(a.x+b.x, a.y+b.y, a.z+b.z) end
local function sub(a, b) return vec(a.x-b.x, a.y-b.y, a.z-b.z) end
local function mul(a, s) return vec(a.x*s, a.y*s, a.z*s) end
local function dot(a, b) return a.x*b.x + a.y*b.y + a.z*b.z end
local function cross(a, b) return vec(a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x) end
local function length(a) return sqrt(dot(a, a)) end
local function normal_components(x,y,z)
    local n = sqrt(x*x + y*y + z*z)
    if n > 1e-6 and n < math.huge then
        local inv = 1/n
        return x*inv,y*inv,z*inv
    end
end
local function normalized(x,y,z)
    local a,b,c = normal_components(x,y,z)
    if a then return vec(a,b,c) end
end
local function unit(a)
    return normalized(a.x,a.y,a.z)
end
local function quaternion(v, w) return vec(v.x, v.y, v.z, w) end
local function inverse(q) return vec(-q.x, -q.y, -q.z, q.w) end
-- 保留原向量表达式的运算顺序，只创建最终返回值。
local function product(ax, ay, az, aw, b)
    local bx, by, bz, bw = b.x, b.y, b.z, b.w
    return (ax*bw + bx*aw) + (ay*bz - az*by),
        (ay*bw + by*aw) + (az*bx - ax*bz),
        (az*bw + bz*aw) + (ax*by - ay*bx),
        aw*bw - (ax*bx + ay*by + az*bz)
end
local function compose(a, b)
    return vec(product(a.x,a.y,a.z,a.w,b))
end
local function from_parent(parent, child)
    return vec(product(-parent.x,-parent.y,-parent.z,parent.w,child))
end
local function turned(qx, qy, qz, qw, px, py, pz)
    local x, y, z = (qy*pz - qz*py)*2, (qz*px - qx*pz)*2, (qx*py - qy*px)*2
    return px + (x*qw + (qy*z - qz*y)),
        py + (y*qw + (qz*x - qx*z)),
        pz + (z*qw + (qx*y - qy*x))
end
local function rotate(q, p)
    return vec(turned(q.x,q.y,q.z,q.w,p.x,p.y,p.z))
end

-- 十二个代理都要反变换。位置和朝向共用父级逆旋转，不暂存中间坐标。
local function local_pose(dest, p, q, lift, inv_scale, sdk_output, output, turn, source, target)
    local px,py,pz,ix,iy,iz,iw
    if turn then
        -- 坐姿驱动在髋下时，直接取新髋基准下的位置和朝向。
        local a,b,c,d = turn.x,turn.y,turn.z,turn.w
        local x,y,z = turned(a,b,c,d,p.x-source.x,p.y-source.y,p.z-source.z)
        px,py,pz = target.x+x,target.y+y,target.z+z
        ix,iy,iz,iw = product(a,b,c,d,q)
        ix,iy,iz = -ix,-iy,-iz
    else
        px,py,pz = p.x,lift ~= 0 and p.y+lift or p.y,p.z
        ix,iy,iz,iw = -q.x,-q.y,-q.z,q.w
    end
    local point = dest.p
    local x,y,z = turned(ix,iy,iz,iw,point.x-px,point.y-py,point.z-pz)
    local a,b,c,w = product(ix,iy,iz,iw,dest.q)
    -- 批写出口直接填当前绑定的十二份数值，免去通用临时值索引。
    if output then
        local point,rotation = output.p,output.q
        point.x,point.y,point.z = x*inv_scale,y*inv_scale,z*inv_scale
        rotation.x,rotation.y,rotation.z,rotation.w = a,b,c,w
        return output
    end
    if sdk_output then
        return transform(new_vector(x*inv_scale,y*inv_scale,z*inv_scale),new_rotation(w,a,b,c))
    end
    return transform(vec(x*inv_scale,y*inv_scale,z*inv_scale),vec(a,b,c,w))
end
local function follow(origin, rotation, link, scale)
    local x,y,z = turned(rotation.x,rotation.y,rotation.z,rotation.w,link.x,link.y,link.z)
    return vec(origin.x+x*scale,origin.y+y*scale,origin.z+z*scale)
end
local function reject(v, axis)
    local along = dot(v, axis)
    return vec(v.x-axis.x*along, v.y-axis.y*along, v.z-axis.z*along)
end

local function shift_y(p, dy)
    if dy == 0 then return p end
    return vec(p.x, p.y+dy, p.z)
end

local function distance(a, b)
    local x, y, z = a.x-b.x, a.y-b.y, a.z-b.z
    return sqrt(x*x + y*y + z*z)
end

-- 大腿和小腿两个球的交圆。交圆圆心、方向和引导点均为局部标量。
local function intersect(origin, endpoint, first, second, guide, fallback, lateral)
    local x,y,z = endpoint.x-origin.x,endpoint.y-origin.y,endpoint.z-origin.z
    local span = sqrt(x*x+y*y+z*z)
    if not (span > 1e-6 and span < math.huge) then
        if abs(first-second) > 1e-6 then return end
        local direction = unit(sub(guide, origin)) or unit(fallback)
        if direction then return add(origin, mul(direction, first)) end
        return
    end
    local step = (first*first-second*second+span*span)/(2*span)
    local radius = first*first-step*step
    if radius < -2e-6*first*first then return end
    local inv = 1/span
    local ax,ay,az = x*inv,y*inv,z*inv
    local cx,cy,cz = origin.x+ax*step,origin.y+ay*step,origin.z+az*step
    if radius <= 1e-10 then return vec(cx,cy,cz) end
    local px,py,pz = guide.x-cx,guide.y-cy,guide.z-cz
    local along = px*ax+py*ay+pz*az
    px,py,pz = px-ax*along,py-ay*along,pz-az*along
    if lateral then
        -- 引导点靠近髋踝连线时，仍按整段大腿长度把膝向保持在铰链前方。
        local lx,ly,lz = lateral.x,lateral.y,lateral.z
        local fx,fy,fz = normal_components(ay*lz-az*ly,az*lx-ax*lz,ax*ly-ay*lx)
        if fx then
            local extra = max(0,first-(px*fx+py*fy+pz*fz))
            px,py,pz = px+fx*extra,py+fy*extra,pz+fz*extra
        end
    end
    local dx,dy,dz = normal_components(px,py,pz)
    if not dx then
        local d = unit(reject(fallback,vec(ax,ay,az)))
        if not d then return end
        dx,dy,dz = d.x,d.y,d.z
    end
    local r = sqrt(radius)
    return vec(cx+dx*r,cy+dy*r,cz+dz*r)
end

-- 方向均已归一化。两个半角分量沿用原来的和、差长度，避免近平行时换算精度损失。
local function swing(q, ax,ay,az,bx,by,bz,bend)
    if not ax or not bx then return end
    local nx,ny,nz = ay*bz-az*by,az*bx-ax*bz,ax*by-ay*bx
    local norm = sqrt(nx*nx+ny*ny+nz*nz)
    if norm > 1e-6 and norm < math.huge then
        local inv = 1/norm
        local dx,dy,dz = ax-bx,ay-by,az-bz
        local sx,sy,sz = ax+bx,ay+by,az+bz
        local s = sqrt(dx*dx+dy*dy+dz*dz)/2
        return vec(product(nx*inv*s,ny*inv*s,nz*inv*s,sqrt(sx*sx+sy*sy+sz*sz)/2,q))
    end
    if ax*bx+ay*by+az*bz >= 0 then return q end
    local a = vec(ax,ay,az)
    local normal = unit(sub(bend, mul(a, dot(a, bend))))
    if normal then return compose(quaternion(normal, 0), q) end
end

local function aim(q, bind, target, bend)
    local ax,ay,az = normal_components(turned(q.x,q.y,q.z,q.w,bind.x,bind.y,bind.z))
    local bx,by,bz = normal_components(target.x,target.y,target.z)
    return swing(q,ax,ay,az,bx,by,bz,bend)
end

local function side_components(ax,ay,az,x,y,z)
    local along = x*ax + y*ay + z*az
    return normal_components(x-ax*along,y-ay*along,z-az*along)
end

local function aligned(bind, bind_side, target, side, bind_unit, origin)
    local x,y,z = target.x,target.y,target.z
    if origin then x,y,z = x-origin.x,y-origin.y,z-origin.z end
    local ax,ay,az = normal_components(x,y,z)
    if not ax then return end
    local basis = bind_unit or unit(rotate(identity,bind))
    if not basis then return end
    local swung = swing(identity,basis.x,basis.y,basis.z,ax,ay,az,bind_side)
    if not swung then return end
    local fx,fy,fz = side_components(ax,ay,az,turned(swung.x,swung.y,swung.z,swung.w,
        bind_side.x,bind_side.y,bind_side.z))
    local tx,ty,tz = side_components(ax,ay,az,side.x,side.y,side.z)
    if not fx or not tx then return end
    local sign = ax*(fy*tz-fz*ty)+ay*(fz*tx-fx*tz)+az*(fx*ty-fy*tx)<0 and -1 or 1
    local dx,dy,dz = fx-tx,fy-ty,fz-tz
    local s = sign*sqrt(dx*dx+dy*dy+dz*dz)*.5
    local x,y,z = fx+tx,fy+ty,fz+tz
    return vec(product(ax*s,ay*s,az*s,sqrt(x*x+y*y+z*z)*.5,swung))
end

local function displacement(first, second)
    return add(first.p, rotate(first.q, second.p))
end

function M.shin_from_thigh(knee, shin)
    -- Some meshes keep Knee and Shin as siblings. Express the authored
    -- Shin bind in Knee space without changing the mesh or its parents.
    local inv = inverse(knee.q)
    return {p=rotate(inv,sub(shin.p,knee.p)),q=compose(inv,shin.q)}
end

function M.prepare(bind, thigh_bind, authored)
    local lower, distal = displacement(bind[2], bind[3]), displacement(bind[4], bind[5])
    local a, b, c = length(bind[1].p), length(lower), length(distal)
    if min(a, b, c) <= 1e-5 or not (a+b+c < math.huge) then return end
    local rig = {bind = bind, lower = lower, distal = distal, lengths = {a,b,c}}
    if thigh_bind then
        local knee = compose(thigh_bind,bind[1].q)
        local foot = compose(compose(knee,bind[2].q),bind[3].q)
        local lateral = vec(1,0,0)
        rig.lateral = {rotate(inverse(thigh_bind),lateral), rotate(inverse(knee),lateral),
            rotate(inverse(foot),lateral)}
        if authored then
            local pelvis = authored.pelvis
            rig.rest_foot = pelvis and compose(pelvis.q,foot) or foot
            rig.sole_lateral = rotate(inverse(rig.rest_foot),lateral)
            local rest_knee = pelvis and compose(pelvis.q,knee) or knee
            rig.rest_knee_lateral = rotate(inverse(rest_knee),lateral)
            if authored.sit then
                local rest_thigh = pelvis and compose(pelvis.q,thigh_bind) or thigh_bind
                local instep = compose(rig.rest_foot,bind[4].q)
                rig.sit = {socket=authored.thigh.p,thigh=rest_thigh,knee=rest_knee,
                    instep=instep,toe=compose(instep,bind[5].q),supports=authored.supports}
            end
            local height = authored.height
            if not height and pelvis then
                local thigh = authored.thigh
                local thigh_pos = displacement(pelvis,thigh)
                local thigh_rotation = compose(pelvis.q,thigh.q)
                local knee_pos = add(thigh_pos,rotate(thigh_rotation,bind[1].p))
                local ankle_pos = add(knee_pos,rotate(compose(thigh_rotation,bind[1].q),lower))
                if ankle_pos.y > 0 and ankle_pos.y < a+b+c then height = ankle_pos.y end
            end
            rig.heel_height = height or max(0,-rotate(rig.rest_foot,distal).y)
        end
    end
    return rig
end

-- 先求相对位置，再加髋位。两次加法保留原来的括号。
local function world_link(hip, origin, rotation, link, scale)
    local x,y,z = turned(rotation.x,rotation.y,rotation.z,rotation.w,link.x,link.y,link.z)
    return vec(hip.x+(origin.x+x*scale),hip.y+(origin.y+y*scale),hip.z+(origin.z+z*scale))
end
local local_zero, forward_axis = vec(0,0,0),vec(0,0,1)
function M.solve(rig, hip, toe_world, knee_guide, thigh, knee_basis, foot, scale, native, lateral, anchor, sole)
    -- Actor scale is already present in the scene. Do not resize the authored leg.
    local k = scale
    local a, b, c = rig.lengths[1]*k, rig.lengths[2]*k, rig.lengths[3]*k
    local zero = local_zero
    local toe, guide = (not anchor or not sole) and sub(toe_world,hip), sub(knee_guide,hip)
    local bend = rotate(knee_basis,forward_axis)
    local ankle = anchor
    if not ankle then
        local span = length(toe)
        local min_reach, max_reach = max(abs(a-b), abs(span-c)), min(a+b, span+c)
        if min_reach > max_reach + 1e-6*scale then return end
        -- Transport the original ankle direction onto the authored shoe length.
        local px,py,pz
        if native then
            local v = native.foot
            local x,y,z = normal_components(v.x-toe.x,v.y-toe.y,v.z-toe.z)
            if x then px,py,pz = toe.x+x*c,toe.y+y*c,toe.z+z*c end
        end
        if not px then
            local v = rig.distal
            local x,y,z = turned(foot.x,foot.y,foot.z,foot.w,v.x,v.y,v.z)
            px,py,pz = toe.x-x*k,toe.y-y*k,toe.z-z*k
        end
        local preferred = vec(px,py,pz)
        local want = sqrt(px*px+py*py+pz*pz)
        local reach = min(max_reach, max(min_reach, want))
        ankle = preferred
        if abs(want-reach) > 1e-6*scale then ankle = intersect(zero,toe,reach,c,preferred,bend) end
    end
    local knee = ankle and intersect(zero, ankle, a, b, guide, bend, lateral)
    if not knee then return end
    -- 只有侧向对齐失败时，才为原有 aim 后备路径构造目标向量。
    local bind_side, axes = rig.lateral, rig.bind_axes
    local q1 = lateral and bind_side and aligned(rig.bind[1].p,bind_side[1],knee,lateral,axes and axes[1])
        or aim(thigh, rig.bind[1].p, knee, bend)
    local q2 = lateral and bind_side and aligned(rig.lower,bind_side[2],ankle,lateral,axes and axes[2],knee)
        or aim(knee_basis,rig.lower,sub(ankle,knee),bend)
    local q3 = sole or lateral and bind_side and aligned(rig.distal,bind_side[3],toe,lateral,axes and axes[3],ankle)
        or aim(foot,rig.distal,sub(toe,ankle),bend)
    if not q1 or not q2 or not q3 then return end
    local shin = world_link(hip,knee,q2,rig.bind[2].p,k)
    local instep = world_link(hip,ankle,q3,rig.bind[4].p,k)
    local q4 = compose(q3, rig.bind[4].q)
    local result = rig.walk_pose or {}
    result[1],result[2],result[3] = transform(hip,q1),transform(add(hip,knee),q2),
        transform(shin,compose(q2,rig.bind[2].q))
    result[4],result[5],result[6] = transform(add(hip,ankle),q3),transform(instep,q4),
        transform(toe_world,compose(q4,rig.bind[5].q))
    return result
end

local ground_up = vec(0,1,0)

-- Apply the shoe clearance through the shared skeleton solve for every native pose.
-- The supporting legs and their reach determine how much of it raises the hip.
function M.sole_lift(feet, scale)
    local correction, support, limit = 0, 0, math.huge
    for _, foot in ipairs(feet) do
        local clearance = max(0, foot.ankle.y - foot.contact.y)
        correction = correction + max(0, foot.shoe_height * scale - clearance)
        local x, y, z = foot.hip.x - foot.contact.x, foot.hip.y - foot.contact.y, foot.hip.z - foot.contact.z
        local flat, vertical = x*x + z*z, y*y
        -- A foot beneath the hip can carry the lift. A folded or forward
        -- leg contributes less as the support direction becomes horizontal.
        if y > 0 then
            support = max(support, (vertical - flat) / (vertical + flat))
        end
        local reach = foot.reach * scale
        local available = sqrt(max(0, reach*reach - flat))
        limit = min(limit, max(0, available - (y - foot.shoe_height * scale)))
    end
    return min(correction / #feet * support, limit)
end

-- Ground seating follows the native ankle as the hip closes over the lower foot.
-- Normalize both continuous measurements by the actual pose geometry.
function M.seated_foot_weight(thigh, knee, toe, other_toe)
    local rise, separation = knee.y - thigh.y, other_toe.y - toe.y
    if rise <= 0 or separation <= 0 then return 0 end
    local femur = distance(knee, thigh)
    local floor_gap = max(0, thigh.y - toe.y)
    return max(0, 1 - floor_gap / femur) * min(1, separation / rise)
end

local function blend_rotation(a, b, weight)
    local sign = a.w*b.w + dot(a,b) < 0 and -1 or 1
    local l, r = 1-weight, sign*weight
    local x,y,z = a.x*l+b.x*r, a.y*l+b.y*r, a.z*l+b.z*r
    local w = a.w*l + b.w*sign*weight
    local norm = sqrt((x*x+y*y+z*z)+w*w)
    local inv = 1/norm
    return vec(x*inv,y*inv,z*inv,w/norm)
end

-- The closest upright rotation uses both horizontal axes. An almost vertical
-- side axis alone can flip the inferred heading as it passes through zero.
local function ankle_yaw(foot, rest, lateral)
    local a,b,c = -rest.x,-rest.y,-rest.z
    local y = (foot.y*rest.w+b*foot.w)+(foot.z*a-foot.x*c)
    local w = foot.w*rest.w-(foot.x*a+foot.y*b+foot.z*c)
    local norm = sqrt(y*y+w*w)
    if norm > 1e-6 then return vec(0,y/norm,0,w/norm) end
    local side = unit(reject(lateral, ground_up))
    if not side then return end
    local half = .5 * math.atan(-side.z, side.x)
    return vec(0,math.sin(half),0,math.cos(half))
end

function M.solve_ankle(rig, hip, hoof, guide, thigh, knee, foot, scale, native, lateral, planted, seated)
    local yaw = ankle_yaw(foot, rig.rest_foot, lateral)
    if yaw then
        local sole = compose(yaw,rig.rest_foot)
        if seated and seated > 0 then
            -- Use the full driven ankle basis for the supporting foot.
            -- Its authored side can face the ground while the ankle stays put.
            sole = seated >= 1 and foot or blend_rotation(sole,foot,seated)
        end
        local x,y,z = hoof.x-hip.x,hoof.y-hip.y,hoof.z-hip.z
        y = y+rig.heel_height*scale
        local span = sqrt(x*x+y*y+z*z)
        if span > 1e-6*scale then
            local a,b = rig.lengths[1]*scale,rig.lengths[2]*scale
            local reach = max(abs(a-b),min(a+b,span))
            if planted and abs(reach - span) > 1e-6*scale then return end
            if reach ~= span then
                local factor = reach/span
                x,y,z = x*factor,y*factor,z*factor
            end
            local ankle = vec(x,y,z)
            local link = rig.distal
            local u,v,w = turned(sole.x,sole.y,sole.z,sole.w,link.x,link.y,link.z)
            local tip = vec((hip.x+x)+u*scale,(hip.y+y)+v*scale,(hip.z+z)+w*scale)
            local pose = M.solve(rig,hip,tip,guide,thigh,knee,foot,scale,nil,lateral,ankle,sole)
            if pose then return pose end
        end
    end
    if not planted then return M.solve(rig,hip,hoof,guide,thigh,knee,foot,scale,native,lateral) end
end


local joint_names = {"Thigh", "Knee", "Shin", "Foot", "Instep", "Toe"}
local proxy_names = {"ChainThigh", "ChainKnee", "ChainShin", "SoleHeel", "SoleFront", "SoleToe"}

local heading_axis = vec(1,0,0)
local function ground_heading(actor)
    local side = unit(reject(rotate(actor.q, heading_axis), ground_up)) or heading_axis
    return aim(identity, heading_axis, side, ground_up), side
end

local shoe_names = {"Foot","Instep","Toe"}

local function sole_bottom(p1,p2,p3,q1,q2,q3,rig,scale)
    local low = math.huge
    local bounds = rig.sit.supports
    if bounds and #bounds > 0 then
        for i,name in ipairs(shoe_names) do
            local ux,uy,uz
            local point = i==1 and p1 or i==2 and p2 or p3
            local rotation = i==1 and q1 or i==2 and q2 or q3
            for _, part in ipairs(bounds) do
                local box = part[name]
                if box then
                    if not ux then
                        ux,uy,uz = turned(-rotation.x,-rotation.y,-rotation.z,rotation.w,
                            ground_up.x,ground_up.y,ground_up.z)
                    end
                    local a,b = box.lo,box.hi
                    local edge = min(ux*a.x,ux*b.x) + min(uy*a.y,uy*b.y)
                        + min(uz*a.z,uz*b.z)
                    low = min(low,point.y+edge*scale)
                end
            end
        end
    end
    if low < math.huge then return low end
    -- Loose bounds are optional. Keep just the authored heel and forefoot
    -- reference if this mesh did not publish any skin bounds.
    local x,y,z,w = product(q1.x,q1.y,q1.z,q1.w,inverse(rig.rest_foot))
    local _,dy = turned(x,y,z,w,0,rig.heel_height*scale,0)
    return min(p1.y-dy,p2.y,p3.y)
end

local function clear_seated_shoe(origin,knee,ankle,raise,rig,scale)
    local target = vec(ankle.x+0,ankle.y+raise,ankle.z+0)
    local a,b = rig.lengths[1]*scale,rig.lengths[2]*scale
    local dx,dy,dz = target.x-origin.x,target.y-origin.y,target.z-origin.z
    -- 与 reject 的投影相同。保留零项，避免改变正负零和退化分支。
    local along = dx*ground_up.x+dy*ground_up.y+dz*ground_up.z
    local x,y,z = dx-ground_up.x*along,dy-ground_up.y*along,dz-ground_up.z*along
    local horizontal = sqrt(x*x+y*y+z*z)
    local reach = a+b
    if horizontal > 1e-6 and sqrt(dx*dx+dy*dy+dz*dz) > reach and abs(dy) < reach then
        local factor = sqrt(reach*reach-dy*dy)/horizontal
        target = vec(origin.x+(0+x*factor),origin.y+(dy+y*factor),origin.z+(0+z*factor))
    end
    local fitted = intersect(origin,target,a,b,knee,sub(knee,origin))
    if fitted then return fitted,target end
    return knee,ankle
end

-- Fit the adult donor's bend, shoe direction and timing to the outfit's link lengths.
-- Only the seated path uses these contact envelopes and never reads walking targets.

local function mix_point(a,b,weight)
    return vec(a.x+(b.x-a.x)*weight,a.y+(b.y-a.y)*weight,a.z+(b.z-a.z)*weight)
end

local function ground_to_stance(rig, source, anchor, weight, scale, side_axis)
    local hip = mix_point(source[1].p,anchor[1].p,weight)
    local knee = mix_point(source[2].p,anchor[2].p,weight)
    local ankle = mix_point(source[4].p,anchor[4].p,weight)
    local thigh_q = blend_rotation(source[1].q,anchor[1].q,weight)
    local knee_q = blend_rotation(source[2].q,anchor[2].q,weight)
    local axis = sub(ankle,hip)
    local direction = unit(axis) or unit(sub(anchor[4].p,anchor[1].p))
    if not direction then return source end
    local a,b = rig.lengths[1]*scale,rig.lengths[2]*scale
    local distance = max(abs(a-b),min(a+b,length(axis)))
    ankle = add(hip,mul(direction,distance))
    local upper = rotate(thigh_q,rig.bind[1].p)
    knee = intersect(hip,ankle,a,b,knee,upper)
    if not knee then return source end
    local orient_thigh = aim(thigh_q,rig.bind[1].p,sub(knee,hip),side_axis)
    local orient_knee = aim(knee_q,rig.lower,sub(ankle,knee),side_axis)
    if not orient_thigh or not orient_knee then return source end
    local foot = blend_rotation(source[4].q,anchor[4].q,weight)
    local front = blend_rotation(source[5].q,anchor[5].q,weight)
    local toe = blend_rotation(source[6].q,anchor[6].q,weight)
    local instep = follow(ankle,foot,rig.bind[4].p,scale)
    return {
        transform(hip,orient_thigh), transform(knee,orient_knee),
        transform(follow(knee,orient_knee,rig.bind[2].p,scale),compose(orient_knee,rig.bind[2].q)),
        transform(ankle,foot), transform(instep,front),
        transform(follow(instep,front,rig.bind[5].p,scale),toe),
    }
end

-- 直接把捐赠轨道旋转与静止旋转的乘积带入朝向，保留原加减顺序。
local function orientation(sample,track,heading,n,basis)
    local qx,qy,qz,qw
    if track.rotation_components and not sample.source then
        qx,qy,qz,qw = track.rotation_components(sample,n)
    else
        local q = track.rotation(sample,n,blend_rotation,vec)
        qx,qy,qz,qw = q.x,q.y,q.z,q.w
    end
    local x,y,z,w = product(qx,qy,qz,qw,basis)
    local a,b,c,d = heading.x,heading.y,heading.z,heading.w
    return vec((a*w+x*d)+(b*z-c*y), (b*w+y*d)+(c*x-a*z),
        (c*w+z*d)+(a*y-b*x), d*w-(a*x+b*y+c*z))
end
-- 地坐解算中只把后续需要的空间点和旋转放回暂存，方向保留为本次的双精度分量。
local function leg_aim(q, bind, finish, start, bend)
    local ax,ay,az = normal_components(turned(q.x,q.y,q.z,q.w,bind.x,bind.y,bind.z))
    local bx,by,bz = normal_components(finish.x-start.x,finish.y-start.y,finish.z-start.z)
    return swing(q,ax,ay,az,bx,by,bz,bend)
end

local function rotated_link(q,point)
    return turned(q.x,q.y,q.z,q.w,point.x,point.y,point.z)
end

local function shoe_turn(ankle,instep,foot_link,toe_link,heading,d,c,side)
    local ax,ay,az = rotated_link(ankle,foot_link)
    local bx,by,bz = rotated_link(instep,toe_link)
    local x,y,z = normal_components(turned(identity.x,identity.y,identity.z,identity.w,ax+bx,ay+by,az+bz))
    local u,v,w = normal_components(turned(heading.x,heading.y,heading.z,heading.w,d.x-c.x,d.y-c.y,d.z-c.z))
    return swing(identity,x,y,z,u,v,w,side)
end

local function midpoint(a,b)
    return vec((a.x+b.x)*.5,(a.y+b.y)*.5,(a.z+b.z)*.5)
end
local function ground_pose(sides, sample, track, actor, hip_q, scale, standing, heading, side_axis)
    if not heading then return end
    if standing and standing.weight == 1 then return standing.poses,standing.hip end
    local left, right = sides[1].rig, sides[2].rig
    local lengths = sample.lengths
    local ratio = (left.lengths[1]+left.lengths[2]+right.lengths[1]+right.lengths[2])
        / (lengths.L[1]+lengths.L[2]+lengths.R[1]+lengths.R[2])
    local socket = midpoint(left.sit.socket,right.sit.socket)
    local hip_l,hip_r = track.point(sample,1,vec),track.point(sample,13,vec)
    local donor = midpoint(hip_l,hip_r)
    local center = follow(actor.p,heading,donor,ratio*scale)
    local sx,sy,sz = rotated_link(hip_q,socket)
    local hip = vec(center.x-sx*scale,center.y-sy*scale,center.z-sz*scale)

    local result = sides.ground_poses or {}
    for i, side in ipairs(sides) do
        local rig, rest = side.rig, side.rig.sit
        local row, index = 1 + (i-1)*12, 1 + (i-1)*5
        local a,b,c,d = i == 1 and hip_l or hip_r, track.point(sample,row+3,vec), track.point(sample,row+6,vec),
            track.point(sample,row+9,vec)
        local ux,uy,uz = normal_components(b.x-a.x,b.y-a.y,b.z-a.z)
        local lx,ly,lz = normal_components(c.x-b.x,c.y-b.y,c.z-b.z)
        if not ux or not lx then return end
        local hx,hy,hz,hw = heading.x,heading.y,heading.z,heading.w
        ux,uy,uz = turned(hx,hy,hz,hw,ux,uy,uz)
        lx,ly,lz = turned(hx,hy,hz,hw,lx,ly,lz)
        local thigh_position = follow(hip,hip_q,rest.socket,scale)
        local thigh_length,calf_length = rig.lengths[1]*scale,rig.lengths[2]*scale
        local knee_position = vec(thigh_position.x+ux*thigh_length,thigh_position.y+uy*thigh_length,
            thigh_position.z+uz*thigh_length)
        local ankle_position = vec(knee_position.x+lx*calf_length,knee_position.y+ly*calf_length,
            knee_position.z+lz*calf_length)
        local ankle = orientation(sample,track,heading,index+2,rig.rest_foot)
        local instep = orientation(sample,track,heading,index+3,rest.instep)
        local toe = orientation(sample,track,heading,index+4,rest.toe)
        local foot_link,toe_link = rig.bind[4].p,rig.bind[5].p
        local turn = shoe_turn(ankle,instep,foot_link,toe_link,heading,d,c,side_axis)
        if turn then
            ankle,instep,toe = compose(turn,ankle),compose(turn,instep),compose(turn,toe)
        end
        -- 抬高鞋底只改踝点，不改鞋的朝向和两段长度。
        local fx,fy,fz = rotated_link(ankle,foot_link)
        local tx,ty,tz = rotated_link(instep,toe_link)
        fx,fy,fz = fx*scale,fy*scale,fz*scale
        tx,ty,tz = tx*scale,ty*scale,tz*scale
        local instep_position = vec(ankle_position.x+fx,ankle_position.y+fy,ankle_position.z+fz)
        local toes_position = vec(instep_position.x+tx,instep_position.y+ty,instep_position.z+tz)
        local raise = actor.p.y - sole_bottom(ankle_position,instep_position,toes_position,ankle,instep,toe,rig,scale)
        if raise > 0 then
            knee_position,ankle_position = clear_seated_shoe(thigh_position,knee_position,ankle_position,raise,rig,scale)
            instep_position = vec(ankle_position.x+fx,ankle_position.y+fy,ankle_position.z+fz)
            toes_position = vec(instep_position.x+tx,instep_position.y+ty,instep_position.z+tz)
        end
        local thigh = leg_aim(orientation(sample,track,heading,index,rest.thigh),rig.bind[1].p,knee_position,thigh_position,side_axis)
        local knee = leg_aim(orientation(sample,track,heading,index+1,rest.knee),rig.lower,ankle_position,knee_position,side_axis)
        if not thigh or not knee then return end
        local pose = rig.ground_pose or {}
        pose[1],pose[2],pose[3] = transform(thigh_position,thigh), transform(knee_position,knee),
            transform(follow(knee_position,knee,rig.bind[2].p,scale),compose(knee,rig.bind[2].q))
        pose[4],pose[5],pose[6] = transform(ankle_position,ankle), transform(instep_position,instep),
            transform(toes_position,toe)
        result[i] = pose
    end
    if standing then
        hip = mix_point(hip,standing.hip,standing.weight)
        for i,side in ipairs(sides) do
            result[i] = ground_to_stance(side.rig,result[i],standing.poses[i],standing.weight,scale,side_axis)
        end
    end
    return result, hip
end

function M.ground_pose(sides, sample, track, actor, hip_q, scale, standing)
    return ground_pose(sides,sample,track,actor,hip_q,scale,standing,ground_heading(actor))
end

local rotation_dot_limit = .9999995
local function rotation_close(a,b)
    return a and b and abs(a.x*b.x+a.y*b.y+a.z*b.z+a.w*b.w) > rotation_dot_limit
end

-- 从原生腕点向本套装的膝盖偏移。保留正反两次旋转的舍入顺序。
local function hand_aim(q,x,y,z,tx,ty,tz,normal)
    local px,py,pz = turned(-q.x,-q.y,-q.z,q.w,x,y,z)
    local ax,ay,az = normal_components(turned(q.x,q.y,q.z,q.w,px,py,pz))
    local bx,by,bz = normal_components(tx,ty,tz)
    return swing(q,ax,ay,az,bx,by,bz,normal)
end

local function hand_batch(a,b,c,upper,forearm,knee,offset,heading,weight)
    local ax,ay,az = a.x,a.y,a.z
    local bx,by,bz = b.x,b.y,b.z
    local cx,cy,cz = c.x,c.y,c.z
    local ux,uy,uz = bx-ax,by-ay,bz-az
    local fx,fy,fz = cx-bx,cy-by,cz-bz
    local first = sqrt(ux*ux+uy*uy+uz*uz)
    local second = sqrt(fx*fx+fy*fy+fz*fz)
    if first<=1e-6 or second<=1e-6 then return end
    local total = first+second
    local dx,dy,dz = turned(heading.x,heading.y,heading.z,heading.w,offset.x,offset.y,offset.z)
    local tx,ty,tz = knee.x+dx*total,knee.y+dy*total,knee.z+dz*total
    local x,y,z = (cx+(tx-cx)*weight)-ax,(cy+(ty-cy)*weight)-ay,(cz+(tz-cz)*weight)-az
    local span = sqrt(x*x+y*y+z*z)
    if span>1e-6 and span<math.huge then
        local inv = 1/span
        x,y,z = x*inv,y*inv,z*inv
    else
        x,y,z = normal_components(cx-ax,cy-ay,cz-az)
        if not x then return end
    end
    local reach = max(abs(first-second),min(total,span))
    local wrist = vec(ax+x*reach,ay+y*reach,az+z*reach)
    local elbow = intersect(a,wrist,first,second,b,vec(ux,uy,uz))
    if not elbow then return end
    local normal = vec(uy*fz-uz*fy,uz*fx-ux*fz,ux*fy-uy*fx)
    local upper_q = hand_aim(upper,ux,uy,uz,elbow.x-ax,elbow.y-ay,elbow.z-az,normal)
    local forearm_q = hand_aim(forearm,fx,fy,fz,wrist.x-elbow.x,wrist.y-elbow.y,wrist.z-elbow.z,normal)
    return upper_q,forearm_q
end
-- 外部调用和批读路径使用同一个双段求解器。
function M.seated_hand(upper, forearm, hand, knee, offset, heading, weight)
    return hand_batch(upper.p,forearm.p,hand.p,upper.q,forearm.q,knee,offset,heading,weight)
end
local original_seated_hand = M.seated_hand

-- 父级旋转只传四个分量，保留 product 的乘加顺序。
local function hand_product(ax,ay,az,aw,bx,by,bz,bw)
    return (ax*bw + bx*aw) + (ay*bz - az*by),
        (ay*bw + by*aw) + (az*bx - ax*bz),
        (az*bw + bz*aw) + (ax*by - ay*bx),
        aw*bw - (ax*bx + ay*by + az*bz)
end

local function hand_parent(q,r)
    return hand_product(q.x,q.y,q.z,q.w,-r.x,-r.y,-r.z,r.w)
end

local function hand_follow(q,p,x,y,z,w)
    return hand_product(q.x,q.y,q.z,q.w,hand_product(-p.x,-p.y,-p.z,p.w,x,y,z,w))
end

local function seated_arms(names)
    local arms = {}
    for _, side in ipairs({"L", "R"}) do
        local upper = names[side .. "_UpperArm"]
        local forearm = names[side .. "_Forearm"]
        local hand = names[side .. "_Hand"]
        if upper and forearm and hand and forearm.ancestor == upper and hand.ancestor == forearm then
            arms[#arms + 1] = {side = side, leg = side == "L" and 1 or 2, upper = upper, forearm = forearm, hand = hand}
        end
    end
    return arms
end

-- Predict only the ancestors of the two wrists in the pose queued for this
-- frame. Retain the current offsets of unmodified intermediate joints.
local function position_in_pose(row, target_hip, rotations, cache, call)
    if row.name == "Hip" then return target_hip end
    if cache[row] then return cache[row] end
    local ancestor = row.ancestor
    if not ancestor then return end
    local parent = position_in_pose(ancestor, target_hip, rotations, cache, call)
    -- 左右手只在写入前共享这一帧的原始位置和旋转。行对象映射目标，正负序号映射输入。
    local here = cache[row.slot] or call(row.joint, "get_Position")
    local origin = cache[ancestor.slot] or call(ancestor.joint, "get_Position")
    local rotation = cache[-ancestor.slot] or call(ancestor.joint, "get_Rotation")
    cache[row.slot], cache[ancestor.slot], cache[-ancestor.slot] = here, origin, rotation
    if not (parent and here and origin and rotation) then return end
    cache[row] = add(parent, rotate(rotations[ancestor.slot], rotate(inverse(rotation), sub(here, origin))))
    return cache[row]
end

-- 整段计算先读后写。缓存只在本次计算内有效，重用容量，不沿用上一帧的骨点。
-- 只在本帧腕链批读完整成功后使用。父级先于子级，根为本次的目标髋位。
-- 每个点按原顺序做两次旋转，不合并四元数，以保持浮点结果。
local function predict_hands(points,target,world)
    for i=1,#points do
        local point = points[i]
        local a,b,q = point.offset,point.origin,point.rotation
        local px,py,pz = turned(-q.x,-q.y,-q.z,q.w,a.x-b.x,a.y-b.y,a.z-b.z)
        local r,parent = world[point.slot],point.parent or target
        local x,y,z = turned(r.x,r.y,r.z,r.w,px,py,pz)
        point.x,point.y,point.z = parent.x+x,parent.y+y,parent.z+z
    end
end

local hand_locations = {}
local function align_seated_hands(arms, sample, track, heading, target_hip, legs, rotations, world, call)
    if #arms == 0 or not track.hand_target then return end
    local locations,points = hand_locations
    local offset, weight = track.hand_target(sample, arms[1].side,vec)
    local second, second_weight
    if arms[2] then
        second, second_weight = track.hand_target(sample, arms[2].side,vec)
        -- 只有双手同时接触才批读。单侧或过渡权重为零时不预读另一条链。
        if arms.read_hands and offset and weight > 0 and second and second_weight > 0 then
            points = arms.read_hands()
        end
    end
    if points and arms.solve and M.seated_hand == original_seated_hand then
        local ok, done = pcall(arms.solve,target_hip,world,rotations,heading,legs,offset,weight,second,second_weight)
        if ok and done then return end
    end
    if points then predict_hands(points,target_hip,world) end
    for key in pairs(locations) do locations[key] = nil end
    for i, arm in ipairs(arms) do
        if i == 2 then offset, weight = second, second_weight end
        if offset and weight > 0 then
            local upper, forearm, hand = arm.upper, arm.forearm, arm.hand
            local a, b, c = upper.slot, forearm.slot, hand.slot
            local shoulder = points and points[upper] or position_in_pose(upper, target_hip, world, locations, call)
            local elbow = points and points[forearm] or position_in_pose(forearm, target_hip, world, locations, call)
            local wrist = points and points[hand] or position_in_pose(hand, target_hip, world, locations, call)
            if shoulder and elbow and wrist then
                local old_upper, old_forearm, old_hand = world[a], world[b], world[c]
                local upper_q, forearm_q
                if M.seated_hand == original_seated_hand then
                    upper_q, forearm_q = hand_batch(shoulder, elbow, wrist, old_upper, old_forearm,
                        legs[arm.leg][2].p, offset, heading, weight)
                else
                    upper_q, forearm_q = M.seated_hand(
                        transform(shoulder,old_upper), transform(elbow,old_forearm),
                        transform(wrist,old_hand), legs[arm.leg][2].p, offset, heading, weight)
                end
                if upper_q and forearm_q then
                    -- 祖先旋转影响肘和腕之间的关节，手腕仍保留原动作方向。
                    local ux,uy,uz,uw = hand_parent(old_upper, rotations[a])
                    local fx,fy,fz,fw = hand_parent(old_forearm, rotations[b])
                    local hx,hy,hz,hw = hand_parent(old_hand, rotations[c])
                    fx,fy,fz,fw = hand_follow(upper_q, old_upper, fx,fy,fz,fw)
                    hx,hy,hz,hw = hand_follow(forearm_q, old_forearm, hx,hy,hz,hw)
                    rotations[a] = vec(product(-ux,-uy,-uz,uw,upper_q))
                    rotations[b] = vec(product(-fx,-fy,-fz,fw,forearm_q))
                    rotations[c] = vec(product(-hx,-hy,-hz,hw,old_hand))
                end
            end
        end
    end
end

-- Body tracks are resolved at the first seated frame for this Motion owner.
-- Legs stay on the existing outfit-specific render proxies.
local function sit_body(transform, call, names)
    local rows, bound, bases, named = {}, {}, {}, {}
    local function base(joint)
        if not joint then return identity end
        local key = joint:get_address()
        if bases[key] then return bases[key] end
        local name = call(joint,"get_Name")
        if type(name)=="string" and name:lower()=="root" then return identity end
        local local_q = call(joint,"get_BaseLocalRotation")
        if not local_q then return identity end
        -- 首次坐下才读取的基准旋转也必须独立于这一帧的临时值。
        local q = keep_rotation({}, compose(base(call(joint,"get_Parent")),local_q))
        bases[key] = q
        return q
    end
    local indices = {}
    for i, name in ipairs(names) do indices[name] = 10+i end
    for _, name in ipairs(names) do
        local joint = call(transform,"getJointByName(System.String)",name)
        if joint then
            local parent = call(joint,"get_Parent")
            local row = {joint=joint,parent=parent,base=base(joint),index=indices[name],last_rotation={}}
            local item = parent
            while item do
                local ancestor = bound[item:get_address()]
                if ancestor then
                    -- 绑定内父子关系固定。直接父级已在本帧算出时，无需再读一次游戏旋转。
                    row.ancestor = ancestor
                    row.direct_parent = parent:get_address() == ancestor.joint:get_address()
                    break
                end
                item = call(item,"get_Parent")
            end
            row.name = name
            row.slot = #rows + 1
            rows[row.slot] = row
            bound[joint:get_address()] = row
            named[name] = row
        end
    end
    rows.world, rows.targets = {}, {}
    rows.hip = named.Hip
    local arms = seated_arms(named)
    -- 在绑定上按实际祖先关系标出两手可能用到的世界旋转。遗漏关节不能改变其他槽号。
    local mask = named.Hip and 1 << (named.Hip.slot-1) or 0
    local editable = 0
    for _,arm in ipairs(arms) do
        -- 手掌位置依赖整条祖先链，但只有这三个关节会收到手部解算结果。
        editable = editable | (1 << (arm.upper.slot-1)) | (1 << (arm.forearm.slot-1)) | (1 << (arm.hand.slot-1))
        local row = arm.hand
        while row do
            mask = mask | (1 << (row.slot-1))
            row = row.ancestor
        end
    end
    if mask > 0 then rows.world_slots,rows.arm_slots = mask,editable end
    return rows, arms
end

local function body_targets(rows, sample, track, heading, call, weight, local_rotation, hip_parent)
    -- rows 在此绑定上不变，每个父级总是早于子级求解，未完成时不提交。
    local world, targets = rows.world, rows.targets
    local hip, sampled_parent
    local skip_batch
    if rows.loop then
        if weight==0 and sample.kind=="loop" then
            local poses,root,dirs,parent=rows.loop.step(sample,heading)
            if poses then return poses,root,dirs,parent end
            skip_batch=poses==false
        end
        rows.loop.leave()
    end
    local sampled = not skip_batch and rows.read_body and rows.read_body()
    if sampled and weight==0 and sample.kind=="loop" and rows.sample_loop then
        local directions, values = rows.sample_loop(sample,heading)
        if directions then
            -- 每行保留上次实际写出的旋转。检测到外部写入了新姿态，退出地坐时才恢复到新姿态。
            for i=1,#rows do
                local row = rows[i]
                local current, prior = row.sampled, row.written
                local x,y,z,w = current.x,current.y,current.z,current.w
                local dot = prior and (x*prior.x + y*prior.y + z*prior.z + w*prior.w)
                if not (dot and (dot > rotation_dot_limit or dot < -rotation_dot_limit)) then
                    local original = row.saved_original
                    original.x,original.y,original.z,original.w = x,y,z,w
                    row.original = original
                end
                targets[i] = values[i]
            end
            local pelvis = rows.hip
            if pelvis then
                hip = directions[pelvis.slot]
                if not pelvis.ancestor and pelvis.parent==hip_parent then sampled_parent=pelvis.sampled_parent end
            end
            return targets,hip,directions,sampled_parent
        end
    end
    for i,row in ipairs(rows) do
        local current = sampled and row.sampled or local_rotation(row.joint)
        if not current then return end
        if not rotation_close(current,row.written) then
            -- 原始旋转要保留到归还关节时。下一帧会覆盖批读输出。
            row.original = sampled and keep_rotation(row.saved_original,current) or current
        end
        local target = orientation(sample,track,heading,row.index,row.base)
        local ancestor, parent = row.ancestor
        if row.direct_parent then
            parent = world[ancestor.slot]
        else
            parent = row.parent and (sampled and row.sampled_parent or call(row.parent,"get_Rotation")) or heading
            if ancestor then
                local before = sampled and row.sampled_before or call(ancestor.joint,"get_Rotation")
                if not before then return end
                parent = compose(world[ancestor.slot],compose(inverse(before),parent))
            end
        end
        if not parent then return end
        local rotation = vec(product(-parent.x,-parent.y,-parent.z,parent.w,target))
        if weight > 0 then
            rotation = blend_rotation(rotation,row.original,weight)
            target = compose(parent,rotation)
        end
        world[i] = target
        targets[i] = rotation
        if row.name=="Hip" then
            hip=target
            -- 仅复用当前批次读取的真实父骨旋转，不能用已合成的上身目标旋转。
            if sampled and not ancestor and row.parent==hip_parent then sampled_parent=parent end
        end
    end
    return targets,hip,world,sampled_parent
end


local function same(a, b)
    return a and b and a:get_address() == b:get_address()
end

local function carrier_joints(call, transform, toes)
    local joints = {}
    for _, side in ipairs({"L", "R"}) do
        local chain = {}
        for index, name in ipairs(joint_names) do
            local full_name = side .. "_" .. name
            local joint = call(transform, "getJointByName(System.String)", full_name)
            if not joint then
                local alias = name == "Toe" and toes and toes[side]
                joint = alias and call(transform, "getJointByName(System.String)", alias)
                if not joint then return nil, full_name end
                if not same(call(joint, "get_Parent"), chain[index - 1]) then
                    return nil, "authored forefoot parent changed"
                end
            end
            chain[index] = joint
        end
        joints[side] = chain
    end
    return joints
end

-- 映射过大腿的部件不一定有完整腿链。原版网格在 PAK 中时没有散装权重，
-- 用实际关节确认可作为解算参考的部件。鞋底数据仍从所有适用部件汇总。
function M.select_carrier(parts, call, read_skin, preferred, body_id, measure_sole)
    local best, best_rank, best_height, best_preference = nil, -1, -1, -1
    local heights = measure_sole and {}
    local supports = {}
    for _, part in ipairs(parts) do
        local count, bounds, toes, _, support = read_skin(part)
        if support then supports[#supports + 1] = support end
        local height = 0
        if heights and bounds then
            height = math.max(bounds.L or 0, bounds.R or 0)
            for side, value in pairs(bounds) do
                heights[side] = math.max(heights[side] or 0, value)
            end
        end
        local rank = count and (count > 0 and count + 1 or 0) or 1
        local preference = (part.name == preferred and 4 or 0)
            + (part.slot == 4 and 2 or 0) + (part.name == body_id and 1 or 0)
        if rank > best_rank or rank == best_rank
            and (height > best_height or height == best_height and preference > best_preference) then
            local joints = carrier_joints(call, part.transform, toes)
            if joints then
                best = {part=part, count=count, joints=joints}
                best_rank, best_height, best_preference = rank, height, preference
            end
        end
    end
    return best, heights, supports
end


function M.bind(sdk_api, call, root, root_transform, carrier, stock_socket, expose, ownership, options)
    local joint_type = assert(sdk_api.find_type_definition("via.Joint"))
    local set_position = assert(joint_type:get_method("set_LocalPosition(via.vec3)"))
    local set_rotation = assert(joint_type:get_method("set_LocalRotation(via.Quaternion)"))
    local function joint(transform, name)
        return assert(call(transform, "getJointByName(System.String)", name), name)
    end
    -- 绑定时缓存关节读取入口。找不到同签名时沿用现有的按名读取。
    local function getter(name, returns)
        local ok, method = pcall(function()
            local candidate = joint_type:get_method(name)
            if candidate and not candidate:is_static() and candidate:get_num_params() == 0
                and candidate:get_return_type():get_full_name() == returns
                and candidate:get_declaring_type():get_full_name() == "via.Joint" then
                return candidate
            end
        end)
        return ok and method or nil
    end
    local get_position = getter("get_Position", "via.vec3")
    local get_rotation = getter("get_Rotation", "via.Quaternion")
    local get_local_position = getter("get_LocalPosition", "via.vec3")
    local get_local_rotation = getter("get_LocalRotation", "via.Quaternion")
    local function local_rotation(j)
        return get_local_rotation and get_local_rotation:call(j) or call(j, "get_LocalRotation")
    end
    local function local_position(j)
        return get_local_position and get_local_position:call(j) or call(j, "get_LocalPosition")
    end
    local function world_rotation(j)
        return assert(get_rotation and get_rotation:call(j) or call(j, "get_Rotation"))
    end
    local function world(j)
        return transform(assert(get_position and get_position:call(j) or call(j, "get_Position")), world_rotation(j))
    end
    local function rest(j)
        return {p=assert(call(j, "get_BaseLocalPosition")), q=assert(call(j, "get_BaseLocalRotation"))}
    end
    local render_joints = options and options.render_joints
    if not render_joints then
        local reason
        render_joints, reason = carrier_joints(call, carrier, options and options.toes)
        assert(render_joints, reason)
    end
    local hip = joint(root_transform, "Hip")
    local use_ankle = options and options.mode == "ankle"
    local ground_track = options and options.ground_track
    local ground_sample = ground_track and options.ground_sample
    local hip_parent = (use_ankle or ground_sample) and call(hip,"get_Parent")
    local walking_hip_parent = use_ankle and hip_parent
    if not hip_parent then ground_sample = nil end
    local origin, origin_transform
    if ground_sample and ownership and options.frame_owner and type(options.seated_origin) == "function"
        and type(sdk_api.to_ptr) == "function" then
        local ok, ptr = pcall(sdk_api.to_ptr, root_transform)
        if ok and type(ptr) == "userdata" then
            origin, origin_transform = options.seated_origin, ptr
        end
    end
    local owned_lift, owned_input, owned_output, raise_hip
    local saved_input = {}
    local last_lift, last_sit = {}, {original={}, output={}}
    local solve = use_ankle and M.solve_ankle or M.solve
    local pelvis
    if use_ankle or ground_sample then
        local cog = call(carrier,"getJointByName(System.String)","COG")
        local mesh_hip = call(carrier,"getJointByName(System.String)","Hip")
        if cog and mesh_hip and same(call(mesh_hip,"get_Parent"),cog) then
            local a,b = rest(cog),rest(mesh_hip)
            pelvis = {p=displacement(a,b),q=compose(a.q,b.q)}
        end
    end
    local sides = {}
    for _, side in ipairs({"L","R"}) do
        local driven, render, proxies = {}, render_joints[side], {}
        for i, name in ipairs(joint_names) do
            local full_name = side.."_"..name
            driven[i] = joint(root_transform,full_name)
            proxies[i] = joint(root_transform, "WMP_"..side.."_"..proxy_names[i])
            assert(not same(driven[i], proxies[i]), "proxy is a driver")
        end
        for i, parent in ipairs({driven[1], driven[2], driven[3], driven[4], proxies[4], driven[6]}) do
            assert(same(call(proxies[i], "get_Parent"), parent), "proxy parent changed")
        end
        local authored = {}
        for i = 2, #joint_names do
            authored[i-1] = rest(render[i])
        end
        local shin_parent = call(render[3], "get_Parent")
        if same(shin_parent, render[1]) and same(call(render[2], "get_Parent"), render[1]) then
            authored[2] = M.shin_from_thigh(authored[1], authored[2])
        end
        local original_proxies = {}
        for i, proxy in ipairs(proxies) do original_proxies[i] = rest(proxy) end
        local thigh = rest(render[1])
        local supports
        if ground_sample and options.supports then
            supports = {}
            for _, part in ipairs(options.supports) do
                if part[side] then supports[#supports+1] = part[side] end
            end
        end
        local rig = assert(M.prepare(authored,thigh.q,(use_ankle or ground_sample) and
            {pelvis=pelvis,thigh=thigh,height=options.heights and options.heights[side],
                sit=ground_sample~=nil,supports=supports}))
        -- 仅复用这一绑定的衣装静止轴，实时膝向、横向和脚底仍由当帧驱动。
        rig.bind_axes = {unit(rotate(identity,rig.bind[1].p)),unit(rotate(identity,rig.lower)),
            unit(rotate(identity,rig.distal))}
        sides[#sides+1] = {driven=driven, proxies=proxies, original_proxies=original_proxies,
            rig=rig, socket=stock_socket[side],
            heel_basis=rest(proxies[4]).q}
    end
    if ground_sample then
        for _,side in ipairs(sides) do
            side.sit_under_hip = {}
            for _,i in ipairs({1,2,3,4,6}) do
                local parent = call(side.driven[i],"get_Parent")
                while parent and not same(parent,hip) do parent=call(parent,"get_Parent") end
                side.sit_under_hip[i] = parent~=nil
            end
        end
    end
    local walk_batch, sit_batch, prepare_body, prepare_hands, submit_proxies
    if not expose and options and ownership then
        local ok, writer = pcall(prepare_proxy_writer,sdk_api,options,root_transform,sides)
        if ok then submit_proxies = writer end
        local prepare_drive
        prepare_drive, prepare_body, prepare_hands = joint_batches(sdk_api,options,root_transform,call)
        if prepare_drive then
            walk_batch = prepare_drive(sides,hip,walking_hip_parent)
            if ground_sample then
                -- 踝部模式的站姿批次已包含髋位。蹄尖模式仅在坐姿批次增加髋部读数。
                if walking_hip_parent then sit_batch = walk_batch
                else sit_batch = prepare_drive(sides,hip,true) end
            end
        end
    end
    local address = options and options.root_address
    local function owns_root()
        if call(root, "get_Valid") ~= true then return false end
        local current = call(root,"get_Transform")
        if address and current and root_transform then return address(current) == address(root_transform) end
        return same(current, root_transform)
    end
    local function still_raised(current)
        return owned_output and distance(current, owned_output) < 1e-5
    end
    local function write_lift(current, scale, lift)
        if not walking_hip_parent then return end
        if still_raised(current) then current = owned_input end
        if lift <= 0 then
            if owned_output and still_raised(local_position(hip)) then
                set_position:call(hip, new_vector(current.x,current.y,current.z))
            end
            owned_lift, owned_input, owned_output = nil,nil,nil
            return
        end
        -- 保留上次输出归属和恢复逻辑。只有本帧已解算的站走动作能合并父关节读数和髋位写入。
        if raise_hip then
            local x,y,z=raise_hip(current.x,current.y,current.z,lift/scale)
            if x then
                last_lift.x,last_lift.y,last_lift.z=x,y,z
                owned_lift,owned_input,owned_output=lift,keep_point(saved_input,current),last_lift
                return
            end
        end
        local displacement = rotate(inverse(world_rotation(hip_parent)), vec(0,lift/scale,0))
        local output = add(current,displacement)
        set_position:call(hip,new_vector(output.x,output.y,output.z))
        owned_lift, owned_input, owned_output = lift,keep_point(saved_input,current),keep_point(last_lift,output)
    end
    -- 每个实例复用自己的求解输入。驱动关节只采一次，写出前完成全部空间转换。
    local input = {{native={}}, {native={}}}
    local contacts = {{}, {}}
    local drive_axis = vec(1,0,0)
    for i, side in ipairs(sides) do
        local rig = side.rig
        contacts[i].shoe_height = rig.heel_height
        contacts[i].reach = rig.lengths[1]+rig.lengths[2]
    end
    -- 走姿和地坐过渡同时使用两份姿势，按当前绑定、当前侧分别复用容器。
    -- 只在非观察路径启用。每次求解覆盖全部六个变换，失败时不提交。
    local walk_poses
    if not expose then
        walk_poses = {}
        if ground_sample then sides.ground_poses = {} end
        for _,side in ipairs(sides) do
            side.rig.walk_pose = {}
            if ground_sample then side.rig.ground_pose = {} end
        end
    end
    local function solve_poses(height, scale, offset_y, lateral)
        local out = walk_poses or {}
        for i=1,2 do
            local side = sides[i]
            local row, contact = input[i], contacts[i]
            local source = shift_y(contact.hip,height)
            row.native.foot = sub(contact.ankle,source)
            out[i] = solve(side.rig, source, contact.contact, shift_y(row[2].p,-offset_y),
                row[1].q, row[2].q, compose(row[4].q, side.heel_basis), scale,
                row.native, lateral, height > 0, row.seated)
            if not out[i] then return end
        end
        return out
    end
    local function walking_frame(h, scale, offset_y, read_drive, can_lift)
        local lateral = rotate(h.q,drive_axis)
        for i=1,2 do
            local side = sides[i]
            local drive, row, contact = side.driven, input[i], contacts[i]
            row[1],row[2],row[3],row[4],row[6] = read_drive(drive[1],side,1), read_drive(drive[2],side,2),
                read_drive(drive[3],side,3),read_drive(drive[4],side,4),read_drive(drive[6],side,6)
            contact.hip = shift_y(follow(h.p,h.q,side.socket,scale),-offset_y)
            contact.ankle, contact.contact = shift_y(row[4].p,-offset_y), shift_y(row[6].p,-offset_y)
        end
        if use_ankle then
            for i=1,2 do
                local row = input[i]
                row.seated = M.seated_foot_weight(row[1].p,row[2].p,row[6].p,input[3-i][6].p)
            end
        end
        local lift = can_lift and M.sole_lift(contacts,scale) or 0
        local world_poses = solve_poses(lift,scale,offset_y,lateral)
        if not world_poses and lift > 0 then lift, world_poses = 0, solve_poses(0,scale,offset_y,lateral) end
        if not world_poses then return end
        return world_poses,lift
    end

    local body, sit_hip, arms, submit_rotations
    local function restore_sit()
        if body and body.loop then body.loop.leave() end
        if not sit_hip then return end
        local current = local_position(hip)
        if current and length(sub(current,sit_hip.output))<1e-5 then
            local original = sit_hip.original
            set_position:call(hip,new_vector(original.x,original.y,original.z))
        end
        sit_hip = nil
        for _,row in ipairs(body) do
            local q = row.original
            if q and rotation_close(call(row.joint,"get_LocalRotation"),row.written) then
                set_rotation:call(row.joint,new_rotation(q.w,q.x,q.y,q.z))
            end
            row.original,row.written = nil,nil
        end
    end

    local local_poses = {{}, {}}
    if submit_proxies then
        for _,leg in ipairs(local_poses) do
            for i=1,6 do leg[i]={p={},q={}} end
        end
    end
    local drive_step, drive_submit
    local solve_walk,solve_sit,sit_points,arm_targets
    if walk_batch and submit_proxies and type(options.linked_walk) == "function" then
        local ok,method = pcall(prepare_legs,options.linked_walk,sides,use_ankle,false)
        if ok and type(method) == "function" then solve_walk = method end
        if solve_walk and type(options.linked_drive) == "function" then
            local prepared, compute, submit, raise = pcall(prepare_drive_step, options.linked_drive,
                sdk_api, root_transform, hip, sides, use_ankle, walking_hip_parent)
            if prepared then drive_step, drive_submit, raise_hip = compute, submit, raise end
        end
    end
    if sit_batch and submit_proxies and type(options.linked_sit) == "function"
        and type(ground_track.loop_rows) == "function" then
        local ok,method = pcall(prepare_legs,options.linked_sit,sides,use_ankle,true)
        if ok and type(method) == "function" then
            solve_sit,sit_points = method,{{},{},{}}
            arm_targets = { {[2]={p=sit_points[2]}}, {[2]={p=sit_points[3]}} }
        end
    end
    local function write_plain_proxies()
        if submit_proxies and submit_proxies(local_poses) then return end
        for i,side in ipairs(sides) do
            for n,proxy in ipairs(side.proxies) do
                local sample_pose = local_poses[i][n]
                local p,q = sample_pose.p,sample_pose.q
                set_position:call(proxy,new_vector(p.x,p.y,p.z))
                set_rotation:call(proxy,new_rotation(q.w,q.x,q.y,q.z))
            end
        end
    end
    -- 方向只由当前角色的根旋转决定，缓存独立于每帧循环复用的临时向量。
    local last_root, last_heading, last_side
    local function seated_heading(actor)
        if expose then return ground_heading(actor) end
        local q = actor.q
        if last_root and last_root.x==q.x and last_root.y==q.y and last_root.z==q.z and last_root.w==q.w then
            return last_heading, last_side
        end
        local direction, side = ground_heading(actor)
        if not direction then return end
        last_heading = keep_rotation(last_heading or {},direction)
        last_side = keep_point(last_side or {},side)
        last_root = keep_rotation(last_root or {},q)
        return last_heading, last_side
    end
    local function play_sit(sample, scale)
        -- 同一次求解只读一次髋部和腿部。批读不完整时丢弃整组结果。
        local sample_world,h,current,values
        if sit_batch then sample_world,h,current,values = sit_batch() end
        if not sample_world then
            sample_world = world
            current = local_position(hip)
        end
        if not current then return "pending" end
        local original = still_raised(current) and owned_input or current
        if sit_hip and length(sub(current,sit_hip.output))<1e-5 then original=sit_hip.original end
        local actor
        if origin then
            local x,y,z,qx,qy,qz,qw = origin(origin_transform)
            if qw then actor = transform(vec(x,y,z),vec(qx,qy,qz,qw)) end
        end
        if not actor then
            actor = transform(assert(call(root_transform,"get_Position")),assert(call(root_transform,"get_Rotation")))
        end
        h = h or world(hip)
        local heading,side_axis = seated_heading(actor)
        if not heading then return "pending" end
        if not body then
            body,arms = sit_body(root_transform,call,sample.bones)
            if prepare_body then body.read_body = prepare_body(body) end
            if body.read_body and ground_track.prepare_seated_rows then
                local ok,run = pcall(ground_track.prepare_seated_rows,body,options)
                if ok and type(run)=="function" then body.sample_loop=run end
            end
            if prepare_hands and #arms == 2 then arms.read_hands = prepare_hands(arms) end
            if not expose and ownership and options then
                local ok,writer = pcall(prepare_rotation_writer,sdk_api,options,root_transform,body)
                if ok then submit_rotations = writer end
                if submit_rotations and body.bind_loop and body.hip and body.hip.parent==hip_parent then
                    local ready,loop = pcall(body.bind_loop,origin_transform,rotation_dot_limit)
                    if ready then body.loop=loop end
                end
            end
        end

        local weight = ground_track.standing_weight(sample,vec)
        local standing, cached_drivers, hip_parent_rotation
        if weight > 0 then
            if body.loop then body.loop.leave() end
            local parent = world(hip_parent)
            hip_parent_rotation = parent.q
            cached_drivers = {{}, {}}
            local native_h = transform(follow(parent.p,parent.q,original,scale),h.q)
            local hip_row = body[1]
            if hip_row and hip_row.name=="Hip" and hip_row.original
                and rotation_close(call(hip,"get_LocalRotation"),hip_row.written) then
                native_h.q = compose(parent.q,hip_row.original)
            end
            local delta = compose(native_h.q,inverse(h.q))
            local function native_driver(joint, side, index)
                local source = sample_world(joint)
                cached_drivers[side == sides[1] and 1 or 2][index] = source
                if not side.sit_under_hip[index] then return source end
                return transform(add(native_h.p,rotate(delta,sub(source.p,h.p))),compose(delta,source.q))
            end
            local pose, lift = walking_frame(native_h,scale,0,native_driver,walking_hip_parent)
            if pose then
                standing = {poses=pose,hip=add(native_h.p,vec(0,lift,0)),weight=weight}
            end
        end
        local rotations,hip_q,body_world,sampled_parent = body_targets(body,sample,ground_track,heading,
            call,standing and weight or 0,local_rotation,hip_parent)
        if not rotations or not hip_q then return "pending" end
        local poses,target_hip
        if values and solve_sit and not standing then
            local a,b,rotations_data,count,first,mix,length = ground_track.loop_rows(sample)
            if a and solve_sit(values,scale,actor.p.x,actor.p.y,actor.p.z,hip_q,heading,side_axis,
                a,b,rotations_data,count,first,mix,length,local_poses,sit_points) then
                poses,target_hip = arm_targets,sit_points[1]
            end
        end
        if not poses then
            poses,target_hip = ground_pose(sides,sample,ground_track,actor,hip_q,scale,standing,heading,side_axis)
        end
        if not poses then return "unreachable" end
        if sample.kind == "loop" or sample.source and sample.source.kind == "loop" then
            align_seated_hands(arms, sample, ground_track, heading, target_hip, poses, rotations, body_world, call)
        end

        if poses ~= arm_targets then
            local hip_turn, inverse_scale = compose(hip_q,inverse(h.q)), 1/scale
            for i,side in ipairs(sides) do
                local output = local_poses[i]
                for n = 1,6 do
                    local dest = poses[i][n]
                    local parent = n == 5 and poses[i][4] or cached_drivers and cached_drivers[i][n]
                        or sample_world(side.driven[n])
                    local turn = n ~= 5 and side.sit_under_hip[n] and hip_turn
                    output[n] = local_pose(dest,parent.p,parent.q,0,inverse_scale,false,
                        submit_proxies and output[n],turn,h.p,target_hip)
                end
            end
        end
        local parent_q = hip_parent_rotation or sampled_parent or world_rotation(hip_parent)
        local delta = mul(rotate(inverse(parent_q),sub(target_hip,h.p)),1/scale)
        local position = add(current,delta)
        keep_point(last_sit.original,original)
        keep_point(last_sit.output,position)
        sit_hip = last_sit
        owned_lift,owned_input,owned_output = nil,nil,nil
        set_position:call(hip,new_vector(position.x,position.y,position.z))
        if not ((body.loop and body.loop.commit(rotations)) or (submit_rotations and submit_rotations(rotations))) then
            for i,row in ipairs(body) do
                local q = rotations[i]
                set_rotation:call(row.joint,new_rotation(q.w,q.x,q.y,q.z))
                row.written = keep_rotation(row.last_rotation,q)
            end
        end
        write_plain_proxies()
        if expose then expose(poses) end
        return "applied"
    end


    local begin_frame
    local frame_owner = options and options.frame_owner
    local sampled_scale = {}
    local function solve_frame()
        if begin_frame then begin_frame() end
        local scale
        if frame_owner then
            local active, reason, x, y, z = frame_owner()
            if active == false then return reason end
            if active and x and y and z then
                sampled_scale.x, sampled_scale.y, sampled_scale.z = x, y, z
                scale = sampled_scale
            end
        end
        if not scale then
            if not owns_root() then return "retired" end
            if ownership and not ownership(false) then return "rebind" end
            scale = call(root_transform, "get_Scale")
        end
        if not scale or scale.x <= 0 or math.abs(scale.x-scale.y) > .0001 or math.abs(scale.x-scale.z) > .0001 then
            return "scale"
        end
        if ground_sample then
            local sample, waiting = ground_sample()
            if sample then return play_sit(sample,scale.x) end
            if waiting then return "pending" end
            restore_sit()
        end
        -- 恢复坐姿可能写入 Hip，必须先恢复后读取。
        -- 连续处理当帧的驱动读数，仍先写髋位，再写十二个代理。未能求解时尚未发起任何写入。
        if drive_step then
            local lift, current = drive_step(scale.x, owned_output, owned_lift)
            if lift then
                if current then write_lift(current, scale.x, lift) end
                if not drive_submit(local_poses) then write_plain_proxies() end
                return "applied"
            end
        end
        local sample_world,h,current,values
        if walk_batch then sample_world,h,current,values = walk_batch() end
        if not sample_world then
            sample_world,h = world,world(hip)
            current = walking_hip_parent and local_position(hip)
        end
        local offset = current and still_raised(current) and owned_lift or 0
        -- 复用同一帧的完整批读。解算器没有副作用，拒绝时用同一份输入走原路径。
        if values and solve_walk then
            local lift = solve_walk(values,scale.x,offset,local_poses)
            if lift then
                if current then write_lift(current,scale.x,lift) end
                write_plain_proxies()
                return "applied"
            end
        end
        local world_poses,lift = walking_frame(h,scale.x,offset,sample_world,current)
        if not world_poses then return "unreachable" end
        local correction, inverse_scale = lift-offset, 1/scale.x
        for index=1,2 do
            local row,output = input[index],local_poses[index]
            local result = world_poses[index]
            for i = 1,6 do
                local parent = i == 5 and result[4] or row[i]
                output[i] = local_pose(result[i],parent.p,parent.q,i == 5 and 0 or correction,
                    inverse_scale,not submit_proxies,submit_proxies and output[i])
            end
        end
        if current then write_lift(current,scale.x,lift) end
        if submit_proxies then
            write_plain_proxies()
        else
            for index, side in ipairs(sides) do
                for i, proxy in ipairs(side.proxies) do
                    local pose = local_poses[index][i]
                    set_position:call(proxy,pose.p)
                    set_rotation:call(proxy,pose.q)
                end
            end
        end
        if expose then expose(world_poses) end
        return "applied"
    end
    -- 同一绑定的回调重入不能重置外层的临时值。其他演员仍独立更新。
    local solving = false
    local function tick()
        if solving then return "pending" end
        solving = true
        local ok, result = pcall(solve_frame)
        solving = false
        if not ok then error(result, 0) end
        return result
    end
    local function reset()
        if not owns_root() or (ownership and not ownership(true)) then return end
        restore_sit()
        if owned_output and still_raised(local_position(hip)) then
            set_position:call(hip,new_vector(owned_input.x,owned_input.y,owned_input.z))
        end
        owned_lift, owned_input, owned_output = nil,nil,nil
        for _, side in ipairs(sides) do
            for i, proxy in ipairs(side.proxies) do
                local pose = side.original_proxies[i]
                set_position:call(proxy,pose.p)
                set_rotation:call(proxy,pose.q)
            end
        end
    end
    if not expose then vec, transform, begin_frame = frame_storage() end
    return tick, reset
end

return M
end

local api = new_solver()
function api.bind(...)
    return new_solver().bind(...)
end

return api
