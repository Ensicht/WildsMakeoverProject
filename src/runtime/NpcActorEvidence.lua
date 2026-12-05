-- Compact, on-demand evidence for one already-registered normal NPC instance.
-- The controller token is the existing native owner/lifetime proof. This module
-- performs no searches of the game scene, writes, probes, or retained handles.
local Evidence = {}
local controller_type = "app.mcNpcVisualController"
local armor_type = "app.user_data.NpcHunterEquipData"
local counters = {"built", "dynamic_bind_calls", "dynamic_input_rewrites"}

local function text(value)
    return type(value) == "string" and #value <= 384 and utf8.len(value) and value or nil
end

local function failure(npc, reason, generation)
    return {npc=npc, generation=generation, available=false, read_only=true, reason=reason}, reason
end

local function valid_entry(entry, npc)
    local info = entry.info
    return info and info.npc_id == npc and info.actor_key and not entry.disposed and not entry.inflight
        and info.input_event == true and (info.route == "setup" or info.route == "recreate")
end

local function find_entry(driver, npc, root)
    local entry, candidates = nil, 0
    for _, row in pairs(driver.entries) do
        if valid_entry(row, npc) and (not root or row.info.actor_key == root) then
            candidates = candidates + 1
            if candidates > 1 then return nil, "actor_ambiguous_supply_exact_root" end
            entry = row
        end
    end
    if not entry then return nil, "no_current_normal_controller" end
    return entry
end

local function uri(value)
    if not value then return nil end
    local ok, path = pcall(value.call, value, "get_URI")
    return ok and text(path) or nil
end

-- A dynamic clone can have an empty URI. A unique nonempty source path on
-- another WMP entry in the same life proves original input provenance only.
local function original_visual(driver, entry)
    local found, match_count = nil, 0
    for key in pairs(driver.lives[entry.life_key] or {}) do
        local alias = driver.entries[key]
        local path = alias and alias.info and text(alias.info.source_uri)
        if alias and alias.info and alias.life_key == entry.life_key and alias.info.npc_id == entry.info.npc_id
            and alias.info.generation == driver.generation and path and path ~= "" then
            if found and found ~= path then return {status="conflicting_life_sources"} end
            found, match_count = path, match_count + 1
        end
    end
    if not found then return {status="no_public_uri_in_current_life"} end
    return {status="unique_current_life_source", uri=found, source_entries=match_count}
end

local function armor_snapshot(native, input)
    local equip = input:get_field("_HunterEquipData")
    if not equip then return {available=false, reason="native_hunter_equip_absent"} end
    local api = native.api
    if api.type_name(equip) ~= armor_type then return {available=false, reason="native_hunter_equip_type_changed"} end
    local armor = equip:get_field("_ArmorData")
    local list = armor and armor:get_field("_ArmorParts")
    if not list or list:get_size() ~= 6 then return {available=false, reason="native_six_slot_array_unavailable"} end
    local rows, ids = {}, {}
    local function fields(part)
        return part:get_field("_ArmorID"), part:get_field("_ArmorSubID"), part:get_field("_IsInstantiate")
    end
    for i=0,5 do
        local part = list:get_element(i)
        if not part or api.type_name(part) ~= armor_type .. ".cArmorData.cArmorInfo" then
            return {available=false, reason="native_slot_type_changed", index=i}
        end
        local id, sub, present = fields(part)
        if math.type(id) ~= "integer" or math.type(sub) ~= "integer" or type(present) ~= "boolean" then
            return {available=false, reason="native_slot_values_unavailable", index=i}
        end
        rows[i+1] = {index=i, id=id, sub_id=sub, instantiated=present}
        ids[i+1] = api.identity(part)
    end
    local unique, equip_id = equip:get_field("_IsUnique"), api.identity(equip)
    local path = uri(equip)
    if type(unique) ~= "boolean" or not native:same(input:get_field("_HunterEquipData"), equip)
        or not native:same(equip:get_field("_ArmorData"), armor)
        or not native:same(armor:get_field("_ArmorParts"), list) or list:get_size() ~= 6
        or equip:get_field("_IsUnique") ~= unique then
        return {available=false, reason="native_hunter_equip_changed"}
    end
    for i, row in ipairs(rows) do
        local part = list:get_element(i-1)
        if not part or api.identity(part) ~= ids[i] then
            return {available=false, reason="native_slot_owner_changed", index=i-1}
        end
        local id, sub, present = fields(part)
        if id ~= row.id or sub ~= row.sub_id or present ~= row.instantiated then
            return {available=false, reason="native_slot_changed", index=i-1}
        end
    end
    local extra = table.remove(rows)
    return {available=true, identity=equip_id, uri=path, is_unique=unique, slots=rows, extra_slot=extra,
        observation="controller_visual_hunter_equip_fields"}
end

local function skeleton_snapshot(native, root)
    local api = native.api
    local motion_name = "via.motion.Motion"
    local custom_type = native.sdk.typeof("via.motion.CustomSkeleton")
    if not custom_type then return {available=false, reason="custom_skeleton_type_unavailable"} end
    local function current_custom() return root:call("getComponent(System.Type)", custom_type) end
    local custom, motion = current_custom(), native:component(root, motion_name)
    local function owns(component)
        return component and component:call("get_Valid") == true and native:same(component:call("get_GameObject"), root)
    end
    if not owns(custom) or not owns(motion) then return {available=false, reason="skeleton_components_not_owned"} end
    local holder = custom:call("get_SkeletonResourceHandle")
    if not holder then return {available=false, reason="skeleton_holder_unavailable"} end
    local path = text(holder:call("get_ResourcePath"))
    local constructed = motion:call("get_JointsConstructed")
    if not path or path == "" or type(constructed) ~= "boolean" then
        return {available=false, reason="skeleton_resource_path_or_readiness_unavailable"}
    end
    -- The getter allocates a fresh managed wrapper on each call. Recheck the
    -- resource path on the fresh wrapper and the owned components independently.
    local checked_holder = custom:call("get_SkeletonResourceHandle")
    local checked_path = checked_holder and text(checked_holder:call("get_ResourcePath"))
    local checked_constructed = motion:call("get_JointsConstructed")
    if not native:same(current_custom(), custom)
        or not native:same(native:component(root, motion_name), motion)
        or not owns(custom) or not owns(motion) then
        return {available=false, reason="skeleton_components_changed"}
    end
    if checked_path ~= path then
        return {available=false, reason="skeleton_resource_path_changed_or_unavailable"}
    end
    if checked_constructed ~= constructed then
        return {available=false, reason="skeleton_joint_readiness_changed"}
    end
    return {available=true, custom=api.identity(custom), motion=api.identity(motion),
        current_resource_path=path, joints_constructed=constructed, resource_identity_verified=false,
        observation="current_skeleton_resource_path_on_same_owned_components"}
end

local function sks_snapshot(main, native, owner, input)
    local package_api = main.env and main.env.package
    local loadlib = package_api and package_api.loadlib
    if type(loadlib) ~= "function" then return {available=false, reason="sks_facehold_owner_provider_unavailable"} end
    local query = loadlib("reframework/plugins/WMPStockFaceGate.dll", "wmp_bone_query_face_owners")
    if type(query) ~= "function" then return {available=false, reason="sks_facehold_owner_provider_unavailable"} end
    local function pair()
        local face = owner:get_field("_FaceCreator")
        local hunter = owner:get_field("_HunterEquipCreator")
        local parts = hunter and hunter:get_field("_ArmorCreator")
        local chest = parts and parts:get_size() == 6 and parts:get_element(1)
        if not face or not chest or not native:same(face:get_field("_VisualSetting"), input)
            or not native:same(chest:get_field("_VisualSetting"), input) or face:call("get_IsReady") ~= true then return end
        local source, target = face:get_field("_Object"), chest:get_field("_Object")
        local mesh = chest:get_field("_Mesh")
        if not source or not target or native:same(source, target) or not mesh
            or source:call("get_Valid") ~= true or target:call("get_Valid") ~= true
            or mesh:call("get_MeshReady") ~= true or not native:same(mesh:call("get_GameObject"), target) then return end
        local transform = source:call("get_Transform")
        if not transform or not native:same(transform:call("get_GameObject"), source) then return end
        return native.api.identity(transform), native.api.identity(mesh)
    end
    local source, mesh = pair()
    if not source then return {available=false, reason="sks_facehold_pair_unavailable"} end
    local owned = query(assert(math.tointeger(tonumber(source, 16))), assert(math.tointeger(tonumber(mesh, 16))))
    local checked_source, checked_mesh = pair()
    if source ~= checked_source or mesh ~= checked_mesh then return {available=false, reason="sks_facehold_pair_changed"} end
    if owned ~= true then return {available=false, reason="sks_facehold_membership_not_observed",
        source_face_transform=source, chest_mesh=mesh} end
    return {available=true, source_face_transform=source, chest_mesh=mesh, registered=true,
        observation="sks_published_facehold_pair_membership"}
end

local function observed(read, ...)
    local ok, value = pcall(read, ...)
    if ok then return value end
    return {available=false, reason="typed_read_unavailable", detail=tostring(value):sub(1, 160)}
end

local function same_token(left, right)
    return right and left.root == right.root and left.owner == right.owner and left.input == right.input
        and left.npc == right.npc and left.life == right.life and left.outfit == right.outfit
end

function Evidence.read(main, spec)
    local driver = main.driver
    if type(spec) ~= "table" or getmetatable(spec) ~= nil then return failure(false, "invalid_actor_request") end
    local npc, root = rawget(spec, "npc"), rawget(spec, "root")
    if type(npc) ~= "string" or not npc:match("^NPC%d%d%d_%d%d_%d%d%d$") then
        return failure(false, "invalid_npc_id")
    end
    if root ~= nil and (type(root) ~= "string" or #root > 16 or not root:match("^[a-fA-F0-9]+$")) then
        return failure(npc, "invalid_actor_root")
    end
    if not main.ready or main.closed or not driver then return failure(npc, "not_ready") end
    local generation = driver.generation
    local entry, reason = find_entry(driver, npc, root and root:lower())
    if not entry then return failure(npc, reason, generation) end
    local native, info = driver.native, entry.info
    -- The existing proof binds the same live holder, entity controller, actor,
    -- accepted replacement input and WMP life. It never applies a skeleton.
    local token, rejected = native:skeleton_description(entry, generation)
    if not token or token.npc ~= npc or info.actor_key ~= token.root
        or entry.key ~= controller_type .. ":" .. token.owner then
        return failure(npc, rejected or "controller_owner_mismatch", generation)
    end
    local input, object = entry.replacement, info.object
    local snapshot = {schema="wmp.actor.evidence.v1", available=true, read_only=true,
        npc=npc, life=token.life, root=token.root, owner=token.owner, input=token.input, generation=generation,
        event_actor=false, event_actor_known=true, instantiated=true, mode=main.active_npc_mode,
        outfit=token.outfit, selection=text(entry.reason), route=info.route, static_input=entry.static_input == true,
        source_visual=original_visual(driver, entry), current_visual_uri=uri(input),
        armor=observed(armor_snapshot, native, input), skeleton=observed(skeleton_snapshot, native, object),
        visibility_intent={hide_native_face=entry.hide_native_face == true, hide_native_hair=entry.hide_native_hair == true},
        avm={available=false, reason="no_public_actor_variant_provider"},
        sks=observed(sks_snapshot, main, native, info.owner, input), counters={},
        requested_part_evidence="use_native_npc_inspect_for_render_and_joint_readback"}
    for _, key in ipairs(counters) do snapshot.counters[key] = driver.stats[key] end
    snapshot.counter_scope = "wmp_driver_generation"
    if generation ~= driver.generation or driver.entries[entry.key] ~= entry or entry.info ~= info
        or not same_token(token, native:skeleton_description(entry, generation)) then
        return failure(npc, "actor_changed_during_read", generation)
    end
    return snapshot
end

return Evidence

