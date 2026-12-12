local function deferred_watched_pose(get, plan)
    local hold, h = get(names.hold), {}
    local pose = member(hold, "pose", h)
    params(hold, pose, h, "addr", "name")
    local getter = find(hold, [=[
local @row = @pre[@addr]
@row = @row and @row[@name]
if @row then return @row[1], @row[2], @row[3] end
return nil
]=], h, pose)
    assert(getter.first == pose.first and getter.last == pose.last, "pose getter changed")
    assert(#hold.occurrences[h.pre] == 9, "pose rows escape")
    local emit = find(hold, "if @row then return @row[1], @row[2], @row[3] end", h, pose)
    local run = hold:func("local function hold(")
    local dispatch = find(hold, [=[
__wmp_pose_batch.hold(@entry, @address, @pre, @watched, __wmp_watch_revision,
    @snapshot, @target_snapshot, @eps, true)
]=], h, run)
    find(hold, [=[
local @poses = @pre[@address]
if not @poses then @poses = {}; @pre[@address] = @poses end
local @values = @entry.animated
for @i, @j in ipairs(@entry.joints) do
    if @watched[@j.name] then
        local @q = @poses[@j.name]
        if @q then @q[1], @q[2], @q[3] = @values[1][@i], @values[2][@i], @values[3][@i]
        else @poses[@j.name] = { @values[1][@i], @values[2][@i], @values[3][@i] } end
    end
end
]=], h, run)
    add(plan, names.hold, hold, "before", emit, "if @row then __wmp_pose_batch.materialize(@row) end", h)
    add(plan, names.hold, hold, "after", at(pose.finish), [=[
__wmp_pose_batch.record_pose_reader(@api.pose, function(addr, name)
    local data = @pre[addr]
    return data and data[name]
end)
]=], h)
    add(plan, names.hold, hold, "replace", at(dispatch.last-1), '"scalar"', h)

    local require_batch = 'local __wmp_scalar_pose = require("WMPDependencyCompatibility.SksAnimatedPoseBatch")'
    local wilds, w = get(names.wilds_adapter), {}
    import(wilds, names.hold, "holder", w)
    local binder = wilds:func("local function bind_bones(")
    local body = find(wilds, [=[
sample = function(@name)
    local @spec = @specs[@name]
    local @flat, @i = @handle.flat, @index[@name]
    if @flat and @i then
        local @offset = (@i - 1) * 14
        if @spec.kind == "pos" then
            local @x, @y, @z = @flat[@offset + 1], @flat[@offset + 2], @flat[@offset + 3]
            if not (@x and @y and @z) then return nil end
            local @v = @vectors[@name]; @v.x, @v.y, @v.z = @x, @y, @z
            return @v
        end
        local @x, @y, @z, @w = @flat[@offset + 4], @flat[@offset + 5], @flat[@offset + 6], @flat[@offset + 7]
        if not (@x and @y and @z and @w) then return nil end
        local @q = @quats[@name]; @q.x, @q.y, @q.z, @q.w = @x, @y, @z, @w
        return nil, @q
    end
    local @hp, @hr = @holder.pose(@addr, @spec.bone or @name)
    if @hp then
        if @spec.kind == "pos" then return @hp end
        return nil, @hr
    end
    local @joint = @joints[@name]
    if @spec.kind == "pos" then return @position:call(@joint) end
    return nil, @rotation:call(@joint)
end,
}
return @handle
]=], w, binder)
    assert(body.last == binder.last, "calibration binding changed")
    local result = find(wilds, "return @handle", w, binder)
    add(plan, names.wilds_adapter, wilds, "before", binder.header, require_batch, w)
    add(plan, names.wilds_adapter, wilds, "before", result,
        "__wmp_scalar_pose.record_pose_sample(@handle, @addr, @specs, @holder)", w)

    local signals, s = get(names.signals), {}
    local measure = member(signals, "measure", s)
    params(signals, measure, s, "spec", "position", "rotation")
    local scalar = find(signals, [=[
local @n, @a = @spec.neutral, @spec.axis
if @spec.kind == "pos" then
    if not @position then return nil end
    return ((@position.x - @n[1]) * @a[1] + (@position.y - @n[2]) * @a[2] + (@position.z - @n[3]) * @a[3]) * 1000
end
if not @rotation then return nil end
local @ax, @ay, @az, @aw = -@n[4], -@n[5], -@n[6], @n[7]
local @bx, @by, @bz, @bw = @rotation.x, @rotation.y, @rotation.z, @rotation.w
local @x = @aw * @bx + @ax * @bw + @ay * @bz - @az * @by
local @y = @aw * @by - @ax * @bz + @ay * @bw + @az * @bx
local @z = @aw * @bz + @ax * @by - @ay * @bx + @az * @bw
local @w = @aw * @bw - @ax * @bx - @ay * @by - @az * @bz
if @w < 0 then @x, @y, @z, @w = -@x, -@y, -@z, -@w end
local @length = math.sqrt(@x*@x + @y*@y + @z*@z)
if @length < 1e-9 then return 0 end
return (@x*@a[1] + @y*@a[2] + @z*@a[3]) / @length * math.deg(2 * math.atan(@length, @w))
]=], s, measure)
    assert(scalar.first == measure.first and scalar.last == measure.last, "calibration consumer changed")
    local reader = signals:func("local function measure_joint(")
    params(signals, reader, s, "spec", "sample", "name")
    local call = find(signals, "return @api.measure(@spec, @sample(@name))", s, reader)
    assert(call.first == reader.first and call.last == reader.last, "sample no longer private")
    add(plan, names.signals, signals, "after", at(measure.finish),
        require_batch .. "\nlocal __wmp_original_measure = @api.measure", s)
    add(plan, names.signals, signals, "before", call, [=[
if @api.measure == __wmp_original_measure then
    local __wmp_used, __wmp_value = __wmp_scalar_pose.measure_watched(@api.measure, @spec, @sample, @name)
    if __wmp_used then return __wmp_value end
end
]=], s)
end

M.features[#M.features+1] = {
    id = "deferred_watched_pose", requires = {"native_facehold_animated_pose_batch"},
    modules = {names.hold, names.wilds_adapter, names.signals}, after_patches = true,
    patch = deferred_watched_pose,
}
