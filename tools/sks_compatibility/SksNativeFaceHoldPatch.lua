-- Keep the author's indexed buffers and recovery. Only the verified hold
-- phase uses the established native position/rotation/scale writer.
local function native_facehold_animated_pose_batch(get, plan)
    local key, v = names.hold, {}
    local d = get(key)
    local hold = d:func("local function hold(")
    params(d, hold, v, "entry", "address")
    local sample = find(d, [[
@entry.animated_buf = @entry.animated_buf or { {}, {}, {} }
@snapshot(@entry, @entry.animated_buf)
@entry.animated = @entry.animated_buf
]], v, hold)
    find(d, "if @entry.verify_on_motion and not @matches(@entry, @entry.animated) then return false end", v, hold)
    find(d, [[
@snapshot_targets(@entry.tpose, @entry.tanimated_buf)
@entry.tanimated = @entry.tanimated_buf
]], v, hold)
    local output = find(d, "local @pre_pose = @pre[@address]", v, hold)
    find(d, "local @animated = @entry.animated", v, hold)
    find(d, [[
if @q then @q[1], @q[2], @q[3] = @animated[1][@i], @animated[2][@i], @animated[3][@i]
else @pre_pose[@joint.name] = { @animated[1][@i], @animated[2][@i], @animated[3][@i] } end
]], v, hold)
    find(d, "if @watched[@joint.name] then", v, hold)
    local finish = find(d, '@entry.phase = "hold"', v, hold)
    find(d, [[
@write_pose(@entry)
if @entry.tpose then @write_targets(@entry.tpose) end
@entry.phase = "hold"
]], v, hold)
    assert(sample.first < output.first and output.first < finish.first, "FaceHold hold order changed")

    local check = {}
    local matches = d:func("local function " .. v.matches .. "(")
    params(d, matches, check, "entry", "sample")
    find(d, "return @same(@entry.pos, @sample[1]) and @same(@entry.rot, @sample[2], true) and @same(@entry.scale, @sample[3])", check, matches)
    local same = d:func("local function " .. check.same .. "(")
    find(d, [[
if math.abs(@p.x - @q.x) > @epsilon or math.abs(@p.y - @q.y) > @epsilon or math.abs(@p.z - @q.z) > @epsilon
    or (@rotation and math.abs(@p.w - @q.w) > @epsilon) then return false end
]], v, same)

    local watch = member(d, "watch", v)
    local register = {}
    params(d, watch, register, "names")
    register.watched = v.watched
    local names_loop = find(d, "for _, @name in ipairs(@names) do @watched[@name] = true end", register, watch)

    local source_capture = d:func("local function " .. v.snapshot .. "(")
    local target_capture = d:func("local function " .. v.snapshot_targets .. "(")
    local read = {}
    find(d, "@pos[@i], @rot[@i] = @position:call(@joint.joint), @rotation:call(@joint.joint)", read, source_capture)
    find(d, "if @scale and @set_scale then @size[@i] = @scale:call(@joint.joint) end", read, source_capture)
    find(d, "@position:call(@target_joint.joint), @rotation:call(@target_joint.joint), @scale:call(@target_joint.joint)", read, target_capture)

    local restore = d:func("local function restore_pose(")
    local source = {}
    params(d, restore, source, "entry", "consume")
    local restore_pose = find(d, "local @pose = @entry.animated or @entry.resume", source, restore)
    local restore_target = d:func("local function restore_targets(")
    local target = {}
    params(d, restore_target, target, "entry", "consume")
    local restore_targets = find(d, "local @pose, @target = @entry.tanimated, @entry.tpose", target, restore_target)

    local reapply = member(d, "reapply", v)
    local writes = find(d, "@write_pose(@entry) if @entry.tpose then @write_targets(@entry.tpose) end", v, reapply)
    local update = member(d, "update", v)
    find(d, "local @ok, @error = pcall(@update_one, @adapter, @face, @address, @targets)", {}, update)
    local forget = member(d, "forget", v)
    find(d, "@faces[@address], @pre[@address] = nil, nil", {}, forget)
    local cleanup = d:func("local function cleanup(")
    find(d, "restore_pose(@entry, true)", {}, cleanup)
    find(d, "restore_targets(@entry, true)", {}, cleanup)

    local audit = member(d, "audit", v)
    local point = find(d, "local @delta, @current, @index, @jaw = 0, 0, 1, nil", {}, audit)
    local uses = {}
    d:find("@entry.animated[", {first=point.last+1,last=audit.last}, {entry=v.entry}, true, function(hit)
        uses[#uses+1] = hit
        return false
    end)
    assert(#uses == 6, "FaceHold animated audit changed")

    add(plan, key, d, "before", at(1), [[
local __wmp_pose_batch = require("WMPDependencyCompatibility.SksAnimatedPoseBatch")
local __wmp_watch_revision = 0
]], v)
    add(plan, key, d, "replace", names_loop, [[
for _, @name in ipairs(@names) do
    if not @watched[@name] then
        @watched[@name] = true
        __wmp_watch_revision = __wmp_watch_revision + 1
    end
end
]], register)
    add(plan, key, d, "before", at(sample.first), [[
local __wmp_held = __wmp_pose_batch.hold(@entry, @address, @pre, @watched, __wmp_watch_revision,
    @snapshot, @snapshot_targets, @epsilon, true)
if __wmp_held == false then return false end
if not __wmp_held then
]], v)
    add(plan, key, d, "before", at(finish.first), "end", v)
    add(plan, key, d, "before", at(restore_pose.first), [[
local __wmp_result = __wmp_pose_batch.restore(@entry, false, @consume)
if __wmp_result ~= nil then return __wmp_result end
]], source)
    add(plan, key, d, "before", at(restore_targets.first), [[
local __wmp_result = __wmp_pose_batch.restore(@entry, true, @consume)
if __wmp_result ~= nil then return __wmp_result end
]], target)
    add(plan, key, d, "before", at(writes.first), "if not __wmp_pose_batch.reapply(@entry) then", v)
    add(plan, key, d, "after", at(writes.last), "end", v)
    add(plan, key, d, "before", at(point.first), "local __wmp_anim = __wmp_pose_batch.animated(@entry)", v)
    for _, hit in ipairs(uses) do add(plan, key, d, "replace", hit, "__wmp_anim[", v) end
end

M.features[#M.features + 1] = {
    id = "native_facehold_animated_pose_batch", modules = {names.hold},
    requires = {"face_ownership"}, after_patches = true,
    patch = native_facehold_animated_pose_batch,
}
