local function read(p)
 local f=assert(io.open(p,"rb"));local s=f:read("a");f:close();return s:gsub("\r\n","\n")
end
-- Drive the actual scheduler with a mock WMP provider. A host without the provider follows SKS.
local raw=read(arg[1])
-- Extract only this function. Other independently matched tick helpers can follow it.
local get=assert(raw:match("(local function __wmp_wait_initial_cast%(%).-\nend)\n"))
local gate=assert(raw:match("(local due = false%s+for i = #C%.scan_at.-)if C%.probe_pending"))
local flip=assert(raw:match("(if menu ~= C%.menu then.-end)%s+local ev = C%.menu_event"))
local function fresh()
 local r={loading=true,state="app.IngameSetupState",installed=true,M={},probe=0,scans=0,logs={},C={menu=true,scan_at={50},rigs={},next_periodic=500},CS={},Trail={event=function()end},Guard={SETTLE_FRAMES=2},ActorInstances={},SKS={adapter={}},f=50}
 r._G=r;setmetatable(r,{__index=_G})
 r.M.scene_lifetime=function() if r.installed then return true end end
 r.eff=function(k) return 0 end
 r.log={info=function(x)table.insert(r.logs,x)end}
 r.sdk={find_type_definition=function()return {get_field=function()return{get_data=function()
 return {get_type_definition=function()return{get_full_name=function()return r.state end}end}
 end}end,get_method=function()return{call=function()r.probe=r.probe+1;return r.loading end}end}end,get_managed_singleton=function()return {} end}
 r.__WMP_SksCompatibility_v1=r.M
 r.drop_rigs=function()r.dropped=true end
 r.request_rescan=function(dt) r.C.scan_at[#r.C.scan_at+1]=r.f+dt end
 r.do_scan=function()r.scans=r.scans+1 end
 r.M.loading_first_roster=function()
    if not r.installed then return false end
    local td=r.sdk.find_type_definition("app.GameFlowManager")
    if not td then return false end
    local flow=r.sdk.get_managed_singleton("app.GameFlowManager")
    return flow and r.state=="app.IngameSetupState" and td:get_method("get_Loading"):call(flow)==true
 end
 r.step=assert(load(get.."\nreturn function(menu,ev)\n"..flip.."\n"..gate.."\nend","=tick","t",r))()
 return r
end
local c=fresh()
for f=50,549 do c.f=f;c.step(true);assert(c.scans==0 and #c.C.scan_at==1 and c.C.scan_at[1]==f+1)end
c.f=550;c.step(false);assert(c.dropped and c.scans==0)
for f=551,564 do c.f=f;c.step(false) end
assert(c.scans==1 and c.probe==500 and #c.C.scan_at==0)
local function due(r)r.C.scan_at={r.f}end
for _,opt in ipairs({"state","missing","api","sdk","title","not_loading","closed","actor","preview_open","preview_profile","edit_mode","cs_scene_search","active","ev","prior","no_api","error","inactive","warm"}) do
 local q=fresh()
 if opt=="state"then q.state="app.IngameState"
 elseif opt=="title"then q.state="app.TitleState"
 elseif opt=="missing"then q.__WMP_SksCompatibility_v1=nil
 elseif opt=="api"then q.M.loading_first_roster=nil
 elseif opt=="no_api"then q.sdk.find_type_definition=function()end
 elseif opt=="error"then q.M.loading_first_roster=function()error("not ready")end
 elseif opt=="sdk"then q.sdk.get_managed_singleton=function()return nil end
 elseif opt=="not_loading"then q.loading=false
 elseif opt=="closed"then q.installed=false
 elseif opt=="actor"then q.C.rigs={true}
 elseif opt=="active"then q.CS.active=true
 elseif opt=="inactive"then q.loading="true"
 elseif opt=="warm"then q.C.menu=false
 elseif opt=="ev"then -- entering menu
 elseif opt=="prior"then q.ActorInstances.scanned_frame=q.f
 else q.C[opt]=true end
 q.step(q.C.menu,opt=="ev")
 if opt=="prior" then assert(q.scans==0 and q.C.scan_at[1]==51 and q.probe==0)
 else assert(q.scans==1,opt) end
end
local q=fresh();q.step(true)
q.loading=false
for f=51,60 do q.f=f;q.step(true) end
assert(q.scans==1 and q.probe==2)
q.C.menu=false
for f=61,10061 do q.f=f;due(q);q.step(false)end
assert(q.scans==10002 and q.probe==2)
print("PASS 500 loading frames; 19 fallbacks; normal gameplay x10001; no queries outside setup")
