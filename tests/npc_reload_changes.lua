-- Run from the repository root: lua54 tests/npc_reload_changes.lua
table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Changes = require("WildsMakeoverProject.NpcReloadChanges")
local Values = require("WildsMakeoverProject.Config.Values")
local Schema = require("WildsMakeoverProject.Config.Schema")
local Settings = require("WildsMakeoverProject.Remote.Settings")
local Rules = require("WildsMakeoverProject.ReplacementRules")
local FaceRules = require("WildsMakeoverProject.FaceRules")
local External = require("WildsMakeoverProject.ExternalRules")
local nata, alma = "NPC101_00_004", "NPC102_00_001"
local outfit = "ch03_035_0012"
local base = assert(Schema.normalize_rules(nil,Settings))
local function index(value, author)
    return External.compile(value.replacement,author)
end
local function compare(change, author_before, author_after)
    local current = Values.copy(base)
    change(current)
    current = assert(Schema.normalize_rules(current,Settings,base))
    return Changes.compare(base,index(base,author_before),current,index(current,author_after))
end
local function none(change)
    assert(not change.outfits and not change.faces,"unrelated configuration requested NPC reload")
end
local function only(change, field, id)
    assert(type(change[field]) == "table" and Changes.affected(change[field],id),field.." missed target")
    assert(not Changes.affected(change[field],id == nata and alma or nata),field.." affected unrelated actor")
end

assert(compare(function(value) value.outfit_source="saved" end).outfits==true,
    "source change after reset did not override the frozen outfit source")

none(compare(function(value)
    value.general.language = value.general.language == "zh" and "en" or "zh"
    value.performance.npc_expression_distance = 15
    value.npc.replacement_mode = "dynamic"
    value.npc.small_foot_pose = "toe"
    value.hunters.random_enabled = not value.hunters.random_enabled
end))
none(compare(function(value)
    value.replacement = assert(Rules.edit(value.replacement,"assign","hunter","one",{"ABC"},"list",{outfit}))
    value.face_matching = assert(FaceRules.edit(value.face_matching,"assign",false,
        {{kind="hunter",id="ABC"}},{"saved:36"}))
end))
local personal = compare(function(value)
    value.replacement = assert(Rules.edit(value.replacement,"assign","npc","one",{nata},"list",{outfit}))
end)
only(personal,"outfits",nata)
assert(not personal.faces)
assert(Changes.affected(personal.outfits,"NPC101_00_003"),"Nata early identity was omitted")

local face = compare(function(value)
    value.face_matching = assert(FaceRules.edit(value.face_matching,"assign",false,
        {{kind="npc",id=alma}},{"preset:17"}))
end)
only(face,"faces",alma)
assert(not face.outfits,"face change requested a new outfit choice")
local aliases = compare(function(value)
    value.face_matching = assert(FaceRules.edit(value.face_matching,"assign",false,
        {{kind="npc",id="NPC111_22_901"}},{"preset:17"}))
end)
assert(Changes.affected(aliases.faces,"NPC101_00_030") and Changes.affected(aliases.faces,"NPC111_22_901"),
    "face author identities were not expanded")

for _, field in ipairs({"random_enabled","male_to_female","wyverian_enabled","small_wyverian_enabled"}) do
    local changed = compare(function(value) value.npc[field] = not value.npc[field] end)
    assert(changed.outfits == true and not changed.faces,field.." did not update NPC appearances")
end
assert(compare(function(value) value.general.enabled = false end).outfits == true)
assert(compare(function(value) value.replacement.random_mode = "load" end).outfits == true)
assert(compare(function(value) value.replacement.weights[outfit] = 0 end).outfits == true)
assert(compare(function(value)
    value.replacement = assert(Rules.edit(value.replacement,"exclude","npc","all",nil,"list",{outfit}))
end).outfits == true)
assert(compare(function(value)
    value.face_matching.default_pool = {"preset:17"}
end).faces == true)
assert(compare(function(value)
    value.face_matching.keep_original_for_female.npc = not value.face_matching.keep_original_for_female.npc
end).faces == true)

-- A hunter-only source weight is not part of any NPC selection pool.
none(compare(function(value) value.face_matching.weights["saved:36"] = 3 end))
local weighted_base = Values.copy(base)
weighted_base.face_matching = assert(FaceRules.edit(weighted_base.face_matching,"assign",false,
    {{kind="npc",id=alma}},{"saved:36","preset:13"}))
local weighted = Values.copy(weighted_base)
weighted.face_matching.weights["saved:36"] = 3
local weights = Changes.compare(weighted_base,index(weighted_base),weighted,index(weighted))
only(weights,"faces",alma)
assert(not weights.outfits)

-- Compiled author precedence keeps a shadowed local assignment from reloading.
local author_rules = assert(Rules.edit(base.replacement,"assign","npc","one",{nata},"list",{outfit}))
local author = {rules=author_rules.rules,index=Rules.compile(author_rules)}
none(compare(function(value)
    value.replacement = assert(Rules.edit(value.replacement,"assign","npc","one",{nata},"list",{"ch03_034_0012"}))
end,author,author))
local changed_author = Values.copy(author)
changed_author.index.npc.assigned[nata].ids = {"ch03_034_0012"}
changed_author.index.npc.assigned[nata].direct = "ch03_034_0012"
local author_change = Changes.compare(base,index(base,author),base,index(base,changed_author))
only(author_change,"outfits",nata)

-- Removing personal rules must update that target as well as adding them.
local restored = Changes.compare(weighted,index(weighted),base,index(base))
only(restored,"faces",alma)
assert(not restored.outfits)
print("NPC reload change targeting passed")
