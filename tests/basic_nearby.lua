-- From the repository root: lua tests/basic_nearby.lua
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)

local App = require("WildsMakeoverProject.App")
local Basic = require("WildsMakeoverProject.BasicRulesMenu")
local Controller = require("WildsMakeoverProject.ReplacementController")
local Face = require("WildsMakeoverProject.FaceRules")
local Panel = require("WildsMakeoverProject.ReplacementMenu")
local Picker = require("WildsMakeoverProject.UI.SearchSelect")
local Settings = require("WildsMakeoverProject.Remote.Settings")
local Store = require("WildsMakeoverProject.Config.Store")
local Values = require("WildsMakeoverProject.Config.Values")

local disk = {schema=3, outfit_source="avm", replacement={random_mode="session"}}
local writes = 0
local store = assert(Store.open({
    load=function(path) if path=="WildsMakeoverProject/Settings.json" then return Values.copy(disk) end end,
    save=function(_, value) writes=writes+1; disk=Values.copy(value); return true end,
    list_external_rules=function() return {} end, backup=function() return true end,
}, Settings, nil, function() return "avm" end))
local controller = Controller.new(store, {admission=function() return true end, changed=function() return true, "reload_queued" end})
local runtime = {selection={generation=1}, api={}}
local main = {store=store, replacement=controller, hunters={runtime=runtime}, reader={
    origin=function() return {x=0,y=0,z=0} end, name=function(_,id) return "Name " .. id end,
}}
function main:configure(key,value)
    assert(key=="face_matching")
    return self.replacement:save_rules(self.store.value.replacement,nil,nil,nil,value)
end
local panel = Panel.new()
local outfit = "ch03_035_0012"
local extra = "ch03_054_0012"
local suit = {id=outfit,name="Preset",cells={"Chest","Preset",outfit}}
local other = {id=extra,name="Preset",cells={"Other","Preset",extra}}
panel.outfits.source = {suit,other}
panel.outfit_by_id = {[outfit]=suit,[extra]=other}
function panel:outfit_rows() end
local face_id = "preset:17"
local faces = require("WildsMakeoverProject.FaceSourcePanel").new()
main.face_sources = {catalog=function() return {
    {id=face_id,kind="preset",slot=17,status="ready"},
    {id="saved:2",kind="saved",slot=2,name="Moon",status="ready"},
} end}
local one,two="NPC102_00_001","NPC112_01_111"
local npc_calls,hunter_calls=0,0
local npcs = {{npc_id=one,distance=1}, {npc_id=two,distance=20}}
main.service = {nearby=require("WildsMakeoverProject.Nearby"),policy=require("WildsMakeoverProject.NpcPolicy"),rows={"advanced"}}
function main.reader:nearby(radius)
    assert(radius==20)
    npc_calls=npc_calls+1
    local out={}
    for i,x in ipairs(npcs) do
        out[i]={kind="npc",npc_id=x.npc_id,name=x.name,position={x=x.distance,y=0,z=0},family="human",loaded=true}
    end
    return self:origin(),out
end
local remotes={}
for n=1,12 do
    remotes[n]={hunter_id=("PLY%02d"):format(n),identity=("%032x"):format(100+n),name="Player "..n,distance=n*4}
end
function runtime.api:nearby_hunters(pos)
    hunter_calls=hunter_calls+1
    assert(pos and pos.x==0)
    return remotes
end

-- Exercise the real row actions and persistence. Only the ImGui input events and live world are scripted.
Vector2f={new=function(x,y) return {x=x,y=y} end}
local selected, output, click, typed, col, idx, table_open, input_x, pressed
local function noop() end
local ui = {
    calc_text_size=function(v) return {x=#v*6,y=14} end,
    get_cursor_pos=function() return {x=0,y=0} end,
    set_cursor_pos=function(p) input_x=p.x end,
    text=function(s)
        if table_open then output[idx][col]=s end
    end,
    same_line=noop, set_next_item_width=function(w) output.width=w end,
    input_text=function()
        output.x=input_x
        if typed then return true,typed end
        return false
    end,
    new_line=noop, separator=noop, begin_disabled=noop, end_disabled=noop, is_item_hovered=function() return false end,
    push_style_var=noop, pop_style_var=noop,
    begin_table=function(key)
        table_open = key=="WMPSimpleRoles"
        if table_open then output.columns={} end
        return table_open
    end,
    table_setup_column=function(_,_,width) table.insert(output.columns,width) end,
    table_headers_row=noop,
    table_next_row=function(_,h) idx=idx+1;output[idx]={h=h} end,
    table_set_column_index=function(n) col=n end, end_table=function() table_open=false end,
    button=function(label,size)
        if label:find("##WMPSimpleSwitchRoles",1,true) then output.toggle=size.x;output.label=label end
        if click and label:find("##"..click,1,true) then pressed=true;return true end
        return false
    end,
}
function Picker.draw(_,_,spec)
    assert(not selected[spec.id],"two widgets target the same popup")
    selected[spec.id]=spec
    output[idx][col]=spec.value
end
local function notify(_,ok,reason) assert(ok,reason) end
local function draw(button,query,lang,w,font)
    selected,output,click,typed,idx,pressed = {},{},button,query,0,false
    Basic.draw(ui,panel,main,lang or "zh",Panel.labels[lang or "zh"],w or 900,font or 14,notify,faces)
    assert(#output==10 and idx==10)
    if button then assert(pressed,button) end
    for _,row in ipairs(output) do assert(row.h==output[1].h) end
    return output
end
local function choose(key,values)
    local spec=assert(selected["WMPSimple"..key],key)
    assert(spec.choose({},values))
end

local first=draw()
assert(npc_calls==1 and hunter_calls==0 and first[1][1]==one and first[9][1]==one and first[10][1]==two)
assert(first[9][0]:find("附近",1,true) and not first[9][0]:find("20 m",1,true))
assert(panel.basic.roles.pages==3 and panel.basic.roles.page_size==8)
assert(#panel.roles.selection:ids()==0 and main.service.rows[1]=="advanced")
for _=1,130 do draw() end
assert(npc_calls==1 and writes==0)
draw("WMPPrevSimpleRoles")
local last=draw()
-- 豪鬼和长耳智者在第二页末尾，第三页开头的四位柜员放在一起。
local common=panel.basic.roles.view
assert(common[15].id=="NPC101_50_024" and common[16].id=="NPC202_14_002")
assert(last[1][1]=="NPC112_01_002" and last[2][1]=="NPC112_00_040"
    and last[3][1]=="NPC111_01_003" and last[4][1]=="NPC112_01_040")
assert(panel.basic.roles.page==3 and last[7][1] and not last[8][1] and last[9][1]==one and last[10][1]==two)
assert(npc_calls==2)
draw("WMPNextSimpleRoles");draw()
assert(npc_calls==3 and panel.basic.roles.page==1)
choose("OutfitNear"..one,{outfit})
local assigned=draw()
assert(npc_calls==4 and assigned[1][2]==assigned[9][2] and store.index.npc.assigned[one].direct==outfit)
do
    assert(controller:edit("assign","npc","one",{one},"list",{outfit,extra}))
    assert(controller:edit("exclude","npc","one",{one},"list",{"ch03_999_0012"}))
    draw()
    panel:rule_rows(main,Panel.labels.zh)
    local rule = panel.rules_by_id["local:npc:one:"..one]
    local basic = "Chest · "..outfit.." · Preset\nOther · "..extra.." · Preset"
    local advanced = "Chest · Preset · "..outfit.."\nOther · Preset · "..extra
    assert(assigned[1][2]=="Chest · "..outfit.." · Preset")
    assert(rule.tips[2]==advanced and rule.tips[3]=="ch03_999_0012 · 当前不可用" and not rule.detail)
    assert(selected["WMPSimpleOutfit"..one].tooltip==basic and selected["WMPSimpleOutfitNear"..one].tooltip==basic)
    assert(controller:remove({["exclude:npc:one:list:"..one]=true}))
    assert(controller:edit("assign","npc","one",{one},"list",{outfit}))
    draw()
    assert(not selected["WMPSimpleOutfit"..one].tooltip)
end
choose("FaceNear"..one,{face_id,"saved:2"})
draw()
local face_tip = "捏脸预设 17 · 17\n保存的外观方案 2 · Moon"
assert(selected["WMPSimpleFace"..one].tooltip==face_tip and faces.rules_by_id["npc/"..one].tips[3]==face_tip)
assert(npc_calls==5 and store.value.face_matching.rules[1].target.id==one)
local w=writes
draw("WMPSimpleFollowNear"..one);draw()
assert(npc_calls==6 and writes==w+1 and not store.index.npc.assigned[one] and #store.value.face_matching.rules==0)
npcs={{npc_id=two,distance=20.01},{npc_id=one,distance=20}}
draw("WMPSimpleSkip"..one);local far=draw()
assert(npc_calls==7 and store.index.npc.disabled[one] and far[9][1]==one and not far[10][1])
npcs={}
draw("WMPSimpleFollow"..one);local none=draw()
assert(npc_calls==8 and not none[9][1] and not none[10][1])
npcs={{npc_id=one,distance=20.001},{npc_id="NPC101_00_003",distance=3},{npc_id="NPC101_00_004",distance=2},{npc_id=two,distance=10}}
panel.basic.refresh=true
local near=draw(nil,one)
assert(near[1][1]==one and not near[2][1] and near[9][1]=="NPC101_00_004" and near[10][1]==two)
assert(npc_calls==9)
local toggle="WMPSimpleSwitchRoles"
draw(toggle);local hunters=draw()
assert(npc_calls==9 and hunter_calls==1 and hunters[1][1]=="PLY01" and hunters[10][1]=="PLY10")
assert(hunters.label:find("切换为常见 NPC",1,true) and first.label:find("切换为联机猎人",1,true))
assert(hunters.x==first.x and hunters.width==first.width and hunters.toggle==first.toggle)
assert(panel.kind=="npc" and panel.source=="common" and panel.hunters==nil)
local id,identity=remotes[1].hunter_id,remotes[1].identity
choose("OutfitHunter"..id,{outfit})
draw()
assert(store.index.hunter.assigned[id].direct==outfit and disk.hunters.names[id]=="Player 1")
choose("FaceHunter"..id,{face_id})
draw()
local rule=store.value.face_matching.rules[1]
assert(rule.target.kind=="hunter" and rule.target.id==identity and store.value.hunters.names[identity]=="Player 1")
assert(selected["WMPSimpleFaceHunter"..id].initial()[face_id])
assert(selected["WMPSimpleFaceHunter"..id].value=="捏脸预设 17 · 17" and not selected["WMPSimpleFaceHunter"..id].tooltip)
choose("FaceHunter"..id,{})
draw()
assert(#store.value.face_matching.rules==0 and store.index.hunter.assigned[id])
choose("FaceHunter"..id,{face_id})
draw()
choose("OutfitHunter"..id,{})
draw()
assert(not store.index.hunter.assigned[id] and #store.value.face_matching.rules==1)
draw("WMPSimpleSkipHunter"..id);draw()
assert(store.index.hunter.disabled[id] and not selected["WMPSimpleFaceHunter"..id].enabled)
w=writes
draw("WMPSimpleFollowHunter"..id);draw()
assert(writes==w+1 and not store.index.hunter.disabled[id] and #store.value.face_matching.rules==0)
assert(controller:set_personal_outfit("hunter",identity,outfit))
assert(main:configure("face_matching",assert(Face.edit(store.value.face_matching,"assign",false,{{kind="hunter",id=id}},{face_id}))))
draw()
assert(selected["WMPSimpleOutfitHunter"..id].initial()[outfit] and selected["WMPSimpleFaceHunter"..id].initial()[face_id])
draw("WMPSimpleFollowHunter"..id);draw()
assert(not store.index.hunter.assigned[identity] and #store.value.face_matching.rules==0)
local found=draw(nil,"ply10")
assert(found[1][1]=="PLY10" and not found[2][1] and hunter_calls==1 and npc_calls==9)
draw(toggle)
local again=draw()
assert(again[1][1]==one and not again[2][1] and npc_calls==10 and hunter_calls==1)
draw(toggle);draw()
assert(output[1][1]=="PLY10" and hunter_calls==2)
draw(nil,"")
runtime.event_loading=true
runtime.selection.generation=2
for _=1,18 do assert(not draw()[1][1]) end
assert(hunter_calls==2)
runtime.event_loading=false
remotes={}
for _=1,20 do assert(not draw()[1][1]) end
assert(hunter_calls==3)
local english=draw(nil,nil,"en",450)
draw(toggle,nil,"en",450)
local back=draw(nil,nil,"en",450)
assert(english.x==back.x and english.toggle==back.toggle and english.width==back.width)
assert(main.service.rows[1]=="advanced" and panel.roles.query=="")
print("PASS 8+2 common NPCs, stable ten-row geometry, 20m inclusive, events only, 10 hunters, identity and shared rule actions")

-- Any error while searching or projecting names must discard the previous result without a retry loop.
do
    local saved_writes, saved_settings = writes, store.value
    local good_npc, good_remote = main.reader.nearby, runtime.api.nearby_hunters
    local called, projected = 0, 0
    local function fail() called=called+1;error("scene disposed") end
    local function misses()
        local page=draw()
        assert(page[1][1] and not page[9][1] and not page[10][1])
    end
    draw(nil,"")
    main.reader.nearby=fail
    panel.basic.refresh=true
    for _=1,80 do misses() end
    assert(called==1,"failed NPC discovery polled again")
    main.reader.nearby=good_npc
    panel.basic.refresh=true
    assert(draw()[9][1])
    local old = panel.role_display
    panel.role_display=function() projected=projected+1; error("name unavailable") end
    panel.basic.refresh=true
    misses()
    assert(projected==1)
    panel.role_display=old
    remotes={{hunter_id="OTHER",identity=("d"):rep(32),name="Readable"}}
    draw(toggle)
    assert(output[1][1]=="OTHER")
    runtime.api.nearby_hunters=fail
    panel.basic.refresh=true
    for _=1,80 do assert(not draw()[1][1]) end
    assert(called==2,"failed hunter discovery polled again")
    runtime.api.nearby_hunters=function() return {42} end
    panel.basic.refresh=true
    assert(not draw()[1][1])
    runtime.api.nearby_hunters=good_remote
    panel.basic.refresh=true
    assert(draw()[1][1]=="OTHER")
    draw(toggle)
    assert(output[9][1] and writes==saved_writes and store.value==saved_settings)
    print("PASS failed lookups are local to their slots, clear stale data, do not write or retry, and recover")
end

-- The full, unfiltered common list sets the old width. Nearby labels never resize the columns.
do
    local hovered, tooltip, font = nil, nil, 14
    ui.is_item_hovered=function() return table_open and idx==hovered and col==0 end
    ui.set_tooltip=function(text) tooltip=text end
    ui.calc_text_size=function(text)
        local units=0
        for _,c in utf8.codes(text) do units=units+(c<128 and 1 or 2) end
        return {x=math.floor(units*font/2),y=font}
    end
    local long_name=("很长的猎人昵称"):rep(5).."End"
    remotes={{hunter_id="SHORT123",identity=("d"):rep(32),name=long_name}}
    local function exercise(lang,width,variants)
        runtime.index=variants and {avm_presets={[outfit]={{name="Style"}}}} or nil
        npcs={}
        panel.basic=nil
        local function show(button,query)
            tooltip=nil
            return draw(button,query,lang,width,font)
        end
        local original=show()
        local expected=table.concat(original.columns,",")
        local function same_columns(button,query)
            local page=show(button,query)
            assert(#page.columns==5 and table.concat(page.columns,",")==expected)
            return page
        end
        npcs={{npc_id=two,name=two,distance=1},{npc_id=one,name=long_name,distance=3}}
        same_columns("WMPNextSimpleRoles")
        hovered=10
        local near=same_columns()
        assert(near[9][1]==two and near[10][1]==one)
        assert(near[10][0]:sub(-#"…")=="…" and ui.calc_text_size(near[10][0]).x<=near.columns[1])
        assert(tooltip and tooltip:find(long_name,1,true))
        hovered=nil
        same_columns(nil,"no matches")
        same_columns(nil,"")
        same_columns(toggle)
        hovered=1
        local hunter=same_columns(nil,"end")
        assert(hunter[1][0]:sub(-#"…")=="…" and hunter[1][1]=="SHORT123" and tooltip==long_name)
        hovered=nil
        same_columns(toggle)
    end
    for _,lang in ipairs({"zh","en"}) do
        for _,width in ipairs({420,920}) do
            exercise(lang,width,false)
            exercise(lang,width,true)
        end
    end
    local before=draw(nil,"","en",1200)
    font=22
    local bigger=draw(nil,"","en",1200,font)
    assert(bigger.columns[1]>before.columns[1])
    print("PASS fixed columns for nearby names, filtered tables, both languages, hunters and AVM, full UTF-8 tooltips")
end

-- The live character array is a compact prefix. Slots after _Length can contain old map IDs.
local Reader = require("WildsMakeoverProject.NpcReader")
local function object(fields)
    return {get_field=function(_,key) return fields[key] end,
        call=function(_,key,...) local v=fields[key]
            if type(v)=="function" then return v(...) end
            return v
        end}
end
local r=setmetatable({native_names={},fixed_names={},species={HUMAN=1,RYUJIN=2},skeletons={RYUJIN_NML=3,RYUJIN_SML=4}},Reader)
local slots, source, calls = {}, {3,0,5,2,1,4,6,7,8}, 0
local actors={get_size=function()return 9 end,get_element=function(_,i) return slots[i] end}
local ids=object({Get=function(i) calls=calls+1;return source[i+1] end})
ids.get_size=function()return #source end
local mgr=object({_NpcList=actors,_NpcIDList_CharacterValid=object({_Length=8,_Array=ids})})
local flow, camera = {get_Loading=false},{get_IsEventCamera=false}
r.sdk={get_managed_singleton=function(key)
    if key=="app.GameFlowManager" then return object(flow) end
    if key=="app.CameraManager" then return object(camera) end
    if key=="app.NpcManager" then return mgr end
end}
function r:origin() return {x=1,y=1,z=2} end
local events=0
function r:event_candidates() events=events+1 end
local function actor(i,d,kind)
    local id=("NPC111_00_%03d"):format(i)
    r.native_names[i],r.fixed_names[i+100]=id,id
    local context=object({NpcID_Fixed=i+100,NpcID=i,Species=kind or 1,SkeletonType=4,Gender=1})
    local holder=object({get_Valid=true,get_IsDestroyed=false,get_Npc=context})
    local root=object({get_Valid=true,get_Transform=object({get_Position={x=1,y=d+1,z=2}})})
    slots[i]=object({get_ContextHolder=holder,get_Object=root})
end
actor(0,20); actor(1,20.01); actor(2,1,3);actor(3,4,2);actor(4,0/0); actor(5,0.05)
actor(6,25);actor(7,21);actor(8,0.01)
slots[5].call=function() error("actor left") end
main.reader=r
local a=App.closest_npcs(main,2,20)
assert(#a==2 and a[1].npc_id==r.native_names[3] and a[2].npc_id==r.native_names[0])
assert(a[2].distance==20 and calls==8 and events==0)
flow.get_Loading=true
assert(not App.closest_npcs(main,2,20) and calls==8)
flow.get_Loading=false
camera.get_IsEventCamera=true
assert(#App.closest_npcs(main,2,20)==2 and events==1)
print("PASS valid-prefix NPC search, leaving actors, 3D limit, camera and scene transition")
