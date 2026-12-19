-- Replay the author's actual gain math, actor tuning and WMP's alternate profile.
local path, expr = assert(arg[1]), assert(arg[2])
local env = setmetatable({}, {__index=_G})
env._G = env
local function copy(x)
    if type(x) ~= "table" then return x end
    local result = {}
    for k,v in pairs(x) do result[k]=copy(v) end
    return result
end
local program = {id="dress", channels={{name="smile",group="mouth"}}}
local build, resolve = 0, 0
local deps = {
    ["ShapeKeySystem_Core.Util"]={copy=copy},
    ["ShapeKeySystem_Core.Names"]={build_index=function() return {} end},
    ["ShapeKeySystem_Core.Presets"]={
        primary_part=function(parts) return parts[1] end,
        resolve_binding=function()
            resolve=resolve+1
            return {hit=true,data={profile="dress", gains={bone_gains={mouth=0.25}}}}
        end,
    },
    ["ShapeKeySystem_Core.Profile"]={
        registry={dress=true},
        resolve=function() return program end,
        compile=function() build=build+1;return program end,
    },
    ["WMPDependencyCompatibility.SksOutfitProgramCache"]={
        begin=function() return {} end,lookup=function() end,store=function() end,
    },
}
function env.require(name) return deps[name] or {} end
local function mod(name, file)
    local value = assert(loadfile(file or (path.."/"..name..".lua"), "t", env))()
    deps[name]=value
    return value
end
local X=mod("ShapeKeySystem_Core.Expression", expr)
local actors=mod("ShapeKeySystem_Core.ActorInstances")
local P=mod("WMPDependencyCompatibility.SksOutfitProfiles")
local source={bones=true,shape=true,bone=true}
local e={master_gain=1, gaze_gain=1, smoothing=0, region_gains={mouth=0.5}, bone_gains={}, channel_gains={}}
local lookup=P.plan({id="mhwilds"}, "primary", e, {sets={}}, source)
local part={{id="dress",fingerprint=3}}
local a=assert(lookup(part))
assert(a==lookup(part) and resolve==1 and build==1)
assert(a.gains[1]==0.5 and a.scales.mouth[1]==1 and a.scales.mouth[2]==0.5)
local worn={{primary=true}, {__wmp_sks_outfit_plan=a}, {__wmp_sks_outfit_plan=a}}
local n=0
local function refresh(...)
    n=n+1
    X.channel_gains(...)
end
local original=a.scales
for _,s in ipairs({
    {false,true,0.25,0,1}, {true,false,0.5,1,0}, {false,false,0,0,0}, {true,true,0.5,1,0.5},
}) do
    P.refresh_sources(worn,refresh,{bones=true,shape=s[1],bone=s[2]})
    assert(a.gains[1]==s[3] and a.scales==original and a.scales.mouth[1]==s[4] and a.scales.mouth[2]==s[5])
end
assert(n==4 and resolve==1 and build==1 and e.bone_gains.mouth==nil)
print("PASS live source toggles for shared outfit plans without rescan or recompilation")

-- The author's additional rigs use a second cache, independent of main scene rigs.
local actor={prog=program, expression=copy(a.tuning), eye_settings={sets={}}, gains={}, scales={}}
local found
for i=1,100 do
    local name=debug.getupvalue(actors.wmp_update_sources, i)
    if name=="rigs" then
        debug.setupvalue(actors.wmp_update_sources,i,{actor,{}})
        found=i
        break
    end
end
assert(found)
for _,s in ipairs({{false,true,0.25,0,1},{true,false,0.5,1,0},{false,false,0,0,0},{true,true,0.5,1,0.5}}) do
    actors.wmp_update_sources({bones=true,shape=s[1],bone=s[2]})
    assert(actor.gains[1]==s[3] and actor.scales.mouth[1]==s[4] and actor.scales.mouth[2]==s[5])
end
assert(build==1 and resolve==1)
print("PASS independent binding cache via upstream gain function")
