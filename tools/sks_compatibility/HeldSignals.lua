-- Use the shared three-channel producer with the split BoneReads consumer.
-- A full match is required since local_pose may otherwise expose scratch data.
do
    local function scalar_channels(d, key, v, read, plan)
        -- check_signal_math has checked both callers and the complete private math.
        -- Keep bind-time references as tables and return numbers to the live reader.
        for _, id in ipairs({"__wmp_pose_at", "__wmp_methods", "__wmp_local_channel", "__wmp_begin_chain", "__wmp_chain_read", "__wmp_live", "__wmp_x", "__wmp_y", "__wmp_z"}) do
            if d.occurrences[id] then return false end
        end
        -- At binding the private callback ignores all but the joint. A different
        -- signature could give the added live arguments a different meaning.
        local bind = member(d, "bind", {}, true)
        if not bind or not find(d, [=[
@binding.rest = @compose(@binding.chain, function(@child)
    return @method.bpos:call(@child.joint), @method.brot:call(@child.joint), @method.bscl and @method.bscl:call(@child.joint)
end)
]=], {compose=v.compose}, bind, true) then return false end
        local compose = assert(d:func("local function " .. v.compose .. "("))
        local c = {}
        params(d, compose, c, "chain", "sample")
        local index = find(d, "@sample(@part)", c, compose)
        local finish = find(d, "return { @x, @y, @z }", c, compose)
        add(plan, key, d, "before", at(compose.args_end), ", __wmp_live, __wmp_methods, __wmp_chain_read", c)
        add(plan, key, d, "replace", index, "@sample(@part, __wmp_live, __wmp_methods, __wmp_chain_read)", c)
        add(plan, key, d, "before", finish, "if __wmp_live then return @x, @y, @z end", c)

        local twist = assert(d:func("local function " .. v.twist .. "("))
        local t = {}
        params(d, twist, t, "q", "rest", "axis")
        local rotation = find(d, [=[
local @d = { @rw * @q.x + @rx * @q.w + @ry * @q.z - @rz * @q.y,
             @rw * @q.y - @rx * @q.z + @ry * @q.w + @rz * @q.x,
             @rw * @q.z + @rx * @q.y - @ry * @q.x + @rz * @q.w }
if @dw < 0 then @dw = -@dw; @d[@axis] = -@d[@axis] end
return @deg(2 * @atan2(@d[@axis], @dw))
]=], t, twist)
        add(plan, key, d, "replace", rotation, [=[
local __wmp_x = @rw * @q.x + @rx * @q.w + @ry * @q.z - @rz * @q.y
local __wmp_y = @rw * @q.y - @rx * @q.z + @ry * @q.w + @rz * @q.x
local __wmp_z = @rw * @q.z + @rx * @q.y - @ry * @q.x + @rz * @q.w
local @d = @axis == 1 and __wmp_x or @axis == 2 and __wmp_y or @axis == 3 and __wmp_z or nil
if @dw < 0 then @dw = -@dw; @d = -@d end
return @deg(2 * @atan2(@d, @dw))
]=], t)
        local getter_clause = find(d, [=[
local function @local_pose(@node)
    local @p, @q, @scale = @holder.pose(@handle.addr, @node.name)
    if not @p then @p, @q = @m.lpos:call(@node.joint), @m.lrot:call(@node.joint) end
    return @p, @q, @scale or (@m.lscl and @m.lscl:call(@node.joint))
end
]=], v, read)
        add(plan, key, d, "replace", getter_clause, "", v)
        local raw = d:func("local function "..v.methods.."(")
        local contract = raw and find(d, [=[
local function @methods()
    if @meta then return @meta end
    local @kind = sdk.find_type_definition("via.Joint")
    @meta = {}
    for @field, @name in pairs({ pos="get_Position", rot="get_Rotation", lpos="get_LocalPosition",
        lrot="get_LocalRotation", lscl="get_LocalScale", name="get_Name", parent="get_Parent",
        bpos="get_BaseLocalPosition", brot="get_BaseLocalRotation", bscl="get_BaseLocalScale" }) do
        @meta[@field] = @kind:get_method(@name)
    end
    return @meta
end
]=], {methods=v.methods}, {first=raw.header.first,last=raw.finish}, true)
        local extra = contract and 'require("WMPDependencyCompatibility.SksAnimatedPoseBatch").signal_local' or "nil"
        add(plan, key, d, "before", read.header, "local __wmp_local_channel = "..extra..[=[

local __wmp_begin_chain = __wmp_local_channel and require("WMPDependencyCompatibility.SksAnimatedPoseBatch").signal_round
local function __wmp_pose_at(@node, @handle, @m, __wmp_chain_read)
    local @p, @q, @scale = __wmp_signal_pose(@holder, @handle.addr, @node.name)
    if not @p and not @scale and __wmp_local_channel then return __wmp_local_channel(@node, @m, __wmp_chain_read) end
    if not @p then @p, @q = @m.lpos:call(@node.joint), @m.lrot:call(@node.joint) end
    return @p, @q, @scale or (@m.lscl and @m.lscl:call(@node.joint))
end
]=], v)
        local entry = find(d, "local @hp, @hq if not @held then", v, read)
        add(plan, key, d, "before", entry,
            "local __wmp_chain_read = @held and __wmp_begin_chain and __wmp_begin_chain(@holder)", v)
        local old = find(d, "local @at if @held then", v, read)
        local edge = find(d, "@off) / @s.full", v, read)
        add(plan, key, d, "replace", {first=old.first, last=edge.last}, [=[
local __wmp_x, __wmp_y, __wmp_z
if @held then
    if @b.chain then
        __wmp_x, __wmp_y, __wmp_z = @compose(@b.chain, __wmp_pose_at, @handle, @m, __wmp_chain_read)
    end
elseif @hp and @hq then
    local @p = @m.pos:call(@b.j)
    if @p then __wmp_x, __wmp_y, __wmp_z = @qrot(@hq, @p.x - @hp.x, @p.y - @hp.y, @p.z - @hp.z, true) end
end
if __wmp_x then
    if not @b.rest then @b.rest, @b.off = {__wmp_x, __wmp_y, __wmp_z}, 0 end
    local @off = @b.off or @s.rest
    local @at = @s.axis == 1 and __wmp_x or @s.axis == 2 and __wmp_y or @s.axis == 3 and __wmp_z or nil
    @v = @s.sign * (@at - @b.rest[@s.axis] - @off) / @s.full
]=], v)
        return true
    end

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
        if not scalar_channels(d, key, v, read, plan) then
            add(plan, key, d, "replace", pos, "__wmp_signal_pose(@holder, @handle.addr, @node.name)", v)
        end
        add(plan, key, d, "replace", rot, "__wmp_signal_pose(@holder, @handle.addr, @s.bone)", v)
        defer_three_channels(get, plan)
    end
    M.features[#M.features+1] = {
        id="held_signal_rows", requires={"native_facehold_animated_pose_batch"},
        modules={names.hold,names.bone_reads},
        after_patches=true, patch=held_signals,
    }
end
