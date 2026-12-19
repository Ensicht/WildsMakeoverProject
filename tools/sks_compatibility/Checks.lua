-- The pre-existing checks keep all current target, descriptor, key and write
-- records private across scans. Read-only numeric vectors and maps may survive.
local function check_replacement()
    local a,b=session(old,false),session(new,false)
    local p,own=workload(6,82,"owned")
    local function run()
        a.S.rebuild(p,own,select_preset)
        b.S.rebuild(p,own,select_preset)
        same(a.S.K.targets,b.S.K.targets)
        same(a.S.K.keys,b.S.K.keys)
        for i=1,2 do
            a.S.tick(false,false,1e-6);b.S.tick(false,false,1e-6)
            same(a.calls,b.calls)
        end
        assert_ownership(b.S,false)
    end
    run()
    local weak=setmetatable({},{__mode="v"})
    do
        local t=b.S.K.targets[1]
        local key=t.items[40].key
        weak[1],weak[2],weak[3],weak[4],weak[5],weak[6]=t.mesh,t,t.items,key,t.last,t.items[40]
        local v,map,partids=t.items[40].idx,t.dyn_by_norm,key.parts
        p,own=workload(6,82,"owned")
        -- Different wrappers, distinct addresses. Only the data layout repeats.
        for i,part in ipairs(p) do part.mesh.id=500+i end
        run()
        local next_t=b.S.K.targets[1]
        assert(next_t.items[40].idx==v and next_t.dyn_by_norm==map and next_t.items[40].key.parts==partids)
        assert(next_t.items[40].key~=key and next_t.last~=t.last and next_t.dyn_prev~=t.dyn_prev)
        -- Force a change to two part names. The borrowed singleton stays unchanged.
        p[3].id="Arms"
        run()
        assert(#partids==1 and partids[1]=="Body" and #b.S.K.keys[1].parts==2)
    end
    collectgarbage("collect")
    assert(not next(weak),"retained previous actor or mutable row")
    local K=b.S.K
    local t=K.targets[1]
    local name=next(t.dyn_by_norm)
    t.dyn_by_norm[name][2]=t.dyn_by_norm[name][1]
    run()
    assert(K.targets[1].dyn_by_norm~=t.dyn_by_norm)
    t=K.targets[1]
    t.dyn_by_norm.extra={}
    run()
    assert(K.targets[1].dyn_by_norm~=t.dyn_by_norm)
    t=K.targets[1]
    local idx=t.items[40].idx
    idx.extra=true
    run()
    assert(K.targets[1].items[40].idx~=idx)
    t=K.targets[1]
    p[1].names[40]="newOther"
    own[p[1].mesh][43]=true
    run()
    assert(K.targets[1].dyn_by_norm~=t.dyn_by_norm)
    local released=K.targets[2].mesh
    a.S.forget_meshes({[released]=true});b.S.forget_meshes({[released]=true})
    table.remove(p,2)
    run()
    a.S.clear_targets();b.S.clear_targets()
    a.S.forget_edits();b.S.forget_edits()
    run()
    print("LIFETIME","different wrappers, ownership, increase in parts, old keys/mesh released, stale data, forget, clear")
end
check_replacement()

local function count_tables(k)
    local seen,count={},0
    local function walk(v)
        if type(v)=="table" and not seen[v] then
            count=count+1;seen[v]=true
            for _,x in pairs(v) do walk(x) end
        end
    end
    walk(k)
    return count
end
local function resident(mode,n,k)
    local p,own=workload(n,k,mode)
    local function meter(code,side)
        local s=session(code,false)
        local function one()s.S.rebuild(p,own,plain) end
        local function live()
            collectgarbage("collect")
            return collectgarbage("count")
        end
        local initial=live()
        for _=1,4 do one() end
        local stable=live()
        local count=count_tables(s.S.K)
        local blocks={}
        for round=1,3 do
            live();collectgarbage("stop")
            local before=collectgarbage("count")
            local clock=os.clock()
            for i=1,12 do one() end
            local time=(os.clock()-clock)*1000/12
            local added=(collectgarbage("count")-before)/12
            collectgarbage("restart")
            local kept=live()-stable
            assert(count_tables(s.S.K)==count)
            print("RESIDENT",mode,n,k,side,round,count,("%.2f"):format(stable-initial),
              ("%.2f"):format(kept),("%.3f"):format(added),("%.4f"):format(time))
        end
    end
    meter(old,"control");meter(new,"candidate")
end
resident("owned",12,82)
resident("owned",19,120)
resident("rotated",12,82)
resident("mixed",12,82)
