-- Run from the repository root: lua54 tests/npc_baseline_loading.lua [assembly-file]
table.insert(package.searchers, 1, function(name)
    local path = name:match("^WildsMakeoverProject%.(.+)$")
    if path then return assert(loadfile("src/runtime/" .. path:gsub("%.", "/") .. ".lua")) end
end)
local Assembly = assert(loadfile(arg[1] or "src/runtime/NpcAssembly.lua"))()
local function equal(actual, expected, message)
    assert(actual == expected, message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local asset = "GameDesign/NPC/Character/Main/NPC102_00_001/Data/NPC102_00_001_00_VisualSetting.user"
local native_asset = "natives/STM/" .. asset:lower() .. ".3"
local setup_asset = "gamedesign/npc/character/wmpstatic/private/npc102_00_001/1768eaa571de2580_input.user"
local path = "GameDesign/NPC/Character/WMPBaseline/123/VisualSetting_231.user"
local native_pending, creates, holds = true, 0, 0
local root = {fields={_Gender=-1}}
function root:get_field(name) return self.fields[name] end
function root:add_ref() holds = holds + 1 end
local assembly = setmetatable({accepted={[setup_asset]={setup_visual=setup_asset,setup_source=asset:lower()}},
    api={baseline=function(input)
    equal(input, native_asset, "original visual identity")
    if native_pending then return nil, "baseline_pending" end
    return path, asset
end}, sdk={create_userdata=function(name, input)
    equal(name, "app.user_data.NpcVisualSetting", "baseline root type")
    equal(input, path, "private baseline path")
    creates = creates + 1
    return root
end}}, Assembly)

local source, reason = assembly:live_source(asset)
equal(source, nil, "native baseline preparation remains pending")
equal(reason, "baseline_pending", "native pending reason")
equal(creates, 0, "native pending does not start a USER load")
equal(holds, 0, "native pending has no resource wrapper to hold")

-- The real SDK returns a root before deserialization: Gender=-1, ModelData=nil.
-- Retrying must keep that root alive instead of starting a fresh load each time.
native_pending = false
source, reason = assembly:live_source(asset)
equal(source, nil, "new asynchronous root is not ready")
equal(reason, "baseline_pending", "asynchronous root pending reason")
source, reason = assembly:live_source(asset)
equal(source, nil, "unchanged asynchronous root stays pending")
equal(reason, "baseline_pending", "retry remains pending")
equal(creates, 1, "retry reuses the first asynchronous USER root")
equal(holds, 1, "the asynchronous resource wrapper is held once")

root.fields._Gender = 1
source, reason = assembly:live_source(asset)
equal(source, nil, "gender alone does not make ModelData ready")
root.fields._Gender, root.fields._ModelData = -1, {}
source, reason = assembly:live_source(asset)
equal(source, nil, "ModelData alone does not make gender ready")
equal(reason, "baseline_pending", "partially deserialized root stays pending")

root.fields._Gender = 1
source, reason = assembly:live_source(asset)
equal(source, root, "completed deserialization returns the same held root")
equal(reason, asset, "completed baseline preserves the original visual identity")
source, reason = assembly:live_source(setup_asset)
equal(source, root, "ready resource is reused on subsequent input events")
equal(reason, asset, "ready retry preserves the original visual identity")
equal(creates, 1, "ready retries do not reload USER resources")
equal(holds, 1, "ready retries do not accumulate wrapper references")
print("PASS asynchronous NPC baseline root is retained and reused until ready")

local species, skeleton = 2, 5
local reader = {species={HUMAN=0, RYUJIN=2}, skeletons={RYUJIN_NML=4, RYUJIN_SML=5}}
reader.family = require("WildsMakeoverProject.NpcReader").family
function root:call(name)
    if name == "get_Species" then return species end
    if name == "get_SkeletonType" then return skeleton end
    error(name)
end
local model = root.fields._ModelData
root.fields._Gender, root.fields._ModelData = -1, nil
equal(assembly:live_source(asset, "wyverian_small", reader), nil, "small Wyverian with no model is still loading")
root.fields._ModelData = model
equal(assembly:live_source(asset, "human", reader), nil, "human actor may not use the unset gender baseline")
skeleton = 4
equal(assembly:live_source(asset, "wyverian_small", reader), nil, "actor classification must match the loaded baseline")
skeleton = 5
equal(assembly:live_source(asset, "wyverian_small", reader), root, "complete native small Wyverian may have unset gender")
equal(root.fields._Gender, -1, "original native gender stays unchanged")
equal(creates, 1, "small Wyverian reuses the loaded baseline")
print("PASS unset gender accepted only for a complete matching small Wyverian baseline")
