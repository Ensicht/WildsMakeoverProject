-- Full stock NPC binding without shared Helm AVP writes; cloned once at startup.
local Module = {}
local shapes = {
    root = { 511, 635, 3, { "debug", "get_config_data", "fix_hide", "_ENV", "get_style", "get_catalog_bone", "get_CharacterEditRegion" } },
    hide = { 502, 510, 2, { "hideFaceForObj", "get_config_data", "hideHairForObj", "HideSlingerForObj", "DispOffOutDoorCookingHelmChangeForObj", "fix_face" } },
    cooking = { 404, 411, 2, { "getHelmParam" } },
    face = { 419, 461, 2, { "CharacterEditHash", "FaceBindPart", "debug", "_ENV", "getPartForObject", "getHelmParam" } },
    getter = { 195, 208, 1 },
}
local function inspect(fn, shape)
    assert(type(fn) == "function", "stock finalizer function unavailable")
    local info = debug.getinfo(fn, "Su")
    assert(info.what == "Lua" and info.source:match("[\\/]BoneSystem%.lua$")
        and info.linedefined == shape[1] and info.lastlinedefined == shape[2]
        and info.nparams == shape[3] and not info.isvararg, "stock finalizer shape changed")
    local values = {}
    if shape[4] then
        assert(info.nups == #shape[4], "stock finalizer upvalues changed")
        for index, wanted in ipairs(shape[4]) do
            local name, value = debug.getupvalue(fn, index)
            assert(name == wanted, "stock finalizer upvalue changed")
            values[name] = value
        end
    end
    return values
end
local function clone(fn, shape, replacements)
    local copied = assert(load(string.dump(fn, false), nil, "b"))
    for index, name in ipairs(shape[4]) do
        if replacements[name] then
            assert(debug.setupvalue(copied, index, replacements[name]) == name, "stock clone upvalue changed")
        else
            -- Join unchanged cells, including live config; never patch the stock cell.
            debug.upvaluejoin(copied, index, fn, index)
        end
    end
    return copied
end
local function sdk_environment(original, methods)
    local sdk = setmetatable(methods, { __index = function(_, key) return original.sdk[key] end })
    return setmetatable({ sdk = sdk }, { __index = original })
end

function Module.global_face_enabled(stock)
    local root = inspect(stock, shapes.root)
    local getter = assert(root.get_config_data, "stock config getter unavailable")
    return function() return getter(nil, "BindFace") == true end
end

function Module.config_reader(stock)
    return assert(inspect(stock, shapes.root).get_config_data, "stock config getter unavailable")
end

function Module.new(stock, options)
    local ok, result = pcall(function()
        local root = inspect(stock, shapes.root)
        local hide = inspect(root.fix_hide, shapes.hide)
        local cooking = inspect(hide.DispOffOutDoorCookingHelmChangeForObj, shapes.cooking)
        local face = inspect(hide.fix_face, shapes.face)
        assert(cooking.getHelmParam == face.getHelmParam, "stock Helm getters differ")
        inspect(face.getHelmParam, shapes.getter)
        local function no_param() return nil end
        local face_replacements = { getHelmParam = no_param }
        if options and options.bind_face then
            assert(type(options.bind_face) == "function", "NPC face binding adapter must be callable")
            local original_env = face._ENV
            face_replacements._ENV = sdk_environment(original_env, {
                bind_face = function(...)
                    local disposition = options.bind_face(...)
                    if disposition == "stock" then return original_env.sdk.bind_face(...) end
                    if disposition == true or disposition == false then return disposition end
                    error("NPC face binding adapter returned no explicit disposition", 0)
                end,
            })
        end
        local local_hide = clone(root.fix_hide, shapes.hide, {
            DispOffOutDoorCookingHelmChangeForObj = clone(hide.DispOffOutDoorCookingHelmChangeForObj,
                shapes.cooking, { getHelmParam = no_param }),
            fix_face = clone(hide.fix_face, shapes.face, face_replacements),
        })
        local root_replacements = { fix_hide = local_hide }
        if options and options.skeleton_resource_path then
            local original_env = root._ENV
            -- 只有 WMP 的 NPC 调用副本会重定向骨架。原生挂载及显隐表情继续由 BoneSystem 完成。
            root_replacements._ENV = sdk_environment(original_env, {
                create_resource = function(kind, path, ...)
                    if kind == "via.motion.SkeletonResource" then
                        path = options.skeleton_resource_path(path)
                    end
                    return original_env.sdk.create_resource(kind, path, ...)
                end,
            })
        end
        return clone(stock, shapes.root, root_replacements)
    end)
    if ok then return result end
    return nil, tostring(result):sub(1, 240)
end
return Module
