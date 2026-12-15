-- 模拟引擎每次返回一个新的 holder。私有骨架的路径 getter 不能用于核验。
local prefix = "WildsMakeoverProject."
local function stub(name, value) package.loaded[prefix .. name] = value end
stub("VariantPass", {new=function() end})
stub("FaceData", {})
stub("NpcNeckResource", {game_path=function(path) return path end})
stub("NpcFaceReceiver", {})
stub("UbsExpressions", {new=function() return {} end})
stub("UbsHunterFaceGate", {})
stub("UbsSelectedOutfit", {new=function() return {
    close=function() end,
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
    return Adapter.new({sdk=sdk,re={},ubs_native={scan=function() end}}), actor, tests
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
print("PASS UBS private skeleton identity, stale assignment, source, layout, fallback, and ordinary outfit")
