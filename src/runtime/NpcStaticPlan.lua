-- Freeze outfit choices from the same validated rules and catalog used by WMP.
-- The native publisher receives scalar data only. No scene objects or encounter
-- cache entries survive in the plan, and NPC draws never advance the hunter RNG.
local Identity = require("WildsMakeoverProject.NpcIdentity")
local Compatibility = require("WildsMakeoverProject.NpcCompatibility")
local Policy = require("WildsMakeoverProject.NpcPolicy")
local Pool = require("WildsMakeoverProject.SharedPool")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Schema = require("WildsMakeoverProject.Config.Schema")
local FaceSources = require("WildsMakeoverProject.Remote.FaceSources")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local Plan = {}
local Armor = require("WildsMakeoverProject.ArmorProfile")

local function visual_path(path)
    if type(path) == "string" and path:lower():match("^natives/stm/.+%.user%.3$")
        and not path:find("\\", 1, true) then return Rules.visual_path(path) end
end

local function rule_visual(state, key)
    if state.source_visual == nil then return key end
    local original = assert(visual_path(state.source_visual), "invalid shared source visual path")
    local prefix = "natives/stm/gamedesign/npc/character/wmpstatic/private/" .. state.npc:lower() .. "/"
    local suffix = key:sub(#prefix+1)
    assert(key:sub(1, #prefix) == prefix and suffix:match("^%x+_visualsetting%.user%.3$")
        and #suffix == 16 + #"_visualsetting.user.3" and original ~= key,
        "unverified actor-private visual path")
    return original
end

local function material_source(scope, event)
    local group = Rules.for_npc(scope, event)
    local origin = group and group.origin
    if type(origin) ~= "table" or origin.kind ~= "author_graph" then return nil end
    if type(origin.sha256) ~= "string" or #origin.sha256 ~= 64 or not origin.sha256:match("^[0-9a-f]+$") then
        return false
    end
    local target = group.rule.target
    if target.scope ~= "one" or target.native_id ~= event.npc_id
        or target.id ~= Identity.author_id(event.npc_id) or target.visual ~= Rules.visual_path(event.source_uri) then
        return false
    end
    -- Native staging compares these slots to the same state in the private
    -- manifest and reconstructs the original HunterEquip table before use.
    return {kind="author_graph", sha256=origin.sha256}, origin.slots
end

local function draws_on_encounter(policy, event)
    local config = policy.config
    if config.random_mode ~= "load" or policy:disabled_reason(event) then return false end
    local group, _, blocked = Rules.for_npc(config.rule_scope, event)
    if blocked then return false end
    if group then return group.direct == nil end
    return config.random_enabled
end

-- Inventory contains actual resource states (including aliases), not just a list
-- of actors observed in one scene. Reject conflicting source ownership up front.
function Plan.compile(settings, index, catalog, compatibility, states, seed)
    assert(type(states) == "table" and type(catalog.by_id) == "table", "static catalog missing")
    assert(type(index.npc) == "table" and math.type(seed) == "integer" and seed >= 0
        and seed <= 0xffffffff, "invalid static selection inputs")
    local sorted, seen = {}, {}
    for i, state in pairs(states) do
        assert(math.type(i) == "integer" and i >= 1 and i <= #states and type(state) == "table",
            "invalid static inventory")
        local key = assert(visual_path(state.asset), "invalid target visual path")
        assert(Rules.npc_id(state.npc) and not seen[key], "duplicate visual path or invalid NPC")
        assert(not state.canonical or state.canonical == Identity.author_id(state.npc), "unrecognized NPC alias")
        seen[key] = true
        sorted[#sorted+1] = {key=key, visual=rule_visual(state, key), source=state}
    end
    assert(#sorted == #states, "sparse inventory")
    table.sort(sorted, function(a,b) return a.key < b.key end)

    local pool = Pool.new(nil, seed)
    pool:set_compatibility(compatibility)
    pool:configure_replacement(index.npc, settings.replacement.weights)
    pool.catalog = catalog
    local policy = Policy.new(pool)
    policy:configure(Schema.npc(settings, index))
    policy:begin_generation(1)
    local rows, retained_reasons, replaced = {}, {}, 0
    local matching = settings.face_matching and FaceRules.compile(settings.face_matching)
    for _, item in ipairs(sorted) do
        local source = item.source
        local row = {asset=source.asset, npc=source.npc, canonical=Identity.author_id(source.npc)}
        row.source_visual = source.source_visual
        local event = {kind="npc", npc_id=source.npc, family=source.family, generation=1,
            source_ready=true, source_uri=item.visual, source_body_id=source.source_body_id,
            original_body=source.original_body, source_gender=source.gender, life_key=item.key}
        if not Policy.eligible(event) then
            row.reason = "unsupported_npc"
        elseif draws_on_encounter(policy, event) then
            row.reason = "encounter_random"
        else
            local id, reason, _, profile = policy:choose(event)
            row.reason = reason
            if id then
                local provenance, declared_slots = material_source(index.npc, event)
                local slots, gender = Armor.static_slots(profile)
                if provenance == false then
                    row.reason = "author_graph_provenance_unverified"
                elseif slots then
                    row.outfit, row.slots, row.gender = id, declared_slots or slots, gender
                    row.material_source = provenance
                    if gender == 1 and compatibility and compatibility.visibility then
                        local face, hair = compatibility:visibility(profile.body_id)
                        row.native_head_hidden = not Compatibility.preserve_native_head(face,hair)
                        -- A partly hidden head still uses the outfit author's native hair/face split.
                        row.native_head_visible = face ~= true and hair ~= true
                    end
                    local customize = matching and matching:customizes_female("npc", source.npc)
                        or not matching and settings.general.female_face_pool
                    if not provenance then
                        if source.family == "wyverian_small" or gender == 1 and source.gender == 0 then
                            row.hunter_face_required = true
                        elseif gender == 1 and customize and not (source.gender == 1
                            and Compatibility.preserve_native_expression_face(source.native_face_prefab, row.native_head_hidden)) then
                            row.female_face_pool = true
                        end
                    end
                    replaced = replaced + 1
                else
                    row.reason = "incomplete_static_profile"
                end
            end
            policy:retire_life(item.key)
        end
        if not row.outfit then
            local reason = row.reason or "unknown"
            retained_reasons[reason] = (retained_reasons[reason] or 0) + 1
        end
        rows[#rows+1] = row
    end
    local choices = settings.general.face_sources
    if choices == nil and settings.general.face_sources_empty == true then choices = {} end
    local faces = matching and FaceRules.references(settings.face_matching) or assert(FaceSources.normalize(choices))
    return {schema="wmp.static-plan.v1", seed=seed, face_sources=faces, face_matching=settings.face_matching,
        states=rows, replaced=replaced,
        face_sources_empty=#faces == 0 or nil, retained_reasons=retained_reasons, draws=policy.stats.draws}
end

return Plan
