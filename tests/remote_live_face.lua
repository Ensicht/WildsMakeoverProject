table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)

local Appearance = require("WildsMakeoverProject.Remote.GenderAppearance")
local Sources = require("WildsMakeoverProject.Remote.FaceSources")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local HookDriver = require("WildsMakeoverProject.Remote.HookDriver")

local serial = 100
local function native(fields)
    serial = serial+1
    local handle = serial
    return {
        get_address=function() return handle end,
        add_ref=function() end,
        values=fields,
    }
end

local function create(face)
    local info = native({_Appearance=face, weapon=42})
    function info:call(name)
        if name == "get_Appearance" then return self.values._Appearance end
        if name == "get_Gender" or name == "get_MotionGender" then return 1 end
        error(name)
    end
    function info:set_field(name, value) self.values[name] = value end
    return info
end

local function face(name, body, voice)
    local value = native({face=name, body=body, voice=voice})
    function value:call(name)
        assert(name == "get_PhysiqueStyle")
        return 2
    end
    return value
end

local donor16 = face("preset:16", "preset body", "preset voice")
local donor20 = face("preset:20", "another body", "another voice")
local local_donor = face("local", "local body", "local voice")
local recipient = face("stock face", "peer body", "peer voice")
local target = {kind="hunter", id="B37LW3DD"}
local owner = {hunter_id="8479c848672a044ca2e2563d55ca60bc", assignment_id=target.id, control_key="peer-control"}
local record = {source={gender="female",slots={}}, instance_key="peer-life", key=owner.control_key}
local state = {is_current=function() return true end}
local api = {equipment_unchanged=function(_, a, b) return a.values.weapon == b.values.weapon end}
local host = Appearance.new({}, api)
host.female_face_pool = true
local fixed_reads, local_reads = {}, 0

function host:fixed_face_available(id) return id:match("^preset:") ~= nil end
function host:fixed_face(id)
    fixed_reads[#fixed_reads+1] = id
    if id == self.unavailable_fixed then return nil, "pending_native_preset" end
    return id == "preset:16" and donor16 or id == "preset:20" and donor20 or nil, "not_in_fixture"
end
function host:face_source_support(kind) return kind == "local" end
function host:local_appearance()
    local_reads = local_reads+1
    return local_donor, 1, 1, 2
end
function host:face_on_female(actual, donor)
    -- Reject a nil donor like the real node copy. For a valid donor, preserve
    -- the peer's body and voice while observing the source that reached it.
    return face(assert(donor).values.face, actual.values.body, actual.values.voice)
end
function host:copy(actual) return face(actual.values.face, actual.values.body, actual.values.voice) end

local function configure(id, defaults, seed)
    local matching = FaceRules.normalize({default_pool=defaults or {"local"}})
    matching = assert(FaceRules.edit(matching, "assign", false, {target}, {id}))
    local sources = assert(host:configure_face_sources(Sources, FaceRules.references(matching), seed or 42))
    sources.matching = FaceRules.compile(matching)
    return sources
end
local function submit(original, restore)
    local replacement = create(original.values._Appearance)
    local plan = {record=record, wanted={}, generation=1, encounter_serial=1,
        target_gender="female", live_face=true, restore=restore == true}
    local ok, reason = host:apply(owner, original, replacement, plan, state, "reload")
    return ok, reason, replacement, plan
end

configure("preset:16")
local ok, _, first = submit(create(recipient))
assert(ok and record.template_kind == "preset:16" and fixed_reads[1] == "preset:16",
    "the short hunter ID must select the fixed donor ahead of the local default")
assert(first.values._Appearance.values.face == "preset:16" and local_reads == 0)
assert(first.values._Appearance.values.body == "peer body" and first.values._Appearance.values.voice == "peer voice")

configure("preset:20")
host.unavailable_fixed = "preset:20"
local pending, reason, unchanged = submit(first)
assert(not pending and reason == "face_sources_pending",
    "an explicit fixed-donor edit must wait instead of reporting a fallback face")
assert(unchanged.values._Appearance == first.values._Appearance and record.template_kind == "preset:16")
assert(local_reads == 0, "do not read the default face when the explicit preferred face is only pending")

host.unavailable_fixed = nil
local changed, _, second = submit(first)
assert(changed and record.template_kind == "preset:20")
assert(second.values._Appearance.values.face == "preset:20" and second.values._Appearance.values.body == "peer body")
local restored, _, stock, plan = submit(second, true)
assert(restored and plan.restore_female_face)
assert(stock.values._Appearance.values.face == "stock face"
    and stock.values._Appearance.values.voice == "peer voice" and stock.values.weapon == 42)
-- The same actor may be seen by the source selector before its short ID is
-- available. A previously chosen default must not override the exact rule.
target = {kind="hunter", id="TM8R87VN"}
owner = {hunter_id="8a00f89fb8753c4fa6357ce8a8fe812a", control_key="peer-late-alias"}
record = {source={gender="female", slots={}}, instance_key="peer-life-new", key=owner.control_key}
local service = configure("preset:16", {"preset:16", "preset:20"}, 2)
local warmed, _, using_default = submit(create(recipient))
assert(warmed and record.template_kind == "preset:20", "seed must first choose default preset 20")
owner.assignment_id = target.id
local found_alias, _, using_rule = submit(using_default)
assert(host.face_sources == service and found_alias and record.template_kind == "preset:16",
    "a cached default choice must not override a newly resolved short-ID rule")
assert(using_rule.values._Appearance.values.face == "preset:16")
local repeated, _, same_rule = submit(using_rule)
assert(repeated and same_rule.values._Appearance.values.face == "preset:16",
    "rechecking the same resolved rule must retain its choice")

configure("preset:20")
host.face_compatibility = {visibility=function() error("female head compatibility unavailable", 0) end}
local failed, failure, retained = submit(create(recipient))
assert(not failed and failure == "female_face_prepare_failed" and retained.values._Appearance == recipient,
    "explicit women-to-women face edit reported success after its donor could not be prepared")
host.face_compatibility = nil

print("PASS remote fixed faces honor short hunter IDs, isolate cached choices, defer pending donors and restore the original")


-- Native packets can expose the typed array without REFramework's Lua helpers.
do
    local Codec = require("WildsMakeoverProject.StaticFaceCodec")
    local array_type = "app.characteredit.cEditValue[]"
    local values_type = "app.characteredit.cEditValues"
    local edit_type = "app.characteredit.cEditValue"
    local get = {call=function(_, array, index) return array.values[index+1] end}
    local set = {call=function(_, array, index, value) array.values[index+1] = value end}
    local function object(kind, fields)
        local result = native(fields or {})
        function result:get_field(name) return self.values[name] end
        function result:set_field(name, value) self.values[name] = value end
        function result:get_type_definition()
            return {get_full_name=function() return kind end,
                get_field=function() return {is_static=function() return false end} end, get_method=function(_, name)
                local element = assert(kind:match("^(.-)%[%]$"))
                if name == "Get(System.Int32)" then return get end
                assert(name == "Set(System.Int32, " .. element .. ")")
                return set
            end}
        end
        return result
    end
    local function entry(hash, amount)
        return object(edit_type, {_Key=object("app.cNameHash",{_Hash=hash}),_Value=amount})
    end
    local function node(items)
        return object(values_type, {_Values=object(array_type,items)})
    end
    local sdk = {
        find_type_definition=function(name)
            assert(name == "System.Array")
            return {get_method=function(_, signature)
                assert(signature == "GetLength(System.Int32)")
                return {call=function(_, array, dim) assert(dim == 0); return #array.values end}
            end}
        end,
        create_managed_array=function(name)
            assert(name == "app.characteredit.cEditValue")
            return object(array_type,{})
        end,
        create_instance=function(kind)
            local result = object(kind,{})
            if kind == values_type then
                function result:call(name, source)
                    assert(name == "load(app.characteredit.cEditValues)")
                    local entries = {}
                    for index, value in ipairs(source:get_field("_Values").values) do
                        entries[index] = entry(value:get_field("_Key"):get_field("_Hash"),value:get_field("_Value"))
                    end
                    self:set_field("_Values",object(array_type,entries))
                end
            end
            return result
        end,
    }

    local stock = node({entry(6,0.5),entry(9,0.75)})
    local incoming = node({entry(0,0.2),entry(9,0.4)})
    assert(not Codec.has_unnamed_edit(sdk,stock:get_field("_Values"),0))
    assert(Codec.has_unnamed_edit(sdk,incoming:get_field("_Values"),0))
    local wrapped = object("System.Array",{entry(6,0.25),entry(0,0.5)})
    function wrapped:get_size() return #self.values end
    function wrapped:get_element(index) return self.values[index+1] end
    assert(Codec.has_unnamed_edit(sdk,wrapped,0), "use the working REF wrapper even if its metadata is generic")
    wrapped.values[2] = entry(7,0.5)
    assert(not Codec.has_unnamed_edit(sdk,wrapped,0))
    local copy = Codec.copy_edit_values(sdk,incoming,0):get_field("_Values")
    assert(#copy.values == 1 and copy.values[1]:get_field("_Value") == 0.4)
    local fixed = assert(Codec.repair_edit_values(sdk,incoming:get_field("_Values"),stock,0)):get_field("_Values")
    assert(not Codec.has_unnamed_edit(sdk,fixed,0))
    assert(fixed.values[1]:get_field("_Key"):get_field("_Hash") == 6 and fixed.values[1]:get_field("_Value") == 0.2)
    assert(fixed.values[2]:get_field("_Value") == 0.4 and stock:get_field("_Values").values[2]:get_field("_Value") == 0.75)
    assert(incoming:get_field("_Values").values[1]:get_field("_Key"):get_field("_Hash") == 0)

    local driver = Appearance.new(sdk,{})
    driver.empty_edit_hash = 0
    local bad_face = object("appearance",{_FaceDetails=object(values_type,{_Values=object("System.Object")})})
    local original, replacement = create(bad_face),create(bad_face)
    local ok, reason = driver:repair_unchanged_input(original,replacement)
    assert(not ok and reason == "native_edit_input_read_failed" and replacement.values._Appearance == bad_face)
    local ready_face = object("appearance",{_FaceDetails=stock})
    assert(driver:repair_unchanged_input(create(ready_face),create(ready_face)),
        "the next request must still be accepted after an unreadable edit array")

    -- Full readback uses the same array API, including independently allocated
    -- native male and female face graphs.
    local schema = require("WildsMakeoverProject.StaticFaceSchema")
    local root_types = {"app.characteredit.protagonist.cXYAppearance", "app.characteredit.protagonist.cXXAppearance",
        "app.characteredit.tribes.cXYAppearance", "app.characteredit.tribes.cXXAppearance"}
    local female = root_types[2]
    local part_names = {}
    for _, name in ipairs(Sources.face_nodes) do part_names[name] = true end
    local int = {get_full_name=function() return "System.Int32" end}
    local coordinate = {is_static=function() return false end, get_type=function() return int end,
        get_offset_from_fieldptr=function() return 0 end,get_name=function() return "Hue" end}
    local inline = {is_value_type=function() return true end, get_valuetype_size=function() return 4 end,
        get_field=function() return coordinate end}
    local metadata = {is_static=function() return false end, get_type=function() return inline end,
        get_offset_from_base=function() return 16 end}
    sdk.is_managed_object = function(value) return value and value.get_address ~= nil end
    sdk.to_ptr = function(address) return address end
    sdk.get_native_field = function() return 0 end
    local function new_face(physique, face_values)
        local function build(kind, root)
            local fields = {}
            local spec = schema[root and female or kind]
            if not spec then return nil end
            for _, field in ipairs(spec[4]) do
                local name, tag, _, element, array = table.unpack(field)
                if not root or part_names[name] then
                    if array then
                        fields[name] = object(element .. "[]",{})
                    elseif tag == "ref" and root then
                        fields[name] = name == "_FaceDetails" and face_values or build(element,false)
                    elseif tag == "bool" then fields[name] = false
                    elseif tag ~= "ref" then fields[name] = 0 end
                end
            end
            local value = object(kind,fields)
            local definition = value:get_type_definition()
            definition.get_field = function() return metadata end
            function value:get_type_definition() return definition end
            function value:get_object_size() return 64 end
            function value:call(name)
                assert(name == "get_PhysiqueStyle")
                return physique
            end
            return value
        end
        return build(root_types[physique],true)
    end
    for _, style in ipairs({1,2,3,4}) do
        local first = assert(Codec.capture_live_face(sdk,new_face(style,node({entry(6,0.5)}))))
        local same = assert(Codec.capture_live_face(sdk,new_face(style,node({entry(6,0.5)}))))
        local different = assert(Codec.capture_live_face(sdk,new_face(style,node({entry(6,0.75)}))))
        assert(Codec.same_live_face(first,same) and not Codec.same_live_face(first,different),
            "face-only native readback must distinguish current slider values")
    end
end

print("PASS remote face arrays use typed native getters and unreadable input is request-local")

-- The hook catches a failure after publishing no native state. Verify through
-- the real submit path that the same driver can still serve the next hunter.
do
    local hook_state = {selection={enabled=true,generation=1}, records={}, history={}, male_to_female=true}
    local request, output = {}, {}
    local hook_api = {}
    function hook_api:identify(control)
        local key = tostring(control:get_address())
        return {hunter_id=key,control_key=key,slot=control.slot}
    end
    function hook_api:processing_gate() return true end
    function hook_api:source(input) return input.source end
    function hook_api:clone_with_slots(original, wanted)
        if original.fail_clone then error("clone binding failed",0) end
        return {source=original.source, slots=wanted}
    end
    function hook_api:submission_current() return true end
    function hook_api:request_reload(control, ticket, replacement, current)
        assert(current())
        output[control.slot] = replacement
        return {face_required=replacement.face ~= nil}
    end
    hook_state.appearance = {face_source_revision=3,source=function(_,_,value) return value end}
    function hook_state.appearance:apply(owner, original, replacement, plan)
        if original.fail_face then error("edit input could not be read",0) end
        replacement.face = owner.slot == 1 and "preset:16" or "preset:20"
        plan.face_source_revision, plan.record.template_kind = 3,replacement.face
        return true
    end
    function hook_state.appearance:accepted() end
    function hook_state:observe_instance() end
    function hook_state:resume() end
    function hook_state:is_current(plan) return self.records[plan.record.key] == plan.record end
    function hook_state:reload(owner, source)
        local record = {key=owner.control_key,source=source}
        self.records[record.key] = record
        return {record=record,body_id="ch03_027_3012",target_gender="female",wanted={"six slots"}}
    end
    function hook_state:completed(plan)
        self.records[plan.record.key].completed = true
        return true
    end
    local faults = 0
    local driver = HookDriver.new(hook_api,hook_state,{report=function() faults=faults+1 end})
    local function submit(slot, failures, sex)
        local control = {slot=slot,get_address=function() return slot end}
        local original = {source={gender=sex or "female"},fail_face=failures == "appearance",fail_clone=failures == "clone"}
        local result, reason, detail = driver:submit_live(control,{original=original},1,
            {hunter_id=tostring(slot),control_key=tostring(slot),face=true},function() return true end)
        return result, reason, detail, original
    end
    local receipt, reason, detail, original = submit(1,"appearance")
    assert(not receipt and reason == "native_appearance_prepare_failed" and detail == "edit input could not be read")
    assert(not driver.faulted and faults == 0 and not output[1] and not original.face)
    assert(hook_state.records["1"].appearance_failure.step == "gender_appearance"
        and not hook_state.records["1"].completed)
    assert(not next(driver.busy) and not next(driver.preparing))

    local next_receipt = assert(submit(2,nil,"male"))
    assert(next_receipt.face_required and next_receipt.face_source == "preset:20"
        and output[2].source.gender == "male" and hook_state.records["2"].completed)
    assert(submit(1,nil))
    assert(hook_state.records["1"].completed and not hook_state.records["1"].appearance_failure)

    assert(not submit(3,"clone") and driver.faulted and faults == 1 and not output[3],
        "an unrelated clone-layout fault must keep the existing fail-closed hook behavior")
end
print("PASS a private remote appearance failure leaves other native submissions usable")
