-- 比较过程不产生可供调用者修改的第二份装备清单。无头盔、空槽和错误数据分开验证。
local slots=assert(loadfile("src/runtime/Remote/VisualSlots.lua"))()
local names={"_Helm","_Body","_Arm","_Waist","_Leg","_Slinger"}
local calls = 0
local function read(t,k)
    calls=calls+1
    return t[k]
end
local whole={get_field=read}
for i,name in ipairs(names) do
    whole[name]={get_field=read,_ID=i*5,_SubID=i*2}
end
local info={get_field=read,ArmorSetID_WholeBody=whole}
local function expect(snapshot,value)
    calls=0
    assert(slots.matches(info,snapshot)==value and calls==19)
end
for _,id in ipairs({0,-2147483648,-1,2147483647}) do
    whole._Helm._ID=id
    local snapshot=slots.read(info)
    assert(snapshot._Helm.id==id)
    expect(snapshot,true)
    for _,field in ipairs(names) do
        local current=snapshot[field]
        snapshot[field]=nil
        expect(snapshot,false)
        snapshot[field]=current
        local last=current.sub_id
        current.sub_id=last+1
        expect(snapshot,false)
        current.sub_id=last
        expect(snapshot,true)
    end
end
local original=slots.read(info)
whole._Helm._ID=0
whole._Slinger._ID=.3
local ok,err=pcall(slots.matches,info,original)
assert(not ok and err:find("invalid source armor pair",1,true))
whole._Slinger=nil
ok,err=pcall(slots.matches,info,original)
assert(not ok and err:find("missing armor slot _Slinger",1,true))
print("slot comparison: six slots, absent helm, mutations and delayed type errors passed")
