-- Conservative head-frustum checks for already admitted SKS NPCs.
local View = {}
View.__index = View

local REFRESH = 0.10
local TURN_REFRESH = 0.04
local TURN_RESPONSE = 0.25
local TURN_LIMIT = math.cos(math.rad(12))
local HEAD_RADIUS = 0.45
local SCREEN_MARGIN = 1.16
local PAUSE_FACING = -0.05
local RESUME_FACING = 0

local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

-- 每个视图独享两组数字。更新其中一组时，另一组仍可用于比较转向。
-- 不保存相机、矩阵、角色或从游戏借用的向量对象。
local function storage()
    return {x={}, y={}, w={}}
end

local function row(target, a, b, c, d, axis)
    local x, y, z, w = a[axis], b[axis], c[axis], d[axis]
    if not (finite(x) and finite(y) and finite(z) and finite(w)) then return end
    target.x, target.y, target.z, target.w = x, y, z, w
    return target
end

local function dot(p, x, y, z)
    return p.x*x + p.y*y + p.z*z + p.w
end

local function frustum(output, matrix, eye_x, eye_y, eye_z)
    if not matrix then return end
    -- Matrix4x4f exposes zero-based columns. Retain the clip rows so the
    -- per-head test needs no projected divisions or normalized side planes.
    local a, b, c, d = matrix[0], matrix[1], matrix[2], matrix[3]
    if not (a and b and c and d) then return end
    local x, y, w = row(output.x,a,b,c,d,"x"), row(output.y,a,b,c,d,"y"), row(output.w,a,b,c,d,"w")
    if not (x and y and w) then return end
    local length = math.sqrt(w.x*w.x + w.y*w.y + w.z*w.z)
    if not finite(length) or length <= 1e-6 then return end
    output.near = HEAD_RADIUS*length
    output.nx, output.ny, output.nz = w.x/length, w.y/length, w.z/length
    if finite(eye_x) and finite(eye_y) and finite(eye_z) then
        output.eye_x, output.eye_y, output.eye_z = eye_x, eye_y, eye_z
    else
        output.eye_x, output.eye_y, output.eye_z = nil, nil, nil
    end
    return output
end

local function sample(self)
    local dest = self.last_frustum == self.front and self.back or self.front
    return frustum(dest, self.camera(self.face_forward ~= nil))
end

-- 头部横穿相机平面时不能用深度做除法。只在整个头部都越过侧边时暂停，
-- 给近景留出头部半径，避免远处角色在转镜头途中反复唤醒。
local function beyond_side(axis, x, y, z, edge)
    local excess = math.abs(dot(axis,x,y,z)) - edge
    return excess > 0 and excess*excess > HEAD_RADIUS*HEAD_RADIUS *
        (axis.x*axis.x + axis.y*axis.y + axis.z*axis.z)
end

local function clearly_outside(camera, x, y, z)
    local w = dot(camera.w,x,y,z)
    if w < -camera.near then return true end
    if w <= camera.near then
        local edge = SCREEN_MARGIN*(w + camera.near)
        return beyond_side(camera.x,x,y,z,edge) or beyond_side(camera.y,x,y,z,edge)
    end
    local edge = SCREEN_MARGIN*w
    return math.abs(dot(camera.x,x,y,z)) > edge or math.abs(dot(camera.y,x,y,z)) > edge
end

local function facing_dot(camera, px, py, pz, nx, ny, nz)
    if not (finite(nx) and finite(ny) and finite(nz)) then return end
    local x, y, z = camera.eye_x-px, camera.eye_y-py, camera.eye_z-pz
    local from_head = x*x + y*y + z*z
    local normal = nx*nx + ny*ny + nz*nz
    if from_head < HEAD_RADIUS^2 or normal < 1e-10 then return end
    local score = (nx*x + ny*y + nz*z) / math.sqrt(from_head*normal)
    if finite(score) then return score end
end

function View.new(camera, head, face_forward)
    return setmetatable({ camera = camera, head = head, face_forward = face_forward, epoch = 0,
        front = storage(), back = storage(),
        stats = {camera_samples=0, head_samples=0, outside_samples=0, unreadable_samples=0,
            facing_samples=0, away_samples=0, facing_unreadable=0, pausing=0, resuming=0,
            camera_turns=0, fast_camera_samples=0},
        records = setmetatable({}, { __mode = "k" }) }, View)
end

function View:reset()
    self.at, self.last_frustum, self.quick_until = nil, nil, nil
    self.records = setmetatable({}, { __mode = "k" })
end

function View:allow(subject, root, now)
    local quick = self.quick_until and now < self.quick_until
    local refresh = quick and TURN_REFRESH or REFRESH
    if not self.at or now < self.at or now >= self.at + refresh then
        local old = now >= (self.at or now) and self.last_frustum or nil
        self.at, self.epoch = now, self.epoch + 1
        self.stats.camera_samples = self.stats.camera_samples + 1
        if quick then self.stats.fast_camera_samples = self.stats.fast_camera_samples + 1 end
        local ok, geometry = pcall(sample, self)
        if old and ok and geometry then
            if old.nx*geometry.nx + old.ny*geometry.ny + old.nz*geometry.nz < TURN_LIMIT then
                self.quick_until = now + TURN_RESPONSE
                self.stats.camera_turns = self.stats.camera_turns + 1
            end
        elseif not old then
            self.quick_until = nil
        end
        self.last_frustum = ok and geometry or nil
    end
    local record = self.records[subject]
    if not record or record.root ~= root then
        record = { root=root }
        self.records[subject] = record
    end
    if record.epoch == self.epoch then return record.allowed end
    local consecutive = record.epoch == self.epoch - 1
    local was_allowed = record.allowed
    record.epoch, record.allowed = self.epoch, true
    local camera = self.last_frustum
    local outside, away = false, false
    if camera then
        self.stats.head_samples = self.stats.head_samples + 1
        local ok, x, y, z, transform, head, cached = pcall(self.head, subject, record.head)
        record.head = ok and cached or nil
        if ok and finite(x) and finite(y) and finite(z) then
            outside = clearly_outside(camera, x, y, z)
            if not outside and self.face_forward and camera.eye_x then
                self.stats.facing_samples = self.stats.facing_samples + 1
                local readable, nx, ny, nz, axis = pcall(self.face_forward, transform, head, record.face_axis)
                record.face_axis = readable and axis or nil
                local score = readable and facing_dot(camera, x, y, z, nx, ny, nz) or nil
                if score then
                    away = score <= PAUSE_FACING or (consecutive and record.away and score < RESUME_FACING)
                else
                    self.stats.facing_unreadable = self.stats.facing_unreadable + 1
                end
            end
        else
            self.stats.unreadable_samples = self.stats.unreadable_samples + 1
        end
    else
        self.stats.unreadable_samples = self.stats.unreadable_samples + 1
    end
    if outside then self.stats.outside_samples = self.stats.outside_samples + 1 end
    if away then self.stats.away_samples = self.stats.away_samples + 1 end
    local excluded = outside or away
    if excluded then record.allowed = not (consecutive and record.excluded) end
    if was_allowed == true and not record.allowed then self.stats.pausing = self.stats.pausing + 1 end
    if was_allowed == false and record.allowed then self.stats.resuming = self.stats.resuming + 1 end
    record.excluded, record.away = excluded, away
    return record.allowed
end

function View:snapshot()
    local stats = {}
    for name, value in pairs(self.stats) do stats[name] = value end
    return stats
end

return View
