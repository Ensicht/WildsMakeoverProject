-- The typed walk still asks the engine about each child, in the same order.
-- Only bind class methods. Never keep an object, child list or mesh here.
do
    local key = names.wilds_adapter
    local function bind_signature(get, plan)
        local d = get(key)
        assert(not d.occurrences.__wmp_class_method)
        local tree = assert(d:func("local function __wmp_sig_tree("))
        local read = assert(d:func("local function __wmp_sig_read("))
        assert(tree.header.first < read.header.first)
        find(d, "local function __wmp_sig_read(root, owner, list, nodes)", {})
        find(d, "local function __wmp_sig_tree(node, list)", {})
        local function sub(fn, from, to)
            add(plan, key, d, "replace", find(d, from, {}, fn), to, {})
        end
        add(plan, key, d, "before", tree.header, [=[
local function __wmp_class_method(class, key)
    if type(class) ~= "table" or type(debug) ~= "table" or type(debug.getinfo) ~= "function" then return end
    local fn = class[key]
    if type(fn) == "function" and debug.getinfo(fn, "S").what == "C" then return fn end
end
local function __wmp_sig_bind()
    return __wmp_class_method(REManagedObject, "call"),
        __wmp_class_method(REManagedObject, "get_address")
end
local __wmp_bound, __wmp_call, __wmp_address = pcall(__wmp_sig_bind)
if not __wmp_bound then __wmp_call, __wmp_address = nil,nil end
local function __wmp_link(o,k)
    if __wmp_call and type(o)=="userdata" then return __wmp_call(o,k) end
    return o:call(k)
end
local function __wmp_addr(o)
    if __wmp_address and type(o)=="userdata" then return __wmp_address(o) end
    return o:get_address()
end
]=], {})
        sub(tree, 'node:get_address()', '__wmp_addr(node)')
        sub(tree, 'node:call("get_Child")', '__wmp_link(node,"get_Child")')
        sub(tree, 'child:call("get_Next")', '__wmp_link(child,"get_Next")')
        sub(read, 'root:call("get_Child")', '__wmp_link(root,"get_Child")')
        sub(read, 'child:call("get_Next")', '__wmp_link(child,"get_Next")')
        sub(read, 'child:get_address()', '__wmp_addr(child)')
        sub(read, 'root:get_address()', '__wmp_addr(root)')
    end
    M.features[#M.features+1] = {
        id="signature_class_calls", modules={key}, after_patches=true,
        requires={"current_part_walk"}, patch=bind_signature,
    }
end
