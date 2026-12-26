-- 缓存读写回归使用内存中的简化数据，不建立存档与真实配置文件。
local function load_module(name)
    if name=="WildsMakeoverProject.Remote.FaceSources" then
        return {is_personal=function(id)return id=="local" or id=="saved:3" end}
    end
    assert(name=="WildsMakeoverProject.StaticFaceCodec")
    return {
        validate_donor=function(g)return type(g)=="table" and g.valid end,
        gender_identity=function(v)return v end,
        replay_full_personal=function(full,codec)
            codec()
            if full.valid then return "encoded",{valid=true},11 end
        end
    }
end
local Cache=assert(loadfile("src/runtime/PersonalFaceCache.lua","t",
    setmetatable({require=load_module},{__index=_G})))()
local disk,bytes,reads,replays,writes,written,conflict={},'json',0,0,0
local hash=string.rep("7",64)
local api={
    personal_cache_read=function()reads=reads+1;return bytes,hash end,
    personal_cache_write=function(_,previous)
        assert(previous==hash)
        if conflict then return false,"changed" end
        writes=writes+1
        return true
    end,
    sha256=function()replays=replays+1;return hash end
}
local json={
    load_string=function()return disk end,
    dump_string=function(obj)written=obj.sources;return "next"end
}
local function sample(node_fields)
    local fields=node_fields
    local packet={valid=true,graph={{type="Object",fields=fields}},user_sha256="fixed"}
    return {state="female",graph={valid=true},gender_identity=11,observed_at=10,role_slot=1,full_appearance=packet}
end
disk.schema="wmp.personal-face-cache.v1"
disk.sources={["local"]=sample(),["saved:3"]=sample()}
local c=Cache.new(api,json)
local function commit(row,write)
    local n=writes
    c:commit({["local"]=row})
    assert(writes==n+write and not c.write_reason)
    if write>0 then assert(written["saved:3"].full_appearance) end
end
for i=1,4 do
    local r=sample({})
    r.observed_at=123*i
    commit(r,0)
end
assert(reads==4 and replays==0 and c.cached_states["saved:3"]=="female")
local frozen,info=Cache.freeze(api,json,{"local"})
assert(frozen["local"].full_appearance and not frozen["saved:3"] and info.initial_load=="ready" and replays==1)
commit(sample({nonempty=1}),1)
local changed=sample({})
changed.full_appearance.graph[1].type="Different"
commit(changed,1)
changed=sample({});changed.full_appearance.graph[1].other={}
commit(changed,1)
changed=sample({});changed.full_appearance.user_sha256="different"
commit(changed,1)
changed=sample({});changed.full_appearance=nil
commit(changed,1)
changed=sample({});changed.role_slot=0
commit(changed,1)
changed=sample({});changed.gender_identity=1
commit(changed,1)
commit({state="male",role_slot=1,observed_at=30},1)
disk.sources["local"]=sample({})
commit(sample(),0)
local last=writes
disk.sources["saved:3"].graph.valid=false
c:commit({["local"]=sample()})
assert(writes==last and c.write_reason=="invalid")
disk.sources["saved:3"].graph.valid=true
commit(sample(),0)
disk.sources["local"].full_appearance.valid=false
commit(sample({}),1)
conflict=true
last=writes
c:commit({["local"]=sample({x=1})})
assert(c.write_reason=="changed" and writes==last)
print("PASS observed time, empty fields, live state changes, digest conflict, invalid donors, static path")

do
    disk.sources={["local"]=sample(),["saved:3"]=sample()}
    conflict=false
    local loads=0
    json.load_string=function()loads=loads+1;return disk end
    local old,meta=Cache.freeze(api,json,{"local"})
    local function startup()
        return Cache.new(api,json,{personal_face_initial=meta,previous_personal_faces=old})
    end
    local same=startup()
    local n=writes
    same:commit({["local"]=sample({})})
    assert(loads==1 and same.cached_states["saved:3"]=="female" and writes==n and not same.first)
    same:commit({["local"]=sample({})})
    assert(loads==2 and writes==n)
    local other=startup()
    other:commit({["saved:3"]=sample({})})
    assert(loads==3 and writes==n)
    local changed=sample({})
    changed.role_slot=0
    startup():commit({["local"]=changed})
    assert(loads==4 and writes==n+1 and written["saved:3"].full_appearance)
    hash=string.rep("5",64)
    disk.sources["saved:3"]=sample()
    disk.sources["saved:3"].graph.valid=false
    local damaged=startup()
    damaged:commit({["local"]=sample({})})
    assert(loads==5 and writes==n+1 and damaged.write_reason=="invalid")
    disk.sources["saved:3"]=sample({})
    startup():commit({["local"]=sample({})})
    assert(loads==6 and writes==n+1)
    bytes=nil
    local unavailable=startup()
    unavailable:commit({["local"]=sample({})})
    assert(unavailable.write_reason and writes==n+1)
    print("PASS frozen initial state checked once, live disk read, changed and absent cache, preserved unused slots")
end
