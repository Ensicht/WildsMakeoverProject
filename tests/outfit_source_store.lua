table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Store=require("WildsMakeoverProject.Config.Store")
local Settings=require("WildsMakeoverProject.Remote.Settings")
local Values=require("WildsMakeoverProject.Config.Values")
local function replacement(id)
    return {random_mode="session",rules={{action="assign",target={kind="npc",scope="one",id="NPC102_00_001"},
        outfits={scope="list",ids={id}}}},weights={[id]=2}}
end
local avm,saved=replacement("ch03_035_0012"),replacement("saved_0_001")
local disk={schema=3,outfit_source="avm",replacement=avm,saved_outfit_replacement=saved}
local writes,fail=0,false
local storage={load=function(path) if path=="WildsMakeoverProject/Settings.json" then return Values.copy(disk) end end,
    save=function(_,value) if fail then return false end;disk=Values.copy(value);writes=writes+1;return true end,
    list_external_rules=function() return {} end,backup=function() return true end}
local store=assert(Store.open(storage,Settings,nil,function() return "avm" end))
assert(store:switch_outfit_source("saved",function() return true end))
assert(store.outfit_source=="saved" and store.value.outfit_source=="saved")
assert(store.value.replacement.rules[1].outfits.ids[1]=="saved_0_001")
assert(disk.replacement.rules[1].outfits.ids[1]=="ch03_035_0012")
local next_value=Values.copy(store.value)
next_value.replacement.weights.saved_0_001=5
assert(store:commit(next_value,function() return true end))
assert(disk.saved_outfit_replacement.weights.saved_0_001==5)
assert(store:switch_outfit_source("avm",function() return true end))
assert(store.value.replacement.rules[1].outfits.ids[1]=="ch03_035_0012")
assert(disk.saved_outfit_replacement.weights.saved_0_001==5)
fail=true
local before=store.value
local ok=store:switch_outfit_source("saved",function() return true end)
assert(not ok and store.value==before and store.outfit_source=="avm","failed save changed the active source")
fail=false
assert(store:switch_outfit_source("saved",function() return true end))
local reopened=assert(Store.open(storage,Settings,nil,function() return "avm" end))
assert(reopened.outfit_source=="saved","Lua reset reverted to the frozen startup source")
assert(reopened.value.replacement.weights.saved_0_001==5)
assert(reopened:switch_outfit_source("avm",function() return true end))
assert(reopened.value.replacement.rules[1].outfits.ids[1]=="ch03_035_0012")
print("PASS online source rule banks, persistence failure, edits and reset against a frozen native source")
