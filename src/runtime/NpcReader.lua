local Reader = {}
Reader.__index = Reader

local function enum_values(sdk, name, filter)
    local definition = assert(sdk.find_type_definition(name), "missing enum " .. name)
    local by_name, by_value = {}, {}
    for _, field in ipairs(definition:get_fields()) do
        local key = field:get_name()
        if key ~= "value__" and (not filter or key:match(filter)) then
            local value = field:get_data(nil)
            assert(type(value) == "number", "enum value unavailable: " .. key)
            by_name[key], by_value[value] = value, key
        end
    end
    return by_name, by_value
end

local function vector(value)
    return value and { x = value.x, y = value.y, z = value.z } or nil
end

function Reader.new(sdk)
    local self = setmetatable({ sdk = sdk }, Reader)
    self.species = enum_values(sdk, "app.NpcDef.SPECIES")
    self.skeletons = enum_values(sdk, "app.NpcDef.SKELETON_TYPE")
    self.fixed_ids, self.fixed_names = enum_values(sdk, "app.NpcDef.ID_Fixed", "^NPC%d%d%d_%d%d_%d%d%d$")
    self.native_ids, self.native_names = enum_values(sdk, "app.NpcDef.ID", "^NPC%d%d%d_%d%d_%d%d%d$")
    self.name_cache = {}
    self.ordered_ids = {}
    for id in pairs(self.fixed_ids) do self.ordered_ids[#self.ordered_ids + 1] = id end
    table.sort(self.ordered_ids)
    self.names = assert(sdk.find_type_definition("app.NpcUtil")):get_method("getNpcName(app.NpcDef.ID)")
    assert(self.names, "NPC name lookup unavailable")
    return self
end

function Reader:name(id)
    if self.name_cache[id] then return self.name_cache[id] end
    local native_id = self.native_ids[id]
    if native_id == nil then return id end
    local ok, name = pcall(self.names.call, self.names, nil, native_id)
    if ok and type(name) == "string" and name ~= "" then self.name_cache[id] = name; return name end
    return id
end

local function position(object)
    if not object or object:call("get_Valid") ~= true then return nil end
    local transform = object:call("get_Transform")
    return transform and vector(transform:call("get_Position")) or nil
end

local function resource_id(resource)
    local uri = resource and resource:call("get_URI")
    return type(uri) == "string" and uri:upper():match("NPC%d%d%d_%d%d_%d%d%d") or nil
end

function Reader:origin()
    local camera = self.sdk.get_managed_singleton("app.CameraManager")
    local event = camera and camera:call("get_IsEventCamera")
    if not event then
        local ok, origin = pcall(function()
            local manager = self.sdk.get_managed_singleton("app.PlayerManager")
            local player = manager and manager:call("getMasterPlayer")
            local character = player and player:call("get_CharacterValid") == true and player:call("get_Character")
            return character and position(character:call("get_GameObject"))
        end)
        -- Title screens have a camera but no usable master character.
        if ok and origin then return origin end
    end
    -- The GUI camera position can remain zero while the gallery camera moves.
    local render_camera = self.sdk.get_primary_camera and self.sdk.get_primary_camera()
    local p = render_camera and position(render_camera:call("get_GameObject"))
    if p then return p end
    local gui = self.sdk.get_managed_singleton("app.GUIManager")
    return gui and vector(gui:call("get_ActiveCameraPosition")) or nil
end

function Reader:event_candidates(candidates)
    local sdk = self.sdk
    local manager, definition = sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager")
    local scene = manager and definition and sdk.call_native_func(manager, definition, "get_CurrentScene")
    if not scene then return end
    for _, kind in ipairs({"app.EventModelSetupper", "app.NpcVisualCreator"}) do
        local components = scene:call("findComponents(System.Type)", sdk.typeof(kind))
        for i = 0, (components and components:get_size() or 0) - 1 do
            local ok, row = pcall(function()
                local component = components:get_element(i)
                local root = component and component:call("get_GameObject")
                local p = position(root)
                if not p or root:call("get_Draw") == false or root:call("get_Update") == false then return nil end
                local motion = root:call("getComponent(System.Type)", sdk.typeof("via.motion.Motion"))
                if motion and motion:call("get_ForceSkipUpdate") == true then return nil end
                local setupper = kind == "app.EventModelSetupper"
                local visual = component:get_field(setupper and "_NPCVisualSetting" or "_VisualSetting")
                if not visual then return nil end
                local id
                if setupper then
                    local value = component:call("get_NpcID")
                    -- ID_Serializable stores ID_Fixed, not the runtime ID enum.
                    if value and type(value) ~= "number" then id = self.fixed_names[value:get_field("_Value")]
                    else id = self.native_names[value] end
                else
                    id = resource_id(visual)
                end
                if not id and not setupper then id = resource_id(component:get_field("_VisualData")) end
                if not id then
                    local name = root:call("get_Name")
                    id = type(name) == "string" and name:match("NPC%d%d%d_%d%d_%d%d%d") or nil
                end
                if not id then return nil end
                local family = self:family(visual:call("get_Species"), visual:call("get_SkeletonType"))
                if not family then return nil end
                return {kind = "npc", npc_id = id, name = self:name(id), family = family,
                    loaded = true, position = p, event_actor = true}
            end)
            if ok and row then candidates[#candidates + 1] = row end
        end
    end
end

function Reader:family(species, skeleton)
    if species == self.species.HUMAN then return "human" end
    if species == self.species.RYUJIN then
        if skeleton == self.skeletons.RYUJIN_NML then return "wyverian_normal" end
        if skeleton == self.skeletons.RYUJIN_SML then return "wyverian_small" end
    end
    return nil
end

-- 所有权复核只需要固定身份和种族分组。每次仍读当前上下文。
function Reader:identity_family(context)
    if not context then return nil end
    local fixed = context:get_field("NpcID_Fixed")
    local id = self.fixed_names[fixed]
    if not id then return nil end
    local species, skeleton = context:get_field("Species"), context:get_field("SkeletonType")
    local family = self:family(species, skeleton)
    if not family then return nil end
    return id, family, species, skeleton
end

function Reader:describe(context)
    local id, family, species, skeleton = self:identity_family(context)
    if not id then return nil end
    return { kind = "npc", npc_id = id, native_id = context:get_field("NpcID"), family = family,
        source_gender = context:get_field("Gender"), species = species, skeleton = skeleton }
end

function Reader:resolve(id)
    local fixed = self.fixed_ids[id]
    if fixed == nil then return nil end
    local manager = self.sdk.get_managed_singleton("app.NpcManager")
    if not manager then return nil end
    local info = manager:call("findNpcInfo_NpcId(app.NpcDef.ID_Fixed)", fixed)
    local holder = info and info:call("get_ContextHolder")
    if not holder or holder:call("get_Valid") ~= true or holder:call("get_IsDestroyed") ~= false then return nil end
    local context = holder:call("get_Npc")
    local row = self:describe(context)
    if not row or row.npc_id ~= id then return nil end
    return info, holder, context, row
end

-- 只读取本场景已有角色。有效名单是 Int32[]，Get 返回编号，get_element 返回装箱对象。
local function close_actor(reader, list, count, index, origin, squared)
    if not index or index < 0 or index >= count or not reader.native_names[index] then return end
    local info = list:get_element(index)
    local p = info and position(info:call("get_Object"))
    if not p or (p.x-origin.x)^2 + (p.y-origin.y)^2 + (p.z-origin.z)^2 > squared then return end
    local holder = info:call("get_ContextHolder")
    if not holder or not holder:call("get_Valid") or holder:call("get_IsDestroyed") then return end
    local row = reader:describe(holder:call("get_Npc"))
    if row and row.native_id == index then
        row.position, row.loaded = p, true
        return row
    end
end

local function close_actors(reader, origin, radius)
    local manager = reader.sdk.get_managed_singleton("app.NpcManager")
    local active = manager and manager:get_field("_NpcIDList_CharacterValid")
    local list = manager and manager:get_field("_NpcList")
    local ids = active and active:get_field("_Array")
    local size = active and active:get_field("_Length")
    if not list or not ids or not size or size > ids:get_size() then return end
    local result, count, squared = {}, list:get_size(), radius*radius
    for i = 0, size-1 do
        local index = ids:call("Get", i)
        if type(index) ~= "number" then return end
        local ok, row = pcall(close_actor, reader, list, count, index, origin, squared)
        if ok and row then result[#result+1] = row end
    end
    return result
end

function Reader:nearby(radius)
    local flow = self.sdk.get_managed_singleton("app.GameFlowManager")
    if not flow or flow:call("get_Loading") ~= false then return nil, "scene_loading" end
    local origin = self:origin()
    if not origin then return nil, "camera_position_unavailable" end
    if radius then
        local rows = close_actors(self, origin, radius)
        if not rows then return nil, "npc_search_unavailable" end
        -- 过场演员不一定登记在普通 NPC 名单里，日常场景不用遍历场景组件。
        local camera = self.sdk.get_managed_singleton("app.CameraManager")
        if camera and camera:call("get_IsEventCamera") then self:event_candidates(rows) end
        return origin, rows
    end
    -- 进阶规则的手动距离搜索保留原来的完整范围。
    local candidates = {}
    for id in pairs(self.fixed_ids) do
        local ok, row = pcall(function()
            local info, holder, _, candidate = self:resolve(id)
            local object = info and info:call("get_Object")
            local p = position(object)
            if not p then return nil end
            candidate.loaded = true
            candidate.position = p
            local named, name = pcall(self.names.call, self.names, nil, candidate.native_id)
            if named and type(name) == "string" and name ~= "" then candidate.name = name end
            return candidate
        end)
        if ok and row then candidates[#candidates + 1] = row end
    end
    self:event_candidates(candidates)
    return origin, candidates
end

return Reader
