local prefix = "WildsMakeoverProject."
package.loaded[prefix .. "Remote.Catalog"] = {}
package.loaded[prefix .. "StaticFaceCodec"] = {
    capture_live_face=function(_, appearance) return appearance and appearance.face end,
    same_live_face=function(a, b) return a == b end,
}

local Api = assert(loadfile("src/runtime/Remote/NativeApi.lua"))()
local slots = assert(loadfile("src/runtime/Remote/VisualSlots.lua"))()
local serial = 0
local function object(name, fields, methods)
    serial = serial + 1
    local key = serial
    return {
        fields=fields or {}, methods=methods or {},
        get_address=function() return key end,
        get_type_definition=function() return {get_full_name=function() return name end} end,
        get_field=function(self, field) return self.fields[field] end,
        call=function(self, method, ...) return assert(self.methods[method], method)(self, ...) end,
    }
end
local armor_fields = {"_Helm", "_Body", "_Arm", "_Waist", "_Leg", "_Slinger"}
local armor_codes = {3, 2, 1, 5, 4, 6}
local function armor_set(id)
    local result = {}
    for _, slot in ipairs(armor_fields) do
        result[slot] = object("app.ARMOR_SET_ID", {_ID=id, _SubID=0})
    end
    return object("app.ARMOR_SET_ID_WHOLE_BODY", result)
end
local function face(style, name)
    local value = object("app.characteredit.protagonist.cBaseAppearance", nil,
        {get_PhysiqueStyle=function() return style end})
    value.face = name
    return value
end
local function create(id, appearance, sex)
    return object("app.cHunterCreateInfo", {ArmorSetID_WholeBody=armor_set(id),
        _WpID=7, _ReserveWpID=9, _WpType=2, _ReserveWpType=3, _AmuletType=4}, {
        get_IsFittingMode=function(self) return self.fitting or false end,
        get_Gender=function() return sex end,
        get_Appearance=function() return appearance end,
    })
end
local function actor(id, appearance, hunter, sex)
    local root = object("via.GameObject")
    local parts = {}
    for index, code in ipairs(armor_codes) do
        local name = string.format("ch%02d_%03d_000%d", sex+2, id, code)
        parts[index] = object("via.GameObject", nil, {get_Name=function() return name end})
    end
    local controller = object("app.mcCharaMakeController", nil, {
        get_Owner=function() return root end, get_HunterAppearance=function() return appearance end})
    return object("app.HunterCharacter", {_IsFirstEquipBuildEnd=true}, {
        get_GameObject=function() return root end, get_HunterContext=function() return hunter end,
        getParts=function(_, i) return parts[i+1] end,
        get_CharaMakeController=function() return controller end})
end

local native_face, target_face = face(1,"male-face"), face(2,"selected-face")
local original, clone = create(31,native_face,0), create(54,target_face,1)
local key = "<CreateInfo>k__BackingField"
local holder = object("app.cPlayerContextHolder")
local hunter = object("app.cHunterContext", {[key]=original})
local actor_key = "<Character>k__BackingField"
local info = object("app.cPlayerManageInfo", {[actor_key]=actor(31,native_face,hunter,0)})
local loader = object("app.cHunterLoader", {_NowLoading=false})
local control = object("app.cPlayerManageControl", {
    _InstantiatePhase=6, _IsRequestedReloadCreating=false, _HunterLoader=loader})
local owner = {holder=holder, info=info, hunter=hunter, hunter_id="hunter-a",
    peer_id="peer-a", control_key=tostring(control:get_address()), has_instance=true}

local calls, native_throws = 0, false
local function td(name)
    return {get_full_name=function() return name end}
end
local option_type = td("ace.Bitset`1")
local method = {is_static=function() return false end,
    get_return_type=function() return td("System.Void") end,
    get_param_types=function() return {td("app.cHunterCreateInfo"), option_type} end,
    call=function(_, target, replacement, option)
        calls = calls+1
        assert(target == control and replacement ~= original and option == nil)
        if native_throws then error("native outcome unknown") end
        loader.fields._NowLoading = true
    end}
local api = setmetatable({
    sdk={is_managed_object=function(value) return type(value) == "table" and value.get_address ~= nil end},
    slots=slots, instance_ready=6,
    types={["app.cPlayerManageControl"]={
        get_method=function(_, name) if name == "requestStartReload" then return method end end,
        get_field=function(_, name)
            if name == "_CreateOption" then
                return {is_static=function() return false end, get_type=function() return option_type end}
            end
        end,
    }},
}, Api)
function api:identify(target)
    if target ~= control or not owner then return nil, "not_remote_context" end
    return owner
end
function api:loading() return self.loading_now == true end
function api:scene_membership() return not self.different_stage end
function api:submission_current(target, live, input, kind)
    return target == control and live == owner and live.hunter.fields[key] == input and kind == "create"
end

api.loading_now = true
assert(select(2,api:reload_context(control,"hunter-a")) == "game_loading")
api.loading_now = false
assert(select(2,api:reload_context(control,"hunter-b")) == "hunter_changed")
local ticket = assert(api:reload_context(control,"hunter-a"))
assert(ticket.original == original and ticket.owner == owner)
assert(select(2,api:request_reload(control,ticket,original)) == "invalid_reload_input" and calls == 0)
assert(select(2,api:request_reload(control,ticket,clone,function() return false end)) == "request_superseded" and calls == 0)
info.fields[actor_key] = actor(31,native_face,hunter,0)
assert(select(2,api:request_reload(control,ticket,clone)) == "source_changed" and calls == 0)
ticket = assert(api:reload_context(control,"hunter-a"))
clone.fields._WpID = 99
assert(select(2,api:request_reload(control,ticket,clone)) == "source_changed" and calls == 0)
clone.fields._WpID = 7

local submitted = assert(api:request_reload(control,ticket,clone))
assert(calls == 1 and submitted.face_required and submitted.face == "selected-face")
assert(api:read_reload(control,"hunter-a",submitted) == "pending")
loader.fields._NowLoading = false
assert(select(2,api:read_reload(control,"hunter-a",submitted)).reason == "current_input_unmatched")
hunter.fields[key] = clone
info.fields[actor_key] = actor(31,target_face,hunter,1)
assert(api:read_reload(control,"hunter-a",submitted) == "pending")
info.fields[actor_key] = actor(54,face(2,"old-face"),hunter,1)
assert(api:read_reload(control,"hunter-a",submitted) == "pending")
info.fields[actor_key] = actor(54,face(2,nil),hunter,1)
assert(api:read_reload(control,"hunter-a",submitted) == "unverified", "unreadable face fields completed a male-to-female change")
info.fields[actor_key] = actor(54,target_face,hunter,1)
local result, detail = api:read_reload(control,"hunter-a",submitted)
assert(result == "ready" and detail.root_changed and detail.character_changed and detail.face == "matched")
owner = {holder=object("app.cPlayerContextHolder"), info=info, hunter=hunter, hunter_id=owner.hunter_id,
    peer_id=owner.peer_id, control_key=owner.control_key, has_instance=true}
assert(api:read_reload(control,"hunter-a",submitted) == "superseded")

-- The inverse request starts from current context and preserves current weapons,
-- while exact expected source slots and native face can come from the caller's ledger.
local restore = create(31,native_face,0)
local restore_ticket = assert(api:reload_context(control,"hunter-a"))
local inverse = assert(api:request_reload(control,restore_ticket,restore))
assert(inverse.face == "male-face" and calls == 2)
loader.fields._NowLoading = false
hunter.fields[key] = restore
info.fields[actor_key] = actor(31,native_face,hunter,0)
assert(api:read_reload(control,"hunter-a",inverse) == "ready")

local outfit_only = create(81,native_face,0)
local male_ticket = assert(api:reload_context(control,"hunter-a"))
local male_outfit = assert(api:request_reload(control,male_ticket,outfit_only))
assert(not male_outfit.face_required and not male_outfit.face and calls == 3)
loader.fields._NowLoading = false
hunter.fields[key] = outfit_only
info.fields[actor_key] = actor(81,native_face,hunter,0)
local male_status, male_face_status = api:read_reload(control,"hunter-a",male_outfit)
assert(male_status == "ready" and male_face_status.face == "unchanged" and male_face_status.rendered_physique_style == 1)

local edited_face = face(2,"female-preset-two")
local edited = create(54,edited_face,1)
hunter.fields[key] = clone
info.fields[actor_key] = actor(54,target_face,hunter,1)
local female_ticket = assert(api:reload_context(control,"hunter-a"))
local female_edit = assert(api:request_reload(control,female_ticket,edited))
assert(female_edit.face_required and female_edit.face == "female-preset-two" and calls == 4)
loader.fields._NowLoading = false
hunter.fields[key] = edited
assert(api:read_reload(control,"hunter-a",female_edit) == "pending", "female-to-female old face reported ready")
info.fields[actor_key] = actor(54,edited_face,hunter,1)
assert(api:read_reload(control,"hunter-a",female_edit) == "ready")

native_throws = true
local another = assert(api:reload_context(control,"hunter-a"))
assert(select(2,api:request_reload(control,another,clone)) == "native_reload_outcome_unknown" and calls == 5)
api.explicit_reload_method = nil
method.is_static = function() return true end
assert(select(2,api:request_reload(control,another,clone)) == "reload_contract_unavailable" and calls == 5)
-- The stock loadout has no helmet. Zero alone does not establish an empty slot.
method.is_static = function() return false end
api.explicit_reload_method = nil
native_throws = false
local no_helm = create(31,native_face,0)
local helm = no_helm.fields.ArmorSetID_WholeBody.fields._Helm
helm.fields._ID = 0
local retreat = assert(api:request_reload(control, assert(api:reload_context(control,"hunter-a")), no_helm))
loader.fields._NowLoading = false
hunter.fields[key] = no_helm
local bare_actor = actor(31,native_face,hunter,0)
local original_parts = bare_actor.methods.getParts
bare_actor.methods.getParts = function(self, index)
    if index ~= 0 then return original_parts(self, index) end
end
info.fields[actor_key] = bare_actor

local function reflect(object, entries)
    object.get_type_definition = function()
        return {get_method=function(_, name)
            local method = entries[name]
            if method then return {call=function(_, instance) return method(instance) end} end
        end}
    end
    return object
end

local empty_prefab = reflect(object("via.Prefab", nil, {get_IsEmpty=function() return true end}),
    {get_ResourcePath=function() return "" end})
local missing_prefab = reflect(object("via.Prefab", nil, {
    get_IsEmpty=function() return false end, get_Exist=function() return false end,
}), {get_ResourcePath=function() return "App/Armor/Head.pfb" end})
local helm_prefab
local package = reflect(object("ArmorPackage"), {get_Helm=function() return helm_prefab end})
local count, contains = 200, false
local packages = object("ArmorPackages", nil, {
    get_Count=function() return count end,
    ContainsKey=function(_, pair)
        assert(pair.fields._ID == 0 and pair.fields._SubID == 0)
        return contains
    end,
    get_Item=function() return package end,
})
local catalog_list = object("ArmorList", nil, {get_ArmorPackages=function() return packages end})
local catalog = object("PlayerCatalog", {_MaleArmorList=catalog_list})
local manager = object("app.PlayerManager", nil, {get_Catalog=function() return catalog end})
api.sdk.get_managed_singleton = function(name)
    if name == "app.PlayerManager" then return manager end
end
function api:make_value(name)
    assert(name == "app.ARMOR_SET_ID")
    local pair = object(name)
    pair.set_field = function(self, field, value) self.fields[field] = value end
    return pair
end

local status, evidence = api:read_reload(control,"hunter-a",retreat)
assert(status == "ready" and evidence.empty_parts._Helm and evidence.parts._Helm == nil)
assert(evidence.parts._Body == "ch02_031_0002" and evidence.face == "matched" and evidence.rendered_physique_style == 1)
count = 0
status, evidence = api:read_reload(control,"hunter-a",retreat)
assert(status == "unverified" and evidence.reason == "render_readback_unavailable" and not evidence.empty_parts)
count, contains = 200, nil
assert(api:read_reload(control,"hunter-a",retreat) == "unverified", "unknown catalog result confirmed a zero")
contains = true
assert(api:read_reload(control,"hunter-a",retreat) == "ready", "an explicit nil helmet in the package was rejected")
helm_prefab = empty_prefab
assert(api:read_reload(control,"hunter-a",retreat) == "ready", "an explicit empty helmet prefab was rejected")
helm_prefab = missing_prefab
assert(api:read_reload(control,"hunter-a",retreat) == "unverified", "a missing helmet file was treated as an empty slot")
missing_prefab.methods.get_IsEmpty = function() return true end
assert(api:read_reload(control,"hunter-a",retreat) == "unverified", "a present resource path was treated as an empty slot")
missing_prefab.methods.get_IsEmpty = nil
assert(api:read_reload(control,"hunter-a",retreat) == "unverified", "an unsupported prefab was treated as an empty slot")
package = reflect(object("ArmorPackage"), {get_Body=function() return empty_prefab end})
assert(api:read_reload(control,"hunter-a",retreat) == "unverified", "a missing helmet getter was treated as an empty slot")
contains = false
bare_actor.fields._IsFirstEquipBuildEnd = false
assert(api:read_reload(control,"hunter-a",retreat) == "pending", "empty slot bypassed native build readiness")
bare_actor.fields._IsFirstEquipBuildEnd = true

local bare_parts = bare_actor.methods.getParts
bare_actor.methods.getParts = original_parts
assert(api:read_reload(control,"hunter-a",retreat) == "pending", "stale helmet accepted against the empty target")
bare_actor.methods.getParts = function(self, index)
    if index ~= 0 then return original_parts(self,index) end
    return object("via.GameObject", nil, {get_Name=function() return "CustomHelm" end})
end
assert(api:read_reload(control,"hunter-a",retreat) == "unverified", "unknown helmet object accepted as empty")
bare_actor.methods.getParts = bare_parts

-- Correct gear identity still matters, even when a normal helmet is hidden.
helm.fields._ID, retreat.slots._Helm.id = 31, 31
assert(api:read_reload(control,"hunter-a",retreat) == "unverified", "missing nonzero helmet accepted")
local hidden_helm = original_parts(bare_actor,0)
hidden_helm.methods.get_Draw = function() return false end
bare_actor.methods.getParts = function(self, index)
    if index == 0 then return hidden_helm end
    return original_parts(self,index)
end
status, evidence = api:read_reload(control,"hunter-a",retreat)
assert(status == "ready" and evidence.parts._Helm == "ch02_031_0003" and not evidence.empty_parts)

-- A female replica uses the female package catalog regardless of the local fixture's sex.
local female_no_helm = create(54,edited_face,1)
female_no_helm.fields.ArmorSetID_WholeBody.fields._Helm.fields._ID = 0
local female_retreat = assert(api:request_reload(control, assert(api:reload_context(control,"hunter-a")), female_no_helm))
loader.fields._NowLoading = false
hunter.fields[key] = female_no_helm
local female_actor = actor(54,edited_face,hunter,1)
local female_parts = female_actor.methods.getParts
female_actor.methods.getParts = function(self, index)
    if index ~= 0 then return female_parts(self,index) end
end
info.fields[actor_key] = female_actor
assert(api:read_reload(control,"hunter-a",female_retreat) == "unverified", "female replica used the male catalog")
catalog.fields._MaleArmorList, catalog.fields._FemaleArmorList = nil, catalog_list
status, evidence = api:read_reload(control,"hunter-a",female_retreat)
assert(status == "ready" and evidence.empty_parts._Helm and evidence.rendered_physique_style == 2)

print("remote live native reload adapter passed")
