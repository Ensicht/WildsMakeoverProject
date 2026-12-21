-- Same order as the Lua support check. A miss delegates to the original getter sequence.
local check=wmp_ground_current
local n=0
local function coord(x) return (string.unpack("f",string.pack("f",x))) end
local function aligned(x,y,z,expected,shift)
    return math.abs(coord(x))<1e-5 and math.abs(coord(y)-expected)<1e-5 and math.abs(coord(z)-shift)<1e-5
end
local function test(mask,weight,ctrl,points,fail)
    local a,b=ground_data(mask,weight,ctrl,points[1],points[2],points[3],points[4],points[5],points[6],fail)
    local enabled=mask & 31 ==1 or mask & 31 ==9
    assert((check(a)==true)==(enabled and weight==1 and fail==0))
    ground_data(mask,weight,ctrl,points[1],points[2],points[3],points[4],points[5],points[6],fail)
    local ok=check(b,1,0.049,-0.03,0.025)
    local same=(mask & 40==0)and ctrl==1 and fail==0
        and aligned(points[1],points[2],points[3],0.049,-0.03) and aligned(points[4],points[5],points[6],0.049,0.025)
    assert((ok==true)==same)
    assert(check(b)==nil and check(a,1,0.049,-0.03,0.025)==nil)
    n=n+1
end
for mask=0,127 do
    for fault=0,3 do
        for i=0,6 do
            local v={0,.049,-.03,0,.049,.025}
            for _,delta in ipairs({0,9e-6,-9e-6,1.1e-5,-1.1e-5,0/0})do
                if i>0 then v[i]=({0,.049,-.03,0,.049,.025})[i]+delta end
                test(mask,1,1,v,fault)
            end
        end
        for _,k in ipairs({0,1,2,255})do
            for _,w in ipairs({0,0.9,1,2,0/0})do test(mask,w,k,{0,.049,-.03,0,.049,.025},fault)end
        end
    end
end
local g,e=ground_data(1,1,2,0,.31,0,0,.31,0,0)
assert(check(g)and check(e,2,.31,0,0))
assert(check(nil)==nil and check(e,2,.31,0)==nil and check(e,0,.31,0,0)==nil and check(e,258,.31,0,0)==nil)
assert(check(e,2,.31,0,"0")==nil and check(e,2,.31,0,0/0)==nil)
print("Ground review",n,"scenarios")
