local Selected = assert(loadfile("src/runtime/UbsSelectedOutfit.lua"))()
local serial = 100
local function object()
    serial = serial + 1
    local value = {id=serial,children={}}
    function value:get_address() return self.id end
    return value
end
local function fixture(ignored, replaced)
    local root, face, hair, other = object(),object(),object(),object()
    root.children={face}; face.children={hair}
    local writes={}
    local function mesh(go, enabled)
        local value=object(); value.materials=enabled
        function value:call(method,index,on)
            if method=="get_Valid" then return true end
            if method=="get_MaterialNum" then return #self.materials end
            if method=="getMaterialsEnable" then return self.materials[index+1] end
            assert(method=="setMaterialsEnable")
            writes[#writes+1]={self,index,on}
            if not ignored then self.materials[index+1]=on end
        end
        go.mesh=value
        return value
    end
    local fm,hm,om=mesh(face,{true,false,true}),mesh(hair,{true}),mesh(other,{false})
    local function attach(go,parent,next_go)
        local tr=object()
        function tr:call(method)
            if method=="get_GameObject" then return go end
            if method=="get_Child" then return go.children[1] and go.children[1].transform end
            if method=="get_Next" then return next_go and next_go.transform end
            error(method)
        end
        go.transform=tr
        function go:call(method,kind)
            if method=="get_Valid" then return true end
            if method=="get_Transform" then return tr end
            assert(method=="getComponent(System.Type)" and kind=="via.render.Mesh")
            return self.mesh
        end
        for i,child in ipairs(go.children) do attach(child,go,go.children[i+1]) end
    end
    attach(root)
    local actor={go=root,nid=1,ngen=1,name="NPC101_00_004",hidden={},hide_spec={face=true,hair=true},
        tasks={true},face_addr=1,cook={true},own_skel="Art/Native.fbxskel"}
    -- The old watchdog runs after the native head is replaced, before WMP's
    -- original-skeleton completion. It records only materials it actually hid.
    local function hide(m,i)
        actor.hidden[m.id..":"..i]={m,i}; m.materials[i+1]=false
    end
    local function late_hide()
        hide(fm,0);hide(fm,2);hide(hm,0)
        actor.hidden[om.id..":0"]={om,0} -- A retired object's journal must not be written.
    end
    actor.root={call=function(_,method,hash)
        assert(method=="getPartsObject" and hash==935285574); return face
    end}
    actor.face_addr=replaced and -1 or face.id
    local observer
    local native
    native={config_names=function() end,part_bones=function() end,scan=function()
        observer.scan({[root.id]={id=1,generation=1}},native)
    end}
    local scope=setmetatable({native=native,late_hide=late_hide,replaced=replaced},{__index=_G})
    local tick=assert(load([[
        local function set_feet(a) a.feet=nil end
        local function clear_bind(a) a.bind=nil end
        local function update_actor(a) set_feet(a);clear_bind(a) end
        local function enforce_hide(a) late_hide(); return 3 end
        return function(a)
            native.scan();update_actor(a)
            -- 由宿主先确认脸对象归属。WMP 不再接管 enforce_hide。
            if replaced then a.hidden={};a.hide_spec=nil;a.applied=nil;a.dirty=true
            else enforce_hide(a) end
        end
    ]],"@UnifiedBonesystem.lua","t",scope))()
    observer=Selected.new({debug=debug,sdk={typeof=function(name) return name end}},function() end)
    tick(actor)
    return {observer=observer,actor=actor,root=root,face=fm,hair=hm,other=om,writes=writes,tick=tick}
end

local f=fixture()
assert(f.observer.restored(f.root,{path="Art/Native.fbxskel"}))
assert(f.face.materials[1] and f.face.materials[3] and f.hair.materials[1],
    "original head stayed hidden after its UBS journal was discarded")
assert(not f.face.materials[2],"a material UBS never hid was enabled")
assert(not f.other.materials[1] and #f.writes==3,"retired mesh was touched")
assert(not f.actor.hide_spec and not f.actor.tasks and not f.actor.face_addr and not f.actor.cook)
assert(not next(f.actor.hidden))
local count=#f.writes
assert(f.observer.restored(f.root,{path="Art/Native.fbxskel"}) and #f.writes==count)

local failed=fixture(true)
local ok=pcall(failed.observer.restored,failed.root,{path="Art/Native.fbxskel"})
assert(not ok,"ignored visibility write was reported as restored")
assert(next(failed.actor.hidden),"failed restoration lost its journal")
local replaced=fixture(false,true)
assert(replaced.face.materials[1] and replaced.face.materials[3] and replaced.hair.materials[1],
    "old watchdog hid the new head before discarding its journal")
local function watchdog(f)
    for i=1,255 do
        local name,value=debug.getupvalue(f.tick,i)
        if name=="enforce_hide" then return value end
        if not name then break end
    end
end
local wrapped=assert(watchdog(replaced))
replaced.actor.name="Player"
assert(wrapped(replaced.actor)==3,"unmanaged player hiding changed")
replaced.observer.close()
assert(watchdog(replaced)==wrapped,"WMP must not redirect the host visibility watchdog")
do
    local root, other_root, old, current = object(),object(),object(),object()
    local loaded=current
    function current:call(method) assert(method=="get_Name"); return "ch03_035_0012" end
    function old:call(method) assert(method=="get_Name"); return "ch03_057_0012" end
    local region={call=function(_,method,hash)
        assert(method=="getPartsObject" and hash==3471977595)
        return loaded
    end}
    local npc={go=root,root=region,nid=1,ngen=1,applied="old-config",worn="old",
        outfit="old",cs=object(),bind={},tasks={},doStart_pending=true,feet_j={},feet_vec={},dirty=false}
    local other={go=other_root,root=region,nid=2,ngen=1,applied="keep",worn="keep",outfit="keep"}
    local rows={[root.id]={id=1,generation=1},[other_root.id]={id=2,generation=1}}
    local native={config_names=function() end,part_bones=function() end}
    local observer=Selected.new({debug=debug},function() end)
    native.scan=function() observer.scan(rows,native) end
    local author=assert(load([[
        local function set_feet(a, value) a.feet=value end
        local function clear_bind(a) a.bind=nil end
        local function worn_key(a) return a.outfit end
        local function update_actor(a)
            if a.applied and a.worn then return end
            clear_bind(a); set_feet(a,nil)
            a.worn=worn_key(a); a.applied="config:" .. a.worn; a.dirty=false
            a.src={kind="cbs",skel="BoneSystem/" .. a.worn .. ".fbxskel"}
        end
        return function(a) native.scan(); update_actor(a) end
    ]],"@UnifiedBonesystem.lua","t",setmetatable({native=native},{__index=_G})))()
    author(npc); author(other)
    assert(observer.refresh(root,current)=="unchanged" and npc.applied=="old-config")
    npc.outfit="new"
    author(npc)
    assert(npc.applied=="old-config","author fixture was not settled")
    assert(observer.refresh(root,old)=="pending" and npc.applied=="old-config",
        "stale source component reset the author")
    assert(observer.refresh(root,current)=="queued")
    assert(npc.dirty and not npc.applied and not npc.bind and not npc.tasks
        and not npc.doStart_pending and not npc.feet_j and not npc.feet_vec)
    assert(other.applied=="keep","refresh affected another actor")
    assert(not observer.refresh_ready(root,current))
    author(npc)
    assert(observer.refresh_ready(root,current) and not observer.refresh_ready(root,old))
    assert(npc.applied=="config:new" and observer.refresh(root,current)=="unchanged")
    assert(observer.native_outfit_source(root,current,npc.cs)=="BoneSystem/new.fbxskel")
    assert(not observer.native_outfit_source(root,old,npc.cs),"stale chest was treated as author's live source")
    assert(not observer.native_outfit_source(root,current,object()),"unrelated skeleton was accepted")
    npc.outfit="another"
    assert(not observer.native_outfit_source(root,current,npc.cs),"stale author's configuration was accepted")
    npc.outfit="new"

    local correct_input, checks=true,0
    local function is_original()
        checks=checks+1
        return correct_input
    end
    local function defer_rebuild()
        npc.applied,npc.dirty=nil,true
        author(npc)
    end
    assert(observer.restored(root,{path="Art/Native.fbxskel"},nil,is_original))
    author(npc)
    assert(checks==0,"settled native actor checked the game input on an ordinary author update")
    defer_rebuild()
    assert(checks==1 and npc.applied=="wmp-native","author selected the retired outfit from the old chest")
    correct_input=false
    defer_rebuild()
    assert(npc.applied=="config:new","guard outlived its verified original controller input")

    correct_input=true
    assert(observer.restored(root,{path="Art/Native.fbxskel"},nil,is_original))
    loaded=old; npc.outfit="another"
    defer_rebuild()
    assert(npc.applied=="config:another","guard suppressed a different genuine outfit")
    assert(other.applied=="keep")

    loaded=current; npc.outfit="new"
    assert(observer.restored(root,{path="Art/Native.fbxskel"},nil,is_original))
    assert(observer.refresh(root,current)=="queued","explicit re-enable of the same outfit was suppressed")
    author(npc)
    assert(npc.applied=="config:new")
end

print("PASS UBS late hide inverse, verified actor refresh, and retired outfit restore protection")
