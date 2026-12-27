-- Exercise actual helper entry and collection of abandoned chain nodes.
local f = assert(io.open(..., "rb"))
local code = f:read("a")
f:close()
local trial = code:match("%-%- Bind only the fallback nodes.-\nend\n\nfunction M.materialize")
assert(trial)
local flags = {ref=0, sdk=0, builds=0}
local compiled = assert(load([[
local api = ...
local readers=api.readers
local M,native,sdk,pointer,numeric_reader = api.M,api.native,api.sdk,api.sdk.to_ptr,api.valid
local function type(x) if api.joints[x] then return "userdata" end return _G.type(x) end
]] .. trial:match("(.-)\nfunction M.materialize"),"=current","t"))
local state = {t=1,valid=true,delta=0,drop=false,ok=true}
local methods,native,M,sdk={},{},{},{}
sdk.to_ptr = function(x) return x end
local unique = setmetatable({}, {__mode="k"})
local j1,j2,j3={},{},{}
local joints={[j1]=true,[j2]=true,[j3]=true}
for x in pairs(joints)do x.get_address=function(self)return self end end
local function run()
    local function component(i)
        local n=state.t
        if i==1 then return {x=n,y=-n,z=0.0}
        elseif i==2 then return {x=n+1,y=-n,z=-0.0,w=n-1}
        else return {x=0.0,y=n/2,z=-0.0}end
    end
    for i,k in ipairs({"lpos","lrot","lscl"}) do
        methods[k] = {call=function(self,j) flags.ref=flags.ref+1; return component(i) end}
    end
    function native.pack_joints(x,links)
        flags.builds=flags.builds+1
        if state.valid then return {ptr=x[1],ref=links}end
    end
    function native.capture(x,tmp)
        flags.sdk=flags.sdk+1
        assert(x.ref[1]==x.ptr)
        if state.drop then return end
        local p,q,s=component(1),component(2),component(3)
        return {p.x+state.delta,p.y,p.z,q.x,q.y,q.z,q.w,s.x,s.y,s.z}
    end
    function native.at(v,i) assert(i==1);return table.unpack(v) end
    local custom, public={},{}
    local holder={pose=custom}
    compiled{readers={[custom]=true},joints=joints,M=M,native=native,sdk=sdk,valid=function()return state.ok end}
    local function check(node)
        state.t=state.t+1
        local p,q,s=M.signal_local(node,methods)
        local n=state.t
        assert(p.x==n and p.y== -n and q.x==n+1 and q.w==n-1 and s.y==n/2)
        assert(1/s.z==-math.huge)
    end
    local node={joint=j1}
    unique[node]=true
    check(node)
    for i=1,4096 do check(node) end
    assert(flags.ref==3 and flags.sdk==4097)
    node.joint=j2
    check(node);check(node)
    assert(flags.ref==6 and flags.builds==2)
    state.drop=true;check(node);check(node)
    state.drop=false;check(node)
    assert(flags.ref==15 and flags.builds==2 and flags.sdk==4100)
    for _,fail in ipairs({"delta","valid","ok"}) do
        local nextnode={joint=j3}
        unique[nextnode]=true
        local v=state[fail];state[fail]=fail=="delta" and 1 or false
        check(nextnode)
        state[fail]=v;check(nextnode)
    end
    assert(flags.ref==33)
    local child,other={joint=j1},{joint=j1}
    unique[child],unique[other]=true,true
    check(child);check(other)
    local reads=flags.sdk
    for i=1,1024 do
        local frame=assert(M.signal_round(holder))
        state.t=i
        for j=1,17 do
            local a,b,c=M.signal_local(j%2==1 and child or other,methods,frame)
            assert(a.x==i and b.x==i+1 and c.y==i/2)
        end
    end
    assert(flags.sdk==reads+1024)
    local outer=M.signal_round(holder)
    local function sample(t,node,k)
        state.t=t
        local a=M.signal_local(node,methods,k)
        assert(a.x==t)
    end
    sample(9,child,outer)
    local inner=M.signal_round(holder)
    sample(10,other,inner)
    sample(11,child,outer)
    -- If the same input changed during a nested evaluator, the old read
    -- must not populate a cache for the following invocation.
    sample(12,child,M.signal_round(holder))
    holder.pose=public
    assert(M.signal_round(holder)==nil)
    sample(13,child,nil);sample(14,other,nil)
    holder.pose=custom
    local s=M.signal_round(holder)
    sample(16,other,s)
    child.joint=j2
    sample(17,child,s)
    print('PASS 17408 same-evaluation inputs, 1024 captures, fresh evaluations and new identities')
end
local ok, why=pcall(run)
assert(ok,why)
collectgarbage("collect");collectgarbage("collect")
assert(not next(unique))
print("PASS fresh channel reads, lost field, mismatched value, new joint and weak chain keys",flags.ref,flags.sdk)
