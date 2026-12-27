-- 实机等候中 creating() 可以登记、销毁或替换部件。前置只保留标量，后置只认当代的归属。
local src, before = arg[1] or "src/runtime/",arg[2]=="before"
local Hooks=dofile(src.."/NpcHooks.lua")
local Runtime=dofile(src.."/NpcVisibilityRuntime.lua")
local hooks, frames, conversions, addresses, errors, events = {},{},0,0,0,0
local ready, match, queued, mread=true,true,0,0
local td = {is_a=function() return true end}
local creator = {get_type_definition=function() return td end}
local sdk = {
    hook=function(m,pre,post) hooks[m]={pre,post};return true end,
    to_int64=function(v)
        if type(v)=="number" then addresses=addresses+1; return v end
        conversions=conversions+1
        if v=="malformed" then error("invalid return") end
        return v=="continue" and 1 or 0
    end,
    to_ptr=function(v)return v end,
    to_managed_object=function()mread=mread+1;return creator end
}
local thread={get_hook_storage=function()return frames[#frames]end}
local driver={error=function()errors=errors+1 end}
local h=Hooks.new(sdk,thread,driver)
local rt=setmetatable({
    sdk=sdk,api={identity=function(s)return s end},count=1,forward_count=1,generation=1,
    creators={},regions={},settings={},accessories={},stats={armor_wait_cycles=0,armor_ready=0},
    methods={{method="creator",event="creator_step"},{method="reg",event="region_registered"},
        {method="hair",event="hair_root_registered"}},
    hair_roots={}, creator_type=td,
    creator_ready={call=function()return ready end},creator_input={get_data=function()return match and 9 or 10 end},
    _event=function()events=events+1;return true end,
    _queue_armor=function()queued=queued+1;return true end,
}, Runtime)
h:install_visibility(rt)
h.active=true
local function begin(addr,m)
    local f={}
    frames[#frames+1]=f
    hooks[m or "creator"][1]({nil,addr})
    return f
end
local function finish(v,m)
    local f=table.remove(frames)
    frames[#frames+1]=f
    assert(hooks[m or "creator"][2](v)==v and next(f)==nil)
    frames[#frames]=nil
end
local function step(key,v) begin(key);finish(v) end
local function fresh()
    return {active=true,entry={replacement=9},ready_creators={},creators={[17]=3,[18]=true},generation=rt.generation}
end
local record=fresh()
for i=1,4096 do step(i+27,i%2==1 and "continue" or "end") end
assert(conversions==(before and 4096 or 0) and addresses==4096 and mread==0)
-- 子调用登记归属，父调用后置按最新归属完成，下一帧的重复完成不得再次提交。
begin(17);step(23,"continue");rt.creators[17]=record;finish("end")
assert(queued==1 and record.ready_creators[17] and mread==1)
step(17,"end");assert(queued==1 and mread==1)
step(17,"continue");assert(not record.ready_creators[17] and rt.stats.armor_wait_cycles==1)
ready=false;step(17,"end");assert(queued==1 and not record.ready_creators[17])
ready,match=true,false;step(17,nil);assert(queued==1 and not record.ready_creators[17])
match=true;step(17,nil);assert(queued==2 and record.ready_creators[17])
rt.creators[18]=record;step(18,"end");assert(events==1 and record.ready_creators[18])
step(18,"continue");assert(not record.ready_creators[18])
local conv=conversions
begin(17);rt.creators[17]=nil;finish("continue")
rt.creators[17]=record;record.forward_stopped=true;step(17,"continue")
record.forward_stopped=false;record.active=false;step(17,"continue")
record.active=true;begin(17);rt.generation=2;finish("end")
assert(conversions==conv+(before and 4 or 0) and record.ready_creators[17] and queued==2)
record=fresh();rt.creators[17]=record
step(17,"malformed");assert(errors==1)
step(17,"end");assert(queued==3 and rt.stats.armor_ready==3)
rt.regions["11"]=record;begin(17,"reg");finish("continue","reg");assert(events==2)
-- 保留 Runtime:complete 布尔入口。停用后不保存 token，嵌套的原始 retval 原样返回。
rt:complete(17,2,false);assert(not record.ready_creators[17])
rt:complete(17,2,true);assert(queued==4)
h.active=false;step(17,"end");h.active=true
rt.forward_count=0;step(17,"end")
assert(#frames==0 and errors==1 and queued==4)
print("PASS creator",addresses,conversions,queued,events,errors)
