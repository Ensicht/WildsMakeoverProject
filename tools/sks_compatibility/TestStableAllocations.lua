-- Exercise the actual preloaded Writer after the sealed native-sink tests.
local rigs, values = {}, {}
for i, channels in ipairs({42,39,34}) do
    rigs[i], values[i] = target(500 + i, channels), {}
    for channel = 1, channels do values[i][channel] = 0 end
    Writer.write_target(rigs[i], values[i], true, 0)
end
local settled = Buffers.snapshot().reused
for _ = 1, 40 do
    for i, rig in ipairs(rigs) do
        local written, unchanged = Writer.write_target(rig, values[i], false, .001)
        assert(written == 0 and unchanged == rig.count)
    end
end
assert(Buffers.snapshot().reused == settled, "idle targets started a native batch")

local function sparse_workload(enabled)
    Buffers.set_enabled(enabled)
    collectgarbage()
    collectgarbage("stop")
    local initial = collectgarbage("count")
    local writes = 0
    for step = 1, 192 do
        local changed = (step % 2) / 2
        for i, rig in ipairs(rigs) do
            local input = values[i]
            input[2], input[6], input[32] = changed, changed, changed
            writes = writes + Writer.write_target(rig, input, false, .001)
        end
    end
    local bytes = (collectgarbage("count") - initial) * 1024
    collectgarbage("restart")
    return bytes, writes
end
local stock_allocated, stock_weights = sparse_workload(false)
local pooled_allocated, pooled_weights = sparse_workload(true)
assert(stock_weights == pooled_weights and pooled_weights == 1728)
assert(pooled_allocated < stock_allocated / 10)
print(string.format("PASS three active meshes, 576 sparse batches, %d writes, %.0f -> %.0f bytes",
    pooled_weights, stock_allocated, pooled_allocated))

local weak_meshes = setmetatable({}, {__mode="v"})
for i = 1, 32 do
    local retiring = target(700 + i, 4)
    weak_meshes[i] = retiring.mesh
    Writer.write_target(retiring, input_values, true, 0)
end
collectgarbage()
collectgarbage()
assert(next(weak_meshes) == nil, "scratch batch retains a retired Mesh")
print("PASS idle no batch, all 32 retired Mesh stand-ins collect")

-- Run in the real compatibility preload replay, after the existing Writer tests.
-- Both builds read the same synthetic ordered Transform hierarchy. The ordinary
-- adapter and all callbacks outside the matched signature keep their own source.
local adapter = "ShapeKeySystem_Games.Wilds.Adapter"
local function signature(source, counters, owners, fixture_sdk)
    source = source:gsub("\r\n", "\n")
    local tree = assert(source:match("local function visit_parts%(.-\nend\n"))
    local body = assert(source:match("(local sig_cache = {}.-)\nfunction A.eye_joints"))
    local context = setmetatable({
        A = {is_part=function(name) return name:find("^ch03") ~= nil end},
        sdk=fixture_sdk,
        npc_roots=owners, go_name=function(node) return node.name end,
        npc_face_name=function(name) return name == "npc_face" end,
        mesh_of=function(node)
            counters.mesh = counters.mesh + 1
            return node.mesh
        end,
        mesh_path=function(mesh) return mesh.path end,
    }, {__index=_G})
    return assert(load(tree .. body .. "\nreturn A.signature", "=signature", "t", context))()
end

local function fixture(source)
    local counts, owners = {mesh=0, walk=0, address=0}, setmetatable({}, {__mode="k"})
    local mesh_type = {}
    local read = signature(source, counts, owners, {
        typeof=function(name) assert(name == "via.render.Mesh"); return mesh_type end,
        find_type_definition=function() return nil end,
    })
    local function address(self)
        counts.address = counts.address + 1
        if self.trip then
            self.trip = nil
            error("address unavailable")
        end
        if self.again then
            local inner = self.again
            self.again = nil
            assert(read(inner))
        end
        return self.addr
    end
    local function call(self, method, arg)
        -- The full NPC path in test23 inlines mesh_of. Keep one logical mesh lookup.
        if method == "get_GameObject" then return self end
        if method == "getComponent(System.Type)" then
            assert(arg == mesh_type)
            counts.mesh = counts.mesh + 1
            return self.mesh
        end
        counts.walk = counts.walk + 1
        if method == "get_Child" then return self.child end
        if method == "get_Next" then return self.next end
        assert(method == "get_BlendShapeChannelNum")
        return self.channels
    end
    local function make(id, name)
        return {addr=id, name=name, get_address=address, call=call}
    end
    local function tree(id, npc, width)
        local root = make(id, "root")
        local cur
        for i = 1, width do
            local item = make(id + i, i == 1 and "npc_face" or "ch03_001")
            if cur then cur.next = item else root.child = item end
            cur = item
        end
        root.child.mesh = make(id + 10000)
        root.child.mesh.path, root.child.mesh.channels = "active", 7
        if npc then
            root.child.child = make(id + 8000, "hair")
            owners[root] = {face=root.child.addr}
        end
        return root
    end
    local a, b = tree(1000000000100, true, 32), tree(2000000000100, false, 24)
    local trace = {}
    local function sample(root)
        trace[#trace+1] = read(root)
        trace[#trace+1] = counts.mesh
        trace[#trace+1] = counts.address
    end
    sample(a)
    a.child.mesh.path = "same-address"
    for i=1,7 do sample(a) end
    assert(trace[1] == trace[19] and trace[22] ~= trace[1], "full-check interval changed")
    sample(b)
    a.child.child.addr = a.child.child.addr + 1
    sample(a)
    owners[a].face = a.child.next.addr
    sample(a)
    a.child.next.addr, a.child.next.next.addr = a.child.next.next.addr, a.child.next.addr
    sample(a)
    a.child.again = b
    sample(a)
    a.child.next.trip = true
    sample(a)
    sample(a)
    local old = b.child.next.addr
    for _, other in ipairs({tostring(old), {}, old, old + 7, old}) do
        b.child.next.addr = other
        sample(b)
    end
    local child = b.child.next
    b.child.next = nil
    sample(b)
    b.child.next = child
    sample(b)
    local many = tree(3000000000100, false, 514)
    sample(many)
    sample(many)
    local weak = setmetatable({}, {__mode="v"})
    for i=1,20 do
        local retiring = tree(4000000000000 + i*200, true, 5)
        weak[i] = retiring
        sample(retiring)
    end
    sample(a)
    for _=1,20 do read(a); read(b) end
    collectgarbage()
    assert(not next(weak), "signature cache retains an actor")
    collectgarbage("stop")
    local before = collectgarbage("count")
    for i=1,700 do read(a); read(b) end
    local bytes = (collectgarbage("count") - before) * 1024
    collectgarbage("restart")
    trace[#trace+1] = counts.address
    trace[#trace+1] = counts.mesh
    return table.concat(trace, "|"), bytes, counts.walk
end
local stock_trace, stock_bytes, stock_walk = fixture(input[adapter])
local patch_trace, patch_bytes, patch_walk = fixture(raw[adapter])
assert(stock_trace == patch_trace, "signature values or call counts diverged")
if raw[adapter]:find("__wmp_walk_generation",1,true) then
    assert(patch_walk < stock_walk, "ordered child walk not reused")
else
    assert(patch_walk == stock_walk, "unexpected traversal change")
end
print(string.format("PASS ordered walk calls: %d -> %d",stock_walk,patch_walk))
assert(patch_bytes < stock_bytes / 2)
print(string.format("PASS signature walk: 1400 calls, %.0f -> %.0f bytes; full checks, order, nested reads, errors, eviction", stock_bytes, patch_bytes))
