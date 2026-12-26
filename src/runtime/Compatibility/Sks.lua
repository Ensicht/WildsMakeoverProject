-- Optional main-state bridge. Loading this module never loads or hooks SKS.
local M = { schema = "wmp.sks.compatibility.v1" }
local KEY = "__WMP_SksCompatibility_v1"
local SCENE_KEY = "__WMP_SksSceneLifetime_v1"
local installed, enabled, policy, query = false, true, nil, nil
local parked_query, native_admission, native_mode
local face_revision, face_list
local epoch_query, policy_binding, epoch_errors = nil, 0, 0
local view_query, view_errors = nil, 0
local context_query, context_failed, context_errors = nil, false, 0
local features = { lazy_playback = true, bone_signals = true, facehold_pairs = true, scalar_setter = true,
    outfit_name_plan = true, streaming_cleanup = true }
local calls, denied, unknown, errors = 0, 0, 0, 0
local last_error
local function companion()
    local c = rawget(_G, "__WMP_SksCompanion_v1")
    if type(c) == "table" and c.schema == "wmp.sks.companion.v1" then return c end
end
local function reconcile()
    local c = companion()
    if c then c.reconcile() end
end

function M.set_npc_policy(provider)
    assert(provider == nil or type(provider) == "table", "NPC policy must be a fixed object or nil")
    local fn = provider and provider.allow_sks
    assert(provider == nil or type(fn) == "function", "NPC policy needs allow_sks(self, subject)")
    policy, query = provider, fn
    native_admission = provider and type(provider.allow_native_sks_admission) == "function"
        and provider.allow_native_sks_admission or nil
    native_mode = provider and type(provider.native_sks_mode) == "function" and provider.native_sks_mode or nil
    parked_query = provider and type(provider.allow_parked_sks) == "function" and provider.allow_parked_sks or nil
    epoch_query = provider and type(provider.denial_epoch) == "function" and provider.denial_epoch or nil
    context_query = provider and type(provider.game_context) == "function" and provider.game_context or nil
    view_query = provider and type(provider.allow_dynamic_sks) == "function" and provider.allow_dynamic_sks or nil
    context_failed = false
    policy_binding = policy_binding + 1
    return true
end

function M.denial_epoch()
    if not installed or context_failed or not epoch_query or policy.enabled ~= true or policy.disable_sks ~= true then return nil end
    local ok, value = pcall(epoch_query, policy)
    if not ok then epoch_errors = epoch_errors + 1; return nil end
    if type(value) ~= "string" and (type(value) ~= "number" or value ~= value
        or value <= -math.huge or value >= math.huge) then return nil end
    return value, policy_binding
end

local function decide(allow, subject, ...)
    if not installed or not allow then return nil end
    calls = calls + 1
    if context_failed then unknown = unknown + 1; return nil end
    local ok, value = pcall(allow, policy, subject, ...)
    if not ok then
        errors, unknown, last_error = errors + 1, unknown + 1, value
        return nil
    end
    if value == false then denied = denied + 1; return false end
    if value == true then return true end
    unknown = unknown + 1
    return nil
end

function M.allow_sks(subject) return decide(query, subject) end

function M.allow_native_sks_admission(subject, ...)
    return decide(native_admission, subject, ...)
end

-- 私有批次只合并已识别玩家的纯数值入队。实际提交仍按当前策略核验。
local admit_mesh = M.allow_native_sks_admission
function M.can_queue_player_weights(subject)
    if not installed or not enabled or context_failed or not policy or not native_admission
        or M.allow_native_sks_admission ~= admit_mesh or policy.allow_native_sks_admission ~= native_admission
        or type(policy.cached_sks_player) ~= "function" then return false end
    local ok, value = pcall(policy.cached_sks_player, policy, subject)
    return ok and value == true
end

-- 只用于已经准入的一次私有数值批次。普通表达式、挂起、唤醒和出画策略不复用该结果。
function M.can_queue_batch_weights(subject)
    if not installed or not enabled or context_failed or not policy or not native_admission
        or M.allow_native_sks_admission ~= admit_mesh or policy.allow_native_sks_admission ~= native_admission
        or type(policy.cached_sks_weight_owner) ~= "function" then return false end
    local ok, value = pcall(policy.cached_sks_weight_owner, policy, subject)
    return ok and value == true
end

function M.native_sks_mode(subject)
    if not installed or context_failed or not native_mode then return nil end
    local ok, mode = pcall(native_mode, policy, subject, enabled)
    if not ok then
        view_errors, last_error = view_errors + 1, mode
        return nil
    end
    if mode == "run" or mode == "pause" or mode == "stop" then return mode end
end

function M.bind_faces(revision, list)
    face_revision, face_list = revision, list
end

function M.native_face_revision()
    if installed and enabled and policy and policy.enabled and face_revision then
        return face_revision()
    end
end

function M.native_faces()
    if installed and enabled and policy and policy.enabled and face_list then
        return face_list()
    end
end

function M.allow_parked_sks(subject)
    return decide(enabled and parked_query or query, subject)
end

-- Optional across WMP and companion versions. The other admission routes use allow_sks.
function M.allow_dynamic_sks(subject, native_hidden)
    if not enabled or type(native_hidden) ~= "function" then native_hidden = nil end
    if not installed or context_failed or not view_query
        or not (native_hidden or policy.quest_optimization or enabled and policy.screen_optimization) then return true end
    local ok, allow, reason = pcall(view_query, policy, subject, enabled, native_hidden)
    if not ok then
        view_errors, last_error = view_errors + 1, allow
        return true
    end
    return allow ~= false, reason
end

function M.scene_lifetime()
    if not installed or not enabled then return nil end
    local lifetime = rawget(_G, SCENE_KEY)
    if type(lifetime) == "table" and rawget(lifetime, "schema") == "wmp.sks.scene_lifetime.v1"
        and type(rawget(lifetime, "begin")) == "function" and type(rawget(lifetime, "state")) == "function"
        and type(rawget(lifetime, "drain")) == "function"
        and type(rawget(lifetime, "cancel")) == "function" then return lifetime end
end

-- 已加载且已接管场景生命周期时才读取当前表情接口。这里不会提前加载外部脚本。
function M.scene_face_hold()
    local modules = package and package.loaded
    if M.scene_lifetime() and type(modules) == "table" then
        return rawget(modules, "ShapeKeySystem_Core.FaceHold")
    end
end

local startup
function M.observe_setup(runtime)
    startup = runtime
end

-- 菜单里仅在原生首次读档时延后一次空名单查询，主角和现有接收者仍沿用原流程。
function M.loading_first_roster()
    return startup and M.scene_lifetime() and startup:loading_first_roster() == true
end

function M.feature(name) return installed and enabled and features[name] == true end

function M.game_context(stable, kind)
    if installed and context_query then
        local ok, result = pcall(context_query, policy, stable, kind)
        context_failed = not ok
        if not ok then context_errors, last_error = context_errors + 1, result end
    end
end

function M.set_feature(name, on)
    assert(features[name] ~= nil and type(on) == "boolean", "unknown feature or non-boolean value")
    features[name] = on
    reconcile()
    return true
end

function M.set_enabled(on)
    assert(type(on) == "boolean", "enabled must be boolean")
    enabled = on
    reconcile()
    return true
end
M.set_optimization_enabled = M.set_enabled

function M.install()
    local current = rawget(_G, KEY)
    if current ~= nil and current ~= M then return false, "bridge_owned_by_another_module" end
    rawset(_G, KEY, M)
    installed = true
    reconcile()
    return true
end

function M.uninstall()
    if rawget(_G, KEY) == M then rawset(_G, KEY, nil) end
    installed, policy, query, view_query = false, nil, nil, nil
    parked_query, epoch_query, policy_binding = nil, nil, policy_binding + 1
    context_query, context_failed = nil, false
    native_admission, native_mode = nil, nil
    face_revision, face_list, startup = nil, nil, nil
    reconcile()
    return true
end

function M.status()
    local mechanisms = rawget(_G, "__WMP_SksMechanisms_v1")
    local features = type(mechanisms) == "table" and mechanisms.features
    local native_policy = features and features.native_expression_policy
    local registered = features and features.registered_npc_faces
    local c = companion()
    local detail = c and c.status() or nil
    return { schema = M.schema, installed = installed, optimization_enabled = enabled,
        policy_active = installed and query ~= nil,
        policy_bound = query ~= nil, policy_calls = calls, denied = denied,
        policy_binding = policy_binding, denial_epoch_errors = epoch_errors,
        policy_context_errors = context_errors, policy_context_failed = context_failed,
        view_policy_bound = view_query ~= nil, view_policy_errors = view_errors,
        native_expression_policy = native_policy and native_policy.state,
        registered_npc_faces = registered and registered.state,
        unknown = unknown, policy_errors = errors, last_error = last_error,
        sks = detail and "companion_loaded" or type(rawget(_G, "ShapeKeySystemAPI")) == "table"
            and "loaded_without_companion" or "absent_or_unpatched_normal",
        companion = detail, lazy_playback = M.feature("lazy_playback"),
        bone_signals = M.feature("bone_signals"), facehold_pairs = M.feature("facehold_pairs"),
        scalar_setter = M.feature("scalar_setter"),
        outfit_name_plan = M.feature("outfit_name_plan"),
        streaming_cleanup = M.feature("streaming_cleanup"),
        native_unload = "restart_required_if_DLL_loaded" }
end

local client_factory
function M.new(env, options)
    if not client_factory then
        client_factory = require("WildsMakeoverProject.Extensions.Sks").factory(M)
    end
    return client_factory(env, options)
end

return M
