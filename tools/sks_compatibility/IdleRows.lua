-- Additional actor data is a read-only status view. Only reuse it while
-- closed, unchanged and still associated with exactly the same rigs.
do
    local function unchanged_rows(get,plan)
        local k,a=names.actors,names.api
        local d,api=get(k),get(a)
        local p=d:func("local function publish(")
        local tick=d:func("function M.tick(")
        local u=get("ShapeKeySystem_Core.Util")
        local c=u:func("function U.copy(")
        local copy=find(u,[=[if type(v)~="table" then return v end local t={} for k,x in pairs(v)do t[k]=U.copy(x) end return t]=],{},c)
        assert(copy.first==c.first and copy.last==c.last)
        local full=find(d,[=[
local rows = {}
for _, rig in ipairs(rigs) do
    local count, stable = 0, true
    for _, target in ipairs(rig.targets) do
        count = count + target.count
        stable = stable and target.stable >= Guard.STABLE_FRAMES
    end
    for _, target in ipairs(rig.manual) do
        count = count + #target.values
        stable = stable and target.stable >= Guard.STABLE_FRAMES
    end
    rows[#rows + 1] = {id = rig.id, label = rig.label, profile = rig.prog.id,
        binding = rig.binding and rig.binding.hit, channels = count, ready = stable,
        status = rig.status, warnings = U.copy(rig.warnings), eyes = U.copy(rig.eye_settings), gains = __wmp_copy_gains(rig.gains)}
end
M.state.instances, M.state.rev = rows, M.state.rev + 1
]=],{},p)
        assert(full.first==p.first and full.last==p.last)
        assert(not d.occurrences.__wmp_instance_view and not d.occurrences.__wmp_idle_view)
        find(api,"SKS.state,SKS.live=state,live",{})
        find(api,"state.scene.additional=ActorInstances.state",{})
        find(api,"state.runtime.ui_open=open",{})
        find(api,"local ActorInstances=require(\"ShapeKeySystem_Core.ActorInstances\")",{})
        local caller=find(api,"ActorInstances.tick(f,o)",{})
        local head=find(d,"function M.tick(current_frame, options)",{})
        local pulse=find(d,"if frame % 15==0 then publish() end",{},tick)
        add(plan,a,api,"replace",caller,[=[
ActorInstances.tick(f,o,state.runtime)
]=],{})
        add(plan,k,d,"before",head,[=[
local __wmp_instance_view
do
    -- These weak values cannot keep a released actor, mesh or row alive.
    local links=setmetatable({}, {__mode="v"})
    local rev,seen,copy=nil,0,U.copy
    local kind=math.type
    local function same(a,b)
        if type(a)=="number" then
            return a==b and kind(a)==kind(b) and (a~=0 or 1/a==1/b)
        end
        return rawequal(a,b)
    end
    local function equal(a,b)
        if type(a)~="table" then return same(a,b) end
        if getmetatable(a)~=nil or type(b)~="table" or getmetatable(b)~=nil or rawequal(a,b) then return false end
        for i,item in next,a do
            if (type(i)~="string" and type(i)~="number") or not equal(item,b[i]) then return false end
        end
        for i in next,b do if a[i]==nil then return false end end
        return true
    end
    local allowed={id=true,label=true,profile=true,binding=true,channels=true,ready=true,status=true,
                   warnings=true,eyes=true,gains=true}
    local function matches()
        local s=M.state
        local rows=s.instances
        if s.rev~=rev or not rawequal(s,links.state) or not rawequal(rows,links.rows)
            or type(rows)~="table" or getmetatable(rows)~=nil or rawlen(rows)~=seen
            or #rigs~=seen or copy~=U.copy or not kind then return false end
        for i in next,rows do
            if kind(i)~="integer" or i<1 or i>seen then return false end
        end
        for i,rig in ipairs(rigs) do
            local r=rows[i]
            if not rawequal(rig,links[i]) or type(r)~="table" or getmetatable(r)~=nil
                or not same(r.id,rig.id) or not same(r.label,rig.label)
                or not same(r.profile,rig.prog.id) or not same(r.binding,rig.binding and rig.binding.hit)
                or not same(r.status,rig.status) then return false end
            for key in next,r do if not allowed[key] then return false end end
            local count,stable=0,true
            for _,target in ipairs(rig.targets) do
                count=count+target.count
                stable=stable and target.stable>=Guard.STABLE_FRAMES
            end
            for _,target in ipairs(rig.manual) do
                count=count+#target.values
                stable=stable and target.stable>=Guard.STABLE_FRAMES
            end
            if not same(r.channels,count) or r.ready~=stable or not equal(r.gains,rig.gains)
                or not equal(r.eyes,rig.eye_settings) or not equal(r.warnings,rig.warnings) then return false end
        end
        return true
    end
    __wmp_instance_view=function(view)
        local idle=type(view)=="table" and rawget(view,"ui_open")==false and copy==U.copy
        if idle and rev then
            local ok,unchanged=pcall(matches)
            if ok and unchanged then
                rev=rev+1
                M.state.rev=rev
                return
            end
        end
        -- One differing value refreshes the whole snapshot in the original
        -- publisher. Never patch rows or children retained by readers in place.
        rev=nil
        publish()
        if not idle then return end
        links.state,links.rows=M.state,M.state.instances
        for i=#rigs+1,seen do links[i]=nil end
        for i,rig in ipairs(rigs) do links[i]=rig end
        seen,rev=#rigs,M.state.rev
    end
end
]=],{})
        add(plan,k,d,"replace",head,"function M.tick(current_frame,options,__wmp_idle_view)",{})
        add(plan,k,d,"replace",pulse,"if frame%15==0 then __wmp_instance_view(__wmp_idle_view) end",{})
    end
    M.features[#M.features+1]={id="idle_instance_status",after_patches=true,
        modules={names.actors,names.api},requires={"actor_debug_rows"},patch=unchanged_rows}
end
