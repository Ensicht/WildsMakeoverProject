-- Compare actual expression and sculpt publishers. Every call gets a mutable public result.
local root,previous,candidate=...
local function source(path)
    local f=assert(io.open(path,"rb"))
    local raw=f:read("a"); f:close(); return raw
end
local function section(text,a,b)
    local i=assert(text:find(a,1,true),a)
    return text:sub(i,assert(text:find(b,i+1,true))-1)
end
local function same(a,b,label)
    if type(a)~='table'or type(b)~='table'then assert(rawequal(a,b),label);return end
    for k,v in next,a do same(v,b[k],label..'/'..k)end
    for k in next,b do assert(a[k]~=nil,label..'/extrafield:'..k)end
end
local function expression()
    local channels,forced,marks,gains,labels={},{},{},{},{}
    local X={REGIONS={{key=1,name='face'}},GROUPS={{key="alpha",region=1},{key="beta",region=1}}}
    local initial={prog={id='01',name='real',channels=channels},mesh_name_of=marks,forced=forced}
    local cfg={expression={master_gain=1,gaze_gain=1,channel_gains=gains,region_gains={}}}
    local function load_api(path,patched)
        local raw=source(path)
        local C={prog=initial.prog,mesh_name_of=marks,forced=forced,frame=1,rigs={},last_gate="stable",scan_at={}}
        local state={expression={},runtime={},playback={status="stopped"},revision=0}
        local ctx={C=C,state=state,root={},batches=0,opened=0,published=0,scheduled=0,previews=0,time=0}
        local root=ctx.root
        local presets={
            begin_batch=function()ctx.opened=ctx.opened+1 end,
            end_batch=function()ctx.batches=ctx.batches+1 end}
        local scene={primary_root=function()return root end}
        local env=setmetatable({C=C,SKS={adapter={id="mhwilds"}},Scene=scene,X=X,state=state,cfg=cfg,
            Presets=presets, MENU_SCAN_FRAMES=180,
            ActorInstances={refresh_soon=function()ctx.scheduled=ctx.scheduled+1 end},
            timer=os.clock,clock=function()return ctx.time end,max=math.max,
            eff=function()return 1 end,label_of=function(n)return labels[n]end,
            build_preview_state=function()ctx.previews=ctx.previews+1 end,
            bump=function()state.revision=state.revision+1 end},{__index=_G})
        ctx.env=env
        local requests=section(raw,patched and "local __wmp_actor_list_only" or "local function request_rescan(","local MENU_SCAN_FRAMES")
        local block=section(raw,"local function drop_rigs(","Scene.clear_channel_cache()")
        block=block:sub((assert(block:find(patched and "__wmp_actor_list_only=nil" or "C.scan_force = true",1,true))))
        local api=section(raw,"local function __wmp_sks_same_expression_channels(","function build_preview_state(")
        local scan=section(raw,"local function root_address(","local function prof_flush(")
        local pub=section(raw,"local function scan_full(","local function root_address(")
        local call=section(pub,"build_expression_state(","local tn = {}")
        env.fired=function()ctx.published=ctx.published+1;if ctx.break_now then error("injected failure")end end
        local unit=requests.."\nlocal function drop()\n"..block.."\nend\n"..api..
          "\nlocal function scan_full(__wmp_sks_periodic_view)\n fired()\n"..call.."\nend\n"..scan..
          "\nreturn request_rescan,"..(patched and "__wmp_actor_scan" or "request_rescan")..",drop,do_scan"
        ctx.force,ctx.change,ctx.drop,ctx.run=assert(load(unit,"@confirmed_reads","t",env))()
        return ctx
    end
    local old,cur=load_api(previous,false),load_api(candidate,true)
    local flags={"source_text","has_signal","no_signal","guessed","extension","gaze_set","note","edited"}
    local function make(i,mask)
        local n="表情-"..i
        local q={name=n,group=i%2==1 and 'alpha'or'beta'}
        for j,k in ipairs(flags)do
           if mask&(1<<(j-1))~=0 then q[k]=false;if i%2==1 then q[k]="text"end end
        end
        channels[i]=q
    end
    for i=1,180 do
        make(i,(i*97)%256)
        if i%5==1 then labels[channels[i].name]="标签"end
        if i%9==1 then gains[channels[i].name]=0.8 end
        if i%4==1 then marks[i]="variant"end
        forced[i]=i%6==3
    end
    local function active(arg,request,k,scenario)
        local ctrl,argstate=arg.C,arg.state
        local prior=argstate.expression.channels
        local before=argstate.revision
        ctrl.frame=ctrl.frame+1;ctrl.scan_at={}
        for a in request:gmatch(".")do
            if a=="a"then arg.change(3)
            elseif a=="f"then arg.force(3)
            elseif a=="d"then arg.drop()
            elseif a=="b"then arg.change(1)
            elseif a=="s"then ctrl.scan_force=true end
        end
        if scenario=="error" then arg.break_now=true end
        local ok,err=pcall(arg.run)
        arg.break_now=false
        if not ok then assert(scenario=="error"and tostring(err):find("injected failure"),err) end
        if ok then assert(argstate.revision==before+1)end
        return ok and prior==argstate.expression.channels
    end
    local checks,refreshes=0,0
    local function inspect(req,reuse,why)
        local a=active(old,req,nil,why)
        local b=active(cur,req,nil,why)
        assert(b==(reuse==true),"wrong identity "..req.." "..tostring(why).." "..tostring(b))
        assert(not a or b)
        assert(old.batches==cur.batches and old.opened==cur.opened and old.published==cur.published and old.scheduled==cur.scheduled)
        assert(old.previews==cur.previews)
        same(old.C,cur.C,"ctx");same(old.state,cur.state,"view")
        checks=checks+1;if b and not a then refreshes=refreshes+1 end
    end
    inspect("f",false)
    inspect("",true)
    for _,word in ipairs({"a","ab","aa","bb","ba","aab"}) do inspect(word,true,word) end
    for _,word in ipairs({"s","f","fa","af","faba","fbfa","d","da","ad","adb","afdb","bafd","afaf","abfa","afbba"}) do inspect(word,false,word) end
    inspect("a",false,"error");inspect("a",false,"post error");inspect("a",true)
    for _,k in ipairs({"menu","menu_event","cs_scene_search","preview_open","preview_profile"})do
        old.C[k]=true;cur.C[k]=true
        inspect("b",false,k)
        old.C[k]=nil;cur.C[k]=nil;inspect("a",true,k)
    end
    for _,k in ipairs({"playing","setup","load","unknown"})do
        old.C.last_gate=k;cur.C.last_gate=k;inspect("b",false,k)
    end
    old.C.last_gate="stable";cur.C.last_gate="stable"
    old.env.SKS.adapter.id="custom";cur.env.SKS.adapter.id="custom";inspect("a",false,"foreign")
    old.env.SKS.adapter.id="mhwilds";cur.env.SKS.adapter.id="mhwilds"
    old.env.Scene.override=4;cur.env.Scene.override=4;inspect("ab",false,"override")
    old.env.Scene.override=nil;cur.env.Scene.override=nil
    old.state.runtime.ui_open=true;cur.state.runtime.ui_open=true;inspect("a",false,"ui")
    old.state.runtime.ui_open=false;cur.state.runtime.ui_open=false
    for _,mode in ipairs({"playing","preparing","paused"})do
        old.state.playback.status=mode;cur.state.playback.status=mode;inspect("a",false,mode)
    end
    old.state.playback.status="stopped";cur.state.playback.status="stopped"
    for k=0,255 do
        local i=k%179+1
        make(i,k)
        labels[channels[i].name]="edit"..k
        inspect("a",false,k);inspect("ab",true,k)
        for _,d in ipairs({old,cur})do d.state.expression.channels[i].external=21 end
        inspect("b",false,"external")
        gains[channels[i].name]=1.1+k/500
        inspect("ba",false,"gain")
        inspect("b",true,"unmodified")
    end
    print("PASS",checks,refreshes,checks*180,old.scheduled,cur.scheduled)
    same(old.state,cur.state,"final")
end
expression()
