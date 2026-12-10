local file = assert(io.open("src/runtime/Skeleton.lua", "rb"))
local source = file:read("a")
file:close()
local start = assert(source:find("    local function admission_context(character)", 1, true))
local stop = assert(source:find("    function helper.enabled()", start, true))
local code = source:sub(start, stop-1)

local function fixture(settings, species, skeleton, id)
    local root = {}
    local counts = {core=0, skeleton=0}
    local context = {Species=species, SkeletonType=skeleton, NpcID_Fixed=71}
    local character = {world_root=root}
    local holder = {get_Valid=true,get_IsDestroyed=false,get_Npc=context}
    local access = {get_Character=character,get_ContextHolder=holder}
    local owner = {_Owner=root,_Access=access,_IsDestroy=false,_VisualSetting={}}
    access.get_NpcEntity = {get_VisualController=owner}
    local core = {get_GameObject=root,get_Access=access}

    local function read(object, method) return object and object[method] end
    local function field(object,name)
        if name=="SkeletonType" then counts.skeleton=counts.skeleton+1 end
        return object~=nil,object and object[name]
    end
    local function id_map()
        return {[71]=id or "NPC102_00_001"}
    end
    local env = setmetatable({
        helper={}, config={}, admission=settings, read=read, safe_field=field,
        same_runtime_object=function(x,y) return x and x==y end,
        get_game_object_quiet=function(object) return object.world_root end,
        get_game_object=function(object) return object.world_root end,
        get_component=function(object,name)
            counts.core=counts.core+1
            return object==root and name=="app.NpcCharacterCore" and core
        end,
        build_npc_id_value_map=id_map,
        normal_runtime_clock=function() return 1 end,
        constants=function() return {species=2,small=3} end,
        read_npc_id=function() return id_map()[71] end,
    }, {__index=_G})
    assert(load(code,"@Skeleton.admission","t",env))()
    return env.helper,{character=character},owner,counts
end

local gate, entry, owner, counts = fixture({disabled_ids={},wyverian_enabled=false},0,nil)
assert(gate.admitted(entry)==true,"normal resident denied for missing Character.get_NpcContext")
assert(entry.wmp_context_npc_id=="NPC102_00_001")
assert(counts.core==1 and counts.skeleton==0,"human gate reads only Species")
assert(gate.admitted(entry)==true and counts.core==1,"accepted admission was not cached")

gate,entry,owner=fixture({disabled_ids={},wyverian_enabled=false},0,nil)
owner._Owner={}
assert(gate.admitted(entry)==false and entry.wmp_admitted==nil,"foreign controller was accepted")

gate,entry,owner=fixture({disabled_ids={NPC102_00_001=true},wyverian_enabled=false},0,nil)
assert(gate.admitted(entry)==false and entry.wmp_admitted==false,"canonical exclusion was bypassed")

gate,entry,owner,counts=fixture({disabled_ids={},wyverian_enabled=false},2,1)
assert(gate.admitted(entry)==false and entry.wmp_admitted==false and counts.skeleton==0,"adult species gate depends on subtype")

gate,entry=fixture({disabled_ids={},small_wyverian_enabled=false},2,3)
assert(gate.admitted(entry)==false and entry.wmp_admitted==false,"small wyverian filter was bypassed")
gate,entry=fixture({disabled_ids={},small_wyverian_enabled=false},2,3,"NPC201_00_035")
assert(gate.admitted(entry)==true,"existing Tetsuzan exception changed")

gate,entry,owner,counts=fixture({disabled_ids={},wyverian_enabled=false},0,nil)
assert(gate.admitted(entry,{get_Species=0})==true and counts.core==0,"event actor should use its own visual species")
gate,entry,owner,counts=fixture({disabled_ids={},wyverian_enabled=true},0,nil)
assert(gate.admitted(entry)==true and counts.core==0,"steady unrestricted path added a component read")
print("PASS CBS read-in admission, existing event path, limits and cached fast path")
