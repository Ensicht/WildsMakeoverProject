-- Exercise the actual preloaded FaceHold and batch helper. Only game handles and
-- the C entry points are stand-ins. No measurement here is an in-game timing.
local supplied = ...
local function run(code, mode)
    local count = {valid=0, reads=0, writes=0, retired=0, batched=0}
    local env = setmetatable({}, {__index=_G})
    env._G=env
    env.log={info=function(s)
        if s:find("[WMP HoldProbe]",1,true) then count.diag=(count.diag or "")..s.."\n" end
    end}
    local function vec(x,y,z) return {x=x,y=y,z=z} end
    local function quat(w,x,y,z) return {w=w,x=x,y=y,z=z} end
    env.Vector3f, env.Quaternion = {new=vec},{new=quat}
    local neutral={vec(0,0,0),quat(1,0,0,0),vec(1,1,1)}
    local row=string.pack("<ffffffffff",0,0,0,0,0,0,1,1,1,1)
    local function key(self) return self end
    local function joint() return {valid=true,get_address=key} end
    local function face(id)
        local x={id=id,get_address=function(self) return self.id end,list={}}
        for i=1,158 do x.list[i]={joint=joint(),name="J"..i} end
        x.layer={rate=.75, call=function(self,m,v)
            if m=="get_BlendRate" then return self.rate end
            assert(m=="set_BlendRate(System.Single)")
            self.rate=v
        end}
        return x
    end
    local current=face(101)
    local layer=current.layer
    local other=face(202)
    local adapter={id=mode=="other" and "other" or "mhwilds",
        expression_joints=function(f)
            if f.id==101 then count.scans=(count.scans or 0)+1 end
            return f.list
        end,
        face_layers=function(f) return {f.layer} end}
    local target=joint()
    local target_mesh={get_address=function() return 303 end}
    function target_mesh:call(m,name)
        if m=="get_GameObject" or m=="get_Transform" then return self end
        if m=="getJointByName(System.String)" and name=="J1" then return target end
    end
    local targets=mode=="target" and {[101]={{mesh=target_mesh,name="body"}}} or nil
    local methods={}
    local function get(j)
        if not j.valid then count.reads=count.reads+1;error("stale getter") end
    end
    local function set(j)
        if not j.valid then count.writes=count.writes+1;error("stale setter") end
        if j==target then count.target=(count.target or 0)+1 end
    end
    for k,name in ipairs({"Position","Rotation","Scale"}) do
        methods["get_Local"..name]={call=function(_,j) get(j); return neutral[k] end}
        methods["get_BaseLocal"..name]={call=function(_,j) get(j); return neutral[k] end}
        methods["set_Local"..name]={call=function(_,j) set(j) end}
    end
    if mode~="missing" then
        methods.get_Valid={
            is_static=function() return false end, get_num_params=function() return 0 end,
            get_return_type=function() return {get_full_name=function() return "System.Boolean" end} end,
            call=function(_,j)
                count.valid=count.valid+1
                if j.probe=="throws" then error("transient SDK failure") end
                if j.probe=="unknown" then return nil end
                return j.valid
            end}
    end
    env.sdk={to_ptr=function(j)return j end,
        find_type_definition=function(name)
            assert(name=="via.Joint")
            return {get_method=function(_,s)return methods[s]end}
        end}
    local native={
        validate=function() return true end,from_bytes=function(s)return s end,
        near=function(a,b) return a==b end, equal=function(a,b) return a==b end,
        at=function(s,i) return string.unpack("<ffffffffff",s,(i-1)*40+1) end,
        capture=function(p) for _,j in ipairs(p) do get(j) end;return row:rep(#p) end,
        apply=function(p,_,_,restore,check)
            count.batched=count.batched+1
            local ok=true
            for _,j in ipairs(p) do
                for k=1,3 do
                    if check and not pcall(get,j) then
                        local sent=pcall(set,j)
                        if not sent then ok=false; if not restore then return false end end
                    end
                end
            end
            return ok
        end,
    }
    env.sks_void_setter={bind_animated_pose_batch=function()return native end}
    env.require=function(name)
        if name=="ShapeKeySystem_Core.I18n" then return {f=string.format} end
        if name=="WMPDependencyCompatibility.SksCompanion" then return {} end
        assert(name=="WMPDependencyCompatibility.SksAnimatedPoseBatch",name)
        return assert(load(supplied.helper,"=batch","t",env))()
    end
    local h=assert(load(code,"=face","t",env))()
    h.watch({"J1"})
    local function step()
        local prior_live=h.pose(101,"J1")
        h.prepare()
        if prior_live and not h.pose(101,"J1") then count.retired=count.retired+1 end
        h.update(adapter,{current,other},targets)
        h.reapply()
    end
    step()
    assert(layer.rate==0 and other.layer.rate==0)
    if mode=="early" or mode=="early_unload" then
        for _,item in ipairs(current.list) do item.joint.valid=false end
        current.list={}
        if mode=="early" then
            h.update(adapter,{current,other},targets)
            assert(layer.rate==.75 and other.layer.rate==0)
        end
        h.release(true)
        assert(count.reads==0 and count.writes==0 and layer.rate==.75 and other.layer.rate==.75)
        return count
    end
    if mode=="capture" then
        h.release(true)
        assert(layer.rate==.75 and other.layer.rate==.75 and not h.active() and count.retired==0)
        return count
    end
    for i=1,7 do step() end
    assert(h.pose(101,"J1") and h.pose(202,"J1") and layer.rate==.75 and count.batched>0)
    local prior=count.valid
    step()
    if mode=="dead" or mode=="renew" then assert(count.valid-prior==(supplied.interphase and 4 or 2),"one lead check per guarded phase and held face") end
    local between=mode=="between" or mode=="empty" or mode=="unload" or mode=="removed"
    if between then h.prepare() end
    count.target=0
    for _,r in ipairs(current.list) do r.joint.valid=false end
    if between then
        if mode=="unload" then
            h.release(true)
            assert(not h.active() and count.writes==0 and count.reads==0)
            return count
        end
        if mode=="empty" then current.list={} end
        local scans=count.scans
        h.update(adapter,mode=="removed" and {other} or {current,other},targets)
        h.reapply()
        assert(not h.pose(101,"J1") and h.pose(202,"J1"),"retired face must be isolated")
        if mode=="empty" then
            for _=1,16 do step() end
            assert(count.scans==scans+1,"a missing skeleton was fully enumerated every frame")
            current=face(101)
            for _=1,44 do step() end
            assert(h.pose(101,"J1") and count.scans==scans+2 and current.layer.rate==.75,
                   "fresh face at the same address did not rebind exactly once")
        end
        h.release(true)
        assert(not h.active() and count.writes==0 and count.reads==0)
        return count
    end
    if mode=="partial" then current.list[157].joint.valid=true end
    if mode=="unknown" then current.list[1].joint.probe="unknown" end
    if mode=="throws" then current.list[128].joint.probe="throws" end
    if mode=="probe_late" then current.list[149].joint.probe="unknown" end
    step()
    assert(h.pose(202,"J1") and other.layer.rate==.75,"unrelated face affected")
    if mode=="baseline" then
        assert(count.reads==474 and count.writes==1422 and count.retired==0,
            ("expected observed 1896 failure sequence, got %d + %d"):format(count.reads,count.writes))
        h.forget(101)
    elseif mode=="dead" or mode=="renew" or mode=="forget" or mode=="unseen" then
        assert(count.reads==0 and count.writes==0 and count.retired==1 and not h.pose(101,"J1"))
        if mode=="renew" then
            step()
            assert(count.reads==0 and count.writes==0 and count.retired==1)
            current=face(101)
            current.list[23].joint.probe="unknown"
            step()
            assert(current.layer.rate==.75 and not h.pose(101,"J1"))
            current.list[23].joint.probe=nil
            step()
            assert(current.layer.rate==0)
            for i=1,6 do step() end
            assert(h.pose(101,"J1") and current.layer.rate==.75 and count.retired==1)
        elseif mode=="forget" then h.forget(101)
        elseif mode=="unseen" then h.update(adapter,{other},nil) end
    else
        assert(count.retired==0 and count.reads>0 and count.writes>0,
            "unknown, mixed, other game, or target-owning state was discarded")
        if mode=="target" then assert(count.target==3 and layer.rate==.75) end
        h.forget(101)
    end
    h.release(true)
    assert(layer.rate==.75 and other.layer.rate==.75 and not h.active())
    if count.retired>0 then assert(count.reads==0 and count.writes==0) end
    return count
end

local base=run(supplied.previous,"baseline")
print("BASELINE native restore + two Lua retries: "..base.reads.." failed reads, "..base.writes.." failed writes")
for _,mode in ipairs({"dead","renew","unseen","forget","partial","unknown","throws","probe_late","missing","other","target","capture"}) do
    local t=run(supplied.transformed,mode)
    print(("PASS %s invalid reads/writes %d/%d retired=%d"):format(mode,t.reads,t.writes,t.retired))
end

if supplied.interphase then
    for _,mode in ipairs({"between","empty","unload","removed","early","early_unload"}) do
        local t=run(supplied.transformed,mode)
        print(("PASS %s invalid reads/writes %d/%d"):format(mode,t.reads,t.writes))
    end
end
