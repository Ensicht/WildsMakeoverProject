table.insert(package.searchers,1,function(name)
    local path=name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/"..path:gsub("%.","/")..".lua")) end
end)
local view=require("WildsMakeoverProject.Compatibility.StatusView")
local guard=require("WildsMakeoverProject.Compatibility.LifetimeGuard")
local bone=require("WildsMakeoverProject.Compatibility.BoneSystem")
local menu=require("WildsMakeoverProject.Menu")
local function validate(key, r, status, active)
    assert(r.status==status and r.active==active,r.status)
    assert(not view.can_toggle(r))
    for _,lang in ipairs({"zh","en"}) do
        local heading=view.summary(r,lang)
        local all=view.details(key,r,lang)
        assert(all:find(heading,1,true))
        for _,bad in ipairs({"独立模块接管","未提供","Not reported","Unrecognized state","未识别状态"}) do
            assert(not all:find(bad,1,true),all)
        end
    end
end
local guard_record
for _,case in ipairs({
    {false,false,false,0,0,"not_loaded",false},
    {true,false,nil,nil,nil,"loaded_unverified",false},
    {true,true,false,1,2,"lifecycle_unavailable",false},
    {true,true,true,0,0,"waiting_for_factory",false},
    {true,true,true,2,0,"installing",false},
    {true,true,true,3,0,"guard_failed",false},
    {true,true,true,1,nil,"guard_file",true},
    {true,true,true,1,1,"guard_retry_pending",true},
    {true,true,true,1,2,"guard_file_and_retry",true},
}) do
    local reads=0
    local g=guard.new({WMPStaticSession={lifetimeguard_status=function()
        reads=reads+1
        return {loaded=case[1],available=case[2],lifecycle_available=case[3],file_state=case[4],retry_state=case[5],
            completed_requests=0, loading=false}
    end}})
    g:configure({enabled=false})
    local r=g:snapshot()
    assert(r.runtime_source=="bundled")
    validate("lifetimeguard",r,case[6],case[7])
    for _=1,20 do g:snapshot() end
    assert(reads==1)
    g:snapshot(true)
    assert(reads==2)
    guard_record=r
end
local env={loadfile=function(path)
    if path=="reframework/autorun/BoneSystemLookupFix.lua" then return function() end end
end}
local query=bone.private_callback(env,{})
local function inspect(status,active)
    local _,_,data=query({operation="snapshot"})
    local b=data.bonesystem
    validate("bonesystem",b,status,active)
    assert(b.runtime_source=="bundled")
    return b
end
inspect("lookup_unverified",false)
env.__BoneSystemLookupFix={snapshot=function() error("unavailable") end}
inspect("lookup_unverified",false)
env.__BoneSystemLookupFix.snapshot=function() return {installed=false} end
inspect("lookup_inactive",false)
env.__BoneSystemLookupFix.snapshot=function() return {installed=true,skipped_calls=0} end
local lookup=inspect("lookup_working",true)
local values={lifetimeguard=guard_record,bonesystem=lookup,sks={runtime_source="bundled",control="switch",status="working"}}
local noop=function()end
local settings={skeleton={},compatibility={},general={enabled=true},npc={}}
local count,refresh,clicks=0,false,0
local main={store={value=settings},skeleton={ready=true,provider="bonesystem"},compatibility={snapshot=function()
    count=count+1;return values
end},configure=function(_,kind,change)
    assert(kind=="compatibility" and change.sks_optimization_enabled==false);clicks=clicks+1;return true
end}
local labels=setmetatable({},{__index=function(_,key)return key end})
local table_rows,controls={},{}
local menu_instance=menu.new({})
menu_instance.uninstall,menu_instance.report_button=noop,noop
local ui={tree_node=function()return true end,tree_pop=noop,separator=noop,
    text=function(s)table_rows[#table_rows+1]=s end,button=function()return refresh end,
    checkbox=function(k,v)
        if k:find("WMPCompatibility_",1,true) then
            controls[k]=true;assert(k:find("sks_optimization_enabled",1,true))
            if refresh then return true,false end
        end
        return false,v
    end,begin_table=function()return true end,table_setup_column=noop,table_headers_row=noop,
    table_next_row=noop,table_set_column_index=noop,is_item_hovered=function()return false end,end_table=noop}
for _=1,20 do menu_instance:diagnostics(ui,main,labels,"zh") end
assert(count==1 and next(controls) and clicks==0)
refresh=true
menu_instance:diagnostics(ui,main,labels,"en")
assert(count==2 and clicks==1)
assert(table.concat(table_rows," "):find("read_only",1,true))
print("PASS bundled provider states, conditional diagnostics, read-only controls and refresh caching")

-- 前一次成功不等于这次仍在运行。保留原始报错，清除过期的运行状态。
do
    local returns="ok"
    local observer=bone.new({}, {skeleton={request=function()
        if returns=="missing" then return nil,"bonesystem_bridge_unavailable" end
        if returns=="error" then error("internal file path") end
        return {ok=true,compatibility={bonesystem={status="lookup_working",active=true,
            message="lookup_working",control="read_only",runtime_source="bundled"}}}
    end}})
    assert(observer:snapshot(true).active)
    for _,s in ipairs({"missing","error"}) do
        returns=s
        local record=observer:snapshot(true)
        assert(record.status=="lookup_unverified" and not record.active and not view.can_toggle(record))
        assert(record.activity_unknown and record.runtime_source=="bundled")
        local expected = s=="error" and "internal file" or "bonesystem_bridge_unavailable"
        assert(view.details("bonesystem",record,"zh"):find(expected,1,true))
    end
    returns="ok"
    assert(observer:snapshot(true).active)
end
