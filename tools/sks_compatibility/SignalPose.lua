-- The private signal evaluator consumes these fields synchronously. A public
-- pose call still receives ordinary engine values, with its own identity.
function M.signal_pose(holder, addr, name)
    local read = readers[holder.pose]
    local row = read and read(addr, name)
    if row and row[1] == pending then
        if not row[14] then row[14], row[15], row[16] = {}, {}, {} end
        local p, q, s = row[14], row[15], row[16]
        p.x, p.y, p.z = row[4], row[5], row[6]
        q.x, q.y, q.z, q.w = row[7], row[8], row[9], row[10]
        s.x, s.y, s.z = row[11], row[12], row[13]
        return p, q, s
    end
    return holder.pose(addr, name)
end

-- Bind only the fallback nodes that have no animated entry in FaceHold.
-- The SDK still reads each channel for each use. Never retain an actor,
-- a pose, or a joint through a key that outlives its chain.
local local_inputs = setmetatable({}, {__mode="k"})
local function same(a,b) return a == b and (a ~= 0 or 1/a == 1/b) end
local function copy_local(row)
    local current = native.capture(row.pointers, row.buffer)
    if not current then return end
    row.buffer = current
    local x,y,z, i,j,k,w, sx,sy,sz = native.at(current,1)
    if not sz then return end
    local p,q,s = row.p,row.q,row.s
    p.x,p.y,p.z = x,y,z
    q.x,q.y,q.z,q.w = i,j,k,w
    s.x,s.y,s.z = sx,sy,sz
    return p,q,s
end
local function check_node(node, methods, pos, rot, scale)
    local joint = node.joint
    if not (native and native.pack_joints and numeric_reader() and joint
        and pos and rot and scale and methods.lscl and sdk.to_ptr == pointer) then return end
    local keys = native.pack_joints({pointer(joint:get_address())},{joint})
    if not keys then return end
    local value = {joint=joint, pointers=keys, p={}, q={}, s={},
        a=methods.lpos, b=methods.lrot, c=methods.lscl}
    local p,q,s = copy_local(value)
    if p and same(p.x,pos.x) and same(p.y,pos.y) and same(p.z,pos.z)
        and same(q.x,rot.x) and same(q.y,rot.y) and same(q.z,rot.z) and same(q.w,rot.w)
        and same(s.x,scale.x) and same(s.y,scale.y) and same(s.z,scale.z) then return value end
end
-- A head node may occur in many channels. Only the internal FaceHold
-- reader gets a serial. Distinct evaluations never share a local sample.
local sequence, used = 0, setmetatable({}, {__mode="kv"})
function M.signal_round(holder)
    if readers[holder.pose] then
        sequence=sequence+1
        return sequence
    end
end
function M.signal_local(node,methods,round)
    if round and round==sequence then
        local row=used[node.joint]
        if row and row.round==round and row.a==methods.lpos and row.b==methods.lrot
            and row.c==methods.lscl and sdk.to_ptr==pointer then
            return row.p,row.q,row.s
        end
    end
    local value = local_inputs[node]
    if value then
        if rawequal(node.joint,value.joint) and methods.lpos==value.a and methods.lrot==value.b
            and methods.lscl==value.c and sdk.to_ptr==pointer then
            local p,q,s = copy_local(value)
            if p then
                if round and round==sequence then
                    value.round=round
                    used[node.joint]=value
                end
                return p,q,s
            end
            local_inputs[node]=false
        else
            local_inputs[node],value=nil,nil
        end
    end
    local p,q = methods.lpos:call(node.joint), methods.lrot:call(node.joint)
    local s = methods.lscl and methods.lscl:call(node.joint)
    if value==nil and native and type(node.joint)=="userdata" then
        local ok, matched = pcall(check_node,node,methods,p,q,s)
        local_inputs[node]=ok and matched or false
    end
    return p,q,s
end
