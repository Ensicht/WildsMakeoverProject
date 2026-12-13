-- Exercise both actual mask builders with zero-based shape indices.
local old,new,bench=...
local function bind(body)
    local env={Sculpt={}}
    local stock=function() end
    env.Sculpt.__wmp_mask_reader=stock
    local run=assert(load("return function(C)\n"..body.."\nreturn owned end", "=mask","t",setmetatable(env,{__index=_G})))()
    return function(rows,off)
        env.Sculpt.rebuild=off and function() end or stock
        return run(rows)
    end
end
local previous,current=bind(old),bind(new)
local function row(m,t,count)return {mesh=m,idxs=t,count=count or #t} end
local function list(...)
    local r={}
    for _,t in ipairs{...} do r[#r+1]={targets={t}} end
    return {rigs=r}
end
local function identical(x,y)
    for mesh,t in pairs(x)do
        assert(y[mesh])
        for i,v in pairs(t)do assert(y[mesh][i]==v)end
        for i,v in pairs(y[mesh])do assert(x[mesh][i]==v)end
    end
    for mesh in pairs(y)do assert(x[mesh])end
end
local checks,hits=0,0
local function check(r)
    local a=previous(r);local b=current(r)
    identical(a,b);identical(a,current(r,true));checks=checks+1
    return b
end
local t={0,2,4}
local r=list(row(1,t),row(2,t),row(3,{0,2,3}),row(4,t,2))
local q=check(r);assert(q[1]==q[2] and q[2]~=q[3] and q[1]~=q[4])
local other=current(r,true);assert(other[1]~=other[2] and current(r)[1]~=q[1])
r.rigs[2].targets[1].idxs={0,2,4};t[3]=7
local p=check(r);assert(p[1][7] and not p[2][7] and q[1][4] and not q[1][7])
local v={0}
local x=check(list(row(1,v),row(2,v),row(1,{1}),row(3,v),row(3,{2}),row(1,{2})))
assert(x[1][2] and x[1][1] and not x[2][1] and not x[2][2] and not x[3][1])
local proxy=setmetatable({},{__index=function(o,i)return i+7 end})
check(list(row(1,{8,9}),row(2,proxy,2),row(1,proxy,2)))
check(list(row(1,{0,0}),row(2,{0,1}),row(3,{}),row(4,{}),row(5,{1,1}),row(6,{-1,0})))
check(list());check(list(row(1,{1,3})))
-- Equal-length permutations, changed layouts, repeated targets and role churn.
math.randomseed(7281,4)
for j=1,360 do
    local a={rigs={}}
    local limbs={}
    for m=1,6 do limbs[m]={}end
    for k=1,math.random(0,21) do
        local targets={}
        for w=1,math.random(0,4) do
            local slots={}
            for i=1,math.random(0,18) do slots[i]=math.random(-1,25) end
            targets[w]=row(limbs[math.random(1,6)],slots)
        end
        a.rigs[k]={targets=targets}
    end
    check(a)
end
local retired=setmetatable({},{__mode="v"})
do
    local a,b={},{}
    local rr=list(row(a,{0,2}),row(b,{0,2}))
    local after=current(rr)
    retired[1],retired[2],retired[3]=a,b,after[a]
end
collectgarbage('collect');collectgarbage('collect');assert(next(retired)==nil)
print('MASKS',checks,'pass')
if not bench then return end
local function mark(fn,c,steps)
    collectgarbage('stop');collectgarbage('collect')
    for a=1,4 do fn(c) end
    local g=collectgarbage('count')
    local z=os.clock()
    for k=1,steps do fn(c) end
    local ms=os.clock()-z
    local n=collectgarbage('count')-g
    collectgarbage('restart')
    return ms*1e6/steps,n/steps
end
for _,kind in ipairs{'equal','mixed','diff','end','tiny'} do
    local r={rigs={}}
    local copies={}
    local width=kind=='tiny'and 3 or 34
    for j=1,24 do
        local vals={}
        local offset=(kind=='diff'and j or kind=='mixed'and j%6 or 0)
        for i=1,width do vals[i]=i-1+offset end
        if kind=='end' then vals[width]=vals[width]+j end
        if kind~='end' then
            copies[offset]=copies[offset] or vals
            vals=copies[offset]
        end
        r.rigs[j]={targets={row(j,vals)}}
    end
    for k=1,12 do
        local a,b,c,d
        if k%4==0 or k%4==1 then
            a,b=mark(previous,r,450);c,d=mark(current,r,450)
        else
            c,d=mark(current,r,450);a,b=mark(previous,r,450)
        end
        print("STEP",kind,k,a,b,c,d)
    end
end
