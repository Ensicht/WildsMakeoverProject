-- Only for the post-batch, three-channel Wilds FaceHold contract.
local function expired_source_joints(get, plan)
    local key, v = names.hold, {}
    local d = get(key)
    local prepare = member(d, "prepare", v)
    find(d, "for @addr, @entry in pairs(@faces) do", v, prepare)
    local guard = find(d, 'if @entry.phase == "release" then', v, prepare)
    find(d, 'elseif @entry.phase == "await" or @entry.phase == "hold" then', v, prepare)
    find(d, 'if not @restore(@entry) or (@entry.verify_on_motion and not @restore_targets(@entry)) then', v, prepare)
    local forget = member(d, "forget", v)
    find(d, "@faces[@addr], @pre[@addr] = nil, nil", v, forget)
    local function capture_fn(name) return d:func("local function " .. name .. "(") end
    local start, update = capture_fn("start"), capture_fn("update_face")
    params(d, start, v, "adapter", "face", "targets")
    local acquire = find(d, "local @ok, @joints = pcall(@adapter.expression_joints, @face)", v, start)
    local layers = find(d, "pcall(@adapter.face_layers, @face)", v, start)
    local verified = find(d, "@entry.layers, @entry.rates = nil, nil", v, capture_fn("capture"))
    local snapshot = find(d, "@entry.resume = { @snap(@entry) }", v, start)
    local assign = find(d, "@entry.joints, @entry.layers, @entry.rates = @joints, @layers, {}", v, start)
    assert(acquire.last < layers.first and layers.last < assign.first and assign.last < snapshot.first
        and verified.last < prepare.header.first, "unrecognized acquisition or rates")
    local entry = find(d, "local @entry = @faces[@addr]", v, update)
    local compare = find(d, "if @entry and @entry.target_sig ~= @sig then", v, update)
    local renew = find(d, "@entry = start(@adapter, @face, @passed)", v, update)
    assert(entry.last < compare.first and compare.last < renew.first, "unrecognized renewal")
    local list = member(d, "update", v)
    find(d, "local @addr = @face:get_address()", v, list)
    find(d, "pcall(update_face, @adapter, @face, @addr, @targets)", v, list)
    local release = member(d, "release", v)
    local captured = find(d, '@entry.phase = "capture"', v, start)
    find(d, "@restore_rates(@entry, false, true)", v, capture_fn("cleanup"))
    local end_release = find(d, "if @cleanup(@entry) or @discard then @faces[@addr] = nil end", v, release)
    local mark_release = find(d, '@entry.phase = "release"', v, release)
    local unseen = find(d, "if not @seen[@addr] then", v, list)
    local clear = find(d, "@faces[@addr], @pre[@addr] = nil, nil", v, list)
    find(d, '@entry.retry = @entry.retry - 1', v, update)
    find(d, 'else @entry.retry = @delay end', v, update)
    assert(mark_release.last < end_release.first and unseen.last < clear.first, "unexpected release order")

    add(plan, key, d, "before", start.header, [=[
-- A missing API, thrown query, or non-boolean result is not evidence of retirement.
-- The engine can swap the joint array between prepare and update. Inspect the
-- lead joint at each write phase; scan the list only after explicit retirement.
local __wmp_valid
local function __wmp_resolve_valid()
    local joint = sdk.find_type_definition("via.Joint")
    local m = joint and joint:get_method("get_Valid")
    if m and m:is_static() == false and m:get_num_params() == 0
        and m:get_return_type():get_full_name() == "System.Boolean" then return m end
end
local function __wmp_all_valid(rows, want, first)
    for i = first, #rows do
        local j = rows[i].joint
        if not j or __wmp_valid:call(j) ~= want then return false end
    end
    return true
end
local function __wmp_expired(e)
    if not e.__wmp_wilds or (e.phase ~= "hold" and e.phase ~= "capture" and e.phase ~= "await")
        or e.target_sig ~= ""
        or e.targets or e.tpose or e.tanimated or e.tanimated_buf
        or not e.joints or not e.joints[1] then return false end
    if __wmp_valid == nil then
        local ok, method = pcall(__wmp_resolve_valid)
        __wmp_valid = ok and method or false
    end
    if not __wmp_valid then return false end
    local row = e.joints[1]
    local ok, valid = pcall(__wmp_valid.call, __wmp_valid, row.joint)
    if ok and valid == true then
        if e.__wmp_witness ~= e.joints or e.__wmp_first ~= row.joint then
            e.__wmp_witness, e.__wmp_first = e.joints, row.joint
        end
    elseif ok and valid == false and e.__wmp_witness == e.joints and e.__wmp_first == row.joint then
        -- A single missing joint is insufficient. Confirm the original list
        -- only on this cold path. Never infer actor or mesh ownership here.
        local checked, gone = pcall(__wmp_all_valid, e.joints, false, 2)
        -- During capture only, animation layers can still be muted. Let
        -- SKS restore their rates. Retain its retry if a layer is still busy.
        if checked and gone and e.layers then
            e.resume = nil
            if not @restore_rates(e, false, true) then
                e.phase, e.retry = "failed", @delay
                return false
            end
        end
        if checked and gone then return true end
    end
    return false
end
]=], v)
    add(plan, key, d, "replace", at(guard.first), [=[
if __wmp_expired(@entry) then
    -- Keep no pointers/buffers from the retired entry. Existing forget, unseen
    -- face and release paths can dispose of this empty marker without writes.
    @faces[@addr], @pre[@addr] = {phase="wmp_check_new_joints"}, nil
elseif
]=], v)
    add(plan, key, d, "after", entry, [=[
if @entry and __wmp_expired(@entry) then
    @entry = {phase="wmp_check_new_joints"}
    @faces[@addr], @pre[@addr] = @entry, nil
end
local __wmp_recheck = @entry and @entry.phase == "wmp_check_new_joints" and @entry
if __wmp_recheck then
    -- A detached face can stay in the author's roster after its last joint
    -- disappears. Retry at the author's existing failed-face cadence.
    if @entry.retry and @entry.retry > 0 then
        @entry.retry = @entry.retry - 1
        if @entry.retry > 0 then return end
    end
    @entry = nil
end
]=], v)
    -- A completed source-only hold has no animation layers left to unmute.
    -- Do not restore an already retired array while unloading or dropping a face.
    add(plan, key, d, "after", unseen, "if not __wmp_expired(@entry) then", v)
    add(plan, key, d, "before", at(clear.first), "end", v)
    add(plan, key, d, "before", at(mark_release.first), "if __wmp_expired(@entry) then @faces[@addr] = nil else", v)
    add(plan, key, d, "after", end_release, "end", v)
    add(plan, key, d, "after", captured, "__wmp_expired(@entry)", v)
    add(plan, key, d, "after", assign, '@entry.__wmp_wilds = @adapter.id == "mhwilds"', v)
    add(plan, key, d, "before", at(renew.last), ", __wmp_recheck", v)
    add(plan, key, d, "before", at(start.args_end), ", __wmp_recheck", v)
    add(plan, key, d, "after", acquire, [=[
if __wmp_recheck then
    -- The address can legitimately be reused. Resume the author's ordinary
    -- acquisition with the exact list it just enumerated, without a second scan.
    if not @ok or type(@joints) ~= "table" or #@joints == 0 then
        __wmp_recheck.retry = @delay
        return __wmp_recheck
    end
    local checked, fresh = pcall(__wmp_all_valid, @joints, true, 1)
    if not checked or not fresh then return __wmp_recheck end
end
]=], v)
end

M.features[#M.features+1] = {
    id = "expired_source_joints", modules = {names.hold},
    requires = {"native_facehold_animated_pose_batch"},
    after_patches = true, patch = expired_source_joints,
}
