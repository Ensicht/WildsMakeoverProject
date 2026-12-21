-- 在项目根用 Lua 5.4 运行基础项。联测 DLL 用 tests/native_linked_drive.cpp 配套的 Lua 宿主，
-- 第二个参数传本文件。不同 Lua 5.4 发行版的内部状态布局也可能不同。
local runtime=(rawget(_G,"project") and project.."/" or "").."src/runtime/"
local data=assert(loadfile(runtime.."NpcSmallGroundSitData.lua"))()
local sit=assert(loadfile(runtime.."NpcSmallGroundSit.lua","t",setmetatable({
    loadfile=function() return function() return data end end
},{__index=_G})))()
local total=0
for kind,clip in pairs(data.clips) do
    local rows=clip.rotation_count*#clip.frames
    assert(#clip.rotations==rows*8,kind)
    for i=0,rows-1 do
        local x,y,z,w=string.unpack("<i2i2i2i2",clip.rotations,1+i*8)
        assert((x|y|z|w)~=0,kind.." "..i)
    end
    total=total+rows
end
print("PASS nonzero clip rows", total)
local layer={}
local function read(o,k)
    if k=="getLayer(System.UInt32)" then return layer end
    return o[k:sub(5)]
end
local function same(a,b)
    if not a then assert(not b);return end
    assert(a.kind==b.kind and a.clip==b.clip and a.bones==b.bones and a.lengths==b.lengths)
    assert(a.first==b.first and a.mix==b.mix and a.weight==b.weight)
    if a.source or b.source then same(a.source,b.source) end
end
local ids={}
for k in pairs(data.primary) do ids[#ids+1]=tonumber(k) end
table.sort(ids)
local public,private=sit.bind({},read,{}),sit.bind({},read,{},true)
local samples=0
local function step(id,t)
    layer.MotionBankID=id and 1020 or 10
    layer.MotionID,layer.Frame=id,t
    local a,wa=public()
    local b,wb=private()
    same(a,b)
    assert(wa==wb)
    samples=samples+1
    return a,b
end
for _,first in ipairs(ids) do
    for _,last in ipairs(ids) do
        step(nil)
        local a,b=step(first,0)
        local later,r=step(first,23)
        assert(a~=later and a.first==0 and a.mix==0 and b==r)
        local source=r.first
        local x=step(last,1)
        if a.kind~=x.kind then assert(x.source and x.source.first==source) end
        for _,t in ipairs({2.1,5,0/0,math.huge,-math.huge,7.2,11,18,5,0}) do step(last,t) end
        assert(a.first==0 and a.mix==0)
    end
end
assert(not step(-1,12))
print("PASS public snapshots and private motion samples",#ids,samples)

local compute=rawget(_G,"measure_sample")
if not compute and arg and arg[1] then compute=assert(package.loadlib(arg[1],"wmp_seated_sample")) end
local function quat(w,x,y,z) return {w=w,x=x,y=y,z=z} end
local function pack(v) return string.pack("<dddd",v.x,v.y,v.z,v.w) end
local base=quat(1,0,0,0)
local test={{base=base,sampled_parent=base,index=11}}
local sample=step(1,99)
local marked=0
local f=assert(sit.prepare_seated_rows(test,{seated_sample=function(spec,_,_,_,_,input)
    assert(#spec==40 and input[0]==base)
    marked=marked+1
    error("test")
end}))
assert(not f(sample,base) and marked==1)
local orig=sit.rotation_components
sit.rotation_components=function()error("unexpected")end
assert(not f(sample,base) and marked==1)
sit.rotation_components=orig
local variant=setmetatable({},{__index=sit})
local probe=assert(variant.prepare_seated_rows(test,{ground_track=variant,
    seated_sample=function() marked=marked+1;return false end}))
variant.rotation_components=function()error("override should be handled by Lua")end
assert(not probe(sample,base) and marked==1)
variant.rotation_components=nil
assert(not probe(sample,base) and marked==2)
assert(not sit.prepare_seated_rows(test,{seated_sample=false}))
if not compute then return end
local direct=0
local function row(idx,parent)
    return string.pack("<I4i4dddd",idx,parent,.6,0,.8,0)
end
local function mul(a,b)
    local x,y,z,w=a.x,a.y,a.z,a.w
    return {x=(x*b.w+b.x*w)+(y*b.z-z*b.y),y=(y*b.w+b.y*w)+(z*b.x-x*b.z),
            z=(z*b.w+b.z*w)+(x*b.y-y*b.x),w=w*b.w-(x*b.x+y*b.y+z*b.z)}
end
local function localq(a,b)return mul(quat(a.w,-a.x,-a.y,-a.z),b)end
local function check_values()
    local clip=data.clips.loop
    local scope,world,target,parents={},{},{},{[0]=quat(.8,0,.6,0),quat(.6,0,0,.8)}
    local base=quat(0,.6,0,.8)
    for i=1,41 do
        local pi=(i-1)*(i%3==0 and -1 or 1)
        scope[i]=row(i+10,pi)
        if pi<0 then parents[2*i-1]=quat(.8,.6,0,0);parents[2*i]=quat(.6,0,.8,0) end
        world[i],target[i]={},{}
    end
    local layout=table.concat(scope)
    local pinned,subset,mask={},{},0
    for i=1,41 do
        if i%3==0 or i==1 or i==41 then mask=mask | (1 << (i-1)) end
        pinned[i],subset[i]={},{}
    end
    for f=0,#clip.frames-1 do
        for _,mix in ipairs({0,.001,.5,.999999}) do
            if f==#clip.frames-1 and mix~=0 then break end
            assert(compute(layout,clip.rotations,clip.rotation_count,f,mix,parents,world,target))
            assert(compute(layout,clip.rotations,clip.rotation_count,f,mix,parents,pinned,subset,mask))
            local sample={clip=clip,first=f,mix=mix}
            local prev
            for i=1,41 do
                local x,y,z,w=sit.rotation_components(sample,i+10)
                local wanted=mul(parents[0],mul(quat(w,x,y,z),base))
                local p=prev or parents[1]
                if i%3==0 then p=mul(prev,localq(parents[2*i],parents[2*i-1])) end
                assert(pack(wanted)==pack(world[i]),'world')
                assert(pack(localq(p,wanted))==pack(target[i]),'local')
                if mask & (1 << (i-1)) ~= 0 then
                    assert(pack(pinned[i])==pack(world[i]),'selected world')
                else
                    assert(next(pinned[i])==nil,'unrequested world')
                end
                assert(pack(subset[i])==pack(target[i]),'local rotation missing')
                prev=wanted
                direct=direct+1
            end
        end
    end
    local function rejects(spec,str,count,f,t,refs,a,b)
        local ok,done=pcall(compute,spec,str,count,f,t,refs or parents,a or world,b or target)
        assert(ok and done==nil)
    end
    local r,c=clip.rotations,clip.rotation_count
    for _,bad in ipairs({"",layout.."x",row(11,1)..layout:sub(41),row(11,-1)..layout:sub(41),
        row(0,0)..layout:sub(41),row(52,0)..layout:sub(41),layout..row(11,0)}) do
        rejects(bad,r,c,0,.2)
    end
    for _,n in ipairs({0,-1,math.maxinteger,1.5})do rejects(layout,r,n,0,.5)end
    for _,n in ipairs({-1,#clip.frames,math.maxinteger,2.5})do rejects(layout,r,c,n,.2)end
    for _,t in ipairs({-1,1,math.huge,-math.huge,0/0,"invalid"})do rejects(layout,r,c,0,t)end
    rejects(layout,r,c,#clip.frames-1,.5)
    rejects(layout,r:sub(2),c,0,.5)
    rejects(layout,("\0"):rep(c*8),c,0,0)
    rejects(layout,r,c,0,.5,{})
    rejects(layout,r,c,0,.5,nil,{})
    rejects(layout,r,c,0,.5,nil,nil,{})
    world[41]=1
    rejects(layout,r,c,0,.5)
    world[41]={}
    assert(compute(layout,r,c,0,.5,parents,world,target))
    for _,bad in ipairs({false,1.5,0,-1,"flag"}) do
        assert(compute(layout,r,c,0,.5,parents,world,target,bad)==nil)
    end
end
check_values()

print("PASS seated track and parent transforms",direct)
