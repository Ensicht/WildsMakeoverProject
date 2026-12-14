-- Keep all full checks at the original cadence. Only use native reads when
-- the upstream signature matches the unmodified traversal we verified.
do
 local function apply(get,plan)
    local k=names.wilds_adapter
    local d=get(k)
    local f=member(d,"signature",{})
    assert(not d.occurrences.__wmp_ordered_read)
    find(d,"local function __wmp_sig_read(root, owner, list, nodes)",{})
    find(d,"local function __wmp_addr(o)",{})
    find(d,"local __wmp_walk_generation, __wmp_original_part = 0, A.is_part",{})
    add(plan,k,d,"before",f.header,[==[
local __wmp_ordered_probe, __wmp_ordered_pointer
do
    local lib=rawget(_G,"sks_void_setter")
    if type(lib)=="table" and type(lib.bind_child_signature)=="function"
        and __wmp_address and __wmp_call then
        local ok,reader=pcall(lib.bind_child_signature)
        if ok and type(reader)=="function" then
            __wmp_ordered_probe, __wmp_ordered_pointer=reader,sdk.to_ptr
        end
    end
end
local function __wmp_ordered_read(root,owner,list,nodes)
    if owner and __wmp_ordered_probe and type(root)=="userdata" and sdk.to_ptr==__wmp_ordered_pointer then
        local stamp=__wmp_walk_generation
        if math.type(owner.face)=="integer" then
            -- Keep the current pre-order, including the face and root.
            local face=owner.face
            local ok,addr=pcall(__wmp_ordered_probe,root,list,face)
            if ok and addr and stamp==__wmp_walk_generation and face==owner.face and npc_roots[root]==owner then
                return addr,list
            end
            for i=#list,1,-1 do list[i]=nil end
        end
    end
    return __wmp_sig_read(root,owner,list,nodes)
end
]==],{})
    add(plan,k,d,"replace",find(d,"pcall(__wmp_sig_read, root, owner, __wmp_list, __wmp_nodes)",{},f),
         "pcall(__wmp_ordered_read, root, owner, __wmp_list, __wmp_nodes)",{})
 end
 M.features[#M.features+1]={id="ordered_signature",after_patches=true,modules={names.wilds_adapter},requires={"npc_part_dispatch"},patch=apply}
end
