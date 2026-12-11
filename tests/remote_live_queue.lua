-- Run from the repository root: lua54 tests/remote_live_queue.lua
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)

local Queue = require("WildsMakeoverProject.Remote.ActionQueue")
local Reload = require("WildsMakeoverProject.Remote.LiveReload")
local Changes = require("WildsMakeoverProject.NpcReloadChanges")
local Values = require("WildsMakeoverProject.Config.Values")
local Schema = require("WildsMakeoverProject.Config.Schema")
local Settings = require("WildsMakeoverProject.Remote.Settings")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local External = require("WildsMakeoverProject.ExternalRules")

local first, second, absent = string.rep("a", 32), string.rep("b", 32), string.rep("c", 32)
local alias = "Z9J8A7"
local outfit = "ch03_035_0012"

local function control(address, id, short_id)
    return {hunter_id=id, assignment_id=short_id, get_address=function() return address end}
end

local function fixture(controls)
    local state = {time=0, controls=controls, slots=0, loading=0, submits={}, reads={}, looks={}}
    local api = {}
    function api:loading()
        state.loading = state.loading + 1
        return state.loading_game
    end
    function api:loaded_slots()
        state.slots = state.slots + 1
        local slots = {}
        for slot in pairs(state.controls) do slots[#slots + 1] = slot end
        table.sort(slots)
        return slots
    end
    function api:control_at(slot)
        state.looks[#state.looks + 1] = slot
        return state.controls[slot]
    end
    function api:identify(current)
        if not current.hunter_id then return nil, "not_remote_context" end
        return {hunter_id=current.hunter_id, control_key=tostring(current:get_address()),
            assignment_id=self.live_needs_assignment_id and current.assignment_id or nil}
    end
    function api:reload_context(current, id)
        if current.hunter_id ~= id then return nil, "live_owner_changed" end
        if current.waiting then return nil, "character_not_ready" end
        return {owner=self:identify(current)}
    end
    function api:read_reload(current, id, receipt)
        assert(receipt.hunter_id == id)
        state.reads[#state.reads + 1] = id
        if current.hunter_id ~= id then return "superseded", "live_owner_changed" end
        if current.waiting_render then return "pending", "render_pending" end
        if current.failed_render then return "failed", {reason="render_readback_unverified"} end
        return "ready", {rendered=true}
    end
    local driver = {}
    function driver:submit_live(current, ticket, thread, row)
        assert(thread == 12 and ticket.owner.hunter_id == current.hunter_id)
        assert(not row.assignment_id or api.live_needs_assignment_id and row.assignment_id == current.assignment_id)
        state.submits[#state.submits + 1] = {id=current.hunter_id, outfit=row.outfit, face=row.face}
        return {hunter_id=current.hunter_id}
    end
    local runtime = {api=api, driver=driver, selection={generation=0}, now=function() return state.time end,
        env={thread={get_id=function() return 12 end}},
        stats={enumerations=0, enumeration_skips={}, enumerated_slots=0, manual_requests=0, timed_out=0}}
    local reload = Reload.new(runtime, Queue.new())
    local function advance()
        state.time = state.time + 0.1
        reload:work()
        return reload.summary
    end
    return state, reload, advance, runtime
end

do
    local target = control(100, first, alias)
    target.waiting = true
    local state, reload, advance, runtime = fixture({[0]=control(90), [1]=target, [4]=control(400, second)})
    for _ = 1, 60 do assert(not advance().pending) end
    assert(not reload:request({}) and state.slots == 0 and state.loading == 0 and #state.looks == 0,
        "the idle queue touched native player state")

    assert(reload:request({faces={[alias]=true, [absent]=true}}))
    assert(runtime.api.live_needs_assignment_id and reload.summary.pending and state.slots == 0)
    runtime.event_loading = true
    assert(advance().pending and state.slots == 0)
    runtime.event_loading = false
    state.loading_game = true
    assert(advance().pending and state.slots == 0)
    state.loading_game = false

    local summary = advance()
    assert(summary.counts.queued == 1 and summary.counts.not_loaded == 1 and #state.submits == 0)
    assert(summary.instances["100"].reason == "character_not_ready" and not summary.instances["400"])
    assert(runtime.stats.enumerations == 1 and runtime.stats.enumeration_skips.not_remote_context == 1)
    assert(not runtime.api.live_needs_assignment_id)

    target.waiting, target.waiting_render = false, true
    assert(advance().counts.accepted == 1 and #state.submits == 1 and #state.reads == 0)
    assert(state.submits[1].face and not state.submits[1].outfit)
    for _ = 1, 4 do
        assert(advance().counts.finishing == 1 and #state.submits == 1)
    end
    target.waiting_render = false
    summary = advance()
    assert(summary.counts.applied == 1 and not summary.pending and summary.instances["100"].evidence.rendered)
    assert(#state.submits == 1 and #state.reads == 5 and state.slots == 1)
    local calls = #state.looks
    for _ = 1, 30 do assert(not advance().pending) end
    assert(state.slots == 1 and #state.looks == calls)
end

do
    local first_control = control(100, first)
    first_control.failed_render = true
    local state, reload, advance, runtime = fixture({[1]=first_control, [2]=control(200, second)})
    assert(reload:request({outfits=true}))
    local summary = advance()
    assert(summary.counts.accepted == 1 and summary.counts.queued == 1)

    state.controls[2] = control(200, absent) -- same slot and control address, different hunter
    summary = advance()
    assert(summary.counts.not_loaded == 1 and summary.instances["200"].reason == "live_owner_changed")
    assert(#state.submits == 1 and state.submits[1].id == first)
    summary = advance()
    assert(not summary.pending and summary.counts.failed == 1)
    assert(summary.failure.id == first and summary.failure.reason == "render_readback_unverified")

    first_control.failed_render, first_control.waiting_render = false, true
    assert(reload:request({outfits={[first]=true}}))
    assert(advance().counts.accepted == 1)
    assert(advance().counts.finishing == 1)
    runtime.selection.generation = 1
    reload:scene(1)
    local lookups, submitted = #state.looks, #state.submits
    assert(not advance().pending and next(reload.summary.instances) == nil)
    assert(#state.looks == lookups and #state.submits == submitted and not reload.summary.failure)
end

do
    local failing, healthy = control(100,first), control(200,second)
    local state, reload, advance, runtime = fixture({[1]=failing,[2]=healthy})
    local submit = runtime.driver.submit_live
    function runtime.driver:submit_live(current, ...)
        if current == failing then return nil,"native_appearance_prepare_failed","unreadable edit array" end
        return submit(self,current,...)
    end
    assert(reload:request({faces=true}))
    for _=1,6 do if not advance().pending then break end end
    local summary = reload.summary
    assert(not summary.pending and summary.instances["100"].status == "failed"
        and summary.instances["100"].diagnostic == "unreadable edit array")
    assert(summary.instances["200"].status == "applied" and summary.counts.failed == 1)
    assert(#state.submits == 1 and state.submits[1].id == second and #state.reads == 1)
end

do
    local target = control(100, first)
    target.waiting_render = true
    local state, reload, advance = fixture({[1]=target})
    assert(reload:request({outfits={[first]=true}}))
    assert(advance().counts.accepted == 1)
    assert(reload:request({faces={[first]=true}}))
    for _ = 1, 4 do
        assert(advance().pending and #state.submits == 1,
            "a new edit resubmitted an already accepted native request before readiness")
    end
    assert(#state.reads >= 1, "new edit discarded the first native receipt")

    target.waiting_render = false
    for _ = 1, 6 do
        if not advance().pending then break end
    end
    assert(#state.submits == 2 and state.submits[2].face and not state.submits[2].outfit,
        "the queued face edit was lost or rerolled the outfit")
    assert(not reload.summary.pending and reload.summary.counts.applied == 1)
end

do
    local moving = control(200, second)
    local state, reload, advance = fixture({[1]=control(100, first), [2]=moving})
    assert(reload:request({outfits=true}))
    assert(advance().counts.accepted == 1 and reload.summary.counts.queued == 1)

    state.controls[2], state.controls[4] = nil, moving
    assert(reload:request({faces={[second]=true}}))
    for _ = 1, 6 do
        if not advance().pending then break end
    end
    assert(#state.submits == 2 and state.submits[2].id == second and state.submits[2].face,
        "the stale queue item blocked the current slot")
    assert(not reload.summary.pending and reload.summary.counts.applied == 2)
end

do
    local state, reload, advance = fixture({[1]=control(100, first, alias), [2]=control(200, second)})
    assert(reload:request({outfits={[first]=true}}))
    assert(reload:request({faces={[alias]=true}}))
    assert(advance().counts.accepted == 1 and #state.submits == 1 and state.slots == 1)
    assert(state.submits[1].id == first and state.submits[1].outfit and state.submits[1].face)
    assert(advance().counts.applied == 1 and reload.summary.counts.not_loaded == 0 and not reload.summary.pending)
end

do
    local base = assert(Schema.normalize_rules(nil, Settings))
    local function index(value) return External.compile(value.replacement) end
    local function compare(left, right) return Changes.hunters(left, index(left), right, index(right)) end
    local function only(change, field, id)
        local scope = change[field]
        assert(type(scope) == "table" and scope[id] and next(scope) == id and next(scope, id) == nil,
            field .. " edit did not target only " .. id)
        assert(not change[field == "faces" and "outfits" or "faces"])
    end

    local assigned = Values.copy(base)
    assigned.replacement = assert(Rules.edit(assigned.replacement, "assign", "hunter", "one", {first:upper()}, "list", {outfit}))
    only(compare(base, assigned), "outfits", first)
    only(compare(assigned, base), "outfits", first)

    local face = Values.copy(base)
    face.face_matching = assert(FaceRules.edit(face.face_matching, "assign", false,
        {{kind="hunter", id=alias:lower()}}, {"preset:17"}))
    only(compare(base, face), "faces", alias)
    only(compare(face, base), "faces", alias)

    local mixed = Values.copy(assigned)
    mixed.replacement = assert(Rules.edit(mixed.replacement, "assign", "hunter", "one", {alias:lower()}, "list",
        {"ch03_034_0012"}))
    assert(Rules.for_actor(index(mixed).hunter, first, alias).direct == outfit)
    assert(Rules.for_actor(index(mixed).hunter, second, alias).direct == "ch03_034_0012")
    mixed.face_matching = assert(FaceRules.edit(face.face_matching, "assign", false,
        {{kind="hunter", id=first:upper()}}, {"preset:18"}))
    local matching = FaceRules.compile(mixed.face_matching)
    local native_layers = matching:layers("hunter/" .. first, false, alias)
    local alias_layers = matching:layers("hunter/" .. second, false, alias)
    assert(native_layers[1].ids[1] == "preset:18" and alias_layers[1].ids[1] == "preset:17")

    local unrelated = Values.copy(base)
    unrelated.npc.random_enabled = not unrelated.npc.random_enabled
    unrelated.face_matching = assert(FaceRules.edit(unrelated.face_matching, "assign", false,
        {{kind="npc", id="NPC102_00_001"}}, {"preset:17"}))
    local change = compare(base, unrelated)
    assert(not change.outfits and not change.faces)

    local global = Values.copy(base)
    global.hunters.male_to_female = not global.hunters.male_to_female
    global.face_matching.default_pool = {"preset:17"}
    change = compare(base, global)
    assert(change.outfits == true and change.faces == true)
end

print("Remote live queue and hunter change targeting passed")
