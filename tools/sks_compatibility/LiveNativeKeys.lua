-- The Wilds adapter can already obtain its child key from SKS itself. Keep
-- the author's signature, freshness test and full scan cadence intact.
do
    local function keep_live(get, plan)
        local k, api = names.wilds_adapter, names.api
        local d, a = get(k), get(api)
        local v = {}
        local signature = member(d, "signature", v)
        local sweep = a:func("local function parents_changed(")
        local drops = a:func("local function drop_rigs(")
        params(d, signature, v, "root")
        local declaration = find(d,"local sig_cache = {}",{})
        find(d,'local native = rawget(_G, "sks_native")',{},signature)
        find(d,"local k = native.child_key(addr, owner ~= nil)",{},signature)
        -- Avoid opening a protected closure (and two upvalues) for every key.
        -- This optional fast path requires the full body, including discovery
        -- when SKS cannot supply a native child key.
        local function reader(first, last)
            return [=[
        local addr = root:get_address()
        local native = rawget(_G, "sks_native")
        if type(native) == "table" and type(native.child_key) == "function" then
            local k = native.child_key(addr, owner ~= nil)
            ]=]..first.."\n"..[=[
        end
        local addrs = {}
        if owner then
            addrs[1] = owner.face
            visit_parts(root, function(node) addrs[#addrs + 1] = node:get_address() end)
        else
            local child = root:call("get_Child")
            while child do
                addrs[#addrs + 1] = child:get_address()
                child = child:call("get_Next")
            end
        end
        ]=]..last.."\n"
        end
        local fallback=[=[return root:get_address(), table.concat(addrs, ",")]=]
        local body=reader([=[if type(k) == "string" then return addr, owner and (tostring(owner.face) .. "," .. k) or k end]=],fallback)
        local once=find(d,"local owner=npc_roots[root] local ok, root_addr, key = pcall(function() "..body.." end)",{},signature,true)
        -- Split only the exact adapter that owns both halves of this key.
        -- Avoid allocating a second complete child string for every NPC.
        local split=once and not d.occurrences.__wmp_read_key
        assert(not d.occurrences.__wmp_key_face and not d.occurrences.__wmp_ordered_key)
        if split then
            body=reader([=[if type(k) == "string" then
                if owner and math.type(owner.face) == "integer" then return addr, k, owner.face end
                return addr, owner and (tostring(owner.face) .. "," .. k) or k
            end]=], [=[if owner and math.type(owner.face) == "integer" then
            return root:get_address(), table.concat(addrs, ",", 2), owner.face
        end
        return root:get_address(), table.concat(addrs, ",")]=])
            body=body:gsub("native%.child_key%(addr, owner ~= nil%)","__wmp_ordered_key(native,root,addr,owner ~= nil)")
            add(plan,k,d,"before",signature.header,[=[
local __wmp_probe, __wmp_to_ptr, __wmp_child
local function __wmp_direct_setup()
    local lib, native = rawget(_G, "sks_void_setter"), rawget(_G, "sks_native")
    if not (type(lib)=="table" and type(native)=="table" and type(sdk)=="table"
        and type(lib.bind_direct_signature)=="function" and type(native.child_key)=="function"
        and type(sdk.to_ptr)=="function" and debug.getinfo(native.child_key,"S").what=="C") then return end
    local probe=lib.bind_direct_signature()
    if type(probe)=="function" then __wmp_probe,__wmp_to_ptr,__wmp_child=probe,sdk.to_ptr,native.child_key end
end
pcall(__wmp_direct_setup)
-- The native direct key is an ordered, comma-terminated list. Decode it
-- only when the live reader just confirmed the previous string. The SDK
-- reader checks all current children and their order on every fast hit.
local function __wmp_order(key)
    if #key<2 or #key>512*20 or key:byte(-1)~=44 then return false end
    local out,index={},1
    while index<=#key do
        local j=key:find(",",index,true)
        if not j or j==index or #out>=512 then return false end
        local word=key:sub(index,j-1)
        local n=tonumber(word)
        if math.type(n)~="integer" or n<=0 or tostring(n)~=word then return false end
        out[#out+1]=n
        index=j+1
    end
    return out
end
local function __wmp_ordered_key(native,root,addr,recursive)
    if recursive or not __wmp_probe or native.child_key~=__wmp_child or sdk.to_ptr~=__wmp_to_ptr
         or type(root)~="userdata" then return native.child_key(addr,recursive) end
    local e=__wmp_live_sig[root]
    if e then
        if type(e)~="table" or e.address~=addr then e=nil end
    else
        e=sig_cache[addr]
    end
    if e and not e.face and e.order and e.reuse<SIG_FULL_EVERY then
        local ok,same=pcall(__wmp_probe,root,e.order,addr)
        if ok and same==true and not npc_roots[root] and (__wmp_live_sig[root] or sig_cache[addr])==e then
            return e.key
        end
    end
    local k=native.child_key(addr,false)
    if e and not e.face and e.order==nil and type(k)=="string" and k==e.key then
        e.order=__wmp_order(k)
    end
    return k
end
local function __wmp_read_key(root,owner)
]=]..body.."end",{})
            add(plan,k,d,"replace",once,[=[
local owner=npc_roots[root]
local ok,root_addr,key,__wmp_key_face=pcall(__wmp_read_key,root,owner)
]=],{})
        end
        local check = find(d, [=[
if not ok then root_addr, key = nil, nil end
local e = root_addr and sig_cache[root_addr]
if e and e.key == key and e.reuse < SIG_FULL_EVERY then
    e.reuse = e.reuse + 1
    return e.sig
end
]=],{},signature)
        local store = find(d,[=[
if not e and next(sig_cache) ~= nil then
    local n = 0
    for _ in pairs(sig_cache) do n = n + 1 end
    if n >= 16 then sig_cache = {} end
end
if root_addr then sig_cache[root_addr] = { key = key, sig = sig, reuse = 0 } end
]=],{},signature)
        local parents = find(a, "for i,r in ipairs(C.rigs) do", {}, sweep)
        find(a, "if not r.primary and r.parent then", {}, sweep)
        find(a, "local ok,sig=pcall(Scene.runtime_signature,r.parent)", {}, sweep)
        local clear = find(a,"C.rigs,C.parts,C.instances,C.pending_zero={},{},{},{}",{},drops)
        assert(not d.occurrences.__wmp_current_signatures and not a.occurrences.__wmp_current_signatures)
        -- The old adapter's cache has one writer and one reader. Skip this
        -- feature independently if an update introduces more cache clients.
        assert(#d.occurrences.sig_cache==6 and v.root=="root")
        add(plan,k,d,"after",declaration,[=[
local __wmp_live_sig = setmetatable({}, { __mode = "k" })
local __wmp_next_sig = setmetatable({}, { __mode = "k" })
local __wmp_parent_rig = setmetatable({}, { __mode = "kv" })
function A.__wmp_current_signatures(rigs)
    if rigs then
        if #rigs<=16 and not next(__wmp_live_sig) then return end
        for i=1,#rigs do
            local rig=rigs[i]
            local root=not rig.primary and rig.parent
            if type(root)=="userdata" then
                local kept=__wmp_parent_rig[root]==rig and __wmp_live_sig[root]
                __wmp_next_sig[root]=kept or i
                __wmp_parent_rig[root]=rig
            end
        end
    end
    for root in pairs(__wmp_live_sig) do
        if not __wmp_next_sig[root] then __wmp_parent_rig[root]=nil end
        __wmp_live_sig[root]=nil
    end
    __wmp_live_sig,__wmp_next_sig=__wmp_next_sig,__wmp_live_sig
end
]=],{})
        add(plan,k,d,"replace",check,(split and "" or "local __wmp_key_face\n")..[=[
if not ok then root_addr, key = nil, nil end
local e = root_addr and sig_cache[root_addr]
local __wmp_current = root_addr and __wmp_live_sig[root]
if __wmp_current then
    -- First visit after enrolment always observes the current mesh. An
    -- unverified transient address must not become a live actor's cache.
    if e then sig_cache[root_addr]=nil end
    e = type(__wmp_current) == "table" and __wmp_current.address == root_addr and __wmp_current or nil
end
if e and e.face==__wmp_key_face and e.key == key and e.reuse < SIG_FULL_EVERY then
    e.reuse = e.reuse + 1
    return e.sig
end
]=],{})
        add(plan,k,d,"before",store,[=[
if __wmp_current and __wmp_live_sig[root] == __wmp_current then
    -- The full examination just ran. Identical content can keep its old
    -- strings instead of making another already-lived pair unreachable.
    if e and e.face==__wmp_key_face and e.key==key and e.sig==sig then
        e.reuse=0
        return e.sig
    end
    -- Stagger only the first refresh. No actor waits longer for a full
    -- mesh review than it would in an ordinary unsaturated SKS cache.
    local start = 0
    if type(__wmp_current)=="number" and math.type(SIG_FULL_EVERY)=="integer" and SIG_FULL_EVERY>0 then
        start = (__wmp_current-1) % (SIG_FULL_EVERY+1)
    end
    __wmp_live_sig[root] = {address=root_addr,key=key,face=__wmp_key_face,sig=sig,reuse=start}
elseif not __wmp_current and e and sig_cache[root_addr]==e and e.face==__wmp_key_face and e.key==key and e.sig==sig then
    e.reuse=0
    return e.sig
else
]=],{})
        add(plan,k,d,"after",store,[=[
    if root_addr then sig_cache[root_addr].face=__wmp_key_face end
end
]=],{})
        add(plan,api,a,"before",parents,[=[
local refresh = SKS.adapter and SKS.adapter.__wmp_current_signatures
if refresh then refresh(C.rigs) end
]=],{})
        add(plan,api,a,"before",clear,[=[
local clear = SKS.adapter and SKS.adapter.__wmp_current_signatures
if clear then clear(nil) end
]=],{})
    end
    M.features[#M.features+1] = {
        id="native_child_cast_signature", modules={names.api,names.wilds_adapter},
        after_patches=true, patch=keep_live
    }
end
