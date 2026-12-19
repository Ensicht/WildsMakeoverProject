local Identity, typed_visuals = ...
if type(Identity) ~= "table" then
    Identity = require("WildsMakeoverProject.NpcIdentity")
    typed_visuals = require("WildsMakeoverProject.NativeVisualTypes")
end
-- The skeleton VM injects Identity through loadfile and needs only
-- disabled_npcs. It can run independently of the ordinary module path.
if type(typed_visuals) ~= "table" then typed_visuals = {} end
local Rules = {}
local state_fields = {"native_id", "visual", "original_body"}

function Rules.npc_id(value)
    return type(value) == "string" and value:match("^NPC%d%d%d_%d%d_%d%d%d$") ~= nil
end

local function native_outfit_id(value)
    return type(value) == "string" and value:match("^ch0[23]_%d%d%d_%d%d%d2$") ~= nil
end

function Rules.outfit_id(value)
    return native_outfit_id(value) or type(value) == "string" and value:match("^saved_[0-2]_%d%d%d$") ~= nil
end

-- The conventional spelling stays cheap on the NPC input path. A new state
-- with a different name is accepted only if the official typed catalog found it.
function Rules.visual_path(value)
    if type(value) ~= "string" then return nil end
    local path = value:lower():gsub("^@", ""):gsub("\\", "/")
    if path:find("[^%w_./-]") or path:find("..", 1, true) or path:find("//", 1, true)
        or path:find("/./", 1, true) then return nil end
    if path:match("^gamedesign/") then path = "natives/stm/" .. path end
    if path:match("%.user$") then path = path .. ".3" end
    if path:match("^natives/stm/gamedesign/npc/character/.+visualsetting[^/]*%.user%.3$") then return path end
    if not path:match("^natives/stm/.+%.user%.3$") then return nil end
    if typed_visuals[path] == true then return path end
end

function Rules.state_rank(target)
    local rank = 0
    for _, field in ipairs(state_fields) do
        if target[field] ~= nil then rank = rank + 1 end
    end
    return rank
end

function Rules.states_overlap(a, b)
    if a.id ~= b.id then return false end
    for _, field in ipairs(state_fields) do
        if a[field] and b[field] and a[field] ~= b[field] then return false end
    end
    return true
end

function Rules.hunter_id(value)
    return type(value) == "string" and #value > 0 and #value <= 128 and not value:find("[%c%s]")
end

function Rules.native_hunter_id(value)
    return type(value) == "string" and #value == 32 and value:match("^%x+$") ~= nil
end

function Rules.target_id(kind, value)
    if kind == "npc" and Rules.npc_id(value) then return Identity.rule_id(value) end
    if kind == "hunter" and Rules.hunter_id(value) then
        return Rules.native_hunter_id(value) and value:lower() or value:upper()
    end
end

function Rules.valid_weight(value)
    return type(value) == "number" and value >= 0 and value < math.huge
end

local function object(value)
    return type(value) == "table" and value or {}
end

local function shallow(value)
    local result = {}
    for key, item in pairs(value) do result[key] = item end
    return result
end

local function list(value, canonical)
    if type(value) ~= "table" then return nil end
    local result, seen, length, count = {}, {}, #value, 0
    for index, raw in pairs(value) do
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > length then return nil end
        local id = canonical(raw)
        if not id then return nil end
        if not seen[id] then seen[id], result[#result + 1] = true, id end
        count = count + 1
    end
    if count ~= length then return nil end
    table.sort(result)
    return result
end

local function outfits(value)
    return list(value, function(id) return Rules.outfit_id(id) and id end)
end

local function same_list(a, b)
    if #a ~= #b then return false end
    for i, id in ipairs(a) do if id ~= b[i] then return false end end
    return true
end

local function set(ids)
    local result = {}
    for _, id in ipairs(ids) do result[id] = true end
    return result
end

function Rules.key(rule)
    local target = rule.target
    local key = rule.action .. ":" .. target.kind .. ":" .. target.scope .. ":" .. rule.outfits.scope .. ":" .. (target.id or "")
    if Rules.state_rank(target) == 0 then return key end
    return table.concat({key, target.native_id or "", target.visual or "", target.original_body or ""}, ":")
end

local function rule(action, kind, id, ids, original)
    local result = original and shallow(original) or {}
    result.action = action
    local target, selection = shallow(result.target or {}), shallow(result.outfits or {})
    target.kind, target.scope, target.id = kind, id and "one" or "all", id
    selection.scope, selection.ids = ids and "list" or "all", ids
    result.target, result.outfits = target, selection
    return result
end

-- Migrated armor tables may intentionally differ from a saved AVM preset.
-- These five scalar pairs belong to a single external NPC state and outfit.
local function array_shape(value, size)
    if type(value) ~= "table" or #value ~= size then return false end
    for key in pairs(value) do
        if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > size then return false end
    end
    return true
end

local function author_slots(raw)
    if not array_shape(raw, 5) then return nil end
    local slots = {}
    for i = 1, 5 do
        local pair = raw[i]
        if not array_shape(pair, 2) then return nil end
        slots[i] = {}
        for j = 1, 2 do
            local value = pair[j]
            if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 999 then return nil end
            slots[i][j] = math.tointeger(value)
        end
    end
    return slots
end

function Rules.normalize_rule(raw, external)
    if type(raw) ~= "table" then return nil end
    local action, target, selection = raw.action, object(raw.target), object(raw.outfits)
    if action ~= "assign" and action ~= "exclude" then return nil end
    local kind, id, ids = target.kind
    if kind ~= "npc" and kind ~= "hunter" and kind ~= "both" then return nil end
    if target.scope == "one" then
        id = Rules.target_id(kind, target.id)
        if not id then return nil end
        if external and kind == "npc" then id = Identity.author_id(id) end
    elseif target.scope ~= "all" or target.id ~= nil then return nil end
    if selection.scope == "list" then
        ids = outfits(selection.ids)
        if not ids or #ids == 0 or (kind == "both" and action == "assign") then return nil end
    elseif selection.scope ~= "all" or not id or action ~= "exclude" or selection.ids ~= nil then
        return nil
    end
    local clean = rule(action, kind, id, ids, raw)
    if Rules.state_rank(target) > 0 then
        if not external or kind ~= "npc" or not id then return nil end
        if target.native_id ~= nil and (not Rules.npc_id(target.native_id) or Identity.author_id(target.native_id) ~= id) then return nil end
        if target.original_body ~= nil and not native_outfit_id(target.original_body) then return nil end
        if target.visual ~= nil then
            clean.target.visual = Rules.visual_path(target.visual)
            if not clean.target.visual then return nil end
        end
    end
    local origin = raw.origin
    if type(origin) == "table" and (origin.kind == "author_graph" or origin.kind == "hunter_equip") then
        -- Both import formats scope their source data to exactly one NPC state.
        if not external or action ~= "assign" or kind ~= "npc" or not id or not ids or #ids ~= 1
            or not target.native_id or not clean.target.visual or type(origin.sha256) ~= "string"
            or #origin.sha256 ~= 64 or not origin.sha256:match("^[0-9a-f]+$") then return nil end
        local slots = origin.slots ~= nil and author_slots(origin.slots) or nil
        if origin.slots ~= nil and not slots then return nil end
        if origin.kind == "hunter_equip" then
            if not slots then return nil end
            local armor, sub = ids[1]:match("^ch0[23]_(%d%d%d)_(%d%d%d)2$")
            for _, pair in ipairs(slots) do
                if pair[1] ~= tonumber(armor) or pair[2] ~= tonumber(sub) then return nil end
            end
        end
        clean.origin = {kind=origin.kind, sha256=origin.sha256, slots=slots}
    end
    return clean
end

local function sort_rules(rows)
    table.sort(rows, function(a, b) return Rules.key(a) < Rules.key(b) end)
end

function Rules.normalize(raw)
    if type(raw) ~= "table" or (raw.random_mode ~= "session" and raw.random_mode ~= "load")
        or (raw.rules ~= nil and type(raw.rules) ~= "table")
        or (raw.weights ~= nil and type(raw.weights) ~= "table") then return nil, "invalid_replacement" end
    local rows, weights, seen, source = {}, {}, {}, raw.rules or {}
    for index, record in pairs(source) do
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #source then
            return nil, "invalid_replacement_rule"
        end
        local clean = Rules.normalize_rule(record)
        if not clean then return nil, "invalid_replacement_rule" end
        local key = Rules.key(clean)
        if seen[key] then return nil, "duplicate_replacement_rule" end
        seen[key], rows[#rows + 1] = true, clean
    end
    if #rows ~= #source then return nil, "invalid_replacement_rule" end
    for id, weight in pairs(raw.weights or {}) do
        if not Rules.outfit_id(id) or not Rules.valid_weight(weight) then return nil, "invalid_outfit_weight" end
        if weight ~= 1 then weights[id] = weight end
    end
    sort_rules(rows)
    local result = shallow(raw)
    result.rules, result.weights = rows, weights
    if raw.avm_presets ~= nil then
        local Avm = require("WildsMakeoverProject.AvmPresets")
        local choices = Avm.normalize(raw.avm_presets, function(id) return Rules.target_id("npc", id) end)
        if not choices then return nil, "invalid_avm_presets" end
        result.avm_presets = next(choices) and choices or nil
    end
    return result
end

function Rules.migrate(raw)
    local npc, hunters = object(raw.npc), object(raw.hunters)
    local random = raw.schema == 2 and object(raw.random) or hunters
    local rows, blocked_ids = {}, {}
    local summary = { assigned = 0, not_managed = 0, excluded = 0, inactive_exclusions = 0, retired_tiers = 0 }
    for id, value in pairs(object(random.outfit_rules)) do
        if Rules.outfit_id(id) and type(value) == "table" then
            if value.disabled == true then
                if random.pool_exclusions_enabled == false then
                    summary.inactive_exclusions = summary.inactive_exclusions + 1
                else
                    blocked_ids[#blocked_ids + 1] = id
                end
            elseif value.tier == "rare" or value.tier == "common" then
                summary.retired_tiers = summary.retired_tiers + 1
            end
        end
    end
    if #blocked_ids > 0 then
        table.sort(blocked_ids)
        summary.excluded = #blocked_ids
        rows[#rows + 1] = rule("exclude", "both", nil, blocked_ids)
    end
    for kind, section in pairs({ npc = npc, hunter = hunters }) do
        local assigned = {}
        for id, body in pairs(object(section.assignments)) do
            local key = Rules.target_id(kind, id)
            if key and Rules.outfit_id(body) then
                local prior = assigned[key]
                if id == key or not prior or (prior.id ~= key and id < prior.id) then
                    assigned[key] = { id = id, body = body }
                end
            end
        end
        for id, item in pairs(assigned) do
            -- Legacy pool exclusions and personal assignments can coexist.
            rows[#rows + 1] = rule("assign", kind, id, { item.body })
            summary.assigned = summary.assigned + 1
        end
    end
    local disabled = Rules.legacy_disabled(npc.disabled_ids)
    for id in pairs(disabled) do
        rows[#rows + 1] = rule("exclude", "npc", id)
        summary.not_managed = summary.not_managed + 1
    end
    sort_rules(rows)
    return { rules = rows, weights = {}, random_mode = random.random_mode == "load" and "load" or "session" },
        nil, summary
end

function Rules.legacy_disabled(value)
    local result = {}
    for id, enabled in pairs(object(value)) do
        if enabled == true and Rules.npc_id(id) then result[Identity.rule_id(id)] = true end
    end
    return result
end

function Rules.disabled_npcs(document)
    if document.schema ~= 3 then return Rules.legacy_disabled(object(document.npc).disabled_ids) end
    local result = {}
    for _, item in ipairs(object(object(document.replacement).rules)) do
        if type(item) == "table" and item.action == "exclude" then
            local target = object(item.target)
            if target.kind == "npc" and target.scope == "one" and object(item.outfits).scope == "all"
                and Rules.npc_id(target.id) and Rules.state_rank(target) == 0 then
                result[Identity.rule_id(target.id)] = true
            end
        end
    end
    return result
end

function Rules.compile(value)
    local scopes = { npc = { assigned = {}, excluded = {}, disabled = {} },
        hunter = { assigned = {}, excluded = {}, disabled = {} } }
    local function add(scope, record, player)
        local id, ids, action = record.target.id, record.outfits.ids, record.action
        if id and player and not Rules.native_hunter_id(id) then scope.needs_short_id = true end
        local group
        if action == "assign" then
            group = {
                ids = ids, member = #ids > 1 and set(ids) or nil, direct = #ids == 1 and ids[1] or nil,
                personal = id ~= nil, origin = record.origin, rule = record,
            }
        end
        local rank = Rules.state_rank(record.target)
        if rank > 0 then
            if group then group.state_key = Rules.key(record) end
            scope.states = scope.states or {}
            local actor = scope.states[id] or {entries = {}}
            scope.states[id] = actor
            for _, field in ipairs(state_fields) do
                if record.target[field] then actor[field] = true end
            end
            actor.entries[#actor.entries+1] = {target = record.target, rank = rank, group = group,
                disabled = action == "exclude" and not ids, excluded = action == "exclude" and ids and set(ids) or nil,
                order = #actor.entries + 1}
            actor.assigned = actor.assigned or group ~= nil
        elseif group then
            if id then scope.assigned[id] = group else scope.category_assignment = group end
        elseif id then
            if ids then
                -- Several author files can each exclude outfits for this actor.
                local blocked = scope.excluded[id] or {}
                for _, body in ipairs(ids) do blocked[body] = true end
                scope.excluded[id] = blocked
            else
                scope.disabled[id] = true
            end
        else
            local excluded = scope.category_excluded or {}
            for _, body in ipairs(ids) do excluded[body] = true end
            scope.category_excluded = excluded
        end
    end
    for _, item in ipairs(value.rules) do
        local kind = item.target.kind
        if kind ~= "hunter" then add(scopes.npc, item, false) end
        if kind ~= "npc" then add(scopes.hunter, item, true) end
    end
    for _, actor in pairs(scopes.npc.states or {}) do
        table.sort(actor.entries, function(a, b)
            if a.rank ~= b.rank then return a.rank > b.rank end
            if a.disabled ~= b.disabled then return a.disabled end
            return a.order < b.order
        end)
    end
    return scopes
end

local function author_assignment(author, id, alias)
    return author.assigned[id] or author.assigned[alias] or author.category_assignment
end

function Rules.disabled(scope, id, alias)
    local author = scope.external
    if author then
        if author.disabled[id] or author.disabled[alias] then return true end
        if author_assignment(author, id, alias) then return false end
    end
    return scope.disabled[id] == true or scope.disabled[alias] == true
end

-- Used by the rule table. Broad rows can still apply to other actors.
function Rules.shadowed(scope, record)
    local author = scope and scope.external
    if not author then return false end
    local id = record.target.id
    if id and author.disabled[id] then return true end
    if record.action == "assign" or id then return author_assignment(author, id) ~= nil end
    return author.category_assignment ~= nil
end

function Rules.for_actor(scope, id, alias)
    -- A native hunter ID and its short alias are resolved within each origin
    -- before considering the other origin. Personal exclusions are sparse.
    local author = scope.external
    if author then
        local group = author_assignment(author, id, alias)
        if group then return group, author.excluded[id], author.excluded[alias] end
    end
    local group = scope.assigned[id] or scope.assigned[alias] or scope.category_assignment
    return group, scope.excluded[id], scope.excluded[alias]
end

function Rules.npc_state(scope, id)
    local author = scope and scope.external
    return author and author.states and author.states[Identity.rule_id(id)]
end

-- Only read the selectors present for this actor. False is a known absent
-- chest slot, while nil means the source has not been read.
function Rules.npc_state_inputs(actor, event)
    local state = {native_id = event.state_native_id ~= false and event.npc_id or nil}
    if actor.visual then state.visual = Rules.visual_path(event.source_uri) end
    if actor.original_body then state.original_body = event.original_body end
    return state
end

local function match_state(target, state)
    local missing = not state.native_id
    for _, field in ipairs(state_fields) do
        local expected, actual = target[field], state[field]
        if expected then
            if actual == nil then missing = true
            elseif expected ~= actual then return false end
        end
    end
    if not missing then return true end
end

-- Only the highest-priority matching designation is decisive. Matching
-- outfit exclusions still constrain a designation from this or a lower layer.
function Rules.for_npc(scope, event)
    local id = Identity.rule_id(event.npc_id)
    local actor = Rules.npc_state(scope, id)
    local winner, blocked, uncertain, uncertain_exclusion
    if actor then
        local state = Rules.npc_state_inputs(actor, event)
        for _, entry in ipairs(actor.entries) do
            local matches = match_state(entry.target, state)
            if matches and entry.excluded then
                blocked = blocked or {}
                for outfit in pairs(entry.excluded) do blocked[outfit] = true end
            elseif matches and not winner then
                winner = entry
            elseif matches == nil then
                if entry.excluded then uncertain_exclusion = true
                elseif not winner then uncertain = true end
            end
        end
    end
    if uncertain then return nil, nil, "npc_state_unverified" end
    if winner and winner.disabled then return nil, nil, "npc_disabled" end
    if not winner and Rules.disabled(scope, id) then return nil, nil, "npc_disabled" end
    if uncertain_exclusion then return nil, nil, "npc_state_unverified" end
    local group, excluded
    if winner then group, excluded = winner.group, scope.external.excluded[id]
    else group, excluded = Rules.for_actor(scope, id) end
    if not blocked then return group, excluded end
    for outfit in pairs(excluded or {}) do blocked[outfit] = true end
    return group, blocked
end

local function records(rows)
    local result = {}
    for _, row in ipairs(rows) do result[Rules.key(row)] = row end
    return result
end

local function edited(value, by_key)
    local result = shallow(value)
    result.rules = {}
    for _, row in pairs(by_key) do result.rules[#result.rules + 1] = row end
    sort_rules(result.rules)
    return result
end

-- 两侧都选本类别全部后执行排除时，切换类别模式。
function Rules.edit(value, action, kind, role_scope, role_ids, outfit_scope, outfit_ids)
    if action ~= "assign" and action ~= "exclude" then return nil, "invalid_rule_action" end
    if kind ~= "npc" and kind ~= "hunter" and not (kind == "both" and role_scope == "all" and action == "exclude") then
        return nil, "invalid_rule_target"
    end
    local targets, selected
    if role_scope == "one" then
        targets = list(role_ids, function(id) return Rules.target_id(kind, id) end)
        if not targets then return nil, "invalid_rule_target" end
        if #targets == 0 then return value, "unchanged" end
    elseif role_scope == "all" then targets = { false }
    else return nil, "invalid_rule_target" end
    if outfit_scope == "list" then
        selected = outfits(outfit_ids)
        if not selected then return nil, "invalid_outfit_id" end
        if #selected == 0 then return value, "unchanged" end
    elseif outfit_scope == "all" then
        if action == "assign" then return value, "unchanged" end
        if role_scope == "all" then return value, "assignments_only" end
    else return nil, "invalid_outfit_scope" end

    local by_key, changed = records(value.rules), false
    for _, target in ipairs(targets) do
        local record = rule(action, kind, target or nil, selected)
        local key = Rules.key(record)
        local previous = by_key[key]
        local ids = selected
        if previous and selected and action == "exclude" then
            ids = shallow(previous.outfits.ids)
            local known = set(ids)
            for _, id in ipairs(selected) do if not known[id] then ids[#ids + 1] = id end end
            if #ids == #previous.outfits.ids then ids = previous.outfits.ids else table.sort(ids) end
        end
        if not previous or (ids and not same_list(previous.outfits.ids, ids)) then
            by_key[key], changed = rule(action, kind, target or nil, ids, previous), true
        end
    end
    if not changed then return value, "unchanged" end
    return edited(value, by_key)
end

-- Table projections identify a whole rule by key, or a single excluded outfit.
function Rules.remove(value, removals)
    if type(removals) ~= "table" then return nil, "invalid_rule_removal" end
    if next(removals) == nil then return value, "unchanged" end
    local by_key, changed = records(value.rules), false
    for key, subset in pairs(removals) do
        if type(key) ~= "string" or (subset ~= true and type(subset) ~= "table") then
            return nil, "invalid_rule_removal"
        end
        local row = by_key[key]
        if row then
            if subset == true then
                by_key[key], changed = nil, true
            elseif row.action == "exclude" and row.outfits.scope == "list" then
                local rest = {}
                for _, id in ipairs(row.outfits.ids) do if not subset[id] then rest[#rest + 1] = id end end
                if #rest ~= #row.outfits.ids then
                    by_key[key] = #rest > 0 and rule(row.action, row.target.kind, row.target.id, rest, row) or nil
                    changed = true
                end
            else return nil, "invalid_rule_removal" end
        end
    end
    if not changed then return value, "unchanged" end
    return edited(value, by_key)
end

-- 基础规则沿用高级规则的指定和排除记录。
function Rules.set_personal_outfit(value, kind, raw_id, choice, alias)
    local id = Rules.target_id(kind,raw_id)
    if not id then return nil, "invalid_rule_target" end
    if choice == "skip" then return Rules.edit(value,"exclude",kind,"one",{id},"all") end
    local clear = choice == "default"
    local choices
    if not clear then
        choices = outfits(type(choice) == "table" and choice or {choice})
        if not choices or #choices == 0 then return nil, "invalid_outfit_id" end
    end
    -- 同一猎人的短 ID 和原生 ID 都可能已有规则，撤销或改选时一起处理。
    local removals, subset = {}, clear or set(choices)
    local function reconcile(key)
        if clear or key ~= id then removals[Rules.key(rule("assign",kind,key,{}))] = true end
        removals[Rules.key(rule("exclude",kind,key))] = true
        removals[Rules.key(rule("exclude",kind,key,{}))] = subset
    end
    reconcile(id)
    local other = kind == "hunter" and Rules.target_id(kind,alias)
    if other and other ~= id then reconcile(other) end
    local updated, reason = Rules.remove(value,removals)
    if clear or not updated then return updated, reason end
    return Rules.edit(updated,"assign",kind,"one",{id},"list",choices)
end

function Rules.shared_pool_exclusions(value)
    for _, entry in ipairs(value.rules) do
        if entry.action == "exclude" and entry.target.kind == "both" and entry.target.scope == "all"
            and entry.outfits.scope == "list" then return entry.outfits.ids end
    end
    return {}
end

function Rules.set_pool_members(value, changes)
    if type(changes) ~= "table" then return nil, "invalid_outfit_scope" end
    local included, excluded = {}, {}
    for id, enabled in pairs(changes) do
        if not Rules.outfit_id(id) or type(enabled) ~= "boolean" then return nil, "invalid_outfit_id" end
        if enabled then included[id] = true else excluded[#excluded+1] = id end
    end
    -- 默认池共用「两类」排除。高级规则仍可单独给某一类加排除。
    local key = Rules.key(rule("exclude","both",nil,{}))
    local updated, reason = Rules.remove(value,{[key]=included})
    if not updated or #excluded == 0 then return updated, reason end
    return Rules.edit(updated,"exclude","both","all",nil,"list",excluded)
end

function Rules.set_weights(value, ids, weight)
    if not Rules.valid_weight(weight) then return nil, "invalid_outfit_weight" end
    local selected = outfits(ids)
    if not selected then return nil, "invalid_outfit_id" end
    local weights
    for _, id in ipairs(selected) do
        if (value.weights[id] or 1) ~= weight then
            weights = weights or shallow(value.weights)
            weights[id] = weight ~= 1 and weight or nil
        end
    end
    if not weights then return value, "unchanged" end
    local result = shallow(value)
    result.weights = weights
    return result
end

-- Legacy bulk configuration explicitly replaces its own personal scope only.
function Rules.replace_legacy(value, kind, assignments, disabled)
    if assignments ~= nil then
        if type(assignments) ~= "table" then return nil, "invalid_assignments" end
        for id, body in pairs(assignments) do
            if not Rules.target_id(kind, id) then return nil, "invalid_" .. kind .. "_id" end
            if not Rules.outfit_id(body) then return nil, "invalid_outfit_id" end
        end
    end
    if disabled ~= nil then
        if kind ~= "npc" or type(disabled) ~= "table" then return nil, "invalid_npc_config" end
        for id, blocked in pairs(disabled) do
            if not Rules.npc_id(id) or blocked ~= true then return nil, "invalid_npc_config" end
        end
    end
    if assignments == nil and disabled == nil then return value end
    local legacy = { assignments = assignments, disabled_ids = disabled }
    local migrated = assert(Rules.migrate({ schema = 2, [kind == "npc" and "npc" or "hunters"] = legacy }))
    local by_key = {}
    for _, row in ipairs(value.rules) do
        if row.target.kind ~= kind or row.target.scope ~= "one"
            or (row.action ~= "assign" or assignments == nil)
            and (row.action ~= "exclude" or row.outfits.scope ~= "all" or disabled == nil) then
            by_key[Rules.key(row)] = row
        end
    end
    for _, row in ipairs(migrated.rules) do by_key[Rules.key(row)] = row end
    return edited(value, by_key)
end

return Rules
