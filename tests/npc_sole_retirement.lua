-- Run with Lua 5.4 from the project root. A runtime directory may be supplied as arg[1].
-- Exercise the real adult shoe binding and the shared scheduler, including Skeleton's
-- ownership callback. No game objects, installed plugins or filesystem writes.
local base = (arg and arg[1] or "src/runtime") .. "/"
local source = assert(io.open(base .. "Skeleton.lua", "rb"))
local skeleton = source:read("a")
source:close()
local start = assert(skeleton:find("local function linked_runtime()", 1, true))
local stop = assert(skeleton:find("function helper.remember_small_sockets(", start, true))
local factory = skeleton:sub(start, stop-1) .. "\nreturn linked_runtime()"

local function module(name, env)
    return assert(loadfile(base .. name .. ".lua", "t", env or _ENV))()
end

local pose = module("NpcAdultSolePose")
local profile = module("NpcAdultSoleReference").idle
local scheduler = module("NpcSmallLinkedRuntime")
local function read(obj, name, ...)
    if obj then
        local ok, value = pcall(obj.call, obj, name, ...)
        if ok then return value end
    end
end

local function run(kind)
    local root, transform, motion, joints, entry = {valid=true}, {}, {}, {}, {}
    local writes, errors, reads, rebinds, frame = {}, 0, 0, 0, 0
    local function address(obj) return obj.id end
    local function component() return motion end
    local function carrier() return transform end
    function root:call(name)
        assert(name=="get_Valid")
        return self.valid
    end
    local function new_motion(id, epoch)
        return {id=id, epoch=epoch, call=function(self, name)
            if name=="get_JointsConstructed" then return true end
            assert(name=="get_SkeletonConstructCount")
            return self.epoch
        end}
    end
    motion = new_motion(10, 1)
    transform.id = 20
    function transform:call(name, bone)
        assert(name=="getJointByName(System.String)")
        return joints[bone]
    end
    local function rotation(side)
        local angle = (side=="L" and 1 or -1) * (frame+1) * 0.017
        return {w=math.cos(angle),x=math.sin(angle),y=0,z=0}
    end
    local function build_joints()
        for i,side in ipairs({"L","R"}) do
            local foot = {id=100*motion.epoch+i, valid=true, owner=motion, get_address=address}
            function foot:call(name)
                if name=="get_Valid" then return self.valid end
                assert(name=="get_Rotation")
                reads = reads+1
                if not self.valid or not root.valid or self.owner~=motion then
                    errors = errors+1
                    error("old ankle", 0)
                end
                if self.empty then return nil end
                return rotation(side)
            end
            local heel = {side=side, parent=foot}
            function heel:call(name)
                if name=="get_Parent" then return self.parent end
                if name=="get_Valid" then return true end
                assert(name=="get_BaseLocalRotation")
                return {w=1,x=0,y=0,z=0}
            end
            joints[side.."_Foot"], joints["WMP_"..side.."_SoleHeel"] = foot, heel
        end
    end
    build_joints()
    local function write(_, heel, q)
        assert(heel==joints["WMP_"..heel.side.."_SoleHeel"], "stale heel write")
        local expected = pose.local_heel(profile[heel.side].foot, rotation(heel.side))
        for _,k in ipairs({"w","x","y","z"}) do
            assert(math.abs(expected[k]-q[k]) < 1e-12, "unexpected heel rotation")
        end
        writes[#writes+1] = heel.side
    end
    local sdk = {find_type_definition=function(name)
        assert(name=="via.Joint")
        return {get_method=function(_, method)
            assert(method=="set_LocalRotation(via.Quaternion)")
            return {call=write}
        end}
    end}
    local env = setmetatable({
        API={native=function()return nil end}, sdk=sdk, get_component=component, address=address, read=read, read_linked=read,
        managed={address=address}, performance={}, scene_generation=1, dictionary_generation=1,
        linked_pose_module=function() return {} end, load_adult_sole=function() end,
        adult_sole_math=pose, nonhuman_family={adult_sole_reference=profile},
        Quaternion={new=function(w,x,y,z) return {w=w,x=x,y=y,z=z} end},
        loadfile=function(path)
            if path:match("NpcSmallLinkedRuntime%.lua$") then return function() return scheduler end end
            assert(path:match("NpcSmallGroundSit%.lua$"))
            return function() return {} end
        end
    }, {__index=_ENV})
    env.adult_sole_binding = module("NpcAdultSoleBinding",env)
    local runtime = assert(load(factory, "@Skeleton.lua", "t", env))()
    local stats = env.performance.nonhuman_small_linked
    entry.scene_generation, entry.dictionary_generation = 1,1
    local function bind()
        assert(runtime.register(entry,root,transform,transform,nil,carrier,
            function() rebinds=rebinds+1 end,{adult_sole=true}), stats.last_error or "binding failed")
    end
    local function step()
        frame=frame+1
        runtime.update(false,frame/60)
        assert(stats.tick_errors==0,stats.last_error or "tick failed")
    end
    local function bilateral()
        local n=#writes
        step()
        assert(#writes==n+2 and writes[n+1]=="L" and writes[n+2]=="R","incomplete healthy frame")
    end
    bind()
    for _=1,6 do bilateral() end
    local before, calls = #writes,reads
    if kind=="temporary" then
        joints.R_Foot.empty=true
        step()
        assert(#writes==before and errors==0 and stats.active==1 and rebinds==0)
        joints.R_Foot.empty=false
        bilateral()
        return
    elseif kind=="root" then
        root.valid=false
    elseif kind=="epoch" then
        motion.epoch=2
    elseif kind=="motion" then
        motion=new_motion(11,1)
    else
        joints[kind.."_Foot"].valid=false
    end
    for _=1,64 do step() end
    assert(#writes==before and stats.active==0 and not runtime.has_active(),kind..": stale binding")
    if kind=="root" then
        assert(reads==calls and errors==0 and rebinds==0, "retired root was accessed")
        return
    end
    assert(rebinds==1 and errors<=1,kind..": expected a single rebind without repeated exceptions")
    if kind=="epoch" then assert(reads==calls, "old skeleton was accessed") end
    -- Simulate the host completing the requested rebind after new joints become available.
    build_joints()
    bind()
    bilateral()
    assert(stats.active==1 and rebinds==1)
end

for _,test in ipairs({"temporary","root","L","R","motion","epoch"}) do run(test) end
print("PASS adult sole writes, transient pose, actor retirement, ankle validity, Motion replacement and epoch")
