-- Look up the REF method once, not the current face or mesh. Each call still
-- resolves its own object. Lua substitutes keep their original dispatch.
do
    local helper = [[
local __wmp_read_object_address
do
    local function select_address()
        local cls = REManagedObject
        local address = type(cls) == "table" and cls.get_address
        if type(address) == "function" and debug and debug.getinfo
            and debug.getinfo(address, "S").what == "C" then return address end
    end
    local ok, address = pcall(select_address)
    local direct = ok and address
    __wmp_read_object_address = function(object)
        if direct and type(object) == "userdata" then return direct(object) end
        return object:get_address()
    end
end
]]
    local function faces(get, plan)
        local key,v=names.hold,{}
        local d=get(key)
        local update=member(d, "update", v)
        params(d,update,v,"adapter","list","targets")
        local fill=find(d,[[
for _, @face in ipairs(@list) do
    local @addr = @face:get_address()
    @seen[@addr] = true
    local @ok, @err = pcall(@step, @adapter, @face, @addr, @targets)
]],v,update)
        local call=find(d,"@face:get_address()",v,fill)
        add(plan,key,d,"before",update.header,helper,v)
        add(plan,key,d,"replace",call,"__wmp_read_object_address(@face)",v)
    end
    local function writer(get,plan)
        local key,v=names.writer,{}
        local d=get(key)
        local flush=member(d,"flush",v)
        params(d,flush,v,"batch")
        local commit=find(d,[[
local @okay, @written = pcall(__wmp_sks_commit_weights, @batch.mesh:get_address(), @batch.idx, @batch.val, @count)
]],v,flush)
        local call=find(d,"@batch.mesh:get_address()",v,commit)
        add(plan,key,d,"before",flush.header,helper,v)
        add(plan,key,d,"replace",call,"__wmp_read_object_address(@batch.mesh)",v)
    end
    M.features[#M.features+1] = {id="hold_object_address",modules={names.hold},
        requires={"native_facehold_lists"}, after_patches=true,patch=faces}
    M.features[#M.features+1] = {id="writer_object_address",modules={names.writer},
        requires={"native_weight_buffers"},after_patches=true,patch=writer}
end
