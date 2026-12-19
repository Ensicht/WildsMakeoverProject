-- Lua 5.4。只给伪控制器的表写入两个测试值，关闭的文件句柄只用作 userdata。
local base = "src/runtime/"
local module = assert(loadfile(base.."NpcHeadMotionBasis.lua"))()
local function run(use_class, userdata)
    local values, lookups, class_calls,log={},0,0,{}
    local api, definition, field, nullable, flag, value, mode, enum, method = {},{},{},{},{},{},{},{},{}
    function api.find_type_definition(name)
        assert(name=="app.mcHumanHeadControl")
        return definition
    end
    function definition:get_method(name) assert(name=="updateMain()"); return method end
    function definition:get_field(name) assert(name=="_OverwriteMotionBasisMode");return field end
    function field:get_type()return nullable end
    function field:get_declaring_type()return definition end
    function field:is_static()return false end
    function field:get_offset_from_base()return 35 end
    function nullable:get_field(name)return name=="_HasValue" and flag or name=="_Value" and value end
    function nullable:get_full_name()return "System.Nullable`1<app.mcHumanHeadControl.MOTION_BASIS>" end
    function nullable:get_valuetype_size()return 3 end
    function flag:get_type()return {get_full_name=function()return "System.Boolean"end}end
    function flag:get_offset_from_fieldptr()return 0 end
    function value:get_type()return enum end
    function value:get_offset_from_fieldptr()return 2 end
    function enum:get_field(name)
        if name=="CHEST_DIRECT" then return {get_data=function()return 7 end} end
        assert(name=="value__")
        return {get_type=function()return {get_full_name=function()return "System.Byte"end}end}
    end
    local function get(o,p)
        assert(values[o] and (p==35 or p==37))
        log[#log+1]="r"..p.."="..values[o][p]
        return values[o][p]
    end
    local function set(o,p,x)
        assert(values[o] and (p==35 or p==37))
        log[#log+1]="w"..p.."="..x
        values[o][p]=x
    end
    local vt={get_type_definition=function()return definition end,
        get_object_size=function()return 71 end,get_address=function(o)return values[o].id end}
    local function unit(id)
        local o={}
        if userdata then
            o=assert(io.open(base.."NpcHeadMotionBasis.lua","rb"))
            o:close()
        end
        debug.setmetatable(o,{__index=function(_,k)
            if k=="read_byte" then lookups=lookups+1;return get end
            if k=="write_byte" then lookups=lookups+1;return set end
            return vt[k]
        end})
        values[o]={[35]=0,[37]=19,id=id}
        return o
    end
    local class={read_byte=function(...)class_calls=class_calls+1;return get(...)end,
        write_byte=function(...)class_calls=class_calls+1;return set(...)end}
    local first,second=unit(901),unit(902)
    local start,finish
    function api.hook(m,a,b)assert(m==method and not start);start,finish=a,b end
    function api.is_managed_object(o)return values[o]~=nil end
    api.to_int64=function(id)return id end
    local scope={}
    local state={get_hook_storage=function()return assert(scope[#scope])end}
    local function enter(id)
        scope[#scope+1]={}
        start({false,id})
    end
    local function leave()
        assert(finish(26)==26)
        assert(next(scope[#scope])==nil)
        scope[#scope]=nil
    end
    local generation=12
    local metric={active=0,submitted=0,consumed=0}
    local bind=module.new(api,state,metric,function()return generation end,use_class and class or nil)
    local function register(obj)
        return assert(bind(function()return obj end,generation,function()return true end,obj))
    end
    local a,b=register(first),register(second)
    assert(metric.active==2 and register(first)==a)
    for i=1,600 do
        local q,r=values[first],values[second]
        q[35],q[37]=0,19
        enter(901)
        assert(q[35]==1 and q[37]==7)
        enter(902)
        assert(r[35]==1 and r[37]==7)
        enter(901);leave()
        enter(500);leave()
        assert(q[35]==1 and q[37]==7)
        leave()
        assert(r[35]==0 and r[37]==19)
        if i%3==0 then q[35]=0 elseif i%3==1 then q[37]=63 end
        leave()
        if i%3==0 then assert(q[35]==0 and q[37]==7)
        elseif i%3==1 then assert(q[35]==1 and q[37]==63)
        else assert(q[35]==0 and q[37]==19)end
    end
    -- 当前调用尚未返回时，另一轮登记交回同一地址的新包装。
    local replacement=unit(901)
    local function bind_again(object)
        return assert(bind(function()return object end,generation,function()return true end,first))
    end
    local r1,r2=values[first],values[replacement]
    r1[35],r1[37],r2[35],r2[37]=0,11,0,43
    enter(901)
    assert(r1[35]==1 and r1[37]==7 and bind_again(replacement)==a)
    enter(901)
    assert(r2[35]==1 and r2[37]==7 and metric.active==2)
    leave()
    assert(r2[35]==0 and r2[37]==43 and r1[35]==1)
    leave()
    assert(r1[35]==0 and r1[37]==11)
    a()
    local release=bind_again(first)
    assert(release~=a)
    a()
    enter(901)
    assert(r1[35]==1 and r2[35]==0)
    leave()
    release()
    assert(metric.active==1)
    generation=13
    enter(902);leave()
    a();a();b()
    enter(901);leave()
    assert(metric.active==0 and metric.submitted==1203 and metric.consumed==200 and #scope==0)
    if use_class and userdata then assert(class_calls>8000 and lookups==0)
    else assert(lookups>8000 and class_calls==0) end
    return table.concat(log,",")
end
local standard=run(false,true)
assert(standard==run(true,true) and standard==run(true,false))
print("PASS 3609 head motion overrides including nesting, rebinding, early returns and external changes")
