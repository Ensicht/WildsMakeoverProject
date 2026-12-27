-- 模拟引擎每次返回一个新的 holder。私有骨架的路径 getter 不能用于核验。
local prefix = "WildsMakeoverProject."
local function stub(name, value) package.loaded[prefix .. name] = value end
stub("VariantPass", {new=function() end})
stub("FaceData", {})
stub("NpcNeckResource", {game_path=function(path) return path end})
stub("NpcFaceReceiver", {})
stub("UbsExpressions", {new=function() return {snapshot=function() return {} end, close=function() end} end})
stub("UbsHunterFaceGate", {})
stub("UbsSelectedOutfit", {new=function() return {
    close=function() end,
    original=function(root) return root.owner end,
    native_outfit_source=function(_,chest) return chest.expected end,
} end})

local body = "BoneSystem/TS_Eku.fbxskel"
local private = "WMPSkeleton/WMP_AdultLeg1_07e1da070b2289af.fbxskel"
local next_private = "WMPSkeleton/WMP_AdultLeg1_17e1da070b2289af.fbxskel"
local holder_name = "via.motion.SkeletonResourceHolder"
local function type_def(name, size)
    return {get_full_name=function() return name end, get_size=function() return size end}
end

local Adapter = assert(loadfile("src/runtime/UbsSkeleton.lua"))()
local function fixture(options)
    local tests = {sets=0, applied=0, path_queries=0, refs=0}
    -- REF 给同一类型的不同包装提供相同的类型身份。
    local identity = {}
    local eq = {__eq = function(a,b) return a.identity == b.identity end}
    local function make_holder(address)
        local holder = {address=address}
        function holder:get_type_definition()
            local def = type_def(holder_name, 24)
            def.identity = (options.foreign_type and self.address == 64) and {} or identity
            if options.no_reflection and self.address == 64 then
                function def:get_full_name() error("new holder type name unavailable") end
                function def:get_size() error("layout already checked") end
            end
            return setmetatable(def, eq)
        end
        function holder:read_qword(offset)
            assert(not (options.foreign_type and self.address == 64), 'read from a different holder type')
            assert(offset == 16)
            return self.address
        end
        function holder:add_ref() tests.refs = tests.refs + 1 end
        function holder:call(method)
            assert(method == "get_ResourcePath")
            tests.path_queries = tests.path_queries + 1
            assert(self.address ~= 64, "private setup called the unsafe path getter after assignment")
            return self.address == 32 and body or "BoneSystem/Other.fbxskel"
        end
        return holder
    end

    local via_type = type_def(holder_name, options.unknown_layout and 32 or 24)
    via_type.identity = identity
    setmetatable(via_type, eq)
    function via_type:get_parent_type() return type_def("via.ResourceHolder", 24) end
    local sdk = {
        find_type_definition=function(name) assert(name == holder_name); return via_type end,
        create_resource=function(kind, path)
            assert(kind == "via.motion.SkeletonResource")
            local address = assert(({[body]=32, [private]=64, [next_private]=160})[path], path)
            return {
                get_address=function() return address end,
                create_holder_global=function(_, name)
                    assert(name == holder_name and (path == private or path == next_private))
                    return make_holder(options.bad_witness and 96 or address)
                end,
            }
        end,
    }
    local actor = {address=options.native_resource}
    function actor:call(method, value)
        if method == "get_SkeletonResourceHandle" then
            return self.address and make_holder(self.address)
        elseif method == "set_SkeletonResourceHandle" then
            tests.sets = tests.sets + 1
            if not options.setter_ignored then self.address = value.address end
        elseif method == "applyCustomJoint" then
            tests.applied = tests.applied + 1
        else
            error("unexpected operation " .. method)
        end
    end
    function actor:get_address() return 500 end
    local re = {on_application_entry=function(name, f)
        assert(name == "UpdateMotion" and not tests.motion)
        tests.motion=f
    end, on_script_reset=function(f) tests.reset=f end}
    return Adapter.new({sdk=sdk,re=re,ubs_native={scan=function() end}}), actor, tests
end

local function verify(options, accepted, reason, counts, wanted)
    local api, actor, seen = fixture(options)
    local result, detail = api.apply_outfit(actor, {FbxPath=wanted or private}, body, options.fallback)
    assert(result == accepted and detail == reason, tostring(detail))
    for key, count in pairs(counts) do
        assert(seen[key] == count, key .. " count " .. seen[key])
    end
    return api, actor, seen
end

local api, actor, seen = verify({native_resource=32}, true, "wmp_special_skeleton_applied",
    {sets=1, applied=1, refs=1, path_queries=0})
local path, derived = api.native_outfit_readback({}, {expected=body}, actor)
assert(path==private and derived==true and seen.path_queries==0)
assert(not api.native_outfit_readback({}, {expected="BoneSystem/Other.fbxskel"}, actor),
    "a mounted derivative was delegated to a different author asset")
local reused, why = api.apply_outfit(actor, {FbxPath=private}, body, false)
assert(reused and why == "outfit_skeleton_ready" and seen.sets == 1 and seen.path_queries == 0)

local pending, reason = api.apply_outfit(actor, {FbxPath=next_private, FixBone=true}, body, false)
assert(not pending and reason == "waiting_for_ubs_outfit_skeleton" and seen.sets == 1,
    "another outfit's private skeleton was accepted as the new author source")
actor.address = 32 -- UBS has committed the new outfit's author skeleton.
local changed, detail = api.apply_outfit(actor, {FbxPath=next_private, FixBone=true}, body, false)
assert(changed and detail == "wmp_special_skeleton_applied" and actor.address == 160
    and seen.sets == 2 and seen.applied == 2)
actor.address = 64

assert(api.skeleton_path(actor) == private and seen.path_queries == 0,
    "shared reload read the private holder path instead of its resource identity")
actor.address = 32
assert(api.skeleton_path(actor) == body and seen.path_queries == 1,
    "shared reload retained a private path after the resource changed")
path, derived = api.native_outfit_readback({}, {expected=body}, actor)
assert(path==body and derived==false)
actor.address = 128
assert(api.skeleton_path(actor) == "BoneSystem/Other.fbxskel" and seen.path_queries == 3)

verify({native_resource=128}, false, "waiting_for_ubs_outfit_skeleton", {sets=0, applied=0, path_queries=0})
verify({native_resource=32, no_reflection=true}, true, "wmp_special_skeleton_applied",
    {sets=1, applied=1, refs=1, path_queries=0})
verify({native_resource=32, foreign_type=true}, false, "wmp_skeleton_holder_unavailable",
    {sets=0, applied=0, refs=0, path_queries=0})
verify({native_resource=32, bad_witness=true}, false, "wmp_skeleton_holder_unavailable", {sets=0, applied=0, path_queries=0})
verify({native_resource=32, setter_ignored=true}, false, "wmp_skeleton_readback_mismatch", {sets=1, applied=0, path_queries=0})
verify({fallback=true}, true, "wmp_special_skeleton_applied", {sets=1, applied=1, path_queries=0})
verify({native_resource=32, unknown_layout=true}, false, "wmp_skeleton_holder_layout_unavailable",
    {sets=0, applied=0, path_queries=0})
verify({native_resource=32,author_path=true}, true, "outfit_skeleton_ready", {sets=0, applied=0, path_queries=1}, body)
local stock, receiver, counts=fixture({native_resource=128})
stock.initialize_skeleton({measure_root=function(_, callback, ...) return pcall(callback, ...) end})
local ready, why=stock.apply_skeleton(nil,nil,receiver,{stock_fallback={}}, {FbxPath=private}, body,nil,{})
assert(ready and why=='wmp_special_skeleton_applied' and receiver.address==64
    and counts.sets==1 and counts.applied==1, 'ordinary stock target waited for a nonexistent author skeleton')
-- 只有刚刚挂上的同一个实例需要换关节。UBS 在本帧重填缓存、换装或重置的情况独立验证。
for _, scenario in ipairs({"active", "late", "replaced", "absent", "no_owner", "new_actor",
    "new_chest", "new_component", "wrong_component", "reuse", "wrong_source", "uninstall", "reset"}) do
    local backend, component, events = fixture({native_resource=scenario=="wrong_source" and 128 or 32})
    backend.initialize_skeleton({measure_root=function(_, callback, ...) return pcall(callback, ...) end})
    local offsets, joints, result = {}, {COG={1}, L={2}, R={3}}, {}
    local owner = {cs=component, ngen=7, feet=offsets, feet_j=joints, feet_vec=result}
    local foreign = {get_address=function() return 501 end}
    local target = {obj={owner=owner}}
    if scenario=="late" then owner.feet_j=nil end
    if scenario=="absent" then owner.feet=nil end
    if scenario=="no_owner" then target.obj.owner=nil end
    if scenario=="wrong_component" then owner.cs=foreign end
    local function install()
        return backend.apply_skeleton(target,nil,component,{}, {FbxPath=private},body,nil,{})
    end
    local ok=install()
    assert(ok==(scenario~="wrong_source"))
    assert(owner.feet_j==joints or scenario=="late", "invalidated the current frame")
    if scenario=="late" then owner.feet_j=joints end
    if scenario=="replaced" then owner.feet_j={COG={4}} end
    if scenario=="new_actor" then owner.ngen=8 end
    if scenario=="new_chest" then owner.feet={} end
    if scenario=="new_component" then owner.cs=foreign end
    if scenario=="reuse" then
        events.motion()
        assert(not owner.feet_j)
        owner.feet_j={COG={5}}
        assert(select(2,install())=="outfit_skeleton_ready")
    end
    if scenario=="reset" then events.reset() end
    if scenario=="uninstall" then backend.stop_for_uninstall() end
    local before=owner.feet_j
    events.motion()
    if scenario=="active" or scenario=="late" then
        assert(not owner.feet_j and backend.snapshot().foot_ik_refreshed==1,scenario)
        assert(owner.feet==offsets and owner.feet_vec==result)
        owner.feet_j=joints
    else
        assert(owner.feet_j==before, scenario)
    end
    local once=owner.feet_j
    events.motion()
    assert(owner.feet_j==once, "a queued refresh repeated")
end
print("PASS UBS private skeleton identity, stale assignment, source, layout, fallback, and ordinary outfit")

-- 已经判为等待的角色只有在同一主体和同一资源时可以省去重复计算。
do
    local api, actor, inv = fixture({native_resource=96})
    local ok, reason
    local expect = "waiting_for_ubs_outfit_skeleton"
    local data = {FbxPath=private}
    local actor_state = {custom_skeleton=actor,signature="a"}
    local entry = {pending_key="current",readiness_signature=actor_state.signature}
    api.initialize_skeleton({measure_root=function(_,fn,...) return pcall(fn,...)end})
    local function call()
        return api.apply_skeleton({label="root"},nil,actor,{},data,body,nil,{},entry)
    end
    ok, reason=call()
    assert(not ok and reason==expect and entry.outfit_wait and inv.sets==0)
    local function waiting()
        return api.waiting_on_outfit(entry,actor_state,body,{},data)
    end
    for n=1,24 do assert(waiting()==expect and inv.sets==0) end
    for mask=0,127 do
        local function bit(n) return (mask & (1<<n))~=0 end
        entry.pending_key=bit(0)and "other"or "current"
        actor_state.signature=bit(1)and "b"or "a"
        actor.address=bit(2)and 32 or 96
        local target={};if bit(3)then target.stock_fallback={}end
        if bit(4) then target.wyverian_fallback={}end
        local cfg={Enable=not bit(5)}
        local original=bit(6)and "changed"or body
        local status=api.waiting_on_outfit(entry,actor_state,original,target,cfg)
        assert((status==expect)==(mask==0))
    end
    actor_state.signature, entry.pending_key, actor.address="a","current",96
    actor_state.custom_skeleton={call=function()error("stale")end}
    assert(not waiting())
    actor_state.custom_skeleton=actor
    actor.address=nil
    assert(not waiting())
    actor.address=96
    data.FixBone=false;assert(not waiting());data.FixBone=nil
    actor.address=32
    assert(not waiting())
    ok, reason=call()
    assert(ok and reason=="wmp_special_skeleton_applied"and not entry.outfit_wait and inv.sets==1)
    print("PASS 128 owner, appearance, target, provider and identity combinations; ready resumes once")
end
