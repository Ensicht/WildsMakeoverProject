 
local registry = ...
assert(type(registry) == "table", "BoneSystem private registry missing")
assert(type(sdk.fix_bone) == "function" and type(sdk.bind_face) == "function",
    "Not the initialized BoneSystem private Lua state")

-- This VM can outlive the main REFramework Lua state. The process flag wins
-- over every earlier command, including a previously accepted report request.
local native
local pending = rawget(_G, "__WMPUninstallPending")
if pending == nil then
    local loaded, api = pcall(function()
        local open = package.loadlib("reframework/plugins/WMPStaticSession.dll", "luaopen_WMPStaticSession")
        if type(open) == "function" then return open() end
    end)
    native = loaded and api or nil
    pending = native and native.uninstall_pending or false
    _G.__WMPUninstallPending = pending
end
if type(pending) == "function" and pending() then
    local skeleton = rawget(_G, "WMPSkeleton")
    if skeleton then pcall(skeleton.stop_for_uninstall) end
    local expressions = rawget(_G, "WMPNpcExpressions")
    if expressions then
        if expressions.observe_stock and sdk.bind_face == expressions.observe_stock then
            sdk.bind_face = expressions.original_bind_face
        end
        pcall(expressions.close, expressions)
    end
    local configure = rawget(_G, "WMPConfigureCompatibility")
    if configure then pcall(configure, {operation="stop", enabled=false}) end
    return
end

if rawget(_G, "__WMPBoneSystemBridgeAttempted") then
    assert(rawget(_G, "__WMPBoneSystemBridgeReady"), "Previous bridge attempt failed; reset scripts")
    assert(rawget(_G, "__WildsMakeoverProjectSkeletonBridge"), "WildsMakeoverProject private host missing"):dispatch()
    return
end
_G.__WMPBoneSystemBridgeAttempted = true

local report = { version = "1.0.0", status = "locating_original_closures",
    route = "stock_dll_private_state", registry_entries = 0, functions_checked = 0 }
-- Private BoneSystem VM does not use Main's native monotonic clock. Keep
-- Lua's C-runtime clock observations separately labeled and startup-only.
local startup = {clock="lua_os_clock", unit="microseconds", scope="first_private_stock_bridge",
    phases={}, glob={}}
report.startup = startup
local phase, began
local function advance(next_phase)
    local stamp = os.clock()
    if phase then startup.phases[#startup.phases + 1] = {stage=phase,
        elapsed_us=math.floor((stamp - began) * 1000000 + 0.5)} end
    phase, began, startup.open_phase = next_phase, stamp, next_phase
end
local function write_report()
    if json and json.dump_file then
        pcall(json.dump_file, "WildsMakeoverProject/Skeleton/StockBridgeReport.json", report)
    end
end

 
local function attach()
    advance("locate_stock_closures")
    local seen, found = {}, {}
    local function original_info(fn)
        if type(fn) ~= "function" then return nil end
        local info = debug.getinfo(fn, "Su")
        if info.what ~= "Lua" or not info.source:match("[\\/]BoneSystem%.lua$") then
            return nil
        end
        return info
    end
    local function visit(fn, depth)
        if seen[fn] or depth > 8 or not original_info(fn) then return end
        seen[fn] = true
        report.functions_checked = report.functions_checked + 1
        assert(report.functions_checked <= 512, "BoneSystem closure search budget exceeded")
        for i = 1, 255 do
            local name, value = debug.getupvalue(fn, i)
            if not name then break end
            if name == "fix_bone" or name == "load_data" then
                local info = original_info(value)
                local first = name == "fix_bone" and 511 or 236
                local last = name == "fix_bone" and 635 or 248
                local count = name == "fix_bone" and 3 or 1
                if info and info.linedefined == first and info.lastlinedefined == last
                    and info.nparams == count then
                    assert(not found[name] or found[name] == value, "Ambiguous original " .. name)
                    found[name] = value
                end
            end
            if type(value) == "function" then visit(value, depth + 1) end
        end
    end
    for key, value in next, registry do
        report.registry_entries = report.registry_entries + 1
        assert(report.registry_entries <= 16384, "BoneSystem registry search budget exceeded")
        if type(key) == "number" and type(value) == "function" then visit(value, 0) end
    end
    assert(found.fix_bone and found.load_data, "Original BoneSystem closures not found")

    advance("start_private_host")
    local paths = assert(loadfile("reframework/autorun/WildsMakeoverProject/StartupPaths.lua"))()
    local bridge_module = assert(loadfile("reframework/autorun/WildsMakeoverProject/SkeletonBridge.lua"))(paths)
    local bridge = bridge_module.start(_G)
    _G.__WildsMakeoverProjectSkeletonBridge = bridge
    bridge.startup_timing = startup
    advance("prepare_compatibility_provider")
    local compatibility_ok, bone_compatibility = pcall(function()
        local module = assert(loadfile("reframework/autorun/WildsMakeoverProject/Compatibility/BoneSystem.lua"))()
        return module.private_callback(_G, { load_data = found.load_data })
    end)
    if compatibility_ok then
        _G.WMPConfigureCompatibility = bone_compatibility
        local applied, accepted, message, records = pcall(bridge.host.compatibility, _G.WMPCompatibilitySettings)
        report.compatibility = applied and records or { bonesystem = { status = "unavailable",
            active = false, message = tostring(accepted) } }
    else
        local message = tostring(bone_compatibility):sub(1, 512)
        _G.WMPConfigureCompatibility = function()
            return false, message, { bonesystem = { status = "unavailable", active = false, message = message } }
        end
        report.compatibility = { bonesystem = { status = "unavailable", active = false, message = message } }
    end
    advance("load_wmp_skeleton_and_helpers")
    local environment = assert(bridge.host.environment())
    local script, err = loadfile("reframework/autorun/WildsMakeoverProject/Skeleton.lua", "t", environment)
    assert(script, err)
    report.fix_bone = debug.getinfo(found.fix_bone, "Su")
    report.load_data = debug.getinfo(found.load_data, "Su")
     
    local clone = assert(loadfile("reframework/autorun/WildsMakeoverProject/StockNpcCall.lua"))()
    local face_data = assert(loadfile("reframework/autorun/WildsMakeoverProject/FaceData.lua"))()
    local receiver = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcFaceReceiver.lua"))()
    advance("prepare_expression_adapters")
    local expression_ok, expression = pcall(function()
        local Expressions = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcExpressions.lua"))()
        local Native = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcExpressionNative.lua"))()
        local Controller = assert(loadfile("reframework/autorun/WildsMakeoverProject/Compatibility/NpcFace.lua"))()
        local Reader = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcReader.lua"))()
        local reader = { sdk = sdk }
        local adapters = Native.new(sdk, clone.config_reader(found.fix_bone), receiver,
            function() return Reader.origin(reader) end)
        adapters.global_face_enabled = clone.global_face_enabled(found.fix_bone)
        adapters.settings = _G.WMPNpcPerformance
        local stock_bind = sdk.bind_face
        adapters.controller = function(resolve, allowed, retire, special, event_retirement)
            return Controller.new(_G, {resolve = resolve, allow_binding = allowed, retire = retire,
                stock_bind = stock_bind, special_binding = special, event_retirement = event_retirement,
                recital_target = adapters.recital_target, expression_policy = adapters.expression_policy,
                face_identity = adapters.face_identity, stock_scope = adapters.stock_scope})
        end
        local expressions = Expressions.new(adapters)
        local observe = expressions.native:stock_observer()
        if observe then
            adapters.on_scene_load(function() expressions.native:clear_stock() end)
            expressions.observe_stock, expressions.original_bind_face = observe, stock_bind
        end
        return expressions
    end)
    if not expression_ok then
        report.expression_error = tostring(expression)
        expression = nil
    end
    _G.WMPNpcExpressions = expression
    local rigs = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcNeckResource.lua"))()
    local npc_call, reason = clone.new(found.fix_bone, {
        bind_face = expression and function(address) return expression:bind(address) end,
        skeleton_resource_path = rigs.stock_skeleton_path,
    })
    assert(npc_call, reason)
    local variant_pass = assert(loadfile("reframework/autorun/WildsMakeoverProject/VariantPass.lua"))()
    local skeleton_backend = assert(loadfile("reframework/autorun/WildsMakeoverProject/Compatibility/BoneSystemSkeleton.lua"))()
    local backend = { fix_bone = expression and function(root, data, extra, scope)
            return expression:call(npc_call, root, data, scope, extra)
        end or npc_call, load_data = found.load_data,
        resource_path = function(data)
            return type(data) == "table" and rigs.game_path(data.FbxPath, true) or nil
        end,
        prepare_face = function(root, data, component, call)
            local prepared, route = face_data.prepare(root, data, component, call, receiver)
            return expression and expression:prepare(root, prepared) or prepared, route
        end,
        configure_expressions = function(settings)
            if not expression then return false, "expression_adapter_unavailable" end
            return expression:configure(settings)
        end,
        update_expressions = function() if expression then expression:update() end end,
        new_variant_pass = variant_pass.new }
    backend.initialize_skeleton = function(services) skeleton_backend.new(backend, services) end
    advance("run_wmp_skeleton_startup")
    local command_ok, command = pcall(json.load_file, bridge_module.COMMAND)
    if not command_ok then command = nil end
    local startup_paths = type(command) == "table" and command.operation == "status" and command.startup_skeleton_paths
    backend.packed_foot_mesh = native and native.packed_foot_mesh
    bridge_module.run_skeleton_startup(environment, function() script(backend) end,
        startup.glob, startup_paths, native and native.scan_startup_paths)
    assert(rawget(_G, "WMPSkeleton"), "WMP skeleton service did not start")
    if expression and expression.observe_stock then sdk.bind_face = expression.observe_stock end
    _G.__WMPBoneSystemBridgeReady = true
    report.status = "ready"
    advance("dispatch_initial_command")
    bridge:dispatch(command)
end

local ok, err = xpcall(attach, debug.traceback)
if not ok then report.status = "failed"; report.error = tostring(err) end
advance("write_stock_bridge_report")
write_report()
advance(nil)
assert(ok, err)
