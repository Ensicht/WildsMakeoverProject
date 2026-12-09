-- Run from the repository root: lua54 tests/npc_policy_reload.lua
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local Policy = require("WildsMakeoverProject.NpcPolicy")
local Weighted = require("WildsMakeoverProject.WeightedPicker")
local Armor = require("WildsMakeoverProject.ArmorProfile")
local nata, early_nata, alma = "NPC101_00_004", "NPC101_00_003", "NPC102_00_001"
local first, second = "ch03_035_0012", "ch03_034_0012"
local function equal(actual, expected, message)
    assert(actual == expected, message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local profiles = {}
for _, id in ipairs({first, second}) do
    local parts = {}
    for _, part in ipairs(Armor.parts) do parts[part] = {id=tonumber(id:sub(6,8)), sub_id=1} end
    profiles[id] = {body_id=id, gender="female", resources_validated=true, parts=parts}
end
local stream_calls = 0
local stream = {random_index=function() stream_calls = stream_calls + 1; return 1 end}
local pool = {
    profile=function(_, id) return profiles[id] end,
    compatibility=function() return "ordinary" end,
    weighted_stream=function() return stream end,
}
local weighted = Weighted.catalog(profiles, {}, {}, function() return true end)
function pool:weighted_catalog() return weighted end
local function event(id, life)
    return {kind="npc", npc_id=id, family="human", generation=1, source_ready=true,
        source_gender=1, life_key=life}
end
local function config(assignments)
    return {enabled=true, random_enabled=false, assignments=assignments or {}, random_mode="session"}
end
local n, early, a = event(nata,"nata"), event(early_nata,"nata-early"), event(alma,"alma")
local policy = Policy.new(pool)
policy:begin_generation(1)
policy:configure(config({[nata]=first, [alma]=first}))
equal(policy:choose(n), first, "initial Nata assignment")
equal(policy:choose(early), first, "initial Nata alias assignment")
equal(policy:choose(a), first, "initial Alma assignment")
local untouched = policy:lookup(a)
policy:configure(config({[nata]=second, [alma]=second}))
equal(policy:choose(n), first, "saving alone retains a lifetime choice")
-- Without targeted invalidation, a recreate in the same native life reuses 35/1.
local invalidated = policy.invalidate_npcs and policy:invalidate_npcs({[early_nata]=true})
equal(policy:choose(n), second, "menu reload uses the newly configured assignment")
equal(invalidated, 2, "both Nata native identities are invalidated")
equal(policy:choose(early), second, "Nata alias follows the same rule")
equal(policy:lookup(a), untouched, "unrelated actor keeps its exact cached choice")
equal(policy:choose(a), first, "unrelated configured actor is not redrawn")
equal(policy.life_count, 3, "replacement does not add lifetimes")
equal(policy:invalidate_npcs({[nata]=true}), 2, "target may be invalidated again after choosing")
equal(policy:invalidate_npcs({[nata]=true}), 0, "coalesced menu edits do not double-count")

-- No-selection actors also need an explicit retry when a menu rule admits them.
local disabled = Policy.new(pool)
disabled:begin_generation(1)
disabled:configure(config())
local _, reason = disabled:choose(n)
equal(reason, "random_disabled", "original no-selection lifetime")
disabled:configure(config({[nata]=second}))
disabled:invalidate_npcs({[nata]=true})
equal(disabled:choose(n), second, "new assignment replaces a no-selection receipt")
equal(disabled.life_count, 1, "no-selection replacement keeps its admission")

-- Capacity closure remains sticky for untracked overflow actors. A tracked actor
-- can update its existing admission without opening a new admission slot.
local full = Policy.new(pool, {max_lives=1})
full:begin_generation(1)
full:configure(config({[nata]=first, [alma]=first}))
full:choose(n)
_, reason = full:choose(a)
equal(reason, "lifetime_cache_full", "overflow closes new admissions")
full:configure(config({[nata]=second, [alma]=second}))
full:invalidate_npcs({[nata]=true})
equal(full:choose(n), second, "tracked actor updates at capacity")
_, reason = full:choose(a)
equal(reason, "lifetime_cache_full", "hot reload does not reopen overflow admissions")
equal(full.life_count, 1, "capacity remains accurate")

local function rules(group, random)
    return {enabled=true, random_enabled=random, random_mode="session", rule_scope={
        assigned=group and {[nata]=group} or {}, excluded={}, disabled={}, category_excluded={},
    }}
end
local session = Policy.new(pool)
session:begin_generation(1)
session:configure(rules(nil, true))
local automatic, _, _, original_profile = session:choose(n)
local draws = stream_calls
session:configure(rules(nil, true))
local face_choice, _, reused, face_profile = session:choose(n)
equal(face_choice, automatic, "face-only refresh keeps outfit choice")
equal(reused, true, "face-only refresh reuses the encounter")
equal(face_profile, original_profile, "face-only refresh keeps the resolved profile")
equal(stream_calls, draws, "face-only refresh consumes no random draw")
session:invalidate_npcs({[nata]=true})
equal(session:choose(n), automatic, "valid session automatic choice survives targeted invalidation")
equal(stream_calls, draws, "valid session automatic choice consumes no new draw")

local assigned = Policy.new(pool)
assigned:begin_generation(1)
assigned:configure(rules({ids={first,second}}, false))
equal(assigned:choose(n), first, "initial session group choice")
draws = stream_calls
assigned:configure(rules({ids={first,second}}, false))
assigned:invalidate_npcs({[nata]=true})
equal(assigned:choose(n), first, "allowed assigned-session choice is retained")
equal(stream_calls, draws, "retained group choice consumes no random draw")
assigned:configure(rules({ids={second}}, false))
assigned:invalidate_npcs({[nata]=true})
equal(assigned:choose(n), second, "removed group member cannot survive invalidation")
equal(assigned.life_count, 1, "group edits retain the lifetime admission")

local encounter = Policy.new(pool)
local per_encounter = rules({ids={first,second}}, false)
per_encounter.random_mode = "load"
encounter:begin_generation(1)
encounter:configure(per_encounter)
draws = stream_calls
encounter:choose(n)
encounter:choose(n)
equal(stream_calls, draws+1, "native callbacks in one encounter reuse the draw")
encounter:retire_life(n.life_key)
encounter:choose(event(nata,"new-nata"))
equal(stream_calls, draws+2, "a new native life draws again")

print("NPC targeted selection invalidation passed")
