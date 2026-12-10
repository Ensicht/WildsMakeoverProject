table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)

local Appearance = require("WildsMakeoverProject.Remote.GenderAppearance")
local Sources = require("WildsMakeoverProject.Remote.FaceSources")
local FaceRules = require("WildsMakeoverProject.FaceRules")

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

print("PASS remote fixed faces honor short hunter IDs, isolate cached choices, defer pending donors and restore the original")
