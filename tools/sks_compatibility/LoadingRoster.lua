-- A menu scan while the initial world is still being loaded immediately loses its rig set.
-- Keep the author's retry for the first visible frame and never replace the proper gameplay rescan.
do
    local function initialize(get,plan)
        local k=names.api
        local d=get(k)
        local f=d:func("local function tick(")
        find(d,"local menu=(not stable) and kind=='setup'",{},f)
        find(d,[=[
if menu~=C.menu then
    C.menu=menu
    Trail.event(menu and 'menu mode on' or 'menu mode off')
    drop_rigs(menu and 'menu mode' or 'player set up',nil)
    C.scan_at={}
    request_rescan(Guard.SETTLE_FRAMES)
end
]=],{},f)
        local part=find(d,[=[
elseif ActorInstances.scanned_frame==f then
    C.scan_at[#C.scan_at+1]=f+1
else C.scan_after_frame=nil; do_scan() end
]=],{},f)
        assert(not d.occurrences.__wmp_wait_initial_cast)
        add(plan,k,d,"before",f.header,[=[
local function __wmp_wait_initial_cast()
    local api=rawget(_G,"__WMP_SksCompatibility_v1")
    local read=type(api)=="table" and rawget(api,"loading_first_roster")
    if type(read)~="function" then return false end
    local ok,waiting=pcall(read)
    return ok and waiting==true
end
]=],{})
        add(plan,k,d,"replace",part,[=[
elseif ActorInstances.scanned_frame==f or
    (C.menu and not ev and not C.preview_open and not C.preview_profile and not C.edit_mode
     and not C.cs_scene_search and not CS.active and #C.rigs==0 and __wmp_wait_initial_cast()) then
    C.scan_at[#C.scan_at+1]=f+1
else C.scan_after_frame=nil; do_scan() end
]=],{})
    end
    M.features[#M.features+1]={id="initial_roster",modules={names.api},patch=initialize,after_patches=true}
end
