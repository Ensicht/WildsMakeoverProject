-- Independent source checks, followed by a paired replay of the actual
-- preloaded FaceHold and the update_motion / prepare_motion entry points.
local prior, current, dep = assert(arg[1]), assert(arg[2]), assert(arg[3])
local here = arg[0]:match("^(.*[\\/])") or "./"
local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = assert(f:read("a"))
    f:close()
    return s
end
local function replace(s, before, after)
    local i,j = assert(s:find(before,1,true))
    assert(not s:find(before,j+1,true), before)
    return s:sub(1,i-1)..after..s:sub(j+1)
end
local api, hold = "ShapeKeySystem_Core.API", "ShapeKeySystem_Core.FaceHold"
local function files(path)
    return {[api]=read(path.."/"..api..".lua"), [hold]=read(path.."/"..hold..".lua")}
end
local override
local baseline, optimized = files(prior), files(current)
-- The split input shape has its own negative contract tests in the builder.
if arg[4] ~= "split" then
    local E = assert(loadfile(dep.."/src/SksLuaEdit.lua"))()
    local m = read(dep.."/src/SksMechanisms.lua")
    local patch = read(here.."HoldInputsPatch.lua")
    patch = replace(patch,"        count(h, update, v.list, 1)",read(here.."HoldProvider.lua"):gsub("%s+$",""))
    local rules = assert(load(replace(m, "\nreturn M", "\n"..patch.."\nreturn M"),"checks"))()
    local feature = rules.features[#rules.features]
    assert(feature.id=="native_facehold_lists" and feature.after_patches)
    local function check(input, accept)
        local docs, edits = {}, {}
        for name,body in pairs(input) do docs[name]=E.document(body) end
        local ok,reason = pcall(feature.patch,function(k) return docs[k] end,edits)
        assert(ok==accept, reason or "unexpected buffer sharing")
        if not ok then assert(not next(edits)); return end
        for k,doc in pairs(input) do
            local changed=E.render(doc,edits[k])
            assert(changed:gsub("%s+$","")==optimized[k]:gsub("%s+$",""),k)
        end
    end
    check(baseline,true)
    check(optimized,false)
    local seen = "local seen = {}"
    local prefix = "if adapter.hold_faces then list = adapter.hold_faces() end\n"
    local supported = { [api]=baseline[api], [hold]=replace(baseline[hold],seen,prefix..seen) }
    local docs, edits = {}, {}
    for name,body in pairs(supported) do docs[name]=E.document(body) end
    feature.patch(function(k) return docs[k] end,edits)
    override = {}
    for name,body in pairs(supported) do override[name]=E.render(body,edits[name]) end
    assert(override[hold]:find(prefix,1,true))
    for _, line in ipairs({
        "if adapter.hold_faces then list = adapter.hold_faces(list) end\n",
        "if adapter.hold_faces then list = adapter.replace() end\n",
        "saved = list\n"..prefix, "register(list)\n", "list = {}\n",
        "if adapter.hold_faces then targets = adapter.hold_faces() end\n",
    }) do
        check({ [api]=baseline[api], [hold]=replace(baseline[hold],seen,line..seen) }, false)
    end
    local cases = {
        {api,"local ready = {}","local ready = {}; publish(ready)"},
        {api,"local faces, targets = {}, {}","local faces, targets = {}, {}; retain(targets)"},
        {api,'Perf.record("face_hold", timer() - hold_start)','remember(faces);Perf.record("face_hold", timer() - hold_start)'},
        {api,"FaceHold.update(SKS.adapter, faces, targets)","FaceHold.update(SKS.adapter, faces, targets, options)"},
        {hold,"function H.update(adapter, list, targets)","function H.update(adapter, list, targets, context)"},
        {hold,"pcall(update_face, adapter, face, addr, targets)","pcall(update_face, adapter, face, addr, targets); retained=seen"},
        {hold,"local sig = targets_sig(passed)","keep(passed);local sig = targets_sig(passed)"},
        {hold,"e.targets = resolve_targets(targets, e.joints)","e.observed=targets;e.targets = resolve_targets(targets, e.joints)"},
        {hold,"local function resolve_targets(targets, joints)","local function resolve_targets(targets, joints) retain(targets)"},
        {hold,"local function targets_sig(targets)","local function targets_sig(targets) store(targets)"},
    }
    for _,case in ipairs(cases) do
        local src={[api]=baseline[api],[hold]=baseline[hold]}
        src[case[1]]=replace(src[case[1]],case[2],case[3])
        check(src,false)
    end
    print("PASS generated modules, no duplicate patch, "..#cases.." unrecognized producers and consumers unchanged")
end
local function up(f,k)
    for i=1,200 do
        local key,x=debug.getupvalue(f,i)
        if not key or key==k then return x end
    end
end
local function nothing() end
local function world(src,events)
    local C={frame=0,rigs={}}
    local w={cfg={enabled=true,hold_face_bones=true}, C=C, writes=0, reads=0, formats=0, starts=0}
    local function trace(kind,n)
        if events then events[#events+1]=kind.."/"..tostring(n) end
    end
    local types={}
    local function vector(x,y,z) return {x=x,y=y,z=z} end
    local function quat(q,x,y,z) return {x=x,y=y,z=z,w=q} end
    for i,key in ipairs({"Position","Rotation","Scale"}) do
        types["get_Local"..key]={call=function(_,j)
            w.reads=w.reads+1
            trace("read"..key,j.id)
            return j[i]
        end}
        types["get_BaseLocal"..key]=types["get_Local"..key]
        types["set_Local"..key]={call=function(_,j,x)
            trace("write"..key,j.id)
            if j.fault then j.fault=nil; error("missing joint",0) end
            w.writes=w.writes+1
            j[i]=x
        end}
    end
    local function joint(id)
        return {vector(id,0,0),quat(1,0,0,0),vector(1,1,1),id=id,get_address=function(j) return j.id end}
    end
    local state={settings={},debug={}}
    local l={f=function(fmt,...)
        w.formats=w.formats+1
        return string.format(fmt,...)
    end}
    local SKS={adapter={id="mhwilds",expression_joints=function(face)
        trace("capture",face.id)
        w.starts=w.starts+1
        return face.joints
    end,face_layers=function(face) return face.layers end}}
    w.adapter=SKS.adapter
    local batch={record_pose_reader=nothing,hold=nothing,restore=nothing,reapply=nothing,materialize=nothing,
        initial_sample=nothing,near_neutral=nothing,restore_initial=nothing}
    local env=setmetatable({
        sdk={find_type_definition=function() return {get_method=function(_,k) return types[k] end} end},
        Vector3f={new=vector},Quaternion={new=quat},
        require=function(name)
            if name=="ShapeKeySystem_Core.I18n" then return l end
            if name=="WMPDependencyCompatibility.SksCompanion" then return {} end
            assert(name=="WMPDependencyCompatibility.SksAnimatedPoseBatch",name)
            return batch
        end
    },{__index=_G})
    local H=assert(load(src[hold],"@holder","t",env))()
    w.H=H
    env.C,env.SKS,env.cfg,env.state=C,SKS,w.cfg,state
    env.FaceHold,env.I18n,env.Perf,env.Guard=H,l,{record=nothing},{STABLE_FRAMES=3}
    env.build_settings_state=function() state.settings.hold_status=H.status end
    env.__wmp_sks={allow_rig=function(r) return not r.deny end}
    env.__wmp_sks_view={allow_hold=function(r) return not r.pause end}
    env.timer=function()
        if w.timer then local f=w.timer;w.timer=nil;f() end
        return 0
    end
    local body=src[api]
    local first=body:find("local __wmp_inputs\n",1,true) or assert(body:find("local function update_hold()",1,true))
    local last=assert(body:find("function SKS.tick()",first,true))
    assert(load(body:sub(first,last-1),"@motion","t",env))()
    local collect=assert(up(SKS.update_motion,"update_hold"))
    function w.check()
        local free=up(collect,"__wmp_inputs")
        if free then for i=1,3 do assert(not next(free[i])) end end
        local seen=up(H.update,"__wmp_seen_spare")
        assert(not seen or not next(seen))
        return free
    end
    function w.new(id,n)
        local face={id=id,joints={{name="Jaw",joint=joint(id)}}}
        function face:get_address()
            trace("face",self.id)
            if self.event then local f=self.event;self.event=nil;f() end
            if self.bad then error("missing face",0) end
            return self.id
        end
        local layer={rate=1}
        function layer:call(op,x)
            if op=="get_BlendRate" then return self.rate end
            self.rate=x
            trace("rate"..tostring(x),id)
        end
        face.layers={layer}
        local rig={primary=n~=nil,face=face,targets={}}
        for i=1,n or 0 do
            local mesh={id=id*100+i,part=joint(10000+id*10+i)}
            function mesh:get_address()
                trace("mesh",self.id)
                if self.bad then error("missing mesh",0) end
                return self.id
            end
            function mesh:call(k)
                if k=="get_GameObject" or k=="get_Transform" then return self end
                assert(k=="getJointByName(System.String)")
                trace("resolve",self.id)
                return self.part
            end
            rig.targets[i]={name="target"..i,mesh=mesh,stable=3}
        end
        return rig
    end
    function w.step()
        C.frame=C.frame+1
        C.held_frame=C.frame
        SKS.prepare_motion()
        SKS.update_motion()
        H.reapply()
        trace("status",H.status)
        trace("settings",state.settings.hold_status)
    end
    function w.pump(n) for _=1,n do w.step() end end
    return w
end

if override then
    local w=world(override)
    local a,b=w.new(112),w.new(245)
    w.H.watch({"Jaw"})
    w.C.rigs={a}
    local list={b.face}
    local calls=0
    w.adapter.hold_faces=function()
        calls=calls+1
        return list
    end
    w.pump(14)
    assert(w.H.pose(245,"Jaw") and not w.H.pose(112,"Jaw"))
    assert(calls>0 and #list==1 and list[1]==b.face)
    assert(w.check())
    w.adapter.hold_faces=nil
    w.pump(14)
    assert(w.H.pose(112,"Jaw") and not w.H.pose(245,"Jaw"))
    assert(#list==1 and list[1]==b.face and w.check())
    print("PASS FaceHold accepts optional adapter list; preserves its contents and restores normal routing")
end
local function exercise(src)
    local events={}
    local w=world(src,events)
    local c,h=w.C,w.H
    local weak=setmetatable({},{__mode="v"})
    local function cases()
        local a,b,d=w.new(1,3),w.new(2),w.new(3)
        local same=w.new(4,1)
        same.face=a.face
        weak[1],weak[2],weak[3]=a.face,b.face,a.targets[1].mesh
        weak[4],weak[5]=same.targets[1],same.targets[1].mesh
        c.rigs={a,b,d}
        d.deny=true
        a.targets[3].stable=2
        h.watch({"Jaw"})
        w.pump(6)
        assert(w.starts==2 and h.pose(1,"Jaw") and h.pose(2,"Jaw") and not h.pose(3,"Jaw"))
        local buf=w.check()
        if src==optimized then assert(buf) end
        w.step()
        assert(buf==w.check())
        a.targets[3].stable=3
        w.pump(5)
        assert(w.starts==3)
        local r=a.targets
        r[1],r[3]=r[3],r[1]
        w.pump(5)
        assert(w.starts==4)
        r[1].mesh.bad=true
        w.pump(5)
        assert(w.starts==5)
        r[1].mesh.bad=nil
        b.pause=true
        c.rigs={b,a,same}
        same.targets[1].stable=0
        w.pump(6)
        assert(w.starts==6 and not h.pose(2,"Jaw"))
        same.targets[1].stable=4
        w.pump(6)
        assert(w.starts==7)
        c.rigs={a,b}
        b.pause=nil
        d.deny=nil
        a.face.event=function()
            local outer=c.rigs
            c.rigs={d}
            w.step()
            c.rigs=outer
        end
        w.pump(6)
        assert(h.pose(1,"Jaw") and h.pose(2,"Jaw") and not h.pose(3,"Jaw"))
        a.face.joints[1].joint.fault=true
        w.step()
        w.pump(3)
        b.face.bad=true
        w.step()
        assert(not w.check())
        b.face.bad=nil
        w.pump(6)
        assert(h.pose(2,"Jaw"))
        -- Override at the last possible moment and retain all three input lists.
        local real,retained=h.update,{}
        w.timer=function()
            h.update=function(adapter,faces,targets,...)
                assert(select("#",...)==0)
                retained[#retained+1]={faces,targets,targets[1]}
                real(adapter,faces,targets)
            end
        end
        w.step()
        assert(not w.check())
        c.rigs={b}
        w.step()
        local first,second=retained[1],retained[2]
        assert(first[1]~=second[1] and first[2]~=second[2] and first[1][1]==a.face and first[1][2]==b.face)
        assert(first[2][1]==first[3] and first[3][1]==r[1] and second[1][1]==b.face)
        h.update=real
        c.rigs={a}
        w.pump(6)
        w.cfg.hold_face_bones=false
        w.step()
        assert(not h.active())
        w.cfg.hold_face_bones=true
        c.rigs={same,a,b}
        w.pump(6)
        w.check()
        c.rigs={}
        w.step()
        h.release(true)
    end
    cases()
    collectgarbage()
    collectgarbage()
    assert(next(weak)==nil and not h.active(),"retained a face or a target")
    w.check()
    return table.concat(events,"\n"),#events
end
local old,n=exercise(baseline)
local updated=exercise(optimized)
assert(old==updated, "sequence drift")
print("PASS "..n.." ordered events, same-address primary, filters, target churn, reentry, errors, override, no retained actors")
-- Churn sparse addresses through a small live set. Reuse the same face address
-- only after the author's prune ran. Weak keys cover every primary list as well.
local function churn(src)
    local w=world(src)
    local weak=setmetatable({},{__mode="k"})
    local function replace_slot(i)
        local index=(i-1)%16+1
        local id=0x12f030cc000+(((i-1)%32)+1)*4096
        local rig=w.new(id, i%4==0 and 3 or nil)
        weak[rig],weak[rig.face],weak[rig.face.joints[1].joint]=true,true,true
        for _,t in ipairs(rig.targets) do weak[t],weak[t.mesh]=true,true end
        w.C.rigs[index]=rig
    end
    for i=1,128 do
        replace_slot(i)
        w.pump(4)
        w.check()
    end
    assert(w.starts==128)
    w.C.rigs={}
    w.step()
    assert(not w.H.active())
    collectgarbage();collectgarbage()
    assert(next(weak)==nil,"churn retained an actor, joint or target")
    return w
end
local a,b=churn(baseline),churn(optimized)
assert(a.writes==b.writes and a.reads==b.reads and a.formats==b.formats)
print(("PASS 128 replacements, reused sparse addresses, %d reads, %d writes, no retained actors"):format(a.reads,a.writes))
local function measure(src,size,primary)
    local w=world(src)
    for i=1,size do w.C.rigs[i]=w.new(0x12f030cc000+i*4096,i==1 and primary or nil) end
    w.pump(12)
    assert(w.starts==size and w.H.active() and not w.H.capturing())
    collectgarbage();collectgarbage();collectgarbage("stop")
    local begin=collectgarbage("count")
    w.pump(192)
    local bytes=(collectgarbage("count")-begin)*1024
    collectgarbage("restart")
    assert(w.starts==size)
    w.check()
    return bytes/192,w
end
for _,case in ipairs({{1,0},{1,4},{14},{16,1},{17,3},{24,5}}) do
    local before,left=measure(baseline,table.unpack(case))
    local after,right=measure(optimized,table.unpack(case))
    assert(before>after and left.reads==right.reads and left.writes==right.writes
        and left.formats==right.formats and left.H.status==right.H.status and left.writes>0)
    print(("HOLD actors=%d targets=%d frames=192 bytes_per_frame=%.1f->%.1f reads=%d writes=%d"):format(
        case[1],case[2] or 0,before,after,right.reads,right.writes))
end
