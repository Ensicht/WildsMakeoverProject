local original,candidate,copy=...
local function instance(text,rigs)
 local env=setmetatable({rigs=rigs,M={state={instances={},rev=0}},Guard={STABLE_FRAMES=3},U={}},{__index=_G})
 local fn=assert(load(copy.."\n"..text.."\nreturn publish","=snapshot","t",env))()
 return {push=fn,s=env.M.state,u=env.U}
end
local function same(a,b)
 assert(type(a)==type(b))
 if type(a)~="table" then assert(rawequal(a,b));return end
 for k,x in pairs(a) do same(x,b[k]) end
 for k in pairs(b) do assert(a[k]~=nil) end
end
local function setup(n,c)
 local rigs={}
 for j=1,n do
  local x={id="actor-"..j,label="view-"..j,prog={id="profile"},warnings={},gains={},eye_settings={
   sets={a=true,b=false},neutral={L={yaw=0,pitch=0},R={yaw=0,pitch=0}},full_deg={yaw=13,pitch=17}},
   targets={{count=c,stable=4}},manual={{values={1,2,3},stable=3}},status="ok"}
  for i=1,c do x.gains[i]=i*.25 end
  rigs[j]=x
 end
 return rigs,instance(original,rigs),instance(candidate,rigs)
end
do
 local r,a,b=setup(3,70)
 local function run()
  a.push();b.push();same(a.s,b.s)
  for i=1,#r do assert(b.s.instances[i].gains~=r[i].gains and b.s.instances[i].eyes~=r[i].eye_settings) end
 end
 run()
 local old=b.s.instances[1]
 run()
 assert(b.s.instances[1]~=old and b.s.instances[1].gains~=old.gains)
 local keep=old.gains[13];old.gains[13]=-3
 assert(b.s.instances[1].gains[13]==keep and keep==r[1].gains[13])
 old.gains[13]=keep
 local opaque={__metatable=false,__len=function()error("len")end,__index=function()error("index")end}
 setmetatable(b.s.instances[1].gains,opaque);run()
 setmetatable(b.s.instances[1],opaque);run()
 setmetatable(b.s.instances,opaque);run()
 r[1].gains[32]=nil;run()
 r[1].gains[32]=8;r[1].gains.extra={17};run()
 assert(b.s.instances[1].gains.extra~=r[1].gains.extra)
 r[1].gains.extra=nil;r[1].gains[33]={value=4};run()
 assert(b.s.instances[1].gains[33]~=r[1].gains[33])
 r[1].gains[33]=8.25;r[1].gains[13]=0;run()
 assert(b.s.instances[1]~=old and old.gains[13]~=0)
 r[1].gains[13]=1;run()
 r[1].gains[13]=1.0;run()
 assert(math.type(b.s.instances[1].gains[13])=="float")
 r[1].gains[13]=-0.0;run()
 r[1].gains[13]=0.0;run()
 assert(1/b.s.instances[1].gains[13]==math.huge)
 r[1].warnings[1]="warn";run()
 r[1].binding={hit="outfit"};run(); r[1].binding=nil;run()
 r[1].eye_settings.neutral.R.pitch=.122;run()
 r[2].manual[1].stable=0;run()
 r[2].targets[1].count=3;run()
 b.s.instances[3].eyes.sets.x=true;run()
 b.s.instances[3].gains.bad=false;run()
 b.s.instances[2].extra="oops";run()
 b.s.instances[2].warnings=nil;run()
 setmetatable(b.s.instances[2],{__index=function()error('opaque')end});run()
 r[1],r[3]=r[3],r[1];run()
 r[1].status=nil;run()
 local prior=b.u.copy;local invoked=0
 b.u.copy=function(...)invoked=invoked+1;return prior(...)end;run();assert(invoked>0);b.u.copy=prior
 local weak=setmetatable({r[2],b.s.instances[2]},{__mode="v"})
 r[2]=r[3];r[3]=nil;run();collectgarbage("collect");assert(not next(weak))
 r[2]=nil;r[1]=nil;run()
end
print("actor-rows-ok")
