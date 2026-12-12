-- Run with lua -E TestSignatureWalk.lua test5.Adapter.lua candidate.Adapter.lua
-- Offline only. Both inputs are complete preloaded Wilds adapters, not fragments.
-- No SDK or game files are loaded. Timings include the Lua SDK stand-ins.
assert(#arg == 2 or (#arg == 3 and arg[3] == "--workspace"), "expected paths to test5 and candidate preloaded Wilds Adapter.lua")
local function adapter(path)
    local modules = {
        ["ShapeKeySystem_Games.FaceMirror"] = {new=function(def) return def end},
        ["ShapeKeySystem_Core.MotionScan"] = {new=function() return {} end},
        ["ShapeKeySystem_Core.Perf"] = {reporter=function() end},
        ["WMPDependencyCompatibility.SksWildsActorParts"] = {identify=function() end},
    }
    local sdk = {typeof=function(t) assert(t=="via.render.Mesh"); return t end}
    local env = {sdk=sdk, require=function(n) return modules[n] or {} end,
        pairs=pairs, ipairs=ipairs, next=next, pcall=pcall, xpcall=xpcall, rawget=rawget,
        error=error, type=type, tostring=tostring, tonumber=tonumber, assert=assert,
        table=table, string=string, math=math, setmetatable=setmetatable, select=select}
    env._G=env
    local A = assert(loadfile(path,"t",env))()
    assert(A.id=="mhwilds" and type(A.signature)=="function" and type(A.face_root)=="function")
    return A
end

local function blank()
    return {child=0,next=0,address=0,component=0,channel=0,resource=0,path=0,calls=0,errors=0}
end

local function world(path, record)
    local A=adapter(path)
    local count,events=blank(),{}
    local origin=0
    local weak=setmetatable({}, {__mode="k"})
    local serial=0
    local function hold(t)
        serial=serial+1
        t.generation=serial
        if record then weak[t]=true end
        return t
    end
    local function log(kind,s,detail)
        events[#events+1]=table.concat({origin,kind,s.generation,s.addr,tostring(detail)},"/")
    end
    local function interrupt(obj,op)
        if obj.nested and obj.when==op then
            local nested=obj.nested
            obj.nested=nil
            nested()
        end
        if obj.fault==op then
            if record then log("throw",obj,op) end
            if not obj.permanent then obj.fault=nil end
            error("intentional "..op,0)
        end
    end
    local function address(self)
        count.address=count.address+1
        if record then log(self.mesh_object and "mesh_address" or "address",self,self.addr) end
        if self.fault or self.nested then interrupt(self,"address") end
        return self.addr
    end
    local function call(self,op,param)
        if self.fault or self.nested then interrupt(self,op) end
        if op=="get_Child" then count.child=count.child+1; return self.first end
        if op=="get_Next" then count.next=count.next+1; return self.after end
        if op=="get_Parent" then return self.parent end
        if op=="get_GameObject" then return self end
        if op=="get_Name" then return self.name end
        if op=="getComponent(System.Type)" then
            assert(param=="via.render.Mesh")
            count.component=count.component+1
            if record then log("component",self,self.mesh and self.mesh.generation) end
            return self.mesh
        end
        if op=="get_BlendShapeChannelNum" then
            count.channel=count.channel+1
            if record then log("channel",self,self.n) end
            return self.n
        end
        if op=="getMesh" then
            count.resource=count.resource+1
            if record then log("resource",self,self.resource and self.resource.generation) end
            return self.resource
        end
        if op=="get_ResourcePath" then
            count.path=count.path+1
            if record then log("path",self,self.path) end
            return self.path
        end
        error("unexpected SDK call "..op,0)
    end
    local function mesh(addr,n,path)
        local resource=hold{addr=addr+32,path=path or ("slot_"..addr..".mesh"),call=call}
        return hold{mesh_object=true,addr=addr,call=call,get_address=address,n=n,resource=resource}
    end
    local function node(addr,name)
        return hold{addr=addr,call=call,get_address=address,name=name}
    end
    local function attach(root,children)
        root.first=children[1]
        root.nodes=children
        for i,n in ipairs(children) do n.parent=root;n.after=children[i+1] end
    end
    local function hunter(i,size)
        local addr=0x100000000+i*65536
        local root=node(addr,"Player_Replica_"..i)
        local children={}
        for j=1,size do
            local name
            if j==1 then name="Player_Face_"..i
            elseif j<=6 then name=("ch0%d_027_301%d"):format(2+(j%2),j-1)
            elseif j==7 and i%4==0 then name="ch00_507_0000"
            else name="Other_"..j end
            local child=node(addr+j*128,name)
            if j>=2 and j<=6 then
                child.mesh=mesh(child.addr+16,(j==3 and i%5==0) and 48 or 0)
            end
            children[j]=child
        end
        attach(root,children)
        return root
    end
    local function npc(i)
        local root=hunter(i,5)
        root.name="NPC101_00_003"
        local face=root.first
        face.name="ch00_507_0000"
        face.mesh=mesh(face.addr+16,12)
        local nested=hunter(i+1,4)
        nested.nodes[2].mesh.n=24
        attach(root.nodes[4],{nested})
        assert(A.face_root(face)==root)
        return root
    end
    local function crowd(n)
        local roots={}
        for i=1,n do roots[i]=hunter(i,10+(i-1)%11) end
        return roots
    end
    local function scan(root,label,expect_error)
        local parent=origin
        count.calls=count.calls+1
        origin=count.calls
        log("begin",root,label)
        local ok,v=pcall(A.signature,root)
        if ok then assert(type(v)=="string",label)
        else count.errors=count.errors+1 end
        log(ok and "sig" or "error",root,v)
        assert(ok == (not expect_error),label.." => "..tostring(v))
        origin=parent
        return v
    end
    local function clear()
        for k in pairs(count) do count[k]=0 end
    end
    return {A=A,weak=weak,counts=count,events=events,hunter=hunter,mesh=mesh,
        npc=npc,crowd=crowd,scan=scan,attach=attach,clear=clear}
end

local function verify_release(w,name)
    collectgarbage("collect")
    collectgarbage("collect")
    local pinned=0
    for _ in pairs(w.weak) do pinned=pinned+1 end
    assert(pinned==0,name.." pinned "..pinned.." mock transforms, meshes or resources")
    assert(type(w.A.signature)=="function") -- adapter must still be alive
end

local function compare(name,run)
    local a,b=world(arg[1],true),world(arg[2],true)
    run(a)
    run(b)
    local n=math.max(#a.events,#b.events)
    for i=1,n do
        if a.events[i]~=b.events[i] then
            error(("%s event %d mismatch\n  old %s\n  new %s"):format(
                  name,i,tostring(a.events[i]),tostring(b.events[i])),0)
        end
    end
    local x,y=a.counts,b.counts
    for k,v in pairs(x) do
        if k=="child" or k=="next" then assert(y[k]<=v,name.." more "..k)
        else assert(y[k]==v,name.." differs "..k) end
    end
    verify_release(a,name.." test5")
    verify_release(b,name.." candidate")
    print(("PASS %s calls=%d errors=%d ordered_events=%d address=%d component=%d channel=%d resource=%d path=%d child=%d->%d next=%d->%d retained=0")
        :format(name,x.calls,x.errors,n,x.address,x.component,x.channel,x.resource,x.path,x.child,y.child,x.next,y.next))
end

local function rebuild(w,n)
    local roots=w.crowd(n)
    local function pass(tag)
        for _,v in ipairs(roots) do w.scan(v,tag) end
    end
    pass("cold")
    pass("same")
    roots[1].nodes[3].mesh.n=48
    roots[2].nodes[4].mesh=nil
    roots[5].nodes[3].mesh.n=0
    pass("late channels, disappearing slot")
    local ch=roots[2].nodes[4]
    ch.mesh=w.mesh(ch.addr+16,48)
    roots[6].nodes[2].name="ch03_027_0012"
    roots[7].nodes[5].mesh=w.mesh(roots[7].nodes[5].mesh.addr,36,"replacement.mesh")
    roots[8]=w.hunter(8,17)
    local kids=roots[9].nodes
    kids[2],kids[3]=kids[3],kids[2]
    w.attach(roots[9],kids)
    pass("replacement, rename and reorder")
    for i=1,8 do
        local index=(i%3)+10
        roots[index]=w.hunter(index,12+i%4)
        roots[index].nodes[3].mesh.n=i%2==0 and 0 or 48
        w.scan(roots[index],"rapid rebuild")
    end
    pass("post rebuild")
end

for _,size in ipairs({80,85}) do
    compare("crowd_"..size,function(w) rebuild(w,size) end)
end

compare("six_hit_cadence",function(w)
    local root=w.hunter(3,15)
    local sig=w.scan(root,"start")
    local queries=w.counts.component
    assert(queries==5 and sig:find("ch03_027_3012#0",1,true))
    root.nodes[3].mesh.n=48
    for i=1,6 do assert(w.scan(root,"fast")==sig and w.counts.component==queries) end
    local present=w.scan(root,"full")
    assert(present~=sig and w.counts.component==2*queries)
    root.nodes[3].mesh=w.mesh(root.nodes[3].mesh.addr,17,"other.mesh")
    for i=1,7 do assert(w.scan(root,"same address, positive count")==present) end
    assert(w.counts.component==3*queries)
    root.nodes[2].mesh=nil
    root.nodes[2].addr=root.nodes[2].addr+1
    local missing=w.scan(root,"mesh nil")
    root.nodes[2].mesh=w.mesh(root.nodes[2].addr+16,42)
    for i=1,7 do assert(w.scan(root,"late resource")==missing) end
    assert(w.counts.component==5*queries)
    w.attach(root,{})
    assert(w.scan(root,"empty")=="")
    assert(w.scan(root,"still empty")=="")
    w.attach(root,w.hunter(8,12).nodes)
    assert(w.scan(root,"repopulated")~="")
end)

compare("bounds_and_npc",function(w)
    for _,size in ipairs({0,1,2,10,20,32,64,512,513}) do
        local root=w.hunter(size+1,size)
        assert(w.scan(root,"boundary")==w.scan(root,"boundary again"))
    end
    local str=w.hunter(888,11)
    str.nodes[5].addr="late_string"
    w.scan(str,"mixed type")
    w.scan(str,"mixed type same")
    local root=w.npc(1000)
    assert(w.scan(root,"named NPC"):find("face@",1,true))
    local slot=root.nodes[4].first.nodes[2]
    slot.mesh=w.mesh(slot.mesh.addr,24,"new.mesh")
    for i=1,7 do w.scan(root,"nested NPC replacement") end
    slot.addr=slot.addr+7
    w.scan(root,"nested NPC child changed")
    root.first.addr=root.first.addr+3
    assert(w.A.face_root(root.first)==root)
    w.scan(root,"new face")
end)

compare("nested",function(w)
    local function nested(root,object,op,other,fail)
        object.when=op
        object.nested=function()
            if fail then other.nodes[3].mesh.fault="get_BlendShapeChannelNum" end
            w.scan(other,"inner",fail)
        end
        w.scan(root,"outer")
        assert(object.nested==nil,op.." nesting not exercised")
        w.scan(other,"after inner")
        w.scan(root,"after outer")
    end
    local r,s=w.hunter(20,18), w.hunter(21,11)
    nested(r,r.nodes[8],"address",s)
    r.nodes[8].addr=r.nodes[8].addr+1
    nested(r,r.nodes[2],"get_Name",w.hunter(23,12))
    r.nodes[9].addr=r.nodes[9].addr+1
    nested(r,r.nodes[4],"getComponent(System.Type)",w.hunter(24,20),true)
    local q=w.hunter(25,14)
    nested(q,q.first,"get_Next",q)
    local x,y,z=w.hunter(30,19),w.hunter(31,11),w.hunter(32,15)
    y.nodes[3].when="address"
    y.nodes[3].nested=function() w.scan(z,"third level") end
    nested(x,x.nodes[5].mesh,"get_BlendShapeChannelNum",y)
    assert(not y.nodes[3].nested)
end)

local cases={
    {"root","address"}, {"child","address"}, {"root","get_Child"},
    {"child","get_Next"}, {"child","get_Name"}, {"child","get_GameObject"},
    {"child","getComponent(System.Type)",true}, {"mesh","get_BlendShapeChannelNum",true},
    {"child","get_Next",true,true}, {"root","get_Child",true,true},
    {"npc","getMesh",true}, {"resource","get_ResourcePath",true},
}
for i,test in ipairs(cases) do
    compare("fault_"..i.."_"..test[2],function(w)
        local named=test[1]=="resource" or test[1]=="npc"
        local r=named and w.npc(888) or w.hunter(888,16)
        local t=({root=r,child=r.nodes[3],mesh=r.nodes[3].mesh,npc=r.first.mesh,
                  resource=named and r.first.mesh.resource})[test[1]]
        t.fault,t.permanent=test[2],test[4]
        w.scan(r,"fault",test[3])
        assert(t.fault==nil or test[4],"unreached fault")
        -- A throwing traversal must not pin objects, even before a successful retry.
        t,r=nil,nil
        verify_release(w,"fault "..i)
        local fresh=named and w.npc(888) or w.hunter(888,13)
        w.scan(fresh,"recovery")
        w.scan(fresh,"next fast check")
    end)
end


compare("nested_topology",function(w)
    local r=w.hunter(600,12)
    local nested=w.hunter(601,13)
    r.when="address"
    r.nested=function()
        w.scan(nested,"nested on final root address")
        w.attach(r,w.hunter(602,11).nodes)
    end
    w.scan(r,"parent rebuilt during nested read")
    w.scan(r,"after nested rebuild")
end)

compare("second_pass_topology",function(w)
    local r=w.hunter(620,16)
    local first=r.nodes[2]
    first.when="getComponent(System.Type)"
    first.nested=function()
        w.scan(w.hunter(621,12),"nested on component read")
        first.after=w.hunter(622,15).first
    end
    w.scan(r,"next pointer changed during slow path")
    assert(not first.nested)
    w.scan(r,"remaining chain")
end)

compare("public_filter_override",function(w)
    local r=w.hunter(640,16)
    local old=w.A.is_part
    local calls=0
    w.A.is_part=function(name)
        calls=calls+1
        if calls==1 then r.nodes[2].after=w.hunter(641,15).first end
        return old(name)
    end
    w.scan(r,"third-party part filter mutates topology")
    assert(calls>1)
    w.A.is_part=old
    w.scan(r,"restored filter")
end)


compare("reuse_mixed_order",function(w)
    -- Exercise wraparound while interleaving 16-slot hot sets with cold fills.
    -- Retired vectors must never alias an entry that is still in the cache.
    local roots=w.crowd(85)
    for round=1,24 do
        local active=(round%3==1) and 16 or (round%3==2 and 17 or 31)
        for i=1,active do
            local index=((i*7+round*13)%active)+1
            local r=roots[index]
            if (round+i)%6==0 then
                local ch=r.nodes[2]
                ch.addr=ch.addr+1
                ch.mesh.n=(ch.mesh.n==0) and 48 or 0
            end
            w.scan(r,"mixed cold and hot")
            if i%5==0 then w.scan(r,"direct cache hit") end
            if i%7==0 then w.scan(roots[40+round],"late outlier") end
        end
        local last=roots[85]
        for j=1,8 do w.scan(last,"boundary reuse") end
    end
end)

local function measure(w,roots,rounds)
    local sig=w.A.signature
    local checksum=0
    w.clear()
    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")
    local heap=collectgarbage("count")
    local start=os.clock()
    for j=1,rounds do
        for i=1,#roots do checksum=checksum+#sig(roots[i]) end
    end
    local elapsed=os.clock()-start
    local bytes=math.floor((collectgarbage("count")-heap)*1024+.5)
    collectgarbage("restart")
    return {bytes=bytes,ms=math.floor(elapsed*1000000+.5)/1000,checksum=checksum}
end

if arg[3] == "--workspace" then
    -- Same forced full-check cadence. Include the first root that exceeds the native cache.
    compare("npc_owner_change_nested", function(w)
        local root,other=w.npc(456),w.npc(123)
        local function arm(target,op)
            target.when=op
            target.nested=function()
                w.scan(other,"nested")
                root.first.addr=root.first.addr+5
                assert(w.A.face_root(root.first)==root)
                root.nodes[4].first=w.npc(332)
            end
            root.addr=root.addr+1
            w.scan(root,"replacement")
            assert(not target.nested)
            w.scan(root,"recovered")
        end
        arm(root.first,"address")
        arm(root.nodes[2],"getComponent(System.Type)")
        arm(root.first.mesh,"get_BlendShapeChannelNum")
        root.first.mesh.fault="getMesh"
        root.addr=root.addr+1
        w.scan(root,"retired",true)
        w.scan(root,"rebound")
    end)
    compare("npc_inplace_mesh_address", function(w)
        local r=w.npc(324)
        local original=w.scan(r,"base")
        r.first.mesh=w.mesh(r.first.mesh.addr,22,"other")
        for i=1,6 do assert(original==w.scan(r,"reuse")) end
        local next_sig=w.scan(r,"due")
        assert(original~=next_sig and next_sig:find("other",1,true))
        r.first.mesh.n=0
        for i=1,6 do assert(next_sig==w.scan(r,"still cached")) end
        assert(next_sig~=w.scan(r,"again"))
        r.first.addr=r.first.addr+77
        assert(w.A.face_root(r.first)==r)
        w.scan(r,"replaced")
    end)
    compare("owner_eviction_reentry",function(w)
        local roots={}
        for i=1,20 do roots[i]=w.npc(20*i) end
        local r=roots[1]
        for i=1,7 do w.scan(r,"prime") end
        local t=r.nodes[2]
        t.when="getComponent(System.Type)"
        t.nested=function()
            for i=2,#roots do w.scan(roots[i],"reenter") end
            w.scan(r,"new independent entry")
        end
        w.scan(r,"eviction during reentry")
        assert(not t.nested)
        for j=1,2 do for i=1,#roots do w.scan(roots[i],"verify") end end
    end)

    compare("late_channels_after_wrap",function(w)
        local roots=w.crowd(17)
        local first=roots[1].nodes[3]
        local old=w.scan(roots[1],"empty channel")
        assert(old:find("ch03_027_3012#0",1,true))
        for i=2,17 do w.scan(roots[i],"new root") end
        first.mesh.n=48
        local fresh=w.scan(roots[1],"same address, channel now ready")
        assert(fresh~=old and not fresh:find("ch03_027_3012#0",1,true))
        first.mesh.n=0
        for i=1,6 do assert(w.scan(roots[1],"reuse after refill")==fresh) end
        assert(w.scan(roots[1],"full again")==old)
    end)
    for _,size in ipairs({14,16,17,85}) do
        local a,b=world(arg[1],false),world(arg[2],false)
        local left,right=a.crowd(size),b.crowd(size)
        measure(a,left,5);measure(b,right,5)
        local x,y=measure(a,left,21),measure(b,right,21)
        assert(x.checksum==y.checksum)
        for k,v in pairs(a.counts) do assert(b.counts[k] == v,k) end
        assert(y.bytes < x.bytes, "storage did not reduce the heap")
        local checks = a.counts.component
        assert(checks == (size<=16 and 3 or 21)*size*5)
        print(("STORAGE roots=%d rounds=21 queries=%d bytes=%d->%d"):format(size,checks,x.bytes,y.bytes))
    end
    return
end

local function median(samples)
    table.sort(samples)
    return (samples[3]+samples[4])/2
end

for _,size in ipairs({80,85}) do
    local wa,wb=world(arg[1],false),world(arg[2],false)
    local a,b=wa.crowd(size),wb.crowd(size)
    local loops=25
    measure(wa,a,2);measure(wb,b,2)
    local u,v,p,q={},{},{},{}
    for i=1,6 do
        local left,right
        if i%2==1 then left=measure(wa,a,loops);right=measure(wb,b,loops)
        else right=measure(wb,b,loops);left=measure(wa,a,loops) end
        local x,y=wa.counts,wb.counts
        assert(left.checksum==right.checksum)
        assert(x.component==size*loops*5 and x.component==y.component)
        assert(x.channel==y.channel and x.address==y.address)
        assert(x.child>=y.child and x.next>=y.next)
        u[i],v[i],p[i],q[i]=left.ms,right.ms,left.bytes,right.bytes
        print(("PAIR roots=%d scans=%d id=%d order=%s component=%d channel=%d address=%d child=%d->%d next=%d->%d ms=%.3f->%.3f bytes=%d->%d")
            :format(size,loops,i,i%2==1 and "AB" or "BA",x.component,x.channel,x.address,x.child,y.child,x.next,y.next,u[i],v[i],p[i],q[i]))
    end
    print(("MEDIAN roots=%d scans=%d ms=%.3f->%.3f bytes=%.0f->%.0f")
          :format(size,loops,median(u),median(v),median(p),median(q)))
end
print("PASS offline differential replay; Lua stand-ins, heap delta with GC stopped, not live frame data")
