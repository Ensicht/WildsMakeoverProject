table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local Panel=require("WildsMakeoverProject.ReplacementMenu")
local panel=Panel.new({rows=function(_,rows) return rows end})
local runtime={pool_rows={{body_id="ch03_035_0012",valid=true,name="AVM"}},index={}}
local main={store={outfit_source="avm",value={replacement={weights={}}}},hunters={runtime=runtime}}
local text={unavailable="unavailable"}
panel:outfit_rows(main,"zh",text)
panel.prefilled_outfits={"ch03_999_0012"};panel:outfit_rows(main,"zh",text)
panel.outfits.selection:click("ch03_035_0012")
panel.rules.selection:reconcile({"old_rule"});panel.rules.selection:click("old_rule")
panel.roles.selection:reconcile({"NPC102_00_001"});panel.roles.selection:click("NPC102_00_001")
local face={keep=true}
panel.basic={outfit_picker={old=true},outfit_pool={old=true},face_picker=face}
main.store.outfit_source="saved"
runtime.pool_rows={{body_id="saved_0_001",valid=true,name="saved"}}
panel:outfit_rows(main,"zh",text)
assert(not panel.prefilled_outfits and panel.outfits.selection:count()==0 and panel.rules.selection:count()==0,
    "old source selections leaked into the new source's rule editor")
assert(not panel.basic.outfit_picker.old and not panel.basic.outfit_pool.old)
assert(panel.basic.face_picker==face and panel.roles.selection:count()==1)
panel.outfits.selection:click("saved_0_001")
runtime.pool_rows={{body_id="saved_0_001",valid=true,name="updated"}}
panel:outfit_rows(main,"zh",text)
assert(panel.outfits.selection:count()==1,"same source refresh discarded a valid selection")
print("PASS source rule editor clears old outfit/rule picks and preserves role/face and same-source selection")
