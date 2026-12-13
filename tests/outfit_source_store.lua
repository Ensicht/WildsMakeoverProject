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

-- 缓存未生成时不请求 JSON 解析，也不扫描目录。已有缓存仍应在进场前可用。
do
    local Files=require("WildsMakeoverProject.Config.FileStorage")
    local Source=require("WildsMakeoverProject.SavedOutfits")
    local file_text, opened, closed, parses, paths, scans = nil, 0, 0, 0, 0, 0
    local files=Files.new({
        io={open=function(path, mode)
            assert(path=="WildsMakeoverProject/SavedOutfits.json" and mode=="rb")
            opened=opened+1
            if not file_text then return nil end
            return {read=function(_,what) assert(what=="*a");return file_text end,
                    close=function()closed=closed+1 end}
        end},
        json={load_file=function() paths=paths+1 end,
              load_string=function(text)
                parses=parses+1
                if text=="bad" then error("corrupt cache") end
                return {schema="wmp.saved-outfits.v1",role=2,rows={}}
              end},
        fs={glob=function()scans=scans+1 end}
    })
    assert(Source.new(nil,files).status=="awaiting_save")
    file_text=""
    assert(Source.new(nil,files).status=="awaiting_save")
    assert(parses==0)
    file_text="good"
    assert(Source.new(nil,files).snapshot.role==2)
    file_text="bad"
    assert(Source.new(nil,files).status=="awaiting_save")
    assert(opened==4 and closed==3 and parses==2 and paths==0 and scans==0)
    assert(Source.new(nil,{load=function()return {schema="wmp.saved-outfits.v1",role=1,rows={}} end}).cached_at_start)
end
print("PASS optional saved wardrobe cache absent, empty, present, malformed and injected storage")
