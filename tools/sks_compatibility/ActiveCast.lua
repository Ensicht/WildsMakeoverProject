-- Extend the adapter's own short-lived signature reuse only across actors
-- currently in the same SKS parent check. Never cache transforms strongly.
do
 local function preserve(get,plan)
    local k,api=names.wilds_adapter,names.api
    local d=get(k)
    local f=member(d,"signature",{})
    local a=get(api)
    local sweep=a:func("local function parents_changed(")
    local drops=a:func("local function drop_rigs(")
    find(a,"local ok,sig=pcall(Scene.runtime_signature,r.parent)",{},sweep)
    find(a,"C.rigs,C.parts,C.instances,C.pending_zero={},{},{},{}",{},drops)
    find(d,"local SIG_FULL_EVERY=6",{})
    find(d,"if e and e.reuse<SIG_FULL_EVERY and __wmp_sig_equal(e.key,key) then",{},f)
    local full=find(d,[=[
if n>=16 then
    for _,retired in pairs(sig_cache) do
        __wmp_recycle(retired)
        if #__wmp_rows<16 then __wmp_rows[#__wmp_rows+1]=retired end
    end
    sig_cache={}
end
]=],{},f)
    assert(not d.occurrences.__wmp_note_cast and not a.occurrences.__wmp_note_cast)
    local m=d:func("local function __wmp_direct_hit(")
    add(plan,k,d,"before",m.header,[=[
-- The ordinary 16-slot cache remains sufficient for transient objects.
-- A larger live cast used to evict its first members on every walk.
local __wmp_epoch=0
local __wmp_live=setmetatable({}, {__mode="k"})
local __wmp_cached=setmetatable({}, {__mode="v"})
function A.__wmp_note_cast(rigs)
    __wmp_epoch=__wmp_epoch+1
    if not rigs then
        for addr,row in pairs(sig_cache) do
            if row.__wmp_kept then sig_cache[addr]=nil;__wmp_cached[addr]=nil end
        end
        return
    end
    for i=1,#rigs do
        local rig=rigs[i]
        if not rig.primary and type(rig.parent)=="userdata" then
            __wmp_live[rig.parent]=__wmp_epoch
        end
    end
end
]=],{})
    add(plan,k,d,"after",find(d,"local e=addr and sig_cache[addr]",{},m),[=[
    if e and e.__wmp_kept and not rawequal(__wmp_cached[addr],root) then return end
]=],{})
    add(plan,k,d,"after",find(d,"local e=root_addr and sig_cache[root_addr]",{},f),[=[
    if e and e.__wmp_kept and not rawequal(__wmp_cached[root_addr],root) then e=nil end
]=],{})
    add(plan,k,d,"replace",find(d,"for _ in pairs(sig_cache) do n=n+1 end",{},f),[=[
    -- Count only addresses outside this actor pass. Retained slots must not
    -- force a complete walk on every subsequent unregistered rig.
    for id in pairs(sig_cache) do
        local live=__wmp_cached[id]
        if not live or __wmp_live[live]~=__wmp_epoch then n=n+1 end
    end
]=],{})
    add(plan,k,d,"replace",full,[=[
if n>=16 then
    for id,retired in pairs(sig_cache) do
        local live=__wmp_cached[id]
        if live and __wmp_live[live]==__wmp_epoch then
            retired.__wmp_kept=true
        else
            sig_cache[id],__wmp_cached[id]=nil,nil
            retired.__wmp_kept=nil
            __wmp_recycle(retired)
            if #__wmp_rows<16 then __wmp_rows[#__wmp_rows+1]=retired end
        end
    end
end
]=],{})
    add(plan,k,d,"before",find(d,"sig_cache[root_addr]=row",{},f),[=[
    row.__wmp_kept = __wmp_live[root]==__wmp_epoch or nil
    __wmp_cached[root_addr]=type(root)=="userdata" and root or nil
]=],{})
    add(plan,api,a,"before",find(a,"for i,r in ipairs(C.rigs) do",{},sweep),[=[
    local cast=SKS.adapter and SKS.adapter.__wmp_note_cast
    if cast then cast(C.rigs) end
]=],{})
    add(plan,api,a,"before",find(a,"C.rigs,C.parts,C.instances,C.pending_zero={},{},{},{}",{},drops),[=[
    local clear=SKS.adapter and SKS.adapter.__wmp_note_cast
    if clear then clear(nil) end
]=],{})
 end
 M.features[#M.features+1]={id="active_cast_signature",modules={names.api,names.wilds_adapter},
     after_patches=true,requires={"direct_children"},patch=preserve}
end
