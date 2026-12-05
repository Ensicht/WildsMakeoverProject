-- Author rules are read once per configuration load. Only validated WMP data
-- enters the compiled index; the original files are never a save destination.
local Rules = require("WildsMakeoverProject.ReplacementRules")
local Identity = require("WildsMakeoverProject.NpcIdentity")
local External = {}
local directory = "WildsMakeoverProject/Rules/"

-- Compile one external row per author rule, then map confirmed scene aliases
-- to the same decision. Native ID and visual qualifiers remain on the record.
function External.index(records)
    local compiled = Rules.compile({rules=records})
    local npc, authored = compiled.npc, {}
    local function mark(group)
        if not group then return end
        local origin = group.origin
        local source_kind = type(origin) == "table" and origin.kind
        if (not origin or source_kind == "author_graph" or source_kind == "hunter_equip")
            and group.rule.target.kind == "npc" and group.rule.outfits.scope == "list" then
            group.author_native = true
            for _, id in ipairs(group.ids) do
                -- Raw HunterEquip IDs require the native five-slot registration
                -- even when AVM has a competing mixed profile for this outfit.
                if source_kind == "hunter_equip" then authored[id] = source_kind
                elseif not authored[id] then authored[id] = true end
            end
        end
    end
    mark(npc.category_assignment)
    for _, group in pairs(npc.assigned) do mark(group) end
    for _, actor in pairs(npc.states or {}) do
        for _, entry in ipairs(actor.entries) do mark(entry.group) end
    end
    if next(authored) then npc.author_native_ids = authored end
    for _, record in ipairs(records) do
        local id = record.target.id
        if id and record.target.kind == "npc" then
            for _, member in ipairs(Identity.author_members(id)) do
                local key = Identity.rule_id(member)
                if key ~= id then
                    for _, field in ipairs({"assigned","excluded","disabled","states"}) do
                        local bucket = compiled.npc[field]
                        if bucket then bucket[key] = bucket[id] end
                    end
                end
            end
        end
    end
    return compiled
end

local function conflict(first, second, winner)
    first.conflicts = first.conflicts or {}
    second.conflicts = second.conflicts or {}
    first.conflicts[#first.conflicts+1] = {source = second.source, winner = winner.source}
    second.conflicts[#second.conflicts+1] = {source = first.source, winner = winner.source}
end

local function compare_states(prior, row)
    local record, former = row.record, prior.record
    if not Rules.states_overlap(record.target, former.target) then return end
    if record.action ~= former.action then
        local exclusion = record.action == "exclude" and row or prior
        if exclusion.record.outfits.scope == "all" then conflict(prior, row, exclusion) end
    elseif record.action == "assign"
        and table.concat(record.outfits.ids, ",") ~= table.concat(former.outfits.ids, ",") then
        conflict(prior, row, prior)
    end
end

-- REF returns data-relative paths and uses a regex for glob. Normalize both
-- Windows separators and the optional data prefix before opening any result.
function External.read(storage)
    local snapshot = {rows = {}, rules = {}, scanned = storage.list_external_rules ~= nil}
    if not snapshot.scanned then return snapshot end
    local listed, paths = pcall(storage.list_external_rules)
    if not listed or type(paths) ~= "table" then
        snapshot.rows[1] = {source = directory, status = "invalid", error = "external_directory_unreadable"}
        return snapshot
    end

    local names = {}
    for _, path in ipairs(paths) do
        if type(path) == "string" then
            path = path:gsub("\\", "/"):gsub("^%./", "")
            if path:lower():sub(1, 17) == "reframework/data/" then path = path:sub(18) end
            local parent, file = path:match("^(.-/)([^/]+)$")
            if parent and parent:lower() == directory:lower() and file:lower():match("^.+%.json$")
                and not file:find("[:%c]") then
                names[#names + 1] = file
            end
        end
    end
    table.sort(names, function(a, b)
        if a:lower() == b:lower() then return a < b end
        return a:lower() < b:lower()
    end)

    local previous, assignments, scoped = nil, {}, {}
    for _, name in ipairs(names) do
        local key = name:lower()
        if key ~= previous then
            previous = key
            local ok, raw = pcall(storage.load, directory .. name)
            -- Legacy converter output is report-only. Installed native resources
            -- take precedence independently at publication.
            local origin = ok and type(raw) == "table" and raw.origin
            local retired = type(origin) == "table" and origin.kind == "bsfn"
            local record = ok and not retired and Rules.normalize_rule(raw, true) or nil
            local row = {source = name, record = record, status = "active"}
            snapshot.rows[#snapshot.rows + 1] = row
            if retired then
                row.status = "retired"
            elseif not record then
                row.status = "invalid"
                row.error = (not ok or raw == nil) and "external_file_unreadable" or "invalid_replacement_rule"
            else
                local rule_key = Rules.key(record)
                if record.action == "assign" and assignments[rule_key] then
                    local winner = assignments[rule_key]
                    row.status, row.winner = "overridden", winner.source
                    compare_states(winner, row)
                else
                    if record.action == "assign" then assignments[rule_key] = row end
                    local rank = Rules.state_rank(record.target)
                    if rank > 0 then
                        local key = record.target.id .. ":" .. rank
                        local peers = scoped[key] or {}
                        for _, prior in ipairs(peers) do compare_states(prior, row) end
                        peers[#peers+1], scoped[key] = row, peers
                    end
                    snapshot.rules[#snapshot.rules + 1] = record
                end
            end
        end
    end
    snapshot.index = External.index(snapshot.rules)
    return snapshot
end

local function union(left, right)
    if not left or not right then return left or right end
    local merged = {}
    for id in pairs(left) do merged[id] = true end
    for id in pairs(right) do merged[id] = true end
    return merged
end

local function apply(scope, author)
    scope.external = author
    scope.needs_short_id = scope.needs_short_id or author.needs_short_id
    -- Local personal assignments can bypass local category bans. Author
    -- category bans still apply when the selected assignment is local.
    for _, group in pairs(scope.assigned) do group.mandatory_exclusions = author.category_excluded end
    for id, excluded in pairs(author.excluded) do
        scope.excluded[id] = union(scope.excluded[id], excluded)
    end
    scope.category_excluded = union(scope.category_excluded, author.category_excluded)

    -- An author assignment ignores local exclusions. Each source layer still
    -- honours its own personal exclusions, including an explicit opt-out.
    for id, group in pairs(author.assigned) do
        scope.assigned[id] = group
        scope.disabled[id] = nil
    end
    if author.category_assignment then
        scope.category_assignment = author.category_assignment
        scope.disabled = {}
    end
    for id in pairs(author.disabled) do scope.disabled[id] = true end
end

function External.compile(replacement, snapshot)
    local result = Rules.compile(replacement)
    if snapshot and #snapshot.rules > 0 then
        for _, kind in ipairs({"npc", "hunter"}) do
            local author = snapshot.index[kind]
            -- A broad author assignment bypasses lower-layer category bans,
            -- but its peers' category bans still constrain that assignment.
            if author.category_assignment then
                author.category_assignment.ignore_local_category = true
                author.category_assignment.mandatory_exclusions = author.category_excluded
            end
            apply(result[kind], author)
        end
    end
    return result
end

return External
