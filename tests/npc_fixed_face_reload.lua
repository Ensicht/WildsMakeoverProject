table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local Native=require("WildsMakeoverProject.NpcNative")
local Sources=require("WildsMakeoverProject.Remote.FaceSources")
local sequence=0
local function object(fields)
    sequence=sequence+1
    local value={id=sequence,fields=fields or {}}
    function value:get_field(name)
        assert(not self.invalid,"caught (...) exception")
        return self.fields[name]
    end
    function value:call(name)
        if name=="get_PhysiqueStyle" then return 2 end
        if name=="get_Appearance" then return self.fields.appearance end
        error(name)
    end
    return value
end
local function fixture(personal,fixed_id)
    fixed_id=fixed_id or "preset:17"
    local cached=object({face=fixed_id,body="donor body",voice="donor voice"})
    local recipient=object({face="native face",body="recipient body",voice="recipient voice"})
    local reads,materialized=0,0
    local host={}
    function host:fixed_face_available(id) return id==fixed_id end
    function host:fixed_face(id)
        assert(id==fixed_id);reads=reads+1;return cached
    end
    function host:materialize_fixed_face(id)
        assert(id==fixed_id);materialized=materialized+1
        if self.pending then return nil,"fixed_face_graph_pending" end
        return object({face=id,body="donor body",voice="donor voice"})
    end
    function host:face_on_female(original,donor)
        assert(original==recipient or original==nil)
        return object({face=donor:get_field("face"),
            body=original and original:get_field("body") or "neutral body",
            voice=original and original:get_field("voice") or "neutral voice"})
    end
    function host:local_appearance() return cached,1 end
    local ids={personal and "local" or fixed_id}
    host.face_sources=assert(Sources.new(host,ids,42))
    function host:female_source(id,_,capture,same_gender)
        return self.face_sources:choose("npc/"..id,true,capture,same_gender)
    end
    local native=setmetatable({appearance_source=host,api={identity=function(o) return o.id end}},Native)
    function native:wrap_hunter_face(face) return object({appearance=face}) end
    return {native=native,host=host,cached=cached,recipient=recipient,wrapper=object({appearance=recipient}),
        reads=function() return reads end,materialized=function() return materialized end}
end

for _,case in ipairs({{false,"preset:17"},{true,"preset:17"},{false,"npc:NPC112_01_002"}}) do
    local independent,fixed_id=table.unpack(case)
    local f=fixture(false,fixed_id)
    local previous
    for i=1,5 do
        local wrapper,source=f.native:face_appearance("NPC102_00_001",true,
            not independent and f.wrapper or nil,false,true)
        assert(wrapper and source==fixed_id,"repeated fixed-face prebuild read a retired cached donor")
        local face=wrapper:call("get_Appearance")
        assert(face~=previous and face.fields.face==fixed_id)
        assert(face.fields.body==(independent and "neutral body" or "recipient body"))
        assert(face.fields.voice==(independent and "neutral voice" or "recipient voice"))
        previous=face
        -- The previous native assembly no longer makes cached donor nodes a
        -- valid input. Only the fixed graph is authoritative for the next one.
        f.cached.invalid=true
    end
    assert(f.reads()==0 and f.materialized()==5,"NPC fixed faces still depended on a cached native root")
    f.host.pending=true
    local face,reason,detail=f.native:face_appearance("NPC102_00_001",true,f.wrapper,false,true)
    assert(not face and reason=="face_sources_pending" and detail.source==fixed_id)
end

local personal=fixture(true)
for _,name in ipairs({"personal first","personal changed"}) do
    personal.cached.fields.face=name
    local wrapper,source=personal.native:face_appearance("NPC102_00_001",true,personal.wrapper,false,true)
    assert(wrapper and source=="local" and wrapper:call("get_Appearance").fields.face==name)
end
assert(personal.materialized()==0,"personal face was replaced with a fixed preset")
local converted=fixture()
local wrapper,source=converted.native:face_appearance("NPC101_00_004",false,nil,true,true)
assert(wrapper and source=="preset:17" and converted.materialized()==1)
print("PASS repeated fixed NPC faces rebuild from graphs, preserve female body/voice and keep personal donors live")
