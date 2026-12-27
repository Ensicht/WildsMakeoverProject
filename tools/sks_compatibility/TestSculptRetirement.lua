local function read(name)
    local f=assert(io.open(arg[1].."/ShapeKeySystem_Core."..name..".lua","rb"))
    local s=f:read("*a"):gsub("\r","")
    f:close()
    return s
end
local api,source=read("API"),read("Sculpt")
local function region(s,x,y)
    local i=assert(s:find(x,1,true),x)
    local j=assert(s:find(y,i+1,true),y)
    return s:sub(i,j-1)
end
local function extract(s,header)
    -- The optional copy detachment block also has a column-one end.
    if header=="function S.forget_meshes(" then
        -- A catalogue invalidation block may occur before the removal loop ends.
        local start=assert(s:find(header,1,true))
        local removal=assert(s:find("table.remove(K.targets, i)",start,true))
        local finish=assert(s:find("\nend\n",removal,true))
        return s:sub(start,finish+4)
    end
    if header=="local function tick_active(" then
        local start=assert(s:find(header,1,true))
        local body=assert(s:find("for name in pairs(dynamic_names) do",start,true))
        local finish=assert(s:find("\nend\n",body,true))
        return s:sub(start,finish+4)
    end
    return region(s,header,"\nend\n").."\nend\n"
end
local code=extract(source,"function S.__wmp_save_warm(")..extract(source,"function S.forget_meshes(")..extract(source,"local function tick_active(")..extract(source,"function S.tick(")..
    extract(api,"local function request_rescan(")..extract(api,"local function __wmp_sculpt_owner(")..
    "return function()\n"..region(api,"if cfg.enabled and #Sculpt.K.targets > 0 then",api:find("local function __wmp_lap(",1,true)
        and 'section = __wmp_lap(section,' or 'lap("sculpt")').."end"
local retired=assert(loadfile(arg[2]))()
local function noop()end
local function new(id)
    return {get_address=function() return id end}
end
local passed=0
local function run(mode,active)
    local drops,clears,reads,marks=0,0,0,0
    local C={rigs={},instances={},parts={},frame=51,scan_at={52},pending_zero={},last_gate="stable"}
    local K={targets={}}
    local S={K=K}
    local adapter={id="mhwilds",active_sculpt=active}
    local Guard={SETTLE_FRAMES=15,STABLE_FRAMES=5,mesh_still_ready=function(x)
        reads=reads+1
        if mode=="throws" then error("access") end
        return x.ready
    end}
    local env=setmetatable({S=S,K=K,warm={},QUICK_RESCAN=2,G=Guard,Guard=Guard,C=C,Sculpt=S,SKS={adapter=adapter},W={adapter=adapter},dynamic_names={},
      Ext={entries={}},CondExpr={targets=noop},Touch={targets=noop},cfg={enabled=true},prof={write=0,writes=0},
      Scene={no_targets={}},FaceHold={forget=function() clears=clears+1 end},
      __wmp_actor_retirement=retired.new(),__wmp_sks={feature=function() return mode~="disabled" end},
      drop_rigs=function()drops=drops+1 end,Trail={event=function() marks=marks+1 end},timer=function()return 1 end,eff=noop},
      {__index=_G})
    local execute=assert(load(code,"=actual sculpt + adapter","t",env))()
    for i=1,24 do
        local mesh=new(i+200)
        local part={__wmp_actor_root=i,mesh=mesh,id="ch03_027_3012"}
        local rig={__wmp_actor_root=i,parent=new(i),face=new(i+100),label="Player_Replica_"..i,
          targets={{mesh=mesh,addr=i+200,stable=6,ready=true}},parts={part},primary=i==1}
        local x={mesh=mesh,id=part.id,addr=i+200,stable=7,items={}}
        C.rigs[i],C.instances[i],C.pending_zero[i],K.targets[i]=rig,part,{mesh=mesh},x
    end
    local n=mode=="tail" and 24 or 1
    local r,t=C.rigs[n],K.targets[n]
    if mode=="tail" then
        table.remove(K.targets,n)
        table.insert(K.targets,1,t)
    end
    if mode~="primary" then r.primary=false end
    if mode=="primary-alias" then C.parts[1]={mesh=t.mesh} end
    if mode=="shared" then C.rigs[3].parts[1].mesh=t.mesh end
    if mode=="shared-instance" then C.instances[#C.instances+1]={__wmp_actor_root=99,mesh=t.mesh} end
    if mode=="shared-face" then C.rigs[3].face=r.face end
    if mode=="two-targets" then K.targets[3].addr=t.addr end
    if mode=="shared-root" then C.rigs[2].__wmp_actor_root=r.__wmp_actor_root end
    if mode=="menu" then C.menu=true end
    if mode=="preview" then C.preview_open=true end
    if mode=="unknown" then r.parent=new(9000) end
    if mode=="npc" then r.label="NPC101_00_001" end
    if mode=="custom" then r.actor="alma" end
    if mode=="id" then t.id="ch03_051_0002" end
    if mode=="moved" then t.addr=t.addr+9000 end
    if mode=="reused" then r.parts[1].__wmp_actor_root=90 end
    if mode=="healthy" then for _,m in ipairs(K.targets) do m.mesh.ready=true end end
    if mode=="rapid" then C.quick_drop_at=C.frame-1 end
    if mode=="warm" then r.targets[1].stable=0 end
    execute()
    if mode=="healthy" then assert(reads==24 and clears==0 and drops==0 and marks==0 and #C.rigs==24)
    elseif mode=="first" or mode=="tail" or mode=="rapid" or mode=="warm" then
        assert(drops==0 and marks==1 and clears==1 and #C.rigs==23 and #C.pending_zero==23 and #C.instances==23 and #K.targets==23)
        assert(#C.scan_at==2 and C.scan_at[1]==52 and C.scan_at[2]==(mode=="rapid" and 66 or 53))
        assert(env.warm[t.addr]==7 and C.warm[t.addr].stable==(mode=="warm" and 0 or 6))
        for i=1,23 do assert(C.rigs[i]~=r and K.targets[i]~=t) end
    else assert(drops==1 and marks==0 and clears==0 and #C.rigs==24 and #K.targets==24, mode) end
    passed=passed+1
end
for mode in ("first tail rapid warm primary primary-alias shared shared-face shared-instance two-targets shared-root menu preview unknown npc custom id moved reused disabled throws healthy"):gmatch("%S+") do
    run(mode,false)
    if mode~="healthy" then run(mode,true) end
end
print("PASS",passed,"cases, 24 actors each")
