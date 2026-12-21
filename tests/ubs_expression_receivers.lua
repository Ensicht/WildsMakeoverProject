-- Run from the project root with Lua 5.4. Optional argument: previous src/runtime directory.
-- Exercise real receiver selection and policy, substituting only SDK objects and the UBS gate.
local path = "src/runtime/"
local prefix = "WildsMakeoverProject."
local hash, face_hash = 3471977595, 935285574
local Native = assert(loadfile(path.."NpcExpressionNative.lua"))()
local definition = {
    get_full_name = function() return "via.GameObject" end,
    get_method = function(_, name) if name ~= "get_GameObject" then return name end end,
}
local sdk = {
    find_type_definition = function(name)
        if name ~= "app.NpcDef.ID_Fixed" and name ~= "app.MissionManager" then return definition end
    end,
    typeof = function(name) return name end,
    get_managed_singleton = function(name)
        if name == "app.DemoMediator" then return {call=function() return false end} end
    end,
    hook = function() end,
}

local Object = {}
Object.__index = Object
local function object(id) return setmetatable({id=id, valid=true}, Object) end
function Object:get_address() return self.id end
function Object:get_type_definition() return definition end
function Object:get_elements() return self.joints end
function Object:call(method, arg)
    if method=="getComponent(System.Type)" then return self[arg] end
    if method=="get_Valid" then return self.valid end
    if method=="get_Transform" then return self.transform end
    if method=="get_Parent" then return nil end
    if method=="get_Position" then return self.point end
    if method=="getPartsObject" then return self[arg] end
    if method=="getJointByName" then return self end
    if method=="get_Joints" then return self end
    if method=="get_Name" then return self.name end
    error(method)
end

local function model(id, name)
    local o, t, joint = object(id), object(id+1), object(id+2)
    joint.name, t.joints, o.transform = name, {joint}, t
    return o
end
local function outfit(row, base, driver)
    local edit, face, part = object(base), model(base+1,"Eyelid"), model(base+4,"Body")
    edit[face_hash], edit[hash] = face, part
    part["via.motion.Motion"], part["via.render.Mesh"] = driver or object(base+7), object(base+8)
    row.root["app.CharacterEditRegionRoot"] = edit
    row.edit, row.face, row.part = edit, face, part
end
local function actor(id)
    local root, ctx = model(id*100,"Hip"), {life=id}
    root["app.NpcCharacter"], root.transform.point = root, {x=1,y=2,z=3}
    local row = {id=id, root=root, live=root, ctx=ctx, present=true, accepts=true}
    function ctx.resolve(validating)
        row.validating = validating
        return row.live
    end
    function ctx.subscribe_retirement(callback)
        row.retire = callback
        return function() row.retire = nil end
    end
    outfit(row, id*100+10)
    return row
end

-- Existing consumers retain their own snapshots, including the optional distance sample.
local api = Native.new(sdk, function(data,key) return data[key] end, {}, nil, true)
local a = actor(1)
local scope = assert(api.create_scope(a.root, {}, 117, a.ctx))
local first = assert(scope.resolve(true, true))
assert(first.live and first.npc and first.subject==a.root and first.position==a.root.transform.point)
assert(first.life==1 and first.npc_root==100 and first.edit_root==a.edit and first.receiver.id==117)
assert(first.face==a.face and first.part==a.part and first.bind_hash==hash and a.validating)
assert(scope.allow_fallback() and scope.life==1 and scope.subscribe_retirement==a.ctx.subscribe_retirement)
local source, mesh = api.face_identity(first)
assert(source==112 and mesh==118)
outfit(a, 130, first.receiver)
local second = assert(scope.resolve(false, false))
assert(not a.validating and not second.position and first~=second and first.part.id==114 and second.part.id==134)
local _, current_mesh = api.face_identity(second)
assert(current_mesh==138 and first.face.id==111 and first.edit_root.id==110)
a.live = actor(2).root
assert(not scope.resolve(false,false) and not scope.resolve_parts(false))
a.live, a.root.valid = a.root, false
assert(not scope.resolve(false,false) and not scope.resolve_parts(false))
a.root.valid = true
a.part["via.motion.Motion"] = object(139)
assert(not scope.resolve(false,false) and not scope.resolve_parts(false))

-- A previous adapter can return an unrelated number in position two.
-- It may also replace the original resolver during an editor refresh.
do
    local row=actor(8)
    local current=assert(api.create_scope(row.root,{},817,row.ctx))
    local original=row.ctx.resolve
    row.ctx.checked_resolver=original
    row.ctx.resolve=function() return row.root, -1 end
    assert(current.resolve_parts(false)==row.face)
    local other=actor(9)
    other.root["app.CharacterEditRegionRoot"]=row.edit
    row.ctx.resolve=function() return other.root, row.root.id end
    assert(not current.resolve_parts(false))
end

local reviewed = 0
local function adapter(directory, legacy)
    local impl = assert(loadfile(directory.."NpcExpressionNative.lua"))()
    package.loaded[prefix.."NpcExpressionNative"] = {new=function(...)
        local native = impl.new(...)
        if legacy=="checked" then
            local create = native.create_scope
            native.create_scope = function(...)
                local s = create(...)
                if not s then return end
                function s.review(life, receiver, source, mesh)
                    local f, p, _, _, driver, epoch, root = s.resolve_parts(false)
                    if not f or life ~= epoch or driver.id ~= receiver then return end
                    local current_source, current_mesh = native.face_identity_parts(f,p)
                    if source ~= current_source or mesh ~= current_mesh then return end
                    reviewed = reviewed+1
                    return root
                end
                return s
            end
        elseif legacy then
            -- An older or partially updated adapter must get its own snapshot back.
            local create, identity = native.create_scope, native.face_identity
            if legacy~="scope" then native.face_identity_parts = nil end
            native.face_identity = function(value)
                if value.live then assert(value.from_adapter) end
                return identity(value)
            end
            native.create_scope = function(...)
                local s = create(...)
                if not s then return end
                if legacy~="identity" then s.resolve_parts = nil end
                local resolve = s.resolve
                s.resolve = function(...)
                    local value = resolve(...)
                    if value then value.from_adapter = true end
                    return value
                end
                return s
            end
        end
        return native
    end}
    package.loaded[prefix.."NpcFaceReceiver"] = {choose=function() end}
    package.loaded[prefix.."NpcReader"] = {}
    package.loaded[prefix.."UbsHunterFaceGate"] = {new=function(env) return env.gate end}
    return assert(loadfile(directory.."UbsExpressions.lua"))()
end

local function fixture(module, count, capture)
    local rows, trace = {}, {}
    local s = {now=0, revision=0, scan=1, trace=trace, rows=rows, writes=0}
    local function record(...)
        if capture then trace[#trace+1] = table.concat({...},":") end
    end
    for id=1,count do
        rows[id] = actor(id)
        rows[id].accepts = id%12~=0
    end
    local gate = {
        install=function() end, update=function() end, close=function() end,
        snapshot=function() return {} end,
        scan_revision=function() return s.scan end,
        bound_to=function()
            local change=s.on_check
            if change then s.on_check=nil; change() end
            return false
        end,
        writes_receiver=function() return s.hunter end,
        npc_actor=function(root)
            local row = rows[root//100]
            if row.present then return row end
        end,
        part_driver=function(root, key)
            local p = root["app.CharacterEditRegionRoot"][key]
            return p, p["via.motion.Motion"] or p["via.motion.ChildSecondary"]
        end,
        owns_npc=function(row,life) return row.lease==life end,
        bind_npc=function(row,life,key,names,target)
            assert(row.id==life and key==hash and #names==1 and names[1]=="Eyelid")
            record("bind",life,key,names[1],target)
            if not row.accepts then return 0 end
            row.lease = life
            if s.bind_error then error("interrupted bind") end
            return 1
        end,
        clear_npc=function(row,life)
            record("clear",life)
            if s.clear_error then return false end
            row.lease = nil
            return true
        end,
        query=function(face,mesh)
            if not face then return s.revision end
            record("query",face,mesh)
            if s.nested then
                local enter = s.nested
                s.nested = nil
                enter()
            end
            return s.sks
        end,
    }
    local function operation(kind)
        return function(magic,edit,driver,face,part,key,life,text,zero)
            assert(magic==0x48434231 and text=="" and zero==0 and key==hash and rows[life])
            record(kind,edit,driver,face,part,key,life)
            if kind=="verify" then return s.reject and 0 or 1 end
            if s.copy_error then error("copy failed") end
            s.writes = s.writes+1
            return s.invalid and -1 or 1
        end
    end
    local exports = {wmp_npc_face_validate=operation("verify"), wmp_npc_face_copy=operation("copy")}
    local env = {gate=gate, sdk=sdk, os={clock=function() return s.now end},
        WMPNpcPerformance={npc_expression_distance=0},
        json={load_file=function() return {} end},
        WMPStaticSession={bindings=exports}}
    s.api = module.new(env, function() return gate end)
    function s.step(delta)
        s.now = s.now + (delta or .25)
        s.api.update()
    end
    for _,row in ipairs(rows) do assert(s.api.bind(row.root,{BindFace=true},row.ctx)) end
    return s
end

local function replay(module)
    local s = fixture(module,1,true)
    local row = s.rows[1]
    s.step()
    assert(row.lease==1 and s.writes==0)
    s.sks, s.revision = true, 1
    s.step(.01)
    assert(not row.lease and not s.api.allow_result_face(row.root,row.face,row.part))
    s.sks, s.revision, s.bind_error = false, 2, true
    s.step(.01)
    assert(not row.lease and s.writes==1 and s.api.snapshot().faults==1)
    s.bind_error = false
    s.step()
    assert(row.lease==1)
    row.edit[face_hash] = model(121,"Eyelid")
    s.step()
    assert(row.lease==1 and s.api.snapshot().native_binds==3)
    row.present = false
    s.step()
    assert(not row.lease and s.writes==2)
    -- Reenter during the SKS query with a new face, edit root and receiving part.
    -- The outer copy must still receive its original tuple.
    s.nested = function()
        outfit(row,130,row.part["via.motion.Motion"])
        s.api.update()
    end
    s.step(.01)
    assert(s.trace[#s.trace-1]=="copy:130:117:131:134:"..hash..":1")
    assert(s.trace[#s.trace]=="copy:110:117:121:114:"..hash..":1")
    row.root.valid = false
    s.step(.01)
    assert(s.writes==4)
    row.root.valid, s.reject = true, true
    s.step()
    assert(s.writes==4)
    s.reject = false
    row.part["via.motion.Motion"], row.part["via.motion.ChildSecondary"] = nil, object(137)
    s.step()
    assert(s.writes==5)
    s.invalid = true
    s.step()
    s.invalid = false
    s.step()
    assert(s.api.snapshot().npc_bound==3 and s.writes==7)
    row.present, row.accepts = true, false
    s.step()
    assert(s.api.snapshot().native_declined==1 and s.writes==8)
    s.sks = true
    s.step(.01)
    assert(s.api.snapshot().denied==1 and s.writes==8)
    s.sks, s.copy_error = false, true
    s.step(.01)
    assert(not row.retire and s.api.snapshot().faults==2)
    s.api.close()
    local r = fixture(module,1,true)
    r.step()
    r.clear_error = true
    r.rows[1].retire()
    assert(r.api.snapshot().native_clear_faults==1)
    r.clear_error = false
    r.step()
    assert(not r.rows[1].lease and r.api.snapshot().native_clears==1)
    r.api.close()
    return table.concat(s.trace,"\n").."\n"..table.concat(r.trace,"\n"), #s.trace+#r.trace
end

local function bytes(module)
    -- 88 native and eight copying receivers at 32 Hz. Record no strings in this window.
    local s = fixture(module,96,false)
    for i=1,32 do s.step(1/32) end
    collectgarbage("collect")
    local running = collectgarbage("isrunning")
    collectgarbage("stop")
    local start = collectgarbage("count")
    for i=1,256 do s.step(1/32) end
    local growth = (collectgarbage("count")-start)*1024/256
    if running then collectgarbage("restart") end
    local stats = s.api.snapshot()
    assert(stats.faults==0 and stats.native_binds==88 and stats.native_declined==8)
    assert(s.writes==288*8 and stats.npc_copies==s.writes)
    s.api.close()
    return growth
end

local legacy, candidate = adapter(path,true), adapter(path,false)
-- Resolve again after the policy callback, even within the same copy pass.
do
    local s=fixture(candidate,1,false)
    local row=s.rows[1]
    row.accepts=false
    s.step()
    assert(s.writes==1)
    local other=actor(2)
    other.root["app.CharacterEditRegionRoot"]=row.edit
    s.on_check=function() row.live=other.root end
    s.step(.01)
    assert(s.writes==1)
    row.live=row.root
    s.step()
    assert(s.writes==2)
    s.on_check=function() row.live=nil; row.retire() end
    s.step(.01)
    s.step()
    assert(s.writes==2 and s.api.snapshot().faults==0)
    s.api.close()
end
local reference, events = replay(legacy)
assert(replay(candidate)==reference)
assert(replay(adapter(path,"checked"))==reference and reviewed>0)
assert(replay(adapter(path,"scope"))==reference)
assert(replay(adapter(path,"identity"))==reference)
local old, new = bytes(legacy), bytes(candidate)
assert(old>0 and new<old*.1)
if arg[1] then
    local previous = adapter(arg[1].."/",false)
    assert(replay(previous)==reference)
    print(("Previous runtime %.1f B/frame"):format(bytes(previous)))
end
print(("PASS %d ordered receiver events, snapshots, reentry, recovery and retirement. %.1f -> %.1f B/frame")
    :format(events,old,new))
