-- Scratch data is private to one Lua state. No game object is cached here.
do
    local adapter = "ShapeKeySystem_Games.Wilds.Adapter"
    names.perf = core .. "Perf"
    names.cond = core .. "CondExpr"
    names.native_signals = core .. "NativeSignals"
    local function feature(id, modules, patch, requires)
        M.features[#M.features+1] = {id=id, modules=modules, after_patches=id=="outfit_profile_module", patch=patch, requires=requires}
    end
    local function uses(doc, fn, name, n)
        for _,pos in ipairs(doc.occurrences[name] or {}) do
            if pos >= fn.first and pos <= fn.last and doc.tokens[pos-1].value~="." then n=n-1 end
        end
        assert(n==0,"extra uses of "..name)
    end
    -- REFramework restores the Lua searcher list even for a cached require.
    -- Retain only the companion module. Look up the current rig on every call.
    feature("outfit_profile_module", {names.api}, function(get,plan)
        local d,v=get(names.api),{}
        assert(not d.occurrences.__wmp_outfit_module)
        local calls={}
        local expr='require("WMPDependencyCompatibility.SksOutfitProfiles")'
        d:find(expr,nil,nil,true,function(hit)
            assert(d.tokens[hit.last+1].value==".")
            local method=d.tokens[hit.last+2].value
            assert(method=="focus" or method=="plan")
            calls[#calls+1]=hit
            return false
        end)
        assert(#calls>0)
        add(plan,names.api,d,"before",at(1),"local __wmp_outfit_module = "..expr,v)
        for _,hit in ipairs(calls) do add(plan,names.api,d,"replace",hit,"__wmp_outfit_module",v) end
    end, {"primary_binding"})

    feature("tick_laps", {names.api}, function(get,plan)
        local d,v=get(names.api),{}
        assert(not d.occurrences.__wmp_lap)
        local tick=assert(d:func("local function tick("))
        import(d,names.perf,"perf",v)
        local timer=find(d,"local @clock = @perf.clock",v)
        local head=find(d,[=[
local @section = @clock()
local function @lap(@name)
    local @now = @clock()
    @perf.record(@name,@now-@section)
    @section = @now
end
]=],v,tick)
        assert(timer.last < tick.header.first and head.first==tick.first)
        uses(d,tick,v.section,3)
        local hits={}
        for _,pos in ipairs(d.occurrences[v.lap]) do
            if pos>head.last and pos<=tick.last then
                assert(d:enclosing_function(at(pos))==tick.header.first+1)
                assert(d.tokens[pos+1].value=="(" and d.tokens[pos+2].kind=="string" and d.tokens[pos+3].value==")")
                hits[#hits+1]={first=pos,last=pos+1}
            end
        end
        assert(#hits>0)
        add(plan,names.api,d,"before",tick.header,[=[
local function __wmp_lap(@section,@name)
    local @now=@clock()
    @perf.record(@name,@now-@section)
    return @now
end
]=],v)
        add(plan,names.api,d,"replace",head,"local @section = @clock()",v)
        for _,hit in ipairs(hits) do
            add(plan,names.api,d,"replace",hit,"@section = __wmp_lap(@section, ",v)
        end
    end)
    feature("wilds_primary_reads", {adapter}, function(get,plan)
        local d,v=get(adapter),{}
        assert(not d.occurrences.__wmp_primary_ready and not d.occurrences.__wmp_primary_root)
        local root,ready=member(d,"primary_root",v),member(d,"primary_ready",v)
        local a=find(d,[=[
local @ok, @tr = pcall(function()
    return sdk.get_managed_singleton("app.PlayerManager"):call("getMasterPlayer"):call("get_Object"):call("get_Transform")
end)
return @ok and @tr or nil
]=],v,root)
        local b=find(d,[=[
local @success = false
pcall(function()
    @success = sdk.get_managed_singleton("app.PlayerManager"):call("getMasterPlayer")
        :get_field("<Character>k__BackingField"):call("get_IsSetUp") == true
end)
return @success
]=],v,ready)
        assert(a.first==root.first and a.last==root.last and b.first==ready.first and b.last==ready.last)
        assert(root.first==root.header.last+2 and ready.first==ready.header.last+2)
        add(plan,adapter,d,"before",root.header,[=[
local function __wmp_primary_root()
    return sdk.get_managed_singleton("app.PlayerManager"):call("getMasterPlayer"):call("get_Object"):call("get_Transform")
end
]=],v)
        add(plan,adapter,d,"replace",a,"local ok,tr=pcall(__wmp_primary_root)\nreturn ok and tr or nil",v)
        add(plan,adapter,d,"before",ready.header,[=[
local function __wmp_primary_ready()
    return sdk.get_managed_singleton("app.PlayerManager"):call("getMasterPlayer")
        :get_field("<Character>k__BackingField"):call("get_IsSetUp") == true
end
]=],v)
        add(plan,adapter,d,"replace",b,"local ok,ready=pcall(__wmp_primary_ready)\nreturn ok and ready or false",v)
    end)
    feature("metric_sort_storage", {names.perf}, function(get,plan)
        local d,v=get(names.perf),{}
        assert(not d.occurrences.__wmp_sort_spare and not d.occurrences.__wmp_fourth)
        local record=member(d,"record",v)
        find(d,"local @values, @slot = @window.values, @window.next",v,record)
        find(d,"@window.next,@window.calls = @slot % @size + 1,@window.calls + 1",v,record)
        local hit=find(d,[=[
if @window.calls==1 or @window.calls % @size==0 then
    local @sorted={}
    for @index,@val in ipairs(@values) do @sorted[@index]=@val end
    table.sort(@sorted)
    @metric.p95=@sorted[math.ceil(#@sorted * 0.95)]
end
]=],v,record)
        assert(hit.last==record.last)
        uses(d,record,v.sorted,5)
        add(plan,names.perf,d,"before",record.header,[=[
local __wmp_sort_spare
-- For exactly 60 samples the published nearest-rank P95 is the fourth
-- largest value, counting ties. Keep stock sorting for other windows.
local function __wmp_fourth(values)
    local a,b,c,d=-math.huge,-math.huge,-math.huge,-math.huge
    for i=1,60 do
        local x=values[i]
        if x~=x or (x==0 and 1/x<0) then return nil end
        if x>d then
            if x>c then
                if x>b then
                    if x>a then d,c,b,a=c,b,a,x
                    else d,c,b=c,b,x end
                else d,c=c,x end
            else d=x end
        end
    end
    return d
end
]=],v)
        -- Never lend the same scratch array to nested record() invocations.
        add(plan,names.perf,d,"replace",hit,[=[
if @window.calls==1 or @window.calls % @size==0 then
    local n=#@values
    local fast=n==60 and __wmp_fourth(@values)
    if fast then
        @metric.p95=fast
    elseif n==1 then
        @metric.p95=@values[1]
    else
        local sorted=__wmp_sort_spare or {}
        __wmp_sort_spare=nil
        for i=#sorted,n+1,-1 do sorted[i]=nil end
        table.move(@values,1,n,1,sorted)
        table.sort(sorted)
        @metric.p95=sorted[math.ceil(n * 0.95)]
        __wmp_sort_spare=sorted
    end
end
]=],v)
    end)
    feature("idle_condition_tables", {names.cond}, function(get,plan)
        local d,v=get(names.cond),{}
        local update=member(d,"update",v)
        params(d,update,v,"live")
        local start=find(d,[=[
local @data = @cur and @cur.data
local @set, @want = @api.playing_set, {}
]=],v,update)
        local guard=find(d,"if @data and @live then",v,update)
        local write=find(d,"if not @want[@s.clip] and @data.clips[@s.clip] then @want[@s.clip] = true",v,update)
        local view=find(d,"@want = { [@api.preview] = true }",v,update)
        local clips=find(d,"local @clips = @data and @data.clips or {}",v,update)
        local read=find(d,"for @id, @c in pairs(@clips) do local @a = @alpha[@id] or 0 local @w = @want[@id] and 1 or 0",v,update)
        find(d,"if not @clips[@id] then @alpha[@id] = nil",v,update)
        assert(start.last<guard.first and guard.last<write.first and d:block(guard.first)>write.last)
        assert(write.last<view.first and view.last<clips.first and clips.last<read.first)
        uses(d,update,v.want,5)
        uses(d,update,v.clips,3)
        assert(not d.occurrences.__wmp_empty)
        add(plan,names.cond,d,"before",update.header,"local __wmp_empty = {}",v)
        add(plan,names.cond,d,"replace",start,[=[
local @data = @cur and @cur.data
local @set, @want = @api.playing_set, @data and @live and {} or __wmp_empty
]=],v)
        add(plan,names.cond,d,"replace",clips,"local @clips = @data and @data.clips or __wmp_empty",v)
    end)
    feature("lazy_signal_context", {names.api,names.native_signals}, function(get,plan)
        local api,d,v,u=get(names.api),get(names.native_signals),{},{}
        import(api,names.native_signals,"signals",v)
        local tick=assert(api:func("local function tick("))
        local use=find(api,[=[
@signals.tick(@api.adapter, (@face or not @cutscene) and true or "hold", {face=@face})
]=],v,tick)
        local nt=member(d,"tick",u)
        local header=find(d,"function @api.tick(@adapter,@stable,@ctx)",u)
        local take=find(d,"local @ok,@snapshot,@why=pcall(@adapter.native_snapshot,@ctx)",u,nt)
        find(d,"if not @due then return end",u,{first=nt.first,last=take.first-1})
        uses(d,nt,u.ctx,1)
        assert(header.first==nt.header.first and not d.occurrences.__wmp_tick_signal)
        assert(not d.occurrences.__wmp_as_face and not d.occurrences.__wmp_context_owner and not d.occurrences.__wmp_face_tick)
        add(plan,names.native_signals,d,"replace",header,
            "local function __wmp_tick_signal(@adapter,@stable,@ctx,__wmp_as_face)",u)
        add(plan,names.native_signals,d,"before",take,"if __wmp_as_face then @ctx={face=@ctx} end",u)
        add(plan,names.native_signals,d,"after",at(nt.finish),[=[
function @api.tick(adapter,stable,context)
    return __wmp_tick_signal(adapter,stable,context,false)
end
@api.__wmp_context_owner = @api.tick
function @api.__wmp_face_tick(adapter,stable,face)
    return __wmp_tick_signal(adapter,stable,face,true)
end
]=],u)
        add(plan,names.api,api,"replace",use,[=[
if @signals.tick and @signals.tick==@signals.__wmp_context_owner and @signals.__wmp_face_tick then
    @signals.__wmp_face_tick(@api.adapter, (@face or not @cutscene) and true or "hold", @face)
else
    @signals.tick(@api.adapter, (@face or not @cutscene) and true or "hold", {face=@face})
end
]=],v)
    end)
end
