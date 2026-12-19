table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)

local Catalog = require("WildsMakeoverProject.Remote.Catalog")
local Controller = require("WildsMakeoverProject.ReplacementController")
local Settings = require("WildsMakeoverProject.Remote.Settings")
local Store = require("WildsMakeoverProject.Config.Store")
local Values = require("WildsMakeoverProject.Config.Values")

local alma, nata = "NPC102_00_001", "NPC101_00_004"
local outfit, other = "ch03_035_0012", "ch03_057_0012"
local function chest(materials) return {["1"]={materials=materials}} end
local config = {
    default_preset="Base", presets={Base=chest({white=false, black=true, button=false}), Alternative=chest({pin=false})},
    preset_order={"Base", "Alternative"}, group_order={"Color", "Accessory", "Overlap"},
    groups={
        Color={is_global=true, default_preset="Black", preset_order={"White", "Black"},
            presets={Black=chest({black=true,white=false,button=true}), White=chest({black=false,white=true,button=true})}},
        Accessory={default_preset="Show", mask={["1"]={hat=true,button=true}},
            presets={Show=chest({hat=true,button=false}), Hide=chest({hat=false,button=false})}},
        Overlap={is_global=true, default_preset="Show", presets={Show=chest({white=true}),Hide=chest({white=false})}},
    },
}
local paths = {"ArmorVariantManager/" .. outfit .. ".json", "ArmorVariantManager/" .. other .. ".json"}
local index = assert(Catalog.read_index(paths, function() return config end, nil, true))
assert(index.avm_presets, "AVM catalog drops the group and preset names")
local groups = index.avm_presets[outfit]
assert(groups[1].name == "" and groups[1].presets[1] == "Base")
assert(groups[2].name == "Color" and groups[2].presets[1] == "White")

local Avm = require("WildsMakeoverProject.AvmPresets")
local function materials(choices)
    local composed = Avm.compose(config, choices)
    return composed["1"].materials
end
local base, selected = materials(), materials({Color="White",Accessory="Hide"})
assert(base.white == false and base.black == true and base.hat == true)
assert(selected.white == true and selected.black == false and selected.hat == false and selected.button == false)
assert(materials({Color="White",Overlap="Hide"}).white == false)
assert(materials({Color="Removed"}).black == true)

local disk = {schema=3, outfit_source="avm", replacement={random_mode="session"}}
local fail = false
local io = {load=function(path) if path == "WildsMakeoverProject/Settings.json" then return Values.copy(disk) end end,
    save=function(_, value) if fail then return false end; disk=Values.copy(value); return true end,
    list_external_rules=function() return {} end, backup=function() return true end}
local store = assert(Store.open(io, Settings, nil, function() return "avm" end))
local changes = require("WildsMakeoverProject.NpcReloadChanges")
local last
local controller = Controller.new(store, {avm_presets=function(body) return index.avm_presets[body] end,
    changed=function(before, old, current, new) last=changes.compare(before,old,current,new); return true,"reload_queued" end})
assert(controller:set_avm_preset(alma,outfit,"Color","White"))
assert(last.variants[alma][outfit] and not last.outfits and not last.faces)
local variant_outfits = require("WildsMakeoverProject.Main").variant_outfits
local running = {store=store}
assert(store.value.npc.enabled == nil)
assert(variant_outfits(running,alma)[outfit].Color == "White",
    "schema 3 removed the NPC enabled setting; saved variants still need to observe natural inputs")
assert(variant_outfits(running)[alma][outfit].Color == "White" and variant_outfits(running,nata) == nil)
local paused = Values.copy(store.value)
paused.general.enabled = false
assert(variant_outfits({store={value=paused}},alma) == nil)
assert(controller:set_avm_preset(nata,outfit,"Accessory","Hide"))
assert(controller:set_avm_preset(alma,other,"Color","Black"))
assert(not controller:set_avm_preset(alma,outfit,"Color","Removed"))
fail = true
assert(not controller:set_avm_preset(alma,outfit,"Color",nil))
assert(store.value.replacement.avm_presets[alma][outfit].Color == "White")
fail = false
assert(store:switch_outfit_source("saved"))
assert(not controller:set_avm_preset(alma,outfit,"Color","Black"))
assert(variant_outfits(running) == nil)
assert(not store.value.replacement.avm_presets and disk.replacement.avm_presets[alma][outfit].Color == "White")
store = assert(Store.open(io, Settings, nil, function() return "avm" end))
assert(store:switch_outfit_source("avm"))
controller.store = store
assert(controller:set_avm_preset(alma,outfit,"Color",nil))
local saved = store.value.replacement.avm_presets
assert(not saved[alma][outfit] and saved[alma][other].Color == "Black" and saved[nata][outfit].Accessory == "Hide")
print("PASS AVM catalog order, global composition and independent NPC/outfit settings")

do
    local picker = require("WildsMakeoverProject.UI.SearchSelect")
    picker.draw = function(_, _, spec)
        assert(spec.rows[1].id==alma and spec.rows[2].id==nata)
        spec.choose({[alma]=true},{alma})
    end
    local menu = require("WildsMakeoverProject.AvmPresetMenu")
    local main = {store=store,replacement=controller,reader={ordered_ids={alma,nata},name=function(_,id) return id end},
        hunters={runtime={index=index}}}
    local panel = {common_roles=function() return {} end,outfit_rows=function() end,
        outfits={source={{id=outfit,name="035"},{id=other,name="057"}}}}
    local opened, picked = 0, false
    local caption, x, preset_column = nil, 12, nil
    Vector2f = {new=function(x,y) return {x=x,y=y} end}
    local imgui = {tree_node=function() opened=opened+1; return true end,tree_pop=function() end,
        text=function(value) caption=value end,calc_text_size=function(value) return {x=#value*7,y=14} end,
        same_line=function() x=12+#caption*7+8 end,
        get_cursor_pos=function() return {x=x,y=0} end,set_cursor_pos=function(cursor) x=cursor.x end,
        set_next_item_width=function() end,combo=function(label,active,titles)
            if label:find("##WMPAvmGroup",1,true) then
                assert(label:match("^##WMPAvmGroup") and caption,"the group label must appear before its preset control")
                preset_column=preset_column or x
                assert(x==preset_column,"preset controls must align in one column")
            end
            if label=="##WMPAvmGroup2" then
                assert(caption=="Color")
                assert(active==1 and titles[2]=="White")
                picked=true
                return true,2
            end
            return false
        end}
    local labels = {name="Name",id="ID"}
    menu.draw(imgui,panel,main,"en",labels,420,function(message,ok,reason)
        assert(message=="avm_presets_saved" and ok,reason)
    end)
    assert(picked and store.value.replacement.avm_presets[alma][outfit].Color=="White")
    assert(store:switch_outfit_source("saved"))
    menu.draw(imgui,panel,main,"en",labels,420,function() error("saved-outfit source drew an AVM change") end)
    assert(opened==1,"AVM editor was available for the saved-outfit source")
end
print("PASS NPC variant controls use AVM order and save only under the AVM outfit source")

do
    local Basic = require("WildsMakeoverProject.BasicRulesMenu")
    local picker = require("WildsMakeoverProject.UI.SearchSelect")
    picker.draw = function() end
    Vector2f = {new=function(x,y) return {x=x,y=y} end}
    assert(store:switch_outfit_source("avm"))
    local unmatched, no_file = "NPC102_00_010", "NPC101_00_002"
    local unconfigured_body = "ch03_034_0012"
    assert(controller:set_personal_outfit("npc",alma,{outfit,other}))
    assert(controller:set_personal_outfit("npc",no_file,unconfigured_body))
    local outfits = {{id=outfit,name="035"},{id=other,name="057"}}
    local roles = {{id=alma,name="阿尔玛"},{id=nata,name="纳塔"},{id=unmatched,name="杰玛"},{id=no_file,name="艾瑞克"}}
    local main = {store=store,replacement=controller,
        hunters={runtime={index=index,now=function() return 0 end}},driver={generation=1,native={
            variant_target=function(_,id,eligible)
                if id==alma and eligible[other] then return true,{outfit=other} end
                if id=="NPC101_00_003" and eligible[outfit] then return true,{outfit=outfit} end
                return false
            end,
        }}}
    local panel = {common_roles=function() return roles end,outfit_rows=function() end,outfits={source=outfits},
        outfit_by_id={[outfit]=outfits[1],[other]=outfits[2]}}
    local clicked, shown, in_table, in_popup, opened = alma, {}, false, false, false
    local column, same_line, width, count = nil, false, 860, 0
    local go_to_last_page, page_label = false, nil
    local style = {[11]={y=3},[14]={y=4},[17]={y=2},[18]=14}
    local style_stack = {}
    local row_minimum, button_lines, used_height, table_height, wheel_height
    local wheel_scroll, scroll, rendered_roles = false, 0, 0
    local function finish_row()
        if not row_minimum then return end
        local line_height = 14 + 2 * style[11].y
        local content = button_lines > 0 and
            button_lines * line_height + (button_lines - 1) * style[14].y + 2 * style[17].y or 0
        assert(row_minimum >= content, "real NPC controls exceed the filler row height")
        used_height = used_height + row_minimum
    end
    local imgui = {
        text=function(value)
            if value:match("^Page ") then page_label=value end
            if in_table and value:match("^NPC%d+_%d+_%d+$") then rendered_roles=rendered_roles+1 end
        end,
        same_line=function() same_line=true end, set_next_item_width=function() end,
        new_line=function() end, separator=function() end, begin_disabled=function() end,end_disabled=function() end,
        input_text=function() return false end, get_cursor_pos=function() return {x=0,y=0} end,
        set_cursor_pos=function() end,
        calc_text_size=function(value) return {x=#value*7,y=14} end,
        push_style_var=function(key,value)
            style_stack[#style_stack+1]={key,style[key]}
            style[key]=value
        end,
        pop_style_var=function(count)
            for _=1,count do
                local entry=table.remove(style_stack)
                style[entry[1]]=entry[2]
            end
        end,
        table_setup_column=function() end,
        table_headers_row=function() used_height=14+2*style[17].y end,
        table_next_row=function(_,minimum)
            finish_row()
            count,row_minimum,button_lines=count+1,minimum,0
        end,
        table_set_column_index=function(index) column=index; same_line=false end,is_item_hovered=function() return false end,
        begin_table=function(key,_,_,size)
            in_table = key=="WMPSimpleRoles"
            if in_table then row_minimum,table_height=nil,size.y end
            return in_table
        end,
        end_table=function()
            finish_row()
            if table_height > 0 then
                assert(table_height==used_height+style[18],"horizontal scrollbar consumed the bottom row")
            end
            in_table=false
        end,
        ImGuiKey={Key_MouseWheelY=1},
        begin_child_window=function(_,size) wheel_height=size.y;return true end,
        end_child_window=function() end, spacing=function() end,
        get_scroll_y=function() return scroll end,set_scroll_y=function() end,
        get_window_pos=function() return {x=0,y=0} end,get_mouse=function() return {x=10,y=50} end,
        is_key_down=function() return wheel_scroll end,
        button=function(label)
            if label==">##WMPNextSimpleRoles" and go_to_last_page then
                go_to_last_page=false
                return true
            end
            if in_table and column==4 and not same_line then button_lines=button_lines+1 end
            local id=label:match("^配置差分##WMPSimpleAvm(.+)$")
            if id then
                assert(in_table and column==4,"the variant button escaped the row's Actions column")
                assert(same_line==(width==860),"the variant action should wrap in the narrow layout")
                shown[id]=true
                return id==clicked
            end
            same_line=false
            return false
        end,
        open_popup=function() assert(not in_table);opened=true end,
        begin_popup=function() in_popup=opened;return opened end,
        end_popup=function() in_popup=false end,
        close_current_popup=function() opened=false end,
        combo=function(label,active,titles)
            assert(in_popup)
            if label=="套装##WMPAvmOutfit" then
                assert(clicked==alma and titles[active]:find(other,1,true),"the current AVM outfit was not preselected")
            elseif label=="##WMPAvmGroup2" then return true,2 end
            return false
        end,
    }
    local menu = {page="Page",name="角色",id="编号",search="搜索",empty="No matches"}
    local function draw()
        count,rendered_roles,wheel_height=0,0,nil
        Basic.draw(imgui,panel,main,"zh",menu,width,14,function(_,ok,reason) assert(ok,reason) end)
        assert(count==10,"the common NPC table must reserve ten rows")
        assert(#style_stack==0,"table styling leaked to the pager or the popup")
        if wheel_height then
            assert(wheel_height==(table_height > 0 and table_height or used_height)+style[14].y,
                "the pager must follow the full ten rows")
        end
        return used_height,table_height,wheel_height
    end
    draw()
    assert(shown[alma] and shown[nata],"visible NPC rows with assigned or worn variants must have a Configure variants action")
    assert(not shown[unmatched] and not shown[no_file],"a row without an eligible AVM file exposed a variant button")
    assert(store.value.replacement.avm_presets[alma][other].Color=="White","the popup did not save the clicked NPC and outfit")
    clicked,width=nata,480
    draw()
    assert(store.value.replacement.avm_presets[nata][outfit].Color=="White","the popup did not switch to the clicked row")
    assert(store:switch_outfit_source("saved"))
    clicked,shown=nil,{}
    draw()
    assert(not next(shown) and not opened,"the row action or its popup remained active for saved outfits")

    local paged = {roles[1],roles[2]}
    for i=3,11 do paged[i]={id=("NPC101_90_%03d"):format(i),name=("NPC %02d"):format(i)} end
    roles=paged

    local function compare_pages(layout_width, with_avm)
        assert(store:switch_outfit_source(with_avm and "avm" or "saved"))
        width,go_to_last_page,shown=layout_width,true,{}
        panel.basic.roles:set_page(1)
        local full,full_table,full_wheel=draw()
        assert(rendered_roles==8 and (shown[alma]==true)==with_avm,
            "the full page did not show the expected NPCs and AVM actions")
        shown={}
        local last,last_table,last_wheel=draw()
        assert(page_label=="Page 2/2" and rendered_roles==3 and not next(shown),
            "the last page must reserve the two nearby slots after the three remaining common NPCs")
        assert(full==last and full_table==last_table and full_wheel==last_wheel,
            "full and partial pages must use the same row, scrollbar and wheel heights")
        return full
    end
    local narrow=compare_pages(480,true)
    local wide=compare_pages(860,true)
    assert(narrow>wide,"wide AVM actions should remain inline")
    assert(compare_pages(480,false)==wide,"saved outfits should remain single-line in a narrow table")
    wheel_scroll,scroll=true,1
    draw()
    assert(page_label=="Page 1/2","scrolling forward from the last page must wrap to page one")
    scroll=0
    draw()
    assert(page_label=="Page 2/2","scrolling backward from page one must wrap to the last page")

    panel.basic.roles:search("no results")
    local empty_height=draw()
    assert(rendered_roles==0 and empty_height==wide,"empty search must still reserve ten rows")
end
print("PASS common NPC variant actions follow each row's available outfits and open the right preset editor")
