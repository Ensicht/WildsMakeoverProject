-- Verify the same ordered list of direct children when the full pass is not due.
do
 local function on(get,plan)
    local k=names.wilds_adapter
    local d=get(k)
    local f=member(d,"signature",{})
    assert(not d.occurrences.__wmp_direct_hit)
    find(d,"local function __wmp_ordered_read(root,owner,list,nodes)",{})
    find(d,"local __wmp_walk_generation, __wmp_original_part = 0, A.is_part",{})
    find(d,"if e and e.reuse < SIG_FULL_EVERY and __wmp_sig_equal(e.key, key) then",{},f)
    find(d,"local owner = npc_roots[root]",{},f)
    add(plan,k,d,"before",f.header,[==[
local __wmp_direct_probe, __wmp_direct_pointer
do
    local lib=rawget(_G,"sks_void_setter")
    if type(lib)=="table" and type(lib.bind_direct_signature)=="function"
        and __wmp_address and __wmp_call then
        local ok,match=pcall(lib.bind_direct_signature)
        if ok and type(match)=="function" then
            __wmp_direct_probe,__wmp_direct_pointer=match,sdk.to_ptr
        end
    end
end
local function __wmp_direct_hit(root)
    local addr=__wmp_address(root)
    local e=addr and sig_cache[addr]
    if e and e.reuse<SIG_FULL_EVERY and type(e.key)=="table" then
        __wmp_walk_generation=__wmp_walk_generation+1
        local stamp=__wmp_walk_generation
        if __wmp_direct_probe(root,e.key,addr) and stamp==__wmp_walk_generation
            and sig_cache[addr]==e and not npc_roots[root] then
            return e
        end
    end
end
]==],{})
    add(plan,k,d,"before",find(d,"local __wmp_list = __wmp_sig_spare",{},f),[==[
    if not owner and __wmp_direct_probe and type(root)=="userdata"
        and sdk.to_ptr==__wmp_direct_pointer and A.is_part==__wmp_original_part then
        local ok,e=pcall(__wmp_direct_hit,root)
        if ok and e then e.reuse=e.reuse+1; return e.sig end
    end
]==],{})
 end
 M.features[#M.features+1]={id="direct_children",after_patches=true,modules={names.wilds_adapter},requires={"ordered_signature"},patch=on}
end
