-- 同一段时钟用成组读取和逐项读取两次，比较坐下、坐定、起身和恢复。
local base = "src/runtime/"
local real = loadfile
local function tracks()
    local env = setmetatable({ loadfile=function(path)
        assert(path == "reframework/autorun/WildsMakeoverProject/NpcSmallGroundSitData.lua")
        return real(base.."NpcSmallGroundSitData.lua")
    end }, { __index=_G })
    return assert(real(base.."NpcSmallGroundSit.lua","t",env))()
end
local actor, pointer, layer = {}, {}, {}
local bank,id,stamp,mode = 1020,1,0,"mixed"
local function read(subject,key,part)
    if key=="getLayer(System.UInt32)" then
        assert(subject==actor and part==0)
        return layer
    end
    assert(subject==layer and part==nil)
    if key=="get_MotionBankID" then return bank end
    if key=="get_MotionID" then return id end
    assert(key=="get_Frame")
    return stamp
end
local plain=tracks().bind(actor,read,{},true)
local calls,reads=0,0
local function grouped(obj,group)
    assert(obj==pointer and group==1020)
    calls=calls+1
    if mode=="error" then error("missing motion") end
    if mode=="none" then return end
    if mode=="bad" then return group,0,"invalid" end
    if bank~=group then return bank end
    return bank,id,stamp
end
local candidate=tracks().bind(actor,function(...)
    reads=reads+1
    return read(...)
end,{},true,nil,nil,grouped,function(target)
    assert(target==actor)
    return pointer
end)
local function same(a,b,level)
    assert(level<=3)
    if not a or not b then assert(a==b) return end
    assert(a.kind==b.kind and a.first==b.first and a.mix==b.mix and a.weight==b.weight)
    same(a.source,b.source,level+1)
end
local steps=0
local function check()
    local n=reads
    local a,b=plain()
    local x,y=candidate()
    same(a,x,1)
    assert(b==y)
    if mode=="normal" then assert(n==reads) else assert(n<reads) end
    steps=steps+1
end
for _,case in ipairs({"normal","none","error","bad"}) do
    mode=case
    for _,action in ipairs({{10,1},{1020,101},{1020,1},{1020,102},{1020,901},{1020,902},
                           {1020,903},{1020,1101},{1020,1001},{1020,1102},{1020,99},{0,0}}) do
        bank,id=action[1],action[2]
        for i=0,1010,5 do
            stamp=i+.125
            check()
        end
        stamp=0/0
        check()
        stamp=math.huge
        check()
    end
end
assert(steps==calls)
print("PASS "..steps.." live-clock and fallback comparisons")
