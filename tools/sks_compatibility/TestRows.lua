-- Execute the transformed SKS producers verbatim. No REF globals or game input.
local root,previous,candidate=...
local function source(path)
    local f=assert(io.open(path,"rb"))
    local raw=f:read("a"); f:close(); return raw
end
local function section(text,a,b)
    local i=assert(text:find(a,1,true),a)
    return text:sub(i,assert(text:find(b,i+1,true))-1)
end
local util=source(root.."/ShapeKeySystem_Core/Util.lua")
local U=assert(load("local U={}\n"..section(util,"function U.copy(","function U.clamp(").."\nreturn U"))()
local function same(a,b,context)
    if type(a)~="table" or type(b)~="table" then
        assert(a==b,context.." mismatch "..tostring(a).." "..tostring(b));return
    end
    for i,v in pairs(a) do same(v,b[i],context.."/"..tostring(i)) end
    for i in pairs(b) do assert(a[i]~=nil,context.." extra "..tostring(i)) end
end
local env={U=U,C={},cfg={translate_keys=true,language="zh"},Labels={},I18n={lang="zh",tr=function(x)return x end,f=string.format},
           Presets={},SKS={adapter={slot_names={["2"]="Body",["4"]="Waist"}}}}
setmetatable(env,{__index=_G})
function env.Presets.model_of(p)return p:match("^(ch%d+_%d+_%d+)(%d)$")end
function env.SKS.adapter.actor_name(n)return n and env.I18n.lang..n end
-- 1.23 has no actor_name fallback. Exercise its built-in model-name lookup
-- with the same two localized models as the later adapters.
if arg[4]=="1.23.0" then
    env.SKS.adapter.id,env.SKS.adapter.model_names="mhwilds","models"
    function U.path(...) return table.concat({...},"/") end
    function U.load_json(path)
        assert(path=="builtin/mhwilds/models")
        return {models={
            ch03_001_000={zh="zh01",en="en01"},
            ch03_002_000={zh="zh02",en="en02"},
        }}
    end
end
local labels={}
function env.Labels.of(name)return labels[name] end
local src=source(root.."/ShapeKeySystem_Core/Sculpt.lua")
env.Sculpt=assert(load("local S,K={},{member={},groups={},keys={},undo={},redo={}};S.K=K\n"..
    src:match("function S%.effective%(.-\nend").."\n"..src:match("function S%.group_of%(.-\nend").."\nreturn S"))()
local S=env.Sculpt
S.RANGE={0,1};S.MAX_OPTIONS=10
S.can_undo=function() return #S.K.undo>0 end;S.can_redo=function()return false end
S.is_dirty=function() return env.dirty or false end
local function loader(file)
    local text=source(file)
    return assert(load([[
local state={sculpt={keys={},groups={},rev=0},runtime={ui_open=false}}
local function bump(k) state[k].rev=state[k].rev+1 end
]]..section(text,"local function label_of(","local function build_settings_state(")
        ..section(text,"local function sculpt_entry_state(","local function bind_target(")
        ..section(text,"local function build_sculpt_state(","local function resolve_bindings(")
        .."\nreturn build_sculpt_state,state",file,"t",env))()
end
local old,oldstate=loader(previous)
local run,state=loader(candidate)
local part="ch03_001_0002"
local function key(i)
    return {name="a"..i,group=part,parts={part},owner=i%2==1 and "expression" or "self",default=0.0,value=0,overrides={}}
end
local keys=S.K.keys
for i=1,120 do keys[i]=key(i);if i%3==1 then labels[keys[i].name]="label"..i end end
local cases=0
local function check(label,mode)
    local prior=state.sculpt.keys
    local clone=U.copy(prior)
    old();run()
    same(oldstate,state,label)
    same(clone,prior,label.." previous snapshot mutated")
    local n=0;for i,r in ipairs(state.sculpt.keys) do if rawequal(r,prior[i]) then n=n+1 end end
    if mode then assert(n==mode,label.." reused "..n.." expected "..mode)end
    cases=cases+1
end
check("fresh",0);check("steady",120)
local a=keys[1]
labels.a2=labels.a1;check("new duplicate labels",118);check("duplicates remain",118)
labels.a2=nil;check("duplicates go",118)
a.parts[2]="ch03_001_0004";check("parts",119);check("two slots",120)
env.I18n.lang="en";check("localized slot unchanged",120)
a.parts[2]="ch03_002_0004"; check("mixed labels",119)
env.I18n.lang="zh";check("language",119)
a.owner="self";a.default=0.333;a.value=0.124;check("owner",119)
a.overrides[part]=0.237;check("override",119);a.overrides[part]=nil;check("remove override",119)
a.section="sect";check("section",119);check("fixed",120)
S.RANGE[2]=1.5;check("range",0);check("range retained",120)
local g={name="mouth",value=1,options={{name="one",values={a1=0.78,a2=0}}}}
S.K.groups={g};S.K.member.a1={{group=g,options={[1]=1}}};a.held=0.78
check("hold",119);check("group edited",119)
a.held=nil;S.K.member.a1=nil;S.K.groups={};check("release",119)
env.C.edit_mode=true;check("edit",0);env.C.edit_mode=false
state.runtime.ui_open=true;oldstate.runtime.ui_open=true;check("open",0)
state.runtime.ui_open=false;oldstate.runtime.ui_open=false
env.C.preview=true;check("preview",0);env.C.preview=false
env.C.menu=true;check("menu",0);env.C.menu=false
env.C.preview_open=true;check("preview_open",0);env.C.preview_open=false
state.sculpt.keys[1].bad=true;check("unknown field",119)
state.sculpt.keys[1].parts.other=true;check("old part modified",119)
state.sculpt.keys[1].part_labels.extra="x";check("old label modified",119)
setmetatable(state.sculpt.keys[1],{});check("old metatable",119)
table.remove(keys);check("lost key",119);keys[120]=key(120);check("new key",119)
S.K.by_name={a1=a}
env.C.sculpt_preset={id="a",name="a",values={a1=.6}}
env.dirty=true
for i=1,96 do
    local k=keys[(17*i)%120+1]
    local mode=i%8
    if mode==0 then k.in_preset=not k.in_preset
    elseif mode==1 then k.group="g"..i;k.parts[1]=k.group
    elseif mode==2 then k.parts[2]=i%3==0 and "opaque" or nil
    elseif mode==3 then k.overrides[part]=1/i
    elseif mode==4 then k.section="a"..i
    elseif mode==5 then env.cfg.language=i%3==0 and "zh" or "en"
    elseif mode==6 then k.owner= k.owner=="expression" and "self" or "expression"
    else k.default=i*0.001;k.value=i*0.002 end
    check("change"..i)
end
for i=1,120 do keys[i]=key(i) end
env.cfg.language="zh";env.C.sculpt_preset=nil
check("reset");check("stable again",120)
print("PASS",cases)
local function bench(fn)
    for i=1,6 do fn() end
    collectgarbage("collect");collectgarbage("stop")
    local n=100;local before=collectgarbage("count")
    local t=os.clock()
    for i=1,n do fn()end
    local dt=(os.clock()-t)*1e6/n
    local kb=(collectgarbage("count")-before)/n
    collectgarbage("restart")
    return kb,dt
end
for k=1,6 do
    local a,b,c,d
    if k%2==1 then a,b=bench(old);c,d=bench(run)
    else c,d=bench(run);a,b=bench(old)end
    print("pair",a,c,b,d); assert(c<a*.5)
end
