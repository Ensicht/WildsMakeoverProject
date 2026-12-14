local old,fast=...
local function sample(code,binding,slot,fault,offs)
 local events,mode={},0
 local function trace(key)
  events[#events+1]=key
  if #events==fault then error("fault@"..key,0) end
 end
 local labels,children,sibling,meshes,counts,paths,kind={},{},{},{},{},{},{}
 local function addr(self)
   trace("A"..labels[self])
   return labels[self]
 end
 local function call(self,key,arg)
   local id=labels[self]
   trace(id..key)
   if key=="get_GameObject" then return meshes[self] end
   if key=="getComponent(System.Type)" then assert(arg=="T"); return meshes[self] end
   if key=="get_Child" then return children[self] end
   if key=="get_Next" then return sibling[self] end
   if key=="getMesh" then return paths[self] end
   if key=="get_ResourcePath" then return paths[self] end
   if key=="get_BlendShapeChannelNum" then return counts[self] end
   error("unknown")
 end
 local function obj(id)
   local k={call=call,get_address=addr}
   labels[k]=id
   kind[k]=true
   return k
 end
 local function node(id)
   local a=obj(id)
   local go=obj(100+id); meshes[a]=go
   if not (id==8 and slot==1) then
     local m=obj(200+id); meshes[go]=m
     counts[m]=id%4==0 and 0 or id+offs
     if not(slot==2 and id==11) then
       local res=obj(300+id);paths[m]=res
       if id~=6 then paths[res]="model"..id end
     end
     if id==8 and slot==3 then counts[m]=nil end
   end
   return a
 end
 local sdk={typeof=function(k) trace(k);return "T" end}
 local function typ(x) if binding~=0 and kind[x] then return "userdata" end;return type(x)end
 local env=setmetatable({sdk=sdk,type=typ,__wmp_call=binding==1 and call,__wmp_address=binding==1 and addr},{__index=_G})
 local run=assert(load(code,"=check","t",env))()
 local nodes={}
 for i=1,12 do nodes[i]=node(i) end
 for i=1,6 do children[nodes[i]]=nodes[i*2] end
 for i=1,5 do sibling[nodes[i*2]]=nodes[i*2+1] end
 if slot==4 then children[nodes[1]]=nil end
 local results={"existing"}
 local ok,err=pcall(run,nodes[1],{face=slot+2},results)
 return table.concat(events,"/"),table.concat(results,"|"),tostring(ok)..tostring(err),#events
end
local n=0
for bind=0,2 do
 for slot=0,4 do
  for step=0,1 do
   local _,_,_,count=sample(old,bind,slot,0,step)
   for fault=0,count do
     local a,b,c=sample(old,bind,slot,fault,step)
     local x,y,z=sample(fast,bind,slot,fault,step)
     assert(a==x and b==y and c==z,("%d %d %d %s %s"):format(bind,slot,fault,c,z))
     n=n+1
   end
  end
 end
end
print("matched",n)
