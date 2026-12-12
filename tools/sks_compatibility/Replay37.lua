-- The actual transformed modules run in private environments. Writer and
-- readiness are deterministic stand-ins. Compare every write in order.
local old,new,src=...
local function noop() end
local function empty() return false end
local function session(code,active)
    local calls={}
    local W={adapter={id="mhwilds",active_sculpt=active,native_write=true},
        begin_batch=noop, flush=noop,
        read_weight=function(m,i) calls[#calls+1]="R"..m.id.."/"..i; return (i%9)/20 end,
        set_weight=function(m,i,v,key)
            calls[#calls+1]=("W%d/%d/%a/%s"):format(m.id,i,v,key)
            return true
        end}
    local G={STABLE_FRAMES=1,mesh_ready=function()return true end,
        mesh_still_ready=function(m)return m.ready end}
    local loaded={Guard=G,Writer=W,CondExpr={any=empty,targets=noop},Trail={event=noop},
        Touch={any=empty,targets=noop},SksCompanion={},SksSculptBaseLinks={register=noop}}
    local env=setmetatable({}, {__index=_G})
    function env.require(key)
        local n=key:match("([^.]+)$")
        if not loaded[n] then loaded[n]=assert(load(assert(src[n],n),"="..n,"t",env))() end
        return loaded[n]
    end
    local S=assert(load(code,"=Sculpt","t",env))()
    return {S=S,E=loaded.External,calls=calls,W=W}
end
local function same(a,b,n)
    if a==b then return end
    assert(type(a)=="table" and type(b)=="table",tostring(n).." "..tostring(a).." / "..tostring(b))
    for k,v in pairs(a) do same(v,b[k],k) end
    for k in pairs(b) do assert(a[k]~=nil,tostring(k)) end
end
local function address(m)return m.id end
local function part(id,names,label)
    return {id=label or "Body",mesh={id=id,get_address=address,ready=true},layout="collision",names=names}
end
local preset={values={smile=.42,lip=.35},overrides={Body={nose=.17}}}
local function select_preset()return preset end
local function plain()end
local tests,writes=0,0
local function verify(active)
    local a,b=session(old,active),session(new,active)
    local S,T=a.S,b.S
    local p,owned={},{}
    local function check()
        tests=tests+1
        same(S.K.keys,T.K.keys)
        same(S.K.targets,T.K.targets)
        same(S.K.by_name,T.K.by_name)
        same(S.K.groups,T.K.groups)
        assert(S.version==T.version)
        same(a.calls,b.calls)
        for i in ipairs(a.calls) do
            if a.calls[i]:sub(1,1)=="W" then writes=writes+1 end
            a.calls[i],b.calls[i]=nil,nil
        end
        local private={}
        for _,t in ipairs(T.K.targets) do
            for _,ref in ipairs({t.last,t.dyn_prev,t.items}) do assert(not private[ref]);private[ref]=true end
            for _,v in ipairs(t.items) do
                assert(rawequal(v.key,T.K.by_name[v.key.name]) and not private[v])
                private[v]=true
            end
        end
    end
    local function tick()
        local l,e,t=S.tick(false,false,1e-6)
        local r,f,u=T.tick(false,false,1e-6)
        assert(l==r and e==f and ((t==nil and u==nil) or (t and u and t.mesh==u.mesh)))
        check()
    end
    local function build()
        local previous={}
        for _,t in ipairs(T.K.targets) do
            previous[t.dyn_by_norm]=true
            for _,it in ipairs(t.items) do previous[it.idx]=true end
        end
        S.rebuild(p,owned,select_preset); T.rebuild(p,owned,select_preset)
        for _,t in ipairs(T.K.targets) do
            assert(not previous[t.dyn_by_norm])
            for _,v in ipairs(t.items) do assert(not previous[v.idx]) end
        end
        check();tick();tick()
    end
    local names={"= SECTION =","Head.smile_LOD0","Head.nose","lip","Lip","", "x"}
    for i=1,9 do p[i]=part(i,names) end
    build()
    local x,y=T.K.targets[2],T.K.targets[3]
    assert((x.dyn_by_norm==y.dyn_by_norm)==not active)
    assert((x.items[1].idx==y.items[1].idx)==not active)
    assert(#x.dyn_by_norm.lip==2)
    build()
    for _,v in ipairs({a,b}) do
        v.S.set("nose",.8)
        v.S.set_override("lip","Body",.55)
    end
    tick()
    for _,v in ipairs({a,b}) do v.E.set("owner","lip",.72,0); v.S.mark_dynamic() end
    tick()
    for _,v in ipairs({a,b}) do v.E.release("owner","lip");v.S.mark_dynamic() end
    tick()
    -- Same address signature, new ownership and LOD count. The first item's
    -- vector has to stay unmodified when the third mesh grows to three LODs.
    p[3].names={"= SECTION =","Head.smile_LOD0","lip","Lip","Head.smile_LOD1","Head.smile_LOD2","nose"}
    build()
    assert(#T.K.targets[2].items[1].idx==1 and #T.K.targets[3].items[1].idx==3)
    owned[p[1].mesh]={[1]=true,[3]=true}
    owned[p[4].mesh]={[1]=true,[6]=true}
    build()
    owned[p[4].mesh][2]=true
    names[3],names[4]=names[4],names[3]
    p[2].names={"early","smile_LOD1","x","nose"}
    p[6].names=p[2].names
    table.insert(p,5,part(10,{"early","jaw"},"Helm"))
    build()
    assert(not T.K.targets[2].dyn_by_norm.early and T.K.targets[7].dyn_by_norm.early)
    table.insert(p,1,table.remove(p,5))
    build()
    p[4].mesh.ready=false
    tick()
    local leaving=table.remove(p,4)
    local lost={[leaving.mesh]=true}
    S.forget_meshes(lost);T.forget_meshes(lost);check();build()
    table.insert(p,2,part(leaving.mesh.id,{"x","jaw","x_LOD1","lip"}))
    build()
    S.zero_all();T.zero_all();check()
    S.clear_targets();T.clear_targets();check();build()
    S.forget_edits();T.forget_edits()
    p={p[3]};build()
    p={};build()
    S.clear_targets();T.clear_targets();check()
end
verify(false); verify(true)
local function discarded()
    local weak=setmetatable({},{__mode="v"})
    local a=session(new,false)
    do
        local p={part(11,{"smile","x"}),part(12,{"smile","x"})}
        a.S.rebuild(p,{},plain)
        local t=a.S.K.targets[2]
        weak[1],weak[2],weak[3],weak[4]=t,t.mesh,t.dyn_by_norm,t.items[1].idx
        a.S.forget_meshes({[t.mesh]=true})
        a.S.clear_targets()
        a.S.rebuild({}, {}, plain)
    end
    collectgarbage("collect")
    assert(not next(weak) and #a.S.K.targets==0)
end
discarded()
local function workload(number,count,mode)
    local p,own={},{}
    for i=1,number do
        local names={}
        for j=1,count do
            local n=mode=="rotated" and ((j+i-2)%count+1) or j
            local name=("actor.key%03d"):format(n)
            names[#names+1]=name
            if mode=="double" then names[#names+1]=name.."_LOD1" end
        end
        p[i]=part(i,names)
        if mode=="mixed" then
            local mask={}
            for j=0,count-1 do if (j+i)%5==0 then mask[j]=true end end
            own[p[i].mesh]=mask
        elseif mode=="owned" then
            local mask={}
            for j=0,count//3-1 do mask[j]=true end
            own[p[i].mesh]=mask
        end
    end
    return p,own
end
local function bench(name,n,mode)
    local p,own=workload(n,120,mode)
    local a,b=session(old,false),session(new,false)
    for _,r in ipairs({a,b}) do for i=1,3 do r.S.rebuild(p,own,plain) end end
    same(a.S.K.targets,b.S.K.targets)
    local iters=n>15 and 5 or 15
    local values={[a]={},[b]={}}
    local function block(r)
        collectgarbage("collect");collectgarbage("stop")
        local base=collectgarbage("count")
        local start=os.clock()
        for i=1,iters do r.S.rebuild(p,own,plain) end
        local ms=1000*(os.clock()-start)/iters
        local kb=(collectgarbage("count")-base)/iters
        collectgarbage("restart")
        local rows=values[r]
        rows[#rows+1]={kb,ms}
    end
    for i=1,5 do if i%2==1 then block(a);block(b) else block(b);block(a) end end
    for _,r in ipairs({a,b}) do
        local function median(c)
            local t={}
            for i,v in ipairs(values[r]) do t[i]=v[c] end
            table.sort(t)
            return ("%.4f"):format(t[3])
        end
        local seen,idx,dyn={},0,0
        for _,t in ipairs(r.S.K.targets) do
            if not seen[t.dyn_by_norm] then seen[t.dyn_by_norm]=true;dyn=dyn+1 end
            for _,item in ipairs(t.items) do
                if not seen[item.idx] then seen[item.idx]=true;idx=idx+1 end
            end
        end
        print("BENCH",name,r==a and "before" or "after",iters*5,median(1),median(2),#r.S.K.keys,#r.S.K.targets,idx,dyn)
    end
    same(a.S.K.targets,b.S.K.targets)
end
bench("equal",9,"equal")
bench("expression",9,"owned")
bench("ownership_changes",9,"mixed")
bench("layout_changes",9,"rotated")
bench("double_lod",9,"double")
bench("solo",1,"equal")
bench("crowd",44,"equal")
print("PASS",tests,writes,"ordered weight calls; no discarded target retained")
