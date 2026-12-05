-- Supply a skin coordinate for retained stock independent heads.
-- Alma and Gemma use the selected chest comparison texels A9 and G48
-- from the outfit's actual SkinMap01. Olivia's independent head uses the original
-- editable NPC102_00_007_VisualSetting_03 CharacterEdit skin coordinates.
local Tint = {}
Tint.__index = Tint
local references = {
    NPC102_00_001 = {face="ch00_500", u=12.5/64, v=108.5/128},
    NPC102_00_010 = {face="ch00_505", u=16.5/64, v=36.5/128},
    NPC102_00_007 = {face="ch00_509", u=0.13725490868091583, v=0.6313725709915161},
}
local stock_palette = "art/model/character/ch00/commontextures/skinmap01_skin_alb.tex"

local function asset_path(path)
    if type(path) ~= "string" then return end
    return path:lower():gsub("\\", "/"):gsub("^@", ""):gsub("^natives/stm/", "")
        :gsub("^streaming/", ""):gsub("%.%d+$", "")
end

function Tint.reference(entry)
    local tint = references[entry.info.npc_id]
    if not tint or entry.hide_native_face then return end
    local input = entry.replacement
    if input:get_field("_Gender") ~= 1 or input:get_field("_CharacterEditAppearance") then return end
    local model = input:get_field("_ModelData")
    local face = model and model:get_field("_FaceInfo")
    local prefab = face and face:get_field("_Prefab")
    local path = prefab and asset_path(prefab:call("get_Path"))
    if path and path:match("^gamedesign/npc/_prefab/model/humanface/(ch00_%d%d%d)_%d%d%d%d%.pfb$") == tint.face then
        return tint
    end
end

function Tint.new(sdk, identity, vector)
    if not vector then return end
    local mesh = sdk.find_type_definition("via.render.Mesh")
    if not mesh then return end
    local self = setmetatable({mesh=mesh, identity=identity, vector=vector}, Tint)
    for key, signature in pairs({
        count="get_MaterialNum()",
        texture_count="getMaterialTextureNum(System.UInt32)",
        texture_name="getMaterialTextureName(System.UInt32, System.UInt32)",
        texture="getMaterialTexture(System.UInt32, System.UInt32)",
        variable_count="getMaterialVariableNum(System.UInt32)",
        variable_name="getMaterialVariableName(System.UInt32, System.UInt32)",
        variable_type="getMaterialVariableType(System.UInt32, System.UInt32)",
        read="getMaterialFloat4(System.UInt32, System.UInt32)",
        write="setMaterialFloat4(System.UInt32, System.UInt32, via.Float4)",
    }) do
        self[key] = mesh:get_method(signature)
        if not self[key] then return end
    end
    return self
end

local function valid_count(value, limit)
    return math.type(value) == "integer" and value >= 0 and value <= limit
end

local function find_parameter(mesh, material, name, count, label)
    -- Some materials have no such parameter. Query only indices in the actual
    -- table; a failed native hash lookup must never become a getter index.
    local size = count:call(mesh, material)
    if not valid_count(size, 512) then return end
    for index = 0, size - 1 do
        if label:call(mesh, material, index) == name then return index end
    end
end

function Tint:_material(mesh, slot, tint, current)
    local texture = find_parameter(mesh, slot, "SkinMap", self.texture_count, self.texture_name)
    if texture == nil then return false end
    local holder = self.texture:call(mesh, slot, texture)
    if not holder or asset_path(holder:call("get_ResourcePath")) ~= stock_palette then return false end
    local uv = find_parameter(mesh, slot, "AddColorUV", self.variable_count, self.variable_name)
    if uv == nil or self.variable_type:call(mesh, slot, uv) ~= 4 then return false end
    local existing = self.read:call(mesh, slot, uv)
    if not existing or (existing.x == tint.u and existing.y == tint.v) or not current() then return false end
    self.write:call(mesh, slot, uv, self.vector(tint.u, tint.v, existing.z, existing.w))
    return true
end

function Tint:apply(entry, tint, armors, owner_current)
    local writes, waiting, first_error = 0, false, nil
    for _, creator in pairs(armors) do
        if creator:call("get_IsReady") ~= true then
            waiting = true
        else
            local object, mesh = creator:get_field("_Object"), creator:get_field("_Mesh")
            if object and mesh and mesh:get_type_definition():is_a(self.mesh)
                and self.identity(object) ~= self.identity(entry.info.object)
                and mesh:call("get_Valid") == true
                and self.identity(mesh:call("get_GameObject")) == self.identity(object) then
                local function current()
                    return owner_current() and mesh:call("get_Valid") == true
                        and self.identity(creator:get_field("_Object")) == self.identity(object)
                        and self.identity(creator:get_field("_Mesh")) == self.identity(mesh)
                        and self.identity(mesh:call("get_GameObject")) == self.identity(object)
                end
                if mesh:call("get_MeshReady") == true and mesh:call("get_MaterialReady") == true then
                    local count = self.count:call(mesh)
                    if valid_count(count, 128) then
                        for slot = 0, count - 1 do
                            local ok, written = pcall(self._material, self, mesh, slot, tint, current)
                            if not ok then first_error = first_error or written
                            elseif written then writes = writes + 1 end
                        end
                    end
                else waiting = true end
            end
        end
    end
    return writes, waiting, first_error
end

return Tint
