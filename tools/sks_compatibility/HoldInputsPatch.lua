-- The three-argument holder consumes a face list and a per-primary map of
-- ready targets synchronously. Keep scene lifetime, rates and SDK calls intact.
do
    local function count(doc, fn, name, expected)
        local uses = 0
        for _, p in ipairs(doc.occurrences[name] or {}) do
            if fn.first <= p and p <= fn.last then uses = uses + 1 end
        end
        assert(uses == expected, "changed FaceHold ownership: " .. name)
    end

    local function hold_inputs(get, plan)
        local h, a, v, u = get(names.hold), get(names.api), {}, {}
        local update = member(h, "update", v)
        local head = find(h, "function @api.update(@adapter, @list, @targets)", v)
        local mark = find(h, [=[
local @seen = {}
for _, @face in ipairs(@list) do
    local @addr = @face:get_address()
    @seen[@addr] = true
    local @ok, @err = pcall(@step, @adapter, @face, @addr, @targets)
]=], v, update)
        local prune = find(h, [=[
for @addr, @e in pairs(@faces) do
    if not @seen[@addr] then
        @restore(@e)
        @reset(@e)
        @rates(@e, false)
        @faces[@addr], @pre[@addr] = nil, nil
    end
end
]=], v, update)
        assert(head.first == update.header.first and prune.last == update.last and mark.last < prune.first)
        count(h, update, v.seen, 3)
        count(h, update, v.list, 1)
        count(h, update, v.targets, 1)
        local seen = find(h, "local @seen = {}", v, mark)

        -- Trace the two lists all the way through rebinding. The holder must
        -- store only a string signature and its own list of resolved joints.
        local step = assert(h:func("local function " .. v.step .. "("))
        find(h, "local @passed = @targets and @targets[@addr] or nil local @sig = @signature(@passed)", v, step)
        find(h, "@e = @start(@adapter, @face, @passed, __wmp_recheck)", v, step)
        count(h, step, v.passed, 3)
        count(h, step, v.targets, 4)
        local start = assert(h:func("local function " .. v.start .. "("))
        find(h, "target_sig = @signature(@targets)", v, start)
        find(h, "@e.targets = @resolve(@targets, @e.joints)", v, start)
        count(h, start, v.targets, 3)
        local resolve = assert(h:func("local function " .. v.resolve .. "("))
        find(h, "if not @targets or #@targets == 0 or not", v, resolve)
        find(h, "for _, @target in ipairs(@targets) do", v, resolve)
        count(h, resolve, v.targets, 3)
        local signature = find(h, [=[
local function @signature(@targets)
    if not @targets or #@targets == 0 then return "" end
    local @parts = {}
    for _, @target in ipairs(@targets) do
        local @ok, @addr = pcall(function() return @target.mesh:get_address() end)
        @parts[#@parts + 1] = @ok and tostring(@addr) or tostring(@target.name)
    end
    return table.concat(@parts, ",")
end
]=], v)
        for name, expected in pairs({[v.start]=2, [v.step]=2, [v.resolve]=2, [v.signature]=3}) do
            assert(#h.occurrences[name] == expected)
        end
        local motion = member(a, "update_motion", u)
        import(a, names.hold, "holder", u)
        find(a, "pcall(@collect)", u, motion)
        local collect = assert(a:func("local function " .. u.collect .. "("))
        local flow = find(a, [=[
local @faces, @targets = {}, {}
for _, @rig in ipairs(@ctx.rigs) do
    if __wmp_sks.allow_rig(@rig) and __wmp_sks_view.allow_hold(@rig) then
        @faces[#@faces + 1] = @rig.face
        if @rig.primary then
            local @ready = {}
            for _, @t in ipairs(@rig.targets) do
                if @t.stable >= @guard.STABLE_FRAMES then @ready[#@ready + 1] = @t end
            end
            if #@ready > 0 then @targets[@rig.face:get_address()] = @ready end
        end
    end
end
local @time = @timer()
@holder.update(@api.adapter, @faces, @targets)
@perf.record("face_hold", @timer() - @time)
]=], u, collect)
        count(a, collect, u.faces, 4)
        count(a, collect, u.targets, 4)
        count(a, collect, u.ready, 5)
        local alloc = find(a, "local @faces, @targets = {}, {}", u, flow)
        local ready = find(a, "local @ready = {}", u, flow)
        local call = find(a, "@holder.update(@api.adapter, @faces, @targets)", u, flow)
        local prepare = member(a, "prepare_motion", u)
        local protected = find(a, [=[
pcall(function()
    if @cfg.enabled and @cfg.hold_face_bones then @holder.prepare(@ctx.frame, @ctx.rigs) else @holder.release() end
end)
]=], u, prepare)
        assert(not a.occurrences.__wmp_inputs and not h.occurrences.__wmp_seen_spare
            and not h.occurrences.__wmp_inputs_owner and not h.occurrences.__wmp_parts_spare)

        add(plan, names.hold, h, "before", update.header, "local __wmp_seen_spare", v)
        add(plan, names.hold, h, "replace", seen, [=[
local @seen = __wmp_seen_spare or {}
__wmp_seen_spare = nil
]=], v)
        add(plan, names.hold, h, "after", prune, [=[
for k in pairs(@seen) do @seen[k] = nil end
__wmp_seen_spare = @seen
]=], v)
        add(plan, names.hold, h, "after", at(update.finish), "@api.__wmp_inputs_owner = @api.update", v)
        add(plan, names.hold, h, "replace", signature, [=[
local __wmp_parts_spare
local function __wmp_target_address(@target)
    return @target.mesh:get_address()
end
local function @signature(@targets)
    if not @targets or #@targets == 0 then return "" end
    local @parts = __wmp_parts_spare or {}
    __wmp_parts_spare = nil
    for _, @target in ipairs(@targets) do
        local @ok, @addr = pcall(__wmp_target_address, @target)
        @parts[#@parts + 1] = @ok and tostring(@addr) or tostring(@target.name)
    end
    local result = table.concat(@parts, ",")
    for i = #@parts, 1, -1 do @parts[i] = nil end
    __wmp_parts_spare = @parts
    return result
end
]=], v)
        add(plan, names.api, a, "before", collect.header, "local __wmp_inputs", u)
        add(plan, names.api, a, "replace", alloc, [=[
local batch = __wmp_inputs or { {}, {}, {} }
__wmp_inputs = nil
local @faces, @targets, first_ready = batch[1], batch[2], batch[3]
]=], u)
        -- A later primary at the same address may be empty. It cannot be
        -- allowed to overwrite or clear an earlier ready list while filling.
        add(plan, names.api, a, "replace", ready, [=[
local @ready = first_ready or {}
first_ready = nil
]=], u)
        add(plan, names.api, a, "replace", call, [=[
local consume = @holder.update
local owns = consume == @holder.__wmp_inputs_owner
consume(@api.adapter, @faces, @targets)
if owns then
    for i = #@faces, 1, -1 do @faces[i] = nil end
    for k in pairs(@targets) do @targets[k] = nil end
    local borrowed = batch[3]
    for i = #borrowed, 1, -1 do borrowed[i] = nil end
    __wmp_inputs = batch
end
]=], u)
        add(plan, names.api, a, "before", prepare.header, [=[
local function __wmp_prepare_motion()
    if @cfg.enabled and @cfg.hold_face_bones then @holder.prepare(@ctx.frame, @ctx.rigs) else @holder.release() end
end
]=], u)
        add(plan, names.api, a, "replace", protected, "pcall(__wmp_prepare_motion)", u)
    end
    M.features[#M.features + 1] = {
        id = "native_facehold_lists", modules = {names.hold, names.api},
        after_patches = true, requires = {"native_facehold_animated_pose_batch"}, patch = hold_inputs,
    }
end
