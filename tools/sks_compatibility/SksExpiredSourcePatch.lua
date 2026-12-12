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
    find(d, "if @cleanup(@entry) or @discard then @faces[@addr] = nil end", v, release)

    add(plan, key, d, "before", start.header, [=[
-- A missing API, thrown query, or non-boolean result is not evidence of retirement.
-- A normal completed hold needs one protected call per face, not per joint.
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
    if not e.__wmp_wilds or e.phase ~= "hold" or e.target_sig ~= ""
        or e.targets or e.tpose or e.tanimated or e.tanimated_buf
        or e.layers or e.rates or not e.joints or not e.joints[1] then return false end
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
local __wmp_recheck = @entry and @entry.phase == "wmp_check_new_joints" and @entry
if __wmp_recheck then @entry = nil end
]=], v)
    add(plan, key, d, "after", assign, '@entry.__wmp_wilds = @adapter.id == "mhwilds"', v)
    add(plan, key, d, "before", at(renew.last), ", __wmp_recheck", v)
    add(plan, key, d, "before", at(start.args_end), ", __wmp_recheck", v)
    add(plan, key, d, "after", acquire, [=[
if __wmp_recheck then
    -- The address can legitimately be reused. Resume the author's ordinary
    -- acquisition with the exact list it just enumerated, without a second scan.
    if not @ok or type(@joints) ~= "table" or #@joints == 0 then return __wmp_recheck end
    local checked, fresh = pcall(__wmp_all_valid, @joints, true, 1)
    if not checked or not fresh then return __wmp_recheck end
end
]=], v)
end

M.features[#M.features+1] = {
    id = "expired_source_joints", modules = {names.hold},
    requires = {"deferred_watched_pose", "same_scene_actor_retirement"},
    after_patches = true, patch = expired_source_joints,
}
