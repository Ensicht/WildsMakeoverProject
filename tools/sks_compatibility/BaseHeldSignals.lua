-- Use the shared three-channel producer with the split BoneReads consumer.
-- A full match is required since local_pose may otherwise expose scratch data.
do
    local function held_signals(get, plan)
        local key, v = names.bone_reads, {}
        local d = get(key)
        import(d, names.hold, "holder", v)
        local wilds = get(names.wilds_adapter)
        local game = {}
        import(wilds, key, "reads", game)
        find(wilds, "@reads.read(@handle.signals, @values)", game)
        local read = member(d, "read", v)
        params(d, read, v, "handle", "out")
        local body = find(d, [=[
if @api.off then
    for _, @b in ipairs(@handle.list) do @out[@b.key] = 0 end
    return
end
local @held = @holder.active()
if @handle.addrs and not @held then
    local @native = rawget(_G, "sks_native")
    local @ok, @flat = pcall(@native.joint_read, @handle.addrs, @handle.modes, @handle.buf)
    if @ok and type(@flat) == "table" then
        @handle.buf = @flat
        return @fast(@handle, @out, @flat)
    end
    @handle.addrs = nil
end
local @m = @methods()
local @hp, @hq
if not @held then @hp, @hq = @m.pos:call(@handle.head), @m.rot:call(@handle.head) end
local function @local_pose(@node)
    local @p, @q, @scale = @holder.pose(@handle.addr, @node.name)
    if not @p then @p, @q = @m.lpos:call(@node.joint), @m.lrot:call(@node.joint) end
    return @p, @q, @scale or (@m.lscl and @m.lscl:call(@node.joint))
end
for _, @b in ipairs(@handle.list) do
    local @s, @v = @b.sig, nil
    if @s.kind == "rot" then
        local @q = @held and select(2, @holder.pose(@handle.addr, @s.bone)) or nil
        @q = @q or @m.lrot:call(@b.j)
        if @q then @v = @s.sign * (@twist(@q, @b.rest, @s.axis) - @s.rest) / @s.full end
    else
        local @at
        if @held then
            @at = @b.chain and @compose(@b.chain, @local_pose)
        elseif @hp and @hq then
            local @p = @m.pos:call(@b.j)
            if @p then @at = { @qrot(@hq, @p.x - @hp.x, @p.y - @hp.y, @p.z - @hp.z, true) } end
        end
        if @at then
            if not @b.rest then @b.rest, @b.off = @at, 0 end
            local @off = @b.off or @s.rest
            @v = @s.sign * (@at[@s.axis] - @b.rest[@s.axis] - @off) / @s.full
        end
    end
    @v = @value(@b, @v)
    if @v then @out[@b.key] = @v end
end
]=], v, read)
        assert(body.first == read.first and body.last == read.last, "signal read changed")
        check_signal_math(d, v, 4, 3)
        local pos = find(d, "@holder.pose(@handle.addr, @node.name)", v, read)
        local rot = find(d, "@holder.pose(@handle.addr, @s.bone)", v, read)
        add(plan, key, d, "before", at(1),
            'local __wmp_signal_pose = require("WMPDependencyCompatibility.SksAnimatedPoseBatch").signal_pose', v)
        add(plan, key, d, "replace", pos, "__wmp_signal_pose(@holder, @handle.addr, @node.name)", v)
        add(plan, key, d, "replace", rot, "__wmp_signal_pose(@holder, @handle.addr, @s.bone)", v)
        defer_three_channels(get, plan)
    end
    M.features[#M.features+1] = {
        id="held_signal_rows", requires={"native_facehold_animated_pose_batch"},
        modules={names.hold,names.bone_reads},
        after_patches=true, patch=held_signals,
    }
end
