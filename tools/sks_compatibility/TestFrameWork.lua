-- Replay the actual transformed functions. SDK objects are synchronous test doubles.
local old,new,profile=assert(arg[1]),assert(arg[2]),assert(arg[3])
local function read(p)
    local f=assert(io.open(p,"rb"));local s=f:read("a");f:close()
    return (s:gsub("^\239\187\191",""):gsub("\r",""))
end
local function file(root,kind)
    return read(root.."/"..(kind=="Adapter" and "ShapeKeySystem_Games.Wilds." or "ShapeKeySystem_Core.")..kind..".lua")
end
local function slice(txt,a,b)
    local s=assert(txt:find(a,1,true),a)
    return txt:sub(s,assert(txt:find(b,s, true),b)-1)
end
local function equal(a,b)
    if type(a)~="table" then
        if type(a)=="number" then assert(string.pack("<d",a)==string.pack("<d",b)) else assert(a==b) end
        return
    end
    for k,v in pairs(a) do equal(v,b[k]) end
    for k in pairs(b) do assert(a[k]~=nil) end
end
local function pass() end
local function off() return false end
local function yes() return true end
local function world(path,simulate)
    local prof=assert(loadfile(profile))()
    local req,t,timer_n,reads,drives=0,0,0,0,0
    local function clock() return t end
    local function timer() timer_n=timer_n+1;return timer_n/1000000 end
    local root={}
    local sdk={}
    local env=setmetatable({sdk=sdk,os={clock=clock,date=function()return "test"end}}, {__index=_G})
    local called,ctx,kept=0,nil,{}
    local A={id="wilds"}
    function A.native_snapshot(c)
        called=called+1;ctx=c;kept[#kept+1]=c
        return {source="mock",joints={jaw={1,1,1,0,0,0,1}},taps={}}
    end
    local snapshot=0
    local src={["WMPDependencyCompatibility.SksOutfitProfiles"]=prof,
        ["WMPDependencyCompatibility.SksCompanion"]={},
        ["ShapeKeySystem_Core.Conditions"]={eval_rule=function(rule)return rule.hit end},
        ["ShapeKeySystem_Core.I18n"]={tr=tostring,f=string.format},
        ["ShapeKeySystem_Core.Util"]={copy=function(x)return x end,path=tostring,file_exists=off,
            save_json=function()snapshot=snapshot+1;return true end}}
    local searches={pass,off,yes,pass}
    local paths
    function env.require(name)
        if simulate then
            paths={}
            for k,v in pairs(searches) do paths[k]=v end
        end
        if name=="WMPDependencyCompatibility.SksOutfitProfiles" then req=req+1 end
        return src[name] or {}
    end
    local function module(name,code)
        return assert(load(code or file(path,name),name,"t",env))()
    end
    local Perf=module("Perf")
    local Cond=module("CondExpr")
    local ns=module("NativeSignals")
    local failure,raw,step=0,true,0
    local function access(key)
        step=step+1;reads=reads+1
        if failure==step then error("offline mock",0) end
        if key=="get_IsSetUp" then return raw end
        return root
    end
    sdk.get_managed_singleton=access
    function root:call(k)return access(k) end
    root.get_field=root.call
    env.A=A
    local adapter=file(path,"Adapter")
    module("queries",slice(adapter,adapter:find("__wmp_primary_root",1,true) and
        "local function __wmp_primary_root(" or "function A.primary_root(",adapter:find("local NPCS =",1,true) and "local NPCS =" or "function A.is_face("))
    local data=file(path,"API")
    local code=(data:match('local __wmp_outfit_module = require%([^\n]+') or "").."\n"..
        slice(data,"local function update_live()","local CS =").."\n"..
        slice(data,data:find("local function __wmp_lap(",1,true) and "local function __wmp_lap(" or
            "local function tick()", "local function update_hold()").."\nreturn tick"
    local C={frame=0, menu=false, rigs={}, mocap_ctx={}, pending_zero={}, scan_at={}, last_gate="stable",
        next_periodic=math.huge,prog={n=2}, sig=5}
    local cfg={enabled=true,expression_enabled=true,periodic_scan_sec=0}
    env.fallback_tuning,env.known_names=pass,pass
    local live={weight={},eye_angle={L={},R={}},procedural={gaze={}}}
    local face1,face2={id=1},{id=2}
    local primary={primary=true,face=face1,W={1,.2},angles={L={.1,.2},R={.3,.4}}}
    C.rigs[1]=primary
    env.C,env.cfg,env.live=C,cfg,live
    env.state={scene={rev=1},runtime={ui_open=false}}
    env.timer,env.clock,env.min,env.Perf=timer,clock,math.min,Perf
    env.Playback={tick=pass};env.Mocap={tick=off};env.Ext={expire=off}
    env.Drivers={tick=off,wants_cond=off};env.Sculpt={RANGE={0,1},K={targets={}},mark_dynamic=pass}
    env.SKS={adapter=A}
    env.Guard={game_stable=function()step=0;assert(A.primary_ready());return true end}
    env.__wmp_sks={game_context=pass,registration_changed=off}
    env.__wmp_actor_retirement={waiting=off};env.__wmp_npc_faces={wake=off}
    env.CS={};env.Trail={event=pass}
    env.Scene={runtime_signature=function()return 5 end,primary_root=A.primary_root}
    env.NativeSignals=ns;env.Actors={enabled=off};env.actor_opts={};env.ActorView={}
    env.ActorInstances={tick=pass};env.eff=function(k)if k=="periodic_scan_sec" then return 0 end return false end
    env.parents_changed=off;env.CondExpr=Cond;env.Touch={update=off}
    env.Proc={tick=off,out={},gaze={}};env.FaceHold={capturing=off}
    env.drive=function()drives=drives+1 end
    local tick=module("tick",code)
    local function loop(n)
        for i=1,n do
            t=t+.017
            local start=timer()
            tick()
            Perf.record("tick",timer()-start)
            Perf.record("sig_check",0)
            Perf.record("face_hold",0.00002)
        end
    end
    local function queries()
        for fail=0,4 do
            step=0;failure=fail;assert(A.primary_root()==(fail==0 and root or nil))
            for _,val in ipairs({true,false,1,"yes"}) do
                step=0;raw=val;assert(A.primary_ready()==(fail==0 and val==true))
            end
        end
        failure=0;raw=true
    end
    local function signals()
        ns.viewing=true;primary.face=face1;loop(1);assert(ctx.face==face1)
        primary.face=face2;loop(16);assert(ctx.face==face2 and kept[1].face==face1)
        ns.viewing=false
        assert(ns.command(A,{action="start"}))
        loop(12)
        assert(ns.state.recording and #kept>=5)
        local prior=ctx
        assert(ns.command(A,{action="stop"}))
        loop(1);assert(not ns.state.recording and snapshot==1)
        assert(ns.command(A,{action="snapshot"}))
        ns.tick(A,"hold",{face=face1});assert(ctx==prior)
        local own={face=face1,extra=9};ns.tick(A,true,own)
        assert(ctx==own and snapshot==2)
        local original=ns.tick
        ns.tick=function(a,stable,c)assert(a==A and stable==true and c.face==face2);ctx=c end
        loop(1);local c=ctx;loop(1);assert(ctx~=c and c.face==face2)
        ns.tick=original
        for i,item in ipairs(kept) do for j=1,i-1 do assert(kept[j]~=item) end end
        primary.primary=false;C.primary_parts={}
        assert(ns.command(A,{action="baseline"}))
        loop(1);assert(ctx and ctx.face==nil and live.weight[1]==0)
        C.primary_parts=nil
        assert(ns.command(A,{action="baseline"}))
        loop(1);assert(ctx and ctx.face==face2 and live.weight[1]==1)
        primary.primary=true
    end
    local function animate(i)
        t=t+.02
        local c=Cond
        if i%47==1 then
            c.current={data={states={{clip="A",rules={{hit=true,hold=.03}},exclusive=i%2==0},
                {clip="B",rules={{hit=true,hold=0}}},{clip="",rules={}}},
                clips={A={fade_in=.11,fade_out=.12},B={fade_in=.17,fade_out=.18}}}}
        elseif i%47==31 then c.current=nil end
        c.preview=i%7==0 and "B" or nil
        if c.current then c.current.data.states[1].rules[1].hit=i%5<3 end
        local status=c.update(i%13>2)
        local a,b=c.alpha("A"),c.alpha("B")
        if not c.current then assert(a==0 and b==0 and #c.playing_set==0) end
        if i%91==0 then c.reset() end
        return {status,a,b,c.playing,c.playing_set,c.status,c.status_by,c.animating}
    end
    return {loop=loop, signals=signals,queries=queries, animate=animate, perf=Perf,
        count=function() return req,reads,drives,called end}
end
local function body()
    local a,b=world(old),world(new)
    a.queries();b.queries()
    a.signals();b.signals()
    for i=1,360 do
        a.loop(1);b.loop(1)
        equal(a.perf.metrics,b.perf.metrics)
    end
    local x,r,n,s=a.count()
    local y,j,m,z=b.count()
    assert(r==j and n==m and s==z and x==n*2 and y==1)
    for i=1,360 do equal(a.animate(i),b.animate(i)) end
    local count=0
    for _ in pairs(a.perf.metrics) do count=count+1 end
    print("PASS tick",n,r,s,x,y,count)
end
body()
local function metrics()
    local a,b=world(old).perf,world(new).perf
    local names={"uniform","asc","desc","ties","split","irregular","zero","variable"}
    for f=1,1200 do
        local values={1.25,f,1201-f,f%4,(f%59==0 and 5000 or 2),f%13==0 and 1e6 or f%997,
            f%2==0 and -0.0 or 0,(f*1234567%23453)/1e8}
        for i,key in ipairs(names) do
            if i~=8 or f%7==0 then a.record(key,values[i]);b.record(key,values[i]) end
        end
        equal(a.metrics,b.metrics)
        if a.end_frame and f%17==0 then equal(a.end_frame(f/60),b.end_frame(f/60)) end
    end
    print("PASS distributions and reports")
end
metrics()
if not arg[4] then return end
assert(ticks,"optional cycle run requires QueryThreadCycleTime")
local f=assert(io.open(arg[4],"wb"))
f:write("paths,order,pair,a,b,bytes_a,bytes_b,frames,peak_a,peak_b\n")
local function block(w,n)
    collectgarbage("collect");collectgarbage("stop")
    local before=collectgarbage("count")
    local clock=rawget(_G,"ticks") or os.clock
    local start=clock()
    w.loop(n)
    local t=clock()-start
    local delta=(collectgarbage("count")-before)*1024
    collectgarbage("restart")
    return t,delta
end
local function peak(w)
    local last
    for i=1,5 do w.loop(59);local _,s=block(w,1);last=s end
    return last
end
for _,kind in ipairs({"cached","searchers"})do
    local a,b=world(old,kind=="searchers"),world(new,kind=="searchers")
    a.loop(180);b.loop(180)
    local peak_a,peak_b=peak(a),peak(b)
    for pair=1,20 do
        local x,y,tag
        local steps=420
        if pair%2==0 then x,y,tag=a,b,"ABBA" else x,y,tag=b,a,"BAAB" end
        local t,u=block(x,steps)
        local v,w=block(y,steps)
        local k,l=block(y,steps)
        local h,g=block(x,steps)
        local a1,b1=(t+h),(v+k)
        local a2,b2=u+g,w+l
        if x==b then a1,b1,a2,b2=b1,a1,b2,a2 end
        f:write(string.format("%s,%s,%d,%.0f,%.0f,%.3f,%.3f,%d,%d,%d\n",kind,tag,pair,a1,b1,a2,b2,steps*2,peak_a,peak_b))
    end
end
f:close()
