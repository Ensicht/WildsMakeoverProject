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

do
    local Face = require("WildsMakeoverProject.FaceSourcePanel")
    local Controller = require("WildsMakeoverProject.ReplacementController")
    local Settings = require("WildsMakeoverProject.Remote.Settings")
    local Store = require("WildsMakeoverProject.Config.Store")
    local Values = require("WildsMakeoverProject.Config.Values")
    local stable_a, stable_b = ("a1"):rep(16), ("b2"):rep(16)
    local short_a, short_b = "HTA102", "HTB204"
    local alma, outfit = "NPC102_00_001", "ch03_035_0012"
    local nearby = {{hunter_id=short_a,identity=stable_a,name="Same name",distance=3.1,gender="female"},
        {hunter_id=short_b,identity=stable_b,name="Same name",distance=6.2,gender="female"}}
    local disk = {schema=3,outfit_source="avm",replacement={random_mode="session"},
        hunters={names={OFFLINE8="Offline name"}},
        face_matching={rules={{target={kind="hunter",id="OFFLINE8"},action="assign",sources={"preset:17"}}}}}
    local reject_save, commits = false, 0
    local storage = {
        load=function(path) if path=="WildsMakeoverProject/Settings.json" then return Values.copy(disk) end end,
        save=function(_, value)
            if reject_save then return false end
            disk,commits=Values.copy(value),commits+1
            return true
        end,
        list_external_rules=function() return {} end,
        backup=function() return true end,
    }
    local function open()
        local store=assert(Store.open(storage,Settings,nil,function() return "avm" end))
        local game={store=store,replacement=Controller.new(store,{}),
            reader={origin=function() return {} end,name=function(_,id) return id==alma and "阿尔玛" or id end},
            hunters={runtime={selection={generation=1},
                api={nearby_hunters=function() return nearby end},
                catalog_dirty=true,
                pool_rows={{body_id=outfit,valid=true,name="AVM"}}}}}
        game.configure=function(self,section,change) return self.replacement:configure(section,change) end
        return game
    end
    local game=open()
    local appearance=Panel.new({rows=function(_,rows) return rows end})
    local faces=Face.new()
    local zh,en=Panel.labels.zh,Panel.labels.en
    appearance:share_category(faces)
    assert(appearance:set_category(game,"hunter"))
    appearance:role_rows(game,zh)
    faces:role_rows(game,zh)
    for i, case in ipairs({{stable_a,short_a},{stable_b,short_b}}) do
        local face, clothing=faces.roles.source[i],appearance.roles.source[i]
        assert(face.id==case[1] and clothing.id==case[2])
        assert(face.cells[1]=="Same name" and face.cells[2]==case[2] and clothing.cells[2]==case[2])
    end
    faces.roles:search("hta102")
    assert(#faces.roles.view==1 and faces.roles.view[1].id==stable_a)
    faces.roles.selection:click(stable_a,true)
    faces.roles:search(stable_b)
    assert(#faces.roles.view==1 and faces.roles.view[1].id==stable_b)
    faces.roles.selection:click(stable_b,true)
    assert(faces.roles.selection:count()==2,"search lost one of the two same-name players")
    assert(game.replacement:edit("assign","hunter","one",{short_a},"list",{outfit}))
    local saved_outfit_rules=Values.copy(disk.replacement.rules)
    faces.outfits:rows({{id="preset:16"}})
    faces.outfits.selection:click("preset:16")
    local count=commits
    reject_save=true
    assert(not faces:submit(game,"assign"))
    assert(commits==count and not game.store.value.hunters.names[stable_a])
    reject_save=false
    assert(faces:submit(game,"assign"))
    assert(commits==count+1,"name and appearance must save in the same transaction")
    assert(disk.hunters.names[stable_a]=="Same name" and disk.hunters.names[stable_b]=="Same name")
    assert(Values.same(disk.replacement.rules,saved_outfit_rules),"saving face names changed outfit rules")
    faces:picker_view(game,"zh")
    local face_a,face_b=faces.rules_by_id["hunter/"..stable_a],faces.rules_by_id["hunter/"..stable_b]
    assert(face_a.cells[1]=="联机猎人: Same name (HTA102)" and face_b.cells[1]=="联机猎人: Same name (HTB204)")
    assert(face_a.search:find(stable_a,1,true) and face_a.search:find(short_a:lower(),1,true))
    assert(face_a.record.target.id==stable_a and face_b.record.target.id==stable_b)
    local offline=faces.rules_by_id["hunter/OFFLINE8"]
    assert(offline.cells[1]=="联机猎人: Offline name (OFFLINE8)")
    assert(faces:edit_assignment(game,zh,offline))
    assert(faces.roles.selection.selected.OFFLINE8 and not faces.roles.selection.selected[stable_a])

    -- The shared actor formatter supports clothing rules, NPCs and both UI languages.
    assert(game.replacement:edit("assign","hunter","one",{short_a},"list",{outfit}))
    assert(game.replacement:edit("assign","npc","one",{alma},"list",{outfit}))
    appearance:outfit_rows(game,"zh",zh)
    appearance:rule_rows(game,zh)
    assert(appearance.rules_by_id["local:hunter:one:"..short_a].cells[1]==face_a.cells[1])
    local next_value=require("WildsMakeoverProject.FaceRules").edit(game.store.value.face_matching,
        "assign",false,{{kind="npc",id=alma}},{"preset:16"})
    assert(game:configure("face_matching",next_value))
    faces:picker_view(game,"zh")
    assert(faces.rules_by_id["npc/"..alma].cells[1]==appearance.rules_by_id["local:npc:one:"..alma].cells[1])
    faces:picker_view(game,"en")
    assert(faces.rules_by_id["hunter/"..stable_a].cells[1]==appearance:target_label(game,en,{kind="hunter",id=short_a}))

    local restarted, fresh=open(), Face.new()
    fresh:picker_view(restarted,"zh")
    local abbreviated = stable_a:sub(1,6) .. "…" .. stable_a:sub(-4)
    assert(fresh.rules_by_id["hunter/"..stable_a].cells[1]=="联机猎人: Same name ("..abbreviated..")")
    assert(fresh.rules_by_id["hunter/"..stable_a].search:find(stable_a,1,true), "full internal ID must still be searchable")
    assert(fresh:target_label(restarted,zh,{kind="hunter",id="UNKNOWN"})=="联机猎人: UNKNOWN")
    fresh:set_category(restarted,"hunter")
    fresh:picker_view(restarted,"zh")
    assert(fresh.rules_by_id["hunter/"..stable_a].cells[1]=="联机猎人: Same name (HTA102)",
        "finding a currently visible hunter did not refresh an existing rule label")

    local prior,index=game.store.value,game.store.index
    assert(game.replacement:save_rules(prior.replacement,"hunter",{stable_a},{[stable_a]="New name"},
        Values.copy(prior.face_matching)))
    local names_only=require("WildsMakeoverProject.NpcReloadChanges").hunters(prior,index,game.store.value,game.store.index)
    assert(not names_only.outfits and not names_only.faces,"updating display name queued an appearance refresh")
end
print("PASS advanced outfit and face rules share display IDs and persist hunter names without changing rule keys")
