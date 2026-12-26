-- =============================================================================
-- 启动入口与 Lua 状态隔离
-- =============================================================================

-- 后端只在各自的宿主中启动。REF 单独发现本文件时不重复安装任何钩子。
local API = ...
if type(API) ~= "table" or type(API.initialize_skeleton) ~= "function" then return end
if rawget(_G, "WMPSkeleton") then return end

-- UBS 作用域从主状态继承接口，CBS 私有状态有独立接口表。
-- 单个辅助函数缺失只影响对应修正。
function API.native(name)
    local session = _G.WMPStaticSession
    local fn = session and session.bindings and session.bindings[name]
    if type(fn) == "function" then return fn end
    return nil, "native_unavailable:" .. name
end

-- =============================================================================
-- 配置常量与运行时状态
-- =============================================================================
-- 保持稳定版默认值；运行时缓存不写入套装配置，索引由脚本自行维护。

local MOD_NAME = "WildsMakeoverProject"
local VERSION = "1.0.0"
local CONFIG_PATH = "WildsMakeoverProject/Skeleton/Config.json"
local TARGETS_DIR = "WildsMakeoverProject/Skeleton/Targets"
local TARGET_INDEX_PATH = "WildsMakeoverProject/Skeleton/TargetIndex.json"

local TARGETS_GLOB_PATTERNS = {
    "WildsMakeoverProject\\\\Skeleton\\\\Targets\\\\.*\\.json",
    "WildsMakeoverProject/Skeleton/Targets/.*\\.json"
}
local BONE_SYSTEM_INDEX_PATH = "WildsMakeoverProject/Skeleton/BoneSystemIndex.json"
local DEFAULT_BONE_SYSTEM_SCAN_PATTERNS = {
    "BoneSystem\\\\.*\\.json",
    "BoneSystem/.*\\.json"
}
local REPORT_PATH = "WildsMakeoverProject/Skeleton/fornpc_report.json"
local unpack_args = table.unpack or unpack

local default_config = {
    language = "zh",
    enabled = true,
    ui_enabled = true,
    mode = "api_fix_bone",
    enable_native_fix = false,
    debug_log = false,
    write_report = false,
    report_interval = 1.0,
    inspect_interval = 1.0,
    apply_delay = 2.0, -- legacy compatibility; real readiness replaces the fixed delay
    readiness_stable_frames = 1,
    readiness_recent_seen_window = 0.5,
    readiness_retry_interval = 0.1,
    readiness_max_burst_checks = 12,
    scene_generation_enabled = true,
    apply_once = true,
    max_recursive_children = 128,
    auto_apply_bone = true,
    auto_apply_face_mapping = true,
    default_private_face_mode = false,
    auto_sync_armor_variant = true,
    use_armor_variant_manager_api = false,
    use_builtin_armor_variant_sync = true,
    armor_variant_mode = "static_defaults",
    armor_variant_trace_limit = 64,
    armor_variant_trace_materials = { "Face", "Eyes", "EyesHighLight", "EyesWhite", "Mouth", "Mouth_Card" },
    armor_variant_reapply_interval = 0.0,
    registered_entry_ttl = 3.0,
    armor_variant_recent_seen_window = 1.0,
    edit_region_trace = false,
    edit_region_trace_candidates = 8,
    bone_system_scan_patterns = DEFAULT_BONE_SYSTEM_SCAN_PATTERNS,
    use_bone_system_index = true,
    bone_system_index_path = BONE_SYSTEM_INDEX_PATH,
    auto_target_npc_blocklist = {},
    targets = {}
}

local config = default_config
local target_cache = nil
local loaded_target_paths = {}
local manual_by_npc_id = {}
local auto_by_body_id = {}
local dictionary_generation = 0
local type_cache = {}
local bone_config_cache = {}
local npc_id_by_value = {}
local registered = {}
local session_unmatched_cache = {}
local normal_player_rejections = {}
local scene_generation = 0
local scene_context_initialized = false
local scene_context_key = nil
local scene_manager_type = nil
local scene_transition_hook_installed = false
local scene_transition = {
    end_hook_count = 0,
    black_screen_start_hook_count = 0,
    fade_in_end_hook_count = 0,
    active = false,
    pending_quarantine = false,
    end_seen = false,
    requires_fade_in = false,
    start_reason = "startup",
    end_reason = "",
    previous_key = nil,
    candidate_key = nil,
    stable_frames = 0,
    saw_loading = false,
    retired_registered = {},
    retired_gui_managers = {},
    quarantined_current_entries = 0,
    game_flow_probe_attempted = false,
    game_flow_get_loading = nil,
    resume_stable_frames = 1
}
local next_scene_fallback_poll = 0.0
local SCENE_FALLBACK_POLL_INTERVAL = 1.0
local performance = {
    match_attempts = 0,
    chest_reads = 0,
    fallback_scans = 0,
    fallback_cache_hits = 0,
    manual_hits = 0,
    manual_pending = 0,
    manual_fallback_hits = 0,
    auto_hits = 0,
    auto_fallback_hits = 0,
    unmatched = 0,
    session_unmatched_cached = 0,
    session_unmatched_cache_hits = 0,
    unmatched_load_retries = 0,
    apply_once_fast_skips = 0,
    game_object_failures = 0,
    scene_changes = 0,
    scene_cache_clears = 0,
    scene_fallback_polls = 0,
    scene_transition_starts = 0,
    scene_transition_end_signals = 0,
    scene_transition_resume_checks = 0,
    scene_transition_resumes = 0,
    scene_quarantine_batches = 0,
    scene_quarantined_entries = 0,
    scene_quarantine_releases = 0,
    scene_loading_quarantine_releases = 0,
    scene_registration_suppressed = 0,
    scene_event_model_suppressed = 0,
    player_character_rejections = 0,
    readiness_checks = 0,
    readiness_throttled = 0,
    readiness_waits = 0,
    readiness_stable = 0,
    readiness_resets = 0,
    readiness_holder_identity_changes = 0,
    readiness_final_mismatches = 0,
    event_model_hook_hits = 0,
    event_model_completed_hits = 0,
    event_model_incomplete_skips = 0,
    event_model_apply_attempts = 0,
    event_model_apply_ok = 0,
    event_model_variant_ok = 0,
    event_model_unmatched = 0,
    event_model_errors = 0
}
local diagnostics = {
    events = {},
    inspections = {},
    operations = {},
    target_files = {},
    bone_system_scan = {},
    manual_targets = {},
    auto_targets = {},
    collisions = {},
    recent_unmatched = {},
    armor_variant = {},
    event_model_setups = {},
    bone_scan_status = "not_run",
    bone_index_status = "not_run",
    target_scan_status = "not_run",
    target_index_status = "not_run",
    auto_dictionary_source = "none",
    manual_dictionary_source = "none",
    scene_generation = 0,
    scene_context_key = "",
    scene_change_reason = "startup",
    scene_transition = {
        active = false,
        status = "startup",
        end_seen = false,
        requires_fade_in = false,
        stable_frames = 0,
        retired_batches = 0,
        quarantined_entries = 0,
        quarantine_released_during_loading = false
    },
    last_report_time = 0
}
local hook_state = {
    npc = "not attempted",
    event_model_npc = "not attempted",
    scene = "not attempted",
    update = "not attempted"
}
local normal_runtime_menu_suspended = false
local normal_runtime_pause_started = nil
local normal_runtime_paused_time = 0
local normal_runtime_gui_manager = nil

-- =============================================================================
-- 全屏任务菜单暂停
-- =============================================================================
-- 进入任务列表后锁存暂停，直到 GUI050000 完全退出；冻结计时而不清空人物。

-- 缓存寿命按实际运行时间计算，打开菜单不会把仍在场的 NPC 判定为超时。
local function normal_runtime_clock()
    local now = os.clock()
    local active_pause = normal_runtime_pause_started and (now - normal_runtime_pause_started) or 0
    return now - normal_runtime_paused_time - active_pause
end
local quest_menu_id = nil
local quest_menu_last_state = false

local function resolve_quest_menu_id()
    if quest_menu_id ~= nil then return quest_menu_id end
    local type_def = sdk.find_type_definition("app.GUIID.ID")
    if type_def == nil then return nil end
    local ok, field = pcall(function() return type_def:get_field("UI050000") end)
    if not ok or field == nil then return nil end
    pcall(function() quest_menu_id = field:get_data() end)
    return quest_menu_id
end

-- 只保留方法元数据，实例仍从当前场景取。缺少同一重载时沿用按名调用。
function API.registration_method(owner, name, result, parameter, inherited)
    local ok, method = pcall(function()
        local td = sdk.find_type_definition(owner)
        local candidate = td and td:get_method(name)
        if not candidate or candidate:is_static() or candidate:get_num_params() ~= (parameter and 1 or 0)
            or (not inherited and candidate:get_declaring_type():get_full_name() ~= owner) then return end
        if parameter and candidate:get_param_types()[1]:get_full_name() ~= parameter then return end
        if result and candidate:get_return_type():get_full_name() ~= result then return end
        return candidate
    end)
    return ok and method or false
end

function API.find_quest_gui(manager, menu_id)
    local method = API.quest_gui_method
    if method == nil then
        -- 任务菜单接口可由 GUIManager 的基类声明。仍逐帧查询当前窗口，不保留窗口句柄。
        method = API.registration_method("app.GUIManager", "getGUI(app.GUIID.ID)", nil, "app.GUIID.ID", true)
        API.quest_gui_method = method
    end
    if method then return method:call(manager, menu_id) end
    return manager:call("getGUI(app.GUIID.ID)", menu_id)
end

function API.quest_list_parts(gui)
    return gui:get_field("_QuestListParts")
end

function API.quest_list_active(parts)
    return parts:call("get_IsActive")
end

-- NPC 对话本身不是全屏菜单；只在任务列表首次激活后锁存到整个 GUI 消失。
local function read_quest_fullscreen_open()
    local menu_id = resolve_quest_menu_id()
    if menu_id == nil then return false end
    if normal_runtime_gui_manager == nil then
        normal_runtime_gui_manager = sdk.get_managed_singleton("app.GUIManager")
    end
    if normal_runtime_gui_manager == nil then return quest_menu_last_state end

    local gui_ok, gui = pcall(API.find_quest_gui, normal_runtime_gui_manager, menu_id)
    if not gui_ok then
        API.quest_gui_method = false
        normal_runtime_gui_manager = nil
        return quest_menu_last_state
    end
    if gui == nil then
        quest_menu_last_state = false
        return false
    end
    if quest_menu_last_state then
        return true
    end

    local parts_ok, parts = pcall(API.quest_list_parts, gui)
    if not parts_ok then return quest_menu_last_state end
    if parts == nil then
        quest_menu_last_state = false
        return false
    end

    local active_ok, active = pcall(API.quest_list_active, parts)
    if not active_ok then return quest_menu_last_state end
    quest_menu_last_state = active == true
    return quest_menu_last_state
end
local function update_normal_runtime_menu_pause()
    if read_quest_fullscreen_open() then
        if not normal_runtime_menu_suspended then
            normal_runtime_menu_suspended = true
            normal_runtime_pause_started = os.clock()
        end
        return true
    end
    if normal_runtime_menu_suspended then
        if normal_runtime_pause_started then
            normal_runtime_paused_time = normal_runtime_paused_time + (os.clock() - normal_runtime_pause_started)
        end
        normal_runtime_pause_started = nil
        normal_runtime_menu_suspended = false
    end
    return false
end

-- =============================================================================
-- 材质常量、统计与多语言
-- =============================================================================
-- 界面字典集中维护；统计字段保持兼容现有报告和离线检查。

local last_armor_variant_sync_time = 0
local CHARACTER_EDIT_HASHES = {
    { name = "Main", hash = 4175418299 },
    { name = "Face", hash = 935285574 },
    { name = "Helm", hash = 1437951306 },
    { name = "Chest", hash = 3471977595 },
    { name = "Arms", hash = 2156620752 },
    { name = "Waist", hash = 639293466 },
    { name = "Legs", hash = 1274174449 },
    { name = "Slinger", hash = 2517189864 }
}

local FACE_BIND_PART_NAMES = {
    [1] = "Chest",
    [2] = "Arms",
    [3] = "Waist",
    [4] = "Legs"
}

local stats = {
    seen = 0,
    matched = 0,
    inspected = 0,
    stage_attempts = 0,
    stage_ok = 0,
    candidates_ready = 0,
    manual_targets = 0,
    auto_targets = 0,
    bone_system_configs = 0,
    dictionary_generation = 0,
    armor_variant_attempts = 0,
    armor_variant_ok = 0,
    last_error = "",
    last_skip = "",
    last_status = "idle"
}


local Localization = {
    en = {
        language = "Language",
        enabled = "Enable WMP skeleton corrections",
        advanced = "Advanced options",
        debug = "Debug",
        auto_apply_face_mapping = "Use BoneSystem face/expression mapping",
        auto_sync_armor_variant = "Sync AVM variants to matched NPCs",
        write_report = "Write report",
        debug_log = "Debug log",
        reload_config = "Reload config and targets",
        write_report_now = "Write report now",
        status = "Status",
        targets = "Targets",
        scan = "BoneSystem scan",
        avm = "AVM",
        api = "API",
        language_zh = "Chinese",
        language_en = "English"
    },
    zh = {
        language = "语言 / Language",
        enabled = "启用 WMP 骨架修正",
        advanced = "高级选项",
        debug = "调试",
        auto_apply_face_mapping = "使用 BoneSystem 脸部/表情映射",
        auto_sync_armor_variant = "同步 AVM 差分到命中 NPC",
        write_report = "写出报告",
        debug_log = "调试日志",
        reload_config = "重新读取配置和目标",
        write_report_now = "立即写报告",
        status = "状态",
        targets = "目标",
        scan = "BoneSystem 扫描",
        avm = "AVM 差分",
        api = "API",
        language_zh = "中文",
        language_en = "English"
    }
}

-- =============================================================================
-- 通用值处理与日志
-- =============================================================================
-- 只复制普通 Lua 数据，不复制托管对象；调试日志仍由用户开关控制。

local function T(key)
    local lang = (config and config.language) or "zh"
    local table_for_lang = Localization[lang] or Localization.zh
    return table_for_lang[key] or Localization.en[key] or tostring(key)
end

local function bs_log(message)
    if config and config.debug_log and log and log.info then
        log.info("[" .. MOD_NAME .. "] " .. tostring(message))
    end
end

local function copy_table(value)
    local out = {}
    for k, v in pairs(value) do
        if type(v) == "table" then
            out[k] = copy_table(v)
        else
            out[k] = v
        end
    end
    return out
end

local function merge_defaults(dst, src)
    for k, v in pairs(src) do
        if dst[k] == nil then
            if type(v) == "table" then
                dst[k] = copy_table(v)
            else
                dst[k] = v
            end
        end
    end
end

local function trim_text(value, max_len)
    local text = tostring(value or "")
    max_len = max_len or 240
    if string.len(text) > max_len then
        return string.sub(text, 1, max_len) .. "..."
    end
    return text
end

local function sanitize_report_value(value, depth)
    depth = depth or 0
    if depth > 16 then
        return trim_text(value, 400)
    end
    local value_type = type(value)
    if value_type == "string" then
        local text = trim_text(value, 2000)
        return (string.gsub(text, "[^\32-\126]", "?"))
    end
    if value_type == "number" or value_type == "boolean" or value == nil then
        return value
    end
    if value_type ~= "table" then
        local text = trim_text(tostring(value), 400)
        return (string.gsub(text, "[^\32-\126]", "?"))
    end
    local out = {}
    for k, v in pairs(value) do
        local key = k
        if type(k) == "string" then
            key = sanitize_report_value(k, depth + 1)
        elseif type(k) ~= "number" then
            key = sanitize_report_value(tostring(k), depth + 1)
        end
        out[key] = sanitize_report_value(v, depth + 1)
    end
    return out
end
local function record_event(kind, detail)
    table.insert(diagnostics.events, { time = os.clock(), kind = tostring(kind or "event"), detail = trim_text(detail, 700) })
    while #diagnostics.events > 80 do
        table.remove(diagnostics.events, 1)
    end
end

-- =============================================================================
-- 场景代际与过渡隔离
-- =============================================================================
-- 加载前回调只设置状态；引用隔离、释放和诊断延后到原有 UpdateMotion。

local function scene_object_key(obj)
    if not obj then
        return nil
    end
    local ok, address = pcall(function()
        return obj:get_address()
    end)
    if ok and address then
        return tostring(address)
    end
    return tostring(obj)
end

function API.retire_expression_scope(entry)
    if not entry then return end
    local subscriptions = entry.expression_retirement
    entry.expression_retirement, entry.expression_life = nil, nil
    if not subscriptions then return end
    local callbacks = subscriptions.callbacks
    subscriptions.callbacks = {}
    for _, callback in pairs(callbacks) do
        local ok = pcall(callback)
        if not ok then API.expression_retirement_errors = (API.expression_retirement_errors or 0) + 1 end
    end
end

API.event_face_entries = {}
API.ubs_event_outfits = {}
API.npc_update_entries = {}
function API.retire_event_face(key)
    local entry = API.event_face_entries[key]
    API.event_face_entries[key] = nil
    API.retire_expression_scope(entry)
end

function API.retire_event_faces()
    API.ubs_event_outfits = {}
    for key in pairs(API.event_face_entries) do API.retire_event_face(key) end
end

function API.retire_registered_entry(entry, restore_current, replacing)
    if not entry then return end
    entry.registration_retiring = true
    local pointer = entry.update_pointer
    if pointer and API.npc_update_entries[pointer] == entry then API.npc_update_entries[pointer] = nil end
    entry.update_pointer = nil
    entry.adult_head_pending = nil
    entry.adult_head_root, entry.adult_head_body = nil, nil
    local retire_head = entry.retire_adult_head
    if retire_head then
        entry.retire_adult_head = nil
        retire_head()
    end
    if entry.retire_small_linked then entry.retire_small_linked(restore_current) end
    local retire_support = entry.retire_adult_support
    entry.adult_support, entry.retire_adult_support = nil, nil
    -- 同根重建时鞋底接地点可能已变。由旧持有者释放自己的约束，避免下一套沿用过期高度。
    if retire_support then retire_support(restore_current or replacing) end
    API.retire_expression_scope(entry)
end

-- 先移出可执行集合，再隔离引用；加载回调中不能集中销毁旧托管包装对象。
scene_transition.detach_cache = function(reason)
    API.retire_event_faces()
    local registered_count = 0
    for _, entry in pairs(registered) do
        registered_count = registered_count + 1
        API.retire_registered_entry(entry)
    end
    scene_transition.retired_registered[#scene_transition.retired_registered + 1] = registered
    if normal_runtime_gui_manager then
        scene_transition.retired_gui_managers[#scene_transition.retired_gui_managers + 1] = normal_runtime_gui_manager
    end
    registered = {}
    API.npc_update_entries = {}
    session_unmatched_cache = {}
    normal_player_rejections = {}
    last_armor_variant_sync_time = 0
    normal_runtime_gui_manager = nil
    quest_menu_last_state = false
    performance.scene_cache_clears = performance.scene_cache_clears + 1
    performance.scene_quarantine_batches = performance.scene_quarantine_batches + 1
    performance.scene_quarantined_entries = performance.scene_quarantined_entries + registered_count
    scene_transition.quarantined_current_entries = scene_transition.quarantined_current_entries + registered_count
    diagnostics.scene_generation = scene_generation
    diagnostics.scene_change_reason = tostring(reason or "scene_change")
    diagnostics.scene_transition.active = true
    diagnostics.scene_transition.status = "old cache detached; references quarantined until stable scene"
    diagnostics.scene_transition.end_seen = scene_transition.end_seen
    diagnostics.scene_transition.requires_fade_in = scene_transition.requires_fade_in
    diagnostics.scene_transition.stable_frames = scene_transition.stable_frames
    diagnostics.scene_transition.retired_batches = #scene_transition.retired_registered
    diagnostics.scene_transition.quarantined_entries = scene_transition.quarantined_current_entries
    record_event(
        "scene_cache_quarantined",
        "generation=" .. tostring(scene_generation)
            .. "; registered=" .. tostring(registered_count)
            .. "; reason=" .. tostring(reason or "scene_change")
    )
    scene_transition.detached_generation = scene_generation
end

scene_transition.mark_start = function(reason, requires_fade_in)
    if config.scene_generation_enabled == false then
        return false
    end
    if scene_transition.active or (requires_fade_in and scene_transition.fast_travel_finishing) then
        return false
    end
    -- setupLoadingEvent precedes the native warp. Capture the actual origin stage.
    scene_transition.previous_stage = requires_fade_in and scene_transition.read_field_stage() or nil
    scene_transition.fast_travel_finishing = false
    -- Keep this game-owned load-before callback allocation-free and free of managed-wrapper
    -- destruction. Cache detachment and all diagnostics run later from UpdateMotion.
    scene_transition.previous_key = scene_context_key
    if API.npc_lifetimes then API.npc_lifetimes.transition() end
    scene_generation = scene_generation + 1
    diagnostics.scene_transition.quarantine_released_during_loading = false
    scene_context_initialized = false
    scene_context_key = nil
    scene_transition.active = true
    scene_transition.pending_quarantine = true
    scene_transition.end_seen = false
    scene_transition.requires_fade_in = requires_fade_in == true
    scene_transition.fast_travel_end = nil
    scene_transition.start_reason = reason or "scene_load_before"
    scene_transition.end_reason = ""
    scene_transition.candidate_key = nil
    scene_transition.stable_frames = 0
    scene_transition.saw_loading = false
    performance.scene_changes = performance.scene_changes + 1
    performance.scene_transition_starts = performance.scene_transition_starts + 1
    diagnostics.scene_generation = scene_generation
    diagnostics.scene_change_reason = scene_transition.start_reason
    diagnostics.scene_transition.requires_fade_in = scene_transition.requires_fade_in
    return true
end

-- 记录快速移动专用的原生完成事件。普通 load-end 不能代替这个事件或淡入信号。
scene_transition.mark_end = function(reason, is_fade_in)
    if is_fade_in then scene_transition.fast_travel_finishing = false end
    if scene_transition.active then
        if scene_transition.requires_fade_in and is_fade_in ~= true then
            if reason == "app.PlayerManager.evSceneLoadEnd_FastTravel()" then
                scene_transition.fast_travel_end = reason
            end
            return false
        end
        scene_transition.end_seen = true
        scene_transition.end_reason = reason or "scene_load_end"
        performance.scene_transition_end_signals = performance.scene_transition_end_signals + 1
        return true
    end
    return false
end

local function read_scene_context_key()
    if not sdk then
        return nil
    end
    if not scene_manager_type then
        local ok_type, td = pcall(sdk.find_type_definition, "via.SceneManager")
        if ok_type and td then
            scene_manager_type = td
        end
    end
    if not scene_manager_type then
        return nil
    end
    local ok_manager, manager = pcall(sdk.get_native_singleton, "via.SceneManager")
    if not ok_manager or not manager then
        return nil
    end
    local scene = nil
    local main_view = nil
    pcall(function()
        scene = sdk.call_native_func(manager, scene_manager_type, "get_CurrentScene")
    end)
    pcall(function()
        main_view = sdk.call_native_func(manager, scene_manager_type, "get_MainView")
    end)
    local scene_key = scene_object_key(scene)
    local view_key = scene_object_key(main_view)
    if not scene_key and not view_key then
        return nil
    end
    return tostring(scene_key or "<nil>") .. "|" .. tostring(view_key or "<nil>")
end

-- The scene object can be reused by two fields. Sample only the native numeric id
-- at the scene boundary and keep no additional managed references.
scene_transition.read_field_stage = function()
    local ok, stage = pcall(function()
        local manager = sdk.get_managed_singleton("app.MasterFieldManager")
        return manager and manager:call("get_CurrentStage")
    end)
    if ok and math.type(stage) == "integer" and stage >= 0 then return stage end
end

scene_transition.initialize_context = function()
    if scene_transition.active or scene_context_initialized then
        return
    end
    local current_key = read_scene_context_key()
    if not current_key then
        return
    end
    scene_context_initialized = true
    scene_context_key = current_key
    diagnostics.scene_context_key = current_key
    diagnostics.scene_generation = scene_generation
end

scene_transition.read_loading = function()
    if not scene_transition.game_flow_probe_attempted then
        scene_transition.game_flow_probe_attempted = true
        local ok_type, td = pcall(sdk.find_type_definition, "app.GameFlowManager")
        if ok_type and td then
            pcall(function()
                scene_transition.game_flow_get_loading = td:get_method("get_Loading") or td:get_method("get_Loading()")
            end)
        end
    end
    if not scene_transition.game_flow_get_loading then
        return nil
    end
    local ok_manager, manager = pcall(sdk.get_managed_singleton, "app.GameFlowManager")
    if not ok_manager or not manager then
        return nil
    end
    local ok_loading, loading = pcall(function()
        return scene_transition.game_flow_get_loading:call(manager)
    end)
    if not ok_loading or type(loading) ~= "boolean" then
        return nil
    end
    return loading
end

scene_transition.drop_quarantine = function()
    local retired_batches = #scene_transition.retired_registered
    if retired_batches > 0 or #scene_transition.retired_gui_managers > 0 then
        scene_transition.retired_registered = {}
        scene_transition.retired_gui_managers = {}
        scene_transition.quarantined_current_entries = 0
        diagnostics.scene_transition.retired_batches = 0
        diagnostics.scene_transition.quarantined_entries = 0
        performance.scene_quarantine_releases = performance.scene_quarantine_releases + 1
    end
    return retired_batches
end

function API.has_scene_references()
    return next(registered) ~= nil or normal_runtime_gui_manager ~= nil
        or next(API.event_face_entries) ~= nil or next(API.ubs_event_outfits) ~= nil
        or #scene_transition.retired_registered > 0 or #scene_transition.retired_gui_managers > 0
        or API.has_npc_reload_originals()
end

-- 主 Lua 调度器确认正在加载后才撤销已停用的包装引用。这里不执行骨架操作，也不提前恢复登记。
function API.retire_loading_scene(window)
    if not scene_transition.active then return not API.has_scene_references() end
    local generation = scene_generation
    -- 仅释放已经隔离的旧登记。快速移动还须处于本套骨架实际观察到的装载段。
    local travel = window == "fast_travel" and scene_transition.requires_fade_in
        and not scene_transition.fast_travel_end and not scene_transition.end_seen
    if scene_transition.pending_quarantine or scene_transition.detached_generation ~= generation
        or (not travel and scene_transition.read_loading() ~= true)
        or not scene_transition.active or scene_generation ~= generation then return false end
    API.retire_npc_reload_generation()
    if scene_transition.drop_quarantine() > 0 then
        performance.scene_loading_quarantine_releases = performance.scene_loading_quarantine_releases + 1
        diagnostics.scene_transition.quarantine_released_during_loading = true
    end
    return true
end

scene_transition.release = function(current_key)
    local retired_batches = scene_transition.drop_quarantine()
    performance.scene_transition_resumes = performance.scene_transition_resumes + 1
    scene_transition.active = false
    scene_transition.pending_quarantine = false
    scene_transition.requires_fade_in = false
    scene_transition.candidate_key = nil
    scene_transition.stable_frames = 0
    scene_context_initialized = true
    scene_context_key = current_key
    diagnostics.scene_context_key = tostring(current_key or "")
    diagnostics.scene_transition.active = false
    diagnostics.scene_transition.status = "stable scene confirmed; quarantined references released"
    diagnostics.scene_transition.end_seen = scene_transition.end_seen
    diagnostics.scene_transition.requires_fade_in = false
    diagnostics.scene_transition.stable_frames = scene_transition.resume_stable_frames
    diagnostics.scene_transition.retired_batches = 0
    diagnostics.scene_transition.quarantined_entries = 0
    record_event(
        "scene_cache_released",
        "generation=" .. tostring(scene_generation)
            .. "; retired_batches=" .. tostring(retired_batches)
            .. "; end=" .. tostring(scene_transition.end_reason)
            .. "; key=" .. tostring(current_key or "")
    )
end

-- 只在过渡期读取 Loading；原生结束证据和有效场景身份满足后，同帧恢复普通处理。
scene_transition.update = function()
    if not scene_transition.active then
        return false
    end
    if scene_transition.pending_quarantine then
        scene_transition.pending_quarantine = false
        scene_transition.detach_cache(scene_transition.start_reason)
    end
    performance.scene_transition_resume_checks = performance.scene_transition_resume_checks + 1
    local loading = scene_transition.read_loading()
    -- 首次进场实测，从原生 load-end 到淡入尚有数秒。只有本场刚开始、
    -- 已有效的 NPC 可启动预装。缺少生命周期通知或快速移动仍按原路径等待。
    local life = API.npc_lifetimes
    local arrival = loading == true and scene_transition.end_seen and not scene_transition.requires_fade_in
        and scene_transition.detached_generation == scene_generation and life and life.has_arrival()
    if loading == true and not arrival then
        scene_transition.saw_loading = true
        scene_transition.candidate_key = nil
        scene_transition.stable_frames = 0
        diagnostics.scene_transition.status = "waiting for game loading to end"
        diagnostics.scene_transition.end_seen = scene_transition.end_seen
        diagnostics.scene_transition.stable_frames = 0
        return true
    end
    local current_key = read_scene_context_key()
    if not current_key then
        scene_transition.candidate_key = nil
        scene_transition.stable_frames = 0
        diagnostics.scene_transition.status = "waiting for a live SceneManager identity"
        diagnostics.scene_transition.end_seen = scene_transition.end_seen
        diagnostics.scene_transition.stable_frames = 0
        return true
    end
    -- 新场景在黑屏阶段已完成装载时可以恢复普通 NPC 装配。
    -- 同一场景或 Loading 不可读时，继续等原生淡入信号。
    local changed_scene = scene_transition.previous_key and current_key ~= scene_transition.previous_key
    local early_end
    if scene_transition.requires_fade_in and loading == false and scene_transition.fast_travel_end then
        local old_stage = scene_transition.previous_stage
        local stage = not changed_scene and old_stage ~= nil and scene_transition.read_field_stage()
        if changed_scene or (stage and stage ~= old_stage) then
            early_end = scene_transition.fast_travel_end
        end
    end
    local lifecycle_ready = scene_transition.end_seen or early_end
        or (scene_transition.requires_fade_in == false and (
            (scene_transition.saw_loading and loading == false) or changed_scene
        ))
    if not lifecycle_ready then
        scene_transition.candidate_key = nil
        scene_transition.stable_frames = 0
        diagnostics.scene_transition.status = scene_transition.requires_fade_in
            and "waiting for black-screen scene fade-in"
            or "waiting for load-end or changed scene identity"
        diagnostics.scene_transition.end_seen = false
        diagnostics.scene_transition.requires_fade_in = scene_transition.requires_fade_in
        diagnostics.scene_transition.stable_frames = 0
        return true
    end
    if current_key == scene_transition.candidate_key then
        scene_transition.stable_frames = scene_transition.stable_frames + 1
    else
        scene_transition.candidate_key = current_key
        scene_transition.stable_frames = 1
    end
    diagnostics.scene_transition.status = "new scene identity stabilizing"
    diagnostics.scene_transition.end_seen = scene_transition.end_seen
    diagnostics.scene_transition.stable_frames = scene_transition.stable_frames
    if scene_transition.stable_frames < scene_transition.resume_stable_frames then
        return true
    end
    if early_end and not scene_transition.end_seen then
        -- The same native warp can notify setup again immediately before fade-in.
        -- Keep the new registrations through that tail of the current warp.
        scene_transition.fast_travel_finishing = true
        scene_transition.end_seen = true
        scene_transition.end_reason = early_end
        performance.scene_transition_end_signals = performance.scene_transition_end_signals + 1
    end
    scene_transition.release(current_key)
    if arrival then life.warming, life.arrival_sources = true, {} end
    return false
end

-- 生命周期 Hook 不可用时才采用一秒一次的场景身份回退，不与 Hook 路径叠加。
local function update_scene_generation_fallback()
    if config.scene_generation_enabled == false then
        return
    end
    if scene_transition_hook_installed then
        return
    end
    local now = os.clock()
    if now < next_scene_fallback_poll then
        return
    end
    next_scene_fallback_poll = now + SCENE_FALLBACK_POLL_INTERVAL
    performance.scene_fallback_polls = performance.scene_fallback_polls + 1
    local current_key = read_scene_context_key()
    if not current_key then
        return
    end
    if not scene_context_initialized then
        scene_context_initialized = true
        scene_context_key = current_key
        diagnostics.scene_context_key = current_key
        diagnostics.scene_generation = scene_generation
        return
    end
    if current_key ~= scene_context_key then
        scene_transition.mark_start("scene_context_changed")
        scene_transition.mark_end("SceneManager identity changed")
    end
end

-- =============================================================================
-- 诊断快照与有界记录
-- =============================================================================
-- 保留报告格式和限流；不得因重构在普通帧增加磁盘写入。

local function diagnostic_status(tag, message)
    record_event(tag, message)
    bs_log("[" .. tostring(tag) .. "] " .. tostring(message))
end

local function remember_collision(kind, key, kept, ignored)
    local collision = {
        time = os.clock(),
        kind = tostring(kind),
        key = tostring(key),
        kept = tostring(kept or ""),
        ignored = tostring(ignored or "")
    }
    table.insert(diagnostics.collisions, collision)
    while #diagnostics.collisions > 24 do
        table.remove(diagnostics.collisions, 1)
    end
    bs_log("[Collision] kind=" .. collision.kind .. " key=" .. collision.key .. " kept=" .. collision.kept .. " ignored=" .. collision.ignored)
end

local function remember_operation(operation)
    table.insert(diagnostics.operations, operation)
    while #diagnostics.operations > (config.wmp_measure_load == true and 256 or 16) do
        table.remove(diagnostics.operations, 1)
    end
end

local function get_targets()
    if target_cache then
        return target_cache
    end
    local result = {}
    if type(config.targets) == "table" then
        for _, target in ipairs(config.targets) do
            if target.enabled ~= false then
                table.insert(result, target)
            end
        end
    end
    target_cache = result
    return result
end

local function write_report(force)
    if config.write_report == false or not json or not json.dump_file then
        return
    end
    local now = os.clock()
    local interval = tonumber(config.report_interval) or 1.0
    if not force and now - diagnostics.last_report_time < interval then
        return
    end
    diagnostics.last_report_time = now
    pcall(function()
        local report = {
            mod = MOD_NAME,
            version = VERSION,
            api_present = type(API) == "table",
            skeleton_provider = API.name,
            api_fix_bone_type = API.fix_bone and type(API.fix_bone) or nil,
            api_load_data_type = type(API.load_data),
            enabled = config.enabled,
            mode = config.mode,
            enable_native_fix = config.enable_native_fix == true,
            dictionary_generation = dictionary_generation,
            bone_scan_status = diagnostics.bone_scan_status,
            bone_index_status = diagnostics.bone_index_status,
            auto_dictionary_count = stats.auto_targets,
            target_scan_status = diagnostics.target_scan_status,
            target_index_status = diagnostics.target_index_status,
            manual_dictionary_count = stats.manual_targets,
            auto_dictionary_source = diagnostics.auto_dictionary_source,
            manual_dictionary_source = diagnostics.manual_dictionary_source,
            performance = performance,
            recent_unmatched = diagnostics.recent_unmatched,
            collisions = diagnostics.collisions,
            hook_state = hook_state,
            stats = stats,
            targets = get_targets(),
            inspections = diagnostics.inspections,
            operations = diagnostics.operations,
            target_files = diagnostics.target_files,
            bone_system_scan = diagnostics.bone_system_scan,
            manual_targets = diagnostics.manual_targets,
            auto_targets = diagnostics.auto_targets,
            target_manual_overrides = diagnostics.target_manual_overrides,
            armor_variant = diagnostics.armor_variant,
            scene_transition = diagnostics.scene_transition,
            event_model_setups = diagnostics.event_model_setups,
            events = diagnostics.events
        }
        json.dump_file(REPORT_PATH, sanitize_report_value(report, 0))
    end)
end

-- =============================================================================
-- 托管调用与场景事件接入
-- =============================================================================
-- 不把 pcall 当作原生对象生命周期保证；调用前的场景和身份门禁由各入口负责。

local safe_call = (function()
    local function invoke(obj, method_name, ...)
        return obj:call(method_name, ...)
    end

    return function(obj, method_name, ...)
        if not obj or type(method_name) ~= "string" then
            return false, nil
        end
        local count = select("#", ...)
        local ok, result
        if count > 0 and select(count, ...) == nil then
            -- 老入口的 unpack 会截掉末尾空值。保留原有的原生参数形状。
            ok, result = pcall(invoke, obj, method_name, unpack_args({ ... }))
        else
            ok, result = pcall(invoke, obj, method_name, ...)
        end
        if ok then
            return true, result
        end
        stats.last_error = tostring(result)
        return false, result
    end
end)()

local function direct_call(obj, method_name, ...)
    if not obj or type(method_name) ~= "string" then
        return false, nil
    end
    local args = { ... }
    local ok, result = pcall(function()
        local fn = obj[method_name]
        if type(fn) == "function" then
            return fn(obj, unpack_args(args))
        end
        return nil
    end)
    if ok then
        return true, result
    end
    stats.last_error = tostring(result)
    return false, result
end

local function call_any(obj, method_name, ...)
    local ok, result = safe_call(obj, method_name, ...)
    if ok then
        return true, result
    end
    return direct_call(obj, method_name, ...)
end

local function safe_field(obj, field_name)
    if not obj or type(field_name) ~= "string" then
        return false, nil
    end
    local ok, result = pcall(function()
        return obj:get_field(field_name)
    end)
    if ok then
        return true, result
    end
    stats.last_error = tostring(result)
    return false, result
end

local function safe_sdk_type(type_name)
    if type_cache[type_name] ~= nil then
        return type_cache[type_name]
    end
    local ok, td = pcall(sdk.find_type_definition, type_name)
    if ok and td then
        type_cache[type_name] = td
        return td
    end
    type_cache[type_name] = false
    return nil
end

-- 保留已实测的加载、黑屏与淡入信号；不要用所有画面变黑事件替代场景生命周期。
local function install_scene_transition_hook()
    local td = safe_sdk_type("app.EnvironmentManager")
    if not td then
        hook_state.scene = "app.EnvironmentManager not found; SceneManager polling fallback active"
        return false
    end
    local method = nil
    local ok_method = pcall(function()
        method = td:get_method("evSceneLoadBefore()") or td:get_method("evSceneLoadBefore")
    end)
    if not ok_method or not method then
        hook_state.scene = "evSceneLoadBefore not found; SceneManager polling fallback active"
        return false
    end
    local ok_hook, err = pcall(function()
        sdk.hook(method, function()
            scene_transition.mark_start("app.EnvironmentManager.evSceneLoadBefore")
        end)
    end)
    if not ok_hook then
        hook_state.scene = tostring(err)
        return false
    end
    scene_transition_hook_installed = true
    local end_td = safe_sdk_type("app.PlayerManager")
    if end_td then
        for _, method_name in ipairs({
            "evSceneLoadEnd()",
            "evSceneLoadEnd_FastTravel()",
            "evSceneLoadEnd_SceneTransition()",
            "evSceneLoadEnd_ThroughJunction()"
        }) do
            local end_method_name = method_name
            local end_reason = "app.PlayerManager." .. end_method_name
            local end_method = nil
            pcall(function()
                end_method = end_td:get_method(end_method_name)
            end)
            if end_method then
                local ok_end = pcall(function()
                    sdk.hook(end_method, function()
                    end, function(retval)
                        scene_transition.mark_end(end_reason)
                        return retval
                    end)
                end)
                if ok_end then
                    scene_transition.end_hook_count = scene_transition.end_hook_count + 1
                end
            end
        end
    end
    local fade_hook_installed = false
    local fade_td = safe_sdk_type("app.CameraManager")
    local fade_method = nil
    if fade_td then
        pcall(function()
            fade_method = fade_td:get_method("onSceneLoadFadeIn()") or fade_td:get_method("onSceneLoadFadeIn")
        end)
    end
    if fade_method then
        fade_hook_installed = pcall(function()
            sdk.hook(fade_method, function()
                return sdk.PreHookResult.CALL_ORIGINAL
            end, function(retval)
                if scene_transition.requires_fade_in or scene_transition.fast_travel_finishing then
                    scene_transition.mark_end("app.CameraManager.onSceneLoadFadeIn", true)
                end
                return retval
            end)
        end)
        if fade_hook_installed then
            scene_transition.fade_in_end_hook_count = 1
        end
    end
    if fade_hook_installed then
        local fast_travel_td = safe_sdk_type("app.mcFastTravel")
        local setup_loading_method = nil
        if fast_travel_td then
            pcall(function()
                setup_loading_method = fast_travel_td:get_method("setupLoadingEvent")
            end)
        end
        if setup_loading_method then
            local ok_black_start = pcall(function()
                sdk.hook(setup_loading_method, function()
                    if not scene_transition.active then
                        scene_transition.mark_start("app.mcFastTravel.setupLoadingEvent", true)
                    end
                    return sdk.PreHookResult.CALL_ORIGINAL
                end, function(retval)
                    return retval
                end)
            end)
            if ok_black_start then
                scene_transition.black_screen_start_hook_count = 1
            end
        end
    end
    hook_state.scene = "installed app.EnvironmentManager.evSceneLoadBefore minimal quarantine trigger; PlayerManager load-end hooks=" .. tostring(scene_transition.end_hook_count)
        .. "; black-screen start hooks=" .. tostring(scene_transition.black_screen_start_hook_count)
        .. "; fade-in end hooks=" .. tostring(scene_transition.fade_in_end_hook_count)
        .. "; SceneManager fallback polling disabled"
    record_event("hook", hook_state.scene)
    return true
end

-- 只复用当前脚本状态中已经取得的组件类型。空值仍可重试，角色实例和实际挂载每次重查。
local get_runtime_type = (function()
    local types = {}
    local function runtime_of(td) return td:get_runtime_type() end
    return function(type_name)
        local known = types[type_name]
        if known then return known end
        local td = safe_sdk_type(type_name)
        if td then
            local ok, value = pcall(runtime_of, td)
            if ok and value then
                types[type_name] = value
                return value
            end
        end
        if sdk and sdk.typeof then
            local ok, value = pcall(sdk.typeof, type_name)
            if ok and value then
                types[type_name] = value
                return value
            end
        end
        return nil
    end
end)()

local function is_valid_managed_object(obj)
    if not obj then
        return false
    end
    if sdk and sdk.is_managed_object then
        local ok, result = pcall(sdk.is_managed_object, obj)
        return ok and result == true
    end
    return true
end
local function get_game_object(obj)
    if not obj then
        return nil
    end
    local ok, game_obj = safe_call(obj, "get_GameObject")
    if ok and game_obj then
        return game_obj
    end
    ok, game_obj = safe_field(obj, "_GameObject")
    if ok and game_obj then
        return game_obj
    end
    ok, game_obj = safe_call(obj, "get_GameObject(System.Boolean)", true)
    if ok and game_obj then
        return game_obj
    end
    return nil
end

local function get_transform(game_obj)
    if not game_obj then
        return nil
    end
    local ok, transform = safe_call(game_obj, "get_Transform")
    if ok and transform then
        return transform
    end
    ok, transform = safe_call(game_obj, "get_transform")
    if ok and transform then
        return transform
    end
    return nil
end

local function get_game_object_name(game_obj, read)
    if not game_obj then
        return ""
    end
    local ok, name = (read or safe_call)(game_obj, "get_Name")
    if ok and name then
        return tostring(name)
    end
    ok, name = safe_call(game_obj, "get_name")
    if ok and name then
        return tostring(name)
    end
    return ""
end

local function lower_contains(text, needle)
    if not text or not needle or needle == "" then
        return false
    end
    return string.find(string.lower(tostring(text)), string.lower(tostring(needle)), 1, true) ~= nil
end

-- =============================================================================
-- 配置加载与双字典
-- =============================================================================
-- 扫描只在启动或重读时发生；成功覆盖索引，失败保留并回退上次快照。

local function normalize_target_path(path)
    local text = tostring(path or "")
    text = string.gsub(text, "\\", "/")
    text = string.gsub(text, "^%./", "")
    return text
end

local function canonical_data_path(path)
    local normalized = normalize_target_path(path)
    local lower = string.lower(normalized)
    local prefix = "reframework/data/"
    if string.sub(lower, 1, string.len(prefix)) == prefix then
        return string.sub(normalized, string.len(prefix) + 1)
    end
    return normalized
end

local function file_name_from_path(path)
    local normalized = normalize_target_path(path)
    return string.match(normalized, "([^/]+)$") or normalized
end

local function file_stem_from_path(path)
    return string.gsub(file_name_from_path(path), "%.json$", "")
end

local function is_npc_target_id(value)
    return type(value) == "string" and string.match(value, "^NPC%d+_%d+_%d+$") ~= nil
end

local function npc_id_from_target_path(path)
    local stem = file_stem_from_path(path)
    if is_npc_target_id(stem) then
        return stem
    end
    return nil
end

local function body_id_from_bone_config_path(path)
    return string.match(file_name_from_path(path), "^(ch%d%d_%d%d%d_%d%d%d%d)%.json$")
end

local function body_id_from_index_entry(entry)
    if type(entry) == "string" then
        return string.match(entry, "(ch%d%d_%d%d%d_%d%d%d%d)")
    end
    if type(entry) == "table" then
        return body_id_from_index_entry(entry.body_id or entry.id or entry.name or entry.path or entry.file)
    end
    return nil
end

local function path_preference(path, expected)
    if string.lower(canonical_data_path(path)) == string.lower(expected) then
        return 2
    end
    return 1
end

local function load_json_file(path)
    if not json or type(json.load_file) ~= "function" then
        return nil, "json.load_file unavailable"
    end
    local ok, data = pcall(function()
        return json.load_file(path)
    end)
    if ok and type(data) == "table" then
        return data, path
    end
    local canonical = canonical_data_path(path)
    if canonical ~= normalize_target_path(path) then
        local ok_canonical, canonical_data = pcall(function()
            return json.load_file(canonical)
        end)
        if ok_canonical and type(canonical_data) == "table" then
            return canonical_data, canonical
        end
        return nil, tostring(canonical_data)
    end
    return nil, tostring(data)
end

local function append_target(result, target, source_path)
    if type(target) ~= "table" or target.enabled == false then
        return 0
    end
    if target.enabled == nil then
        target.enabled = true
    end
    local file_npc_id = npc_id_from_target_path(source_path)
    local configured_npc_id = target.npc_id and tostring(target.npc_id) or nil
    if configured_npc_id == "" then
        configured_npc_id = nil
    end
    local npc_id = configured_npc_id or file_npc_id
    if not is_npc_target_id(npc_id) then
        record_event("target_skipped_invalid_npc_id", tostring(source_path or ""))
        return 0
    end
    if file_npc_id and configured_npc_id and configured_npc_id ~= file_npc_id then
        record_event("target_skipped_npc_id_mismatch", tostring(source_path or "") .. "; npc_id=" .. configured_npc_id)
        return 0
    end
    target.npc_id = npc_id
    target.source_file = canonical_data_path(source_path)
    table.insert(result, target)
    return 1
end

local function append_targets_from_data(result, data, source_path)
    if type(data) ~= "table" then
        return 0
    end
    local before = #result
    if type(data.targets) == "table" then
        for _, target in ipairs(data.targets) do
            append_target(result, target, source_path)
        end
    elseif type(data[1]) == "table" then
        for _, target in ipairs(data) do
            append_target(result, target, source_path)
        end
    else
        append_target(result, data, source_path)
    end
    return #result - before
end

local function load_target_file(path, result)
    local canonical = string.lower(canonical_data_path(path))
    if loaded_target_paths[canonical] then
        return 0
    end
    loaded_target_paths[canonical] = true
    local data, loaded_path_or_error = load_json_file(path)
    if type(data) ~= "table" then
        record_event("target_load_failed", tostring(path) .. ": " .. trim_text(loaded_path_or_error, 300))
        return 0
    end
    local count = append_targets_from_data(result, data, loaded_path_or_error)
    table.insert(diagnostics.target_files, { path = loaded_path_or_error, targets = count })
    return count
end

local function load_main_config()
    local data, loaded_path_or_error = load_json_file(CONFIG_PATH)
    local next_config = type(data) == "table" and data or {}
    merge_defaults(next_config, default_config)
    -- 两条接管路径固定启用；忽略旧开关，避免升级后沿用 false 而无处重新开启。
    next_config.manual_targets_enabled = nil
    next_config.auto_discover_bonesystem_outfits = nil
    if type(data) == "table" then
        record_event("config_loaded", loaded_path_or_error)
    else
        record_event("config_default", trim_text(loaded_path_or_error, 300))
    end
    return next_config
end

-- 索引是本机扫描快照，不是 NPC 包的配置；写入失败不能伪装成扫描失败。
local function replace_index_snapshot(path, payload)
    if not json or type(json.dump_file) ~= "function" then
        return false, "json.dump_file unavailable"
    end
    local ok, result = pcall(json.dump_file, path, payload)
    if not ok or result == false then
        return false, ok and "index_write_failed" or trim_text(result, 300)
    end
    return true, "updated"
end

-- 扫描为空时才会读取旧索引。异常退出可能留下零字节文件，不把它交给 JSON 解析。
local function load_index_file(path)
    if fs and type(fs.read) == "function" and json and type(json.load_string) == "function" then
        local ok, bytes = pcall(fs.read, path)
        if ok and type(bytes) == "string" then
            if bytes:sub(1, 3) == "\239\187\191" then bytes = bytes:sub(4) end
            if not bytes:find("%S") then return nil, "index_empty" end
            local decoded, value = pcall(json.load_string, bytes)
            if decoded and type(value) == "table" then return value, path end
            return nil, "index_invalid"
        end
    end
    return load_json_file(path)
end

local function load_bone_system_index_snapshot()
    local result = {}
    local seen = {}
    if config.use_bone_system_index == false then
        return result, false, "disabled"
    end
    local path = config.bone_system_index_path or BONE_SYSTEM_INDEX_PATH
    local data, loaded_path_or_error = load_index_file(path)
    if type(data) ~= "table" then
        return result, false, trim_text(loaded_path_or_error, 300)
    end
    local raw = data.body_ids or data.files or data
    if type(raw) ~= "table" then
        return result, false, "index has no body_ids"
    end
    for _, entry in ipairs(raw) do
        local body_id = body_id_from_index_entry(entry)
        if body_id and not seen[body_id] then
            seen[body_id] = true
            table.insert(result, body_id)
        end
    end
    table.sort(result)
    return result, #result > 0, loaded_path_or_error
end

-- REFramework 的 fs.glob 使用正则路径，不是 shell 的通配符；两种分隔符均需兼容。
local function scan_bone_system_configs()
    local scan = {
        patterns = {},
        paths = {},
        body_ids = {},
        files_by_body_id = {},
        errors = {},
        invalid = 0,
        successful_patterns = 0
    }
    local seen_paths = {}
    local patterns = config.bone_system_scan_patterns or DEFAULT_BONE_SYSTEM_SCAN_PATTERNS
    if not fs or type(fs.glob) ~= "function" then
        table.insert(scan.errors, "fs.glob unavailable")
    else
        for _, pattern in ipairs(patterns) do
            local pattern_report = { pattern = tostring(pattern), count = 0 }
            local ok, globbed = pcall(function()
                return fs.glob(pattern)
            end)
            if ok and type(globbed) == "table" then
                scan.successful_patterns = scan.successful_patterns + 1
                pattern_report.count = #globbed
                for _, path in ipairs(globbed) do
                    local normalized = canonical_data_path(path)
                    local path_key = string.lower(normalized)
                    if normalized ~= "" and not seen_paths[path_key] then
                        seen_paths[path_key] = true
                        table.insert(scan.paths, normalized)
                        local body_id = body_id_from_bone_config_path(normalized)
                        if body_id then
                            local expected = "BoneSystem/" .. body_id .. ".json"
                            local current = scan.files_by_body_id[body_id]
                            if not current then
                                scan.files_by_body_id[body_id] = normalized
                            else
                                local current_score = path_preference(current, expected)
                                local new_score = path_preference(normalized, expected)
                                if new_score > current_score then
                                    scan.files_by_body_id[body_id] = normalized
                                    remember_collision("bone_system", body_id, normalized, current)
                                else
                                    remember_collision("bone_system", body_id, current, normalized)
                                end
                            end
                        else
                            scan.invalid = scan.invalid + 1
                        end
                    end
                end
            else
                pattern_report.error = trim_text(globbed, 240)
                table.insert(scan.errors, tostring(pattern) .. ": " .. pattern_report.error)
            end
            table.insert(scan.patterns, pattern_report)
        end
    end
    for body_id in pairs(scan.files_by_body_id) do
        table.insert(scan.body_ids, body_id)
    end
    table.sort(scan.body_ids)
    scan.live_success = scan.successful_patterns > 0 and #scan.body_ids > 0
    diagnostics.bone_system_scan = scan
    diagnostics.bone_scan_status = scan.live_success and "live_success" or "live_failed"
    diagnostic_status("BoneScan", "status=" .. diagnostics.bone_scan_status .. " valid=" .. tostring(#scan.body_ids) .. " invalid=" .. tostring(scan.invalid))
    return scan
end

-- 保持稳定版语义：有效非空扫描才更新；扫描为空或报错时回退旧索引。
local function rebuild_auto_dictionary()
    auto_by_body_id = {}
    local old_ids, old_loaded = load_bone_system_index_snapshot()
    local scan = scan_bone_system_configs()
    local source_ids = nil
    local source_files = {}
    if scan.live_success then
        source_ids = scan.body_ids
        source_files = scan.files_by_body_id
        local ok_write, write_status = replace_index_snapshot(
            config.bone_system_index_path or BONE_SYSTEM_INDEX_PATH,
            {
                version = 1,
                source = "generated_from_live_bone_system_scan",
                generated_on = os.date("%Y-%m-%d"),
                body_ids = scan.body_ids
            }
        )
        diagnostics.bone_index_status = ok_write and "updated" or "write_failed"
        diagnostic_status("BoneIndex", "status=" .. diagnostics.bone_index_status .. " old=" .. tostring(#old_ids) .. " new=" .. tostring(#scan.body_ids) .. (ok_write and "" or " reason=" .. tostring(write_status)))
        diagnostics.auto_dictionary_source = "live"
    elseif old_loaded then
        source_ids = old_ids
        for _, body_id in ipairs(old_ids) do
            source_files[body_id] = "BoneSystem/" .. body_id .. ".json"
        end
        diagnostics.bone_index_status = "preserved"
        diagnostics.auto_dictionary_source = "index"
        diagnostic_status("BoneIndex", "status=preserved count=" .. tostring(#old_ids))
    else
        source_ids = {}
        diagnostics.bone_index_status = "unavailable"
        diagnostics.auto_dictionary_source = "none"
        diagnostic_status("BoneIndex", "status=unavailable")
    end

    for _, body_id in ipairs(source_ids) do
        auto_by_body_id[body_id] = {
            enabled = true,
            body_id = body_id,
            bone_system_body_id = body_id,
            private_face_mode = config.default_private_face_mode == true,
            auto_target = true,
            source_file = source_files[body_id] or ("BoneSystem/" .. body_id .. ".json")
        }
    end
    local targets = {}
    for _, body_id in ipairs(source_ids) do
        local target = auto_by_body_id[body_id]
        if target then
            table.insert(targets, target)
        end
    end
    diagnostics.auto_targets = targets
    stats.auto_targets = #targets
    stats.bone_system_configs = #source_ids
    local dictionary_status = diagnostics.auto_dictionary_source == "live" and "ready"
        or (diagnostics.auto_dictionary_source == "index" and "degraded_ready" or "unavailable")
    diagnostic_status("AutoDict", "status=" .. dictionary_status .. " count=" .. tostring(#targets) .. " source=" .. diagnostics.auto_dictionary_source .. " generation=" .. tostring(dictionary_generation))
end

local function scan_target_paths()
    local scan = {
        patterns = {},
        paths = {},
        errors = {},
        successful_patterns = 0,
        raw_count = 0
    }
    local seen = {}
    if not fs or type(fs.glob) ~= "function" then
        table.insert(scan.errors, "fs.glob unavailable")
    else
        for _, pattern in ipairs(TARGETS_GLOB_PATTERNS) do
            local pattern_report = { pattern = tostring(pattern), count = 0 }
            local ok, globbed = pcall(function()
                return fs.glob(pattern)
            end)
            if ok and type(globbed) == "table" then
                scan.successful_patterns = scan.successful_patterns + 1
                pattern_report.count = #globbed
                scan.raw_count = scan.raw_count + #globbed
                for _, path in ipairs(globbed) do
                    local normalized = canonical_data_path(path)
                    local key = string.lower(normalized)
                    if normalized ~= "" and not seen[key] then
                        seen[key] = true
                        table.insert(scan.paths, normalized)
                    end
                end
            else
                pattern_report.error = trim_text(globbed, 240)
                table.insert(scan.errors, tostring(pattern) .. ": " .. pattern_report.error)
            end
            table.insert(scan.patterns, pattern_report)
        end
    end
    table.sort(scan.paths)
    scan.live_success = scan.successful_patterns > 0 and scan.raw_count > 0
    diagnostics.target_scan_status = scan.live_success and "live_success" or "live_failed"
    diagnostic_status("TargetScan", "status=" .. diagnostics.target_scan_status .. " raw=" .. tostring(scan.raw_count))
    return scan
end

local function load_target_index_paths()
    local paths = {}
    local data, loaded_path_or_error = load_index_file(TARGET_INDEX_PATH)
    if type(data) ~= "table" then
        return paths, false, trim_text(loaded_path_or_error, 300)
    end
    local raw = data.files or data
    if type(raw) ~= "table" then
        return paths, false, "index has no files"
    end
    local seen = {}
    for _, entry in ipairs(raw) do
        local value = type(entry) == "table" and (entry.path or entry.file or entry.name) or entry
        if type(value) == "string" and value ~= "" then
            local path = string.find(value, "[/\\]") and canonical_data_path(value) or (TARGETS_DIR .. "/" .. value)
            local key = string.lower(path)
            if not seen[key] then
                seen[key] = true
                table.insert(paths, path)
            end
        end
    end
    table.sort(paths)
    return paths, true, loaded_path_or_error
end

local function build_manual_dictionary_from_paths(paths)
    local candidates = {}
    loaded_target_paths = {}
    for _, path in ipairs(paths or {}) do
        local file_name = string.lower(file_name_from_path(path))
        if file_name ~= "example.json" and file_name ~= "_index.json" and file_name ~= "targetindex.json" then
            load_target_file(path, candidates)
        end
    end
    local selected = {}
    for _, target in ipairs(candidates) do
        local npc_id = target.npc_id
        local current = selected[npc_id]
        if not current then
            selected[npc_id] = target
        else
            local expected = TARGETS_DIR .. "/" .. npc_id .. ".json"
            local current_score = path_preference(current.source_file, expected)
            local new_score = path_preference(target.source_file, expected)
            if new_score > current_score then
                selected[npc_id] = target
                remember_collision("manual_target", npc_id, target.source_file, current.source_file)
            else
                remember_collision("manual_target", npc_id, current.source_file, target.source_file)
            end
        end
    end
    return selected
end

local function sorted_manual_targets(dictionary)
    local ids = {}
    for npc_id in pairs(dictionary or {}) do
        table.insert(ids, npc_id)
    end
    table.sort(ids)
    local targets = {}
    local files = {}
    for _, npc_id in ipairs(ids) do
        table.insert(targets, dictionary[npc_id])
        table.insert(files, npc_id .. ".json")
    end
    return targets, files
end

-- 保留旧专属包的优先规则，但不以这些规则限制自动接管的 NPC 类别。
local function rebuild_manual_dictionary()
    manual_by_npc_id = {}
    local scan = scan_target_paths()
    local paths = nil
    if scan.live_success then
        paths = scan.paths
        diagnostics.manual_dictionary_source = "live"
        local live_dictionary = build_manual_dictionary_from_paths(paths)
        local _, files = sorted_manual_targets(live_dictionary)
        local ok_write, write_status = replace_index_snapshot(
            TARGET_INDEX_PATH,
            {
                version = 1,
                source = "generated_from_live_target_scan",
                generated_on = os.date("%Y-%m-%d"),
                files = files
            }
        )
        diagnostics.target_index_status = ok_write and "updated" or "write_failed"
        diagnostic_status("TargetIndex", "status=" .. diagnostics.target_index_status .. " files=" .. tostring(#files) .. (ok_write and "" or " reason=" .. tostring(write_status)))
        manual_by_npc_id = live_dictionary
    else
        local index_paths, index_loaded = load_target_index_paths()
        if index_loaded then
            paths = index_paths
            diagnostics.target_index_status = "preserved"
            diagnostics.manual_dictionary_source = "index"
            diagnostic_status("TargetIndex", "status=preserved files=" .. tostring(#index_paths))
            manual_by_npc_id = build_manual_dictionary_from_paths(index_paths)
        else
            diagnostics.target_index_status = "unavailable"
            diagnostics.manual_dictionary_source = "none"
            diagnostic_status("TargetIndex", "status=unavailable")
        end
        diagnostics.manual_targets = sorted_manual_targets(manual_by_npc_id)
    end
    local manual_targets = sorted_manual_targets(manual_by_npc_id)
    diagnostics.manual_targets = manual_targets
    stats.manual_targets = #manual_targets
    local dictionary_status = diagnostics.manual_dictionary_source == "live" and "ready"
        or (diagnostics.manual_dictionary_source == "index" and "degraded_ready" or "unavailable")
    diagnostic_status("ManualDict", "status=" .. dictionary_status .. " count=" .. tostring(#manual_targets) .. " source=" .. diagnostics.manual_dictionary_source .. " generation=" .. tostring(dictionary_generation))
end

-- 一次重读对应一个字典代际，旧目标缓存会在原更新路径中自然失效。
local function load_config()
    config = load_main_config()
    dictionary_generation = dictionary_generation + 1
    stats.dictionary_generation = dictionary_generation
    diagnostics.target_files = {}
    diagnostics.manual_targets = {}
    diagnostics.auto_targets = {}
    diagnostics.collisions = {}
    diagnostics.bone_system_scan = {}
    rebuild_manual_dictionary()
    rebuild_auto_dictionary()

    local combined = {}
    for _, target in ipairs(diagnostics.manual_targets) do
        table.insert(combined, target)
    end
    for _, target in ipairs(diagnostics.auto_targets) do
        table.insert(combined, target)
    end
    config.targets = combined
    target_cache = nil
end

-- =============================================================================
-- 对象遍历与玩家隔离
-- =============================================================================
-- 有界子对象遍历；所有玩家含晚到的联机副本在自动匹配前排除。

local function collect_child_game_objects(root_obj, read)
    read = read or safe_call
    local result, complete = {}, true
    local limit = tonumber(config.max_recursive_children) or 128
    local function visit(game_obj, depth)
        if not game_obj or #result >= limit or depth > 5 then
            complete = false
            return
        end
        table.insert(result, game_obj)
        local ok, transform = read(game_obj, "get_Transform")
        if not ok or not transform then ok, transform = safe_call(game_obj, "get_transform") end
        if not ok or not transform then
            complete = false
            return
        end
        local ok_child, child = read(transform, "get_Child")
        if not ok_child then complete = false end
        while ok_child and child and #result < limit do
            local ok_obj, child_obj = read(child, "get_GameObject")
            if ok_obj and child_obj then
                visit(child_obj, depth + 1)
            else complete = false end
            ok_child, child = read(child, "get_Next")
            if not ok_child then complete = false end
        end
        if child then complete = false end
    end
    visit(root_obj, 0)
    return result, complete
end

local function build_npc_id_value_map(type_name)
    if npc_id_by_value[type_name] then
        return npc_id_by_value[type_name]
    end
    local values = {}
    local td = safe_sdk_type(type_name)
    if not td then
        return values
    end
    local ok_fields, fields = pcall(function()
        return td:get_fields()
    end)
    if not ok_fields or type(fields) ~= "table" then
        return values
    end
    for _, field in pairs(fields) do
        local ok_name, name = pcall(function()
            return field:get_name()
        end)
        local ok_value, value = pcall(function()
            return field:get_data(nil)
        end)
        name = ok_name and tostring(name or "") or ""
        local number = ok_value and (tonumber(value) or tonumber(tostring(value))) or nil
        if number and string.match(name, "^NPC%d%d%d_%d%d_%d%d%d$") then
            values[number] = name
        end
    end
    npc_id_by_value[type_name] = values
    return values
end

function API.install_identity(values)
    if type(values) ~= "table" then return false, "invalid_npc_identity" end
    local function decode(raw)
        if type(raw) ~= "table" then return nil end
        local result, count = {}, 0
        for key, name in pairs(raw) do
            local numeric = type(key) == "string" and tonumber(key)
            if not numeric or math.type(numeric) ~= "integer" or tostring(numeric) ~= key
                or type(name) ~= "string" or not name:match("^NPC%d%d%d_%d%d_%d%d%d$") then return nil end
            count = count + 1
            if count > 8192 then return nil end
            result[numeric] = name
        end
        if count > 0 then return result, count end
    end
    local fixed, fixed_count = decode(values.fixed)
    local runtime, runtime_count = decode(values.runtime)
    if not fixed or not runtime then return false, "invalid_npc_identity" end
    npc_id_by_value["app.NpcDef.ID_Fixed"] = fixed
    npc_id_by_value["app.NpcDef.ID"] = runtime
    npc_id_by_value.fixed_names = nil
    performance.npc_identity = { source = "main_native_reader", fixed = fixed_count, runtime = runtime_count }
    return true, "ready"
end

local function npc_id_from_serializable(value)
    if value == nil then return nil end
    if type(value) == "number" then return build_npc_id_value_map("app.NpcDef.ID")[value] end
    -- ID_Serializable._Value belongs to ID_Fixed. The same number in ID
    -- can name another NPC; never look it up in the runtime enum as fallback.
    local ok, fixed = safe_field(value, "_Value")
    if ok and type(fixed) == "number" then return build_npc_id_value_map("app.NpcDef.ID_Fixed")[fixed] end
    return type(value) == "string" and value:match("^NPC%d%d%d_%d%d_%d%d%d$") or nil
end
-- 保持原生身份的查找顺序。上一级已能确定时不再调用其余别名。
local read_npc_id = (function()
    local fields = { "_NpcID", "_NpcId", "_NPCID", "_NPCId" }
    local methods = { "get_NpcID", "get_NpcId", "get_NPCID", "get_NPCId" }
    local function identity(value)
        return string.match(tostring(value or ""), "NPC%d+_%d+_%d+")
    end
    return function(character, root_obj)
        local id = identity(character) or identity(root_obj) or identity(get_game_object_name(root_obj))
        if id then return id end
        for _, name in ipairs(fields) do
            local ok, value = safe_field(character, name)
            if ok and value ~= nil then
                id = identity(value)
                if id then return id end
            end
        end
        for _, name in ipairs(methods) do
            local ok, value = safe_call(character, name)
            if ok and value ~= nil then
                id = identity(value)
                if id then return id end
            end
        end
        return nil
    end
end)()

function API.event_resource_npc_id(resource)
    if not resource then return nil end
    local found, uri = safe_call(resource, "get_URI")
    if not found or type(uri) ~= "string" then return nil end
    local id
    for value in uri:upper():gmatch("NPC%d%d%d_%d%d_%d%d%d") do
        if id and id ~= value then return nil, true end
        id = value
    end
    return id
end

function API.event_npc_id(character, root_obj, visual, result_creator, require_canonical)
    local ok, id = safe_call(character, "get_NpcID")
    local resolved = ok and npc_id_from_serializable(id)
    if not resolved then
        ok, id = safe_field(character, "_NpcID")
        resolved = ok and npc_id_from_serializable(id)
    end
    if not resolved and result_creator then
        -- The original creator input precedes the mutable VisualSetting,
        -- matching the appearance projection's decision before any write.
        local found, data = safe_field(character, "_VisualData")
        if found and data ~= visual then
            local ambiguous
            resolved, ambiguous = API.event_resource_npc_id(data)
            if require_canonical and ambiguous then return nil end
        end
    end
    resolved = resolved or API.event_resource_npc_id(visual)
    if require_canonical then
        if not resolved then return nil end
        local names = npc_id_by_value.fixed_names
        if not names then
            local fixed = build_npc_id_value_map("app.NpcDef.ID_Fixed")
            if next(fixed) == nil then return nil end
            names = {}
            for _, name in pairs(fixed) do names[name] = true end
            npc_id_by_value.fixed_names = names
        end
        -- As in NpcNative, do not accept an unknown original ID and then
        -- fall through to a different actor named by mutable settings.
        return names[resolved] and resolved or nil
    end
    if resolved then return resolved end
    return read_npc_id(character, root_obj or get_game_object_quiet(character))
end

function API.context_npc_id(character)
    local ok, context = safe_call(character, "get_NpcContext")
    if not ok or not context then return nil end
    -- The normal projection and the bone gate must use the same resident ID.
    -- An object name can be an alias, including during an assembly transition.
    local found, fixed = safe_field(context, "NpcID_Fixed")
    if found and type(fixed) == "number" then return build_npc_id_value_map("app.NpcDef.ID_Fixed")[fixed] end
end

local function same_runtime_object(a, b)
    if not a or not b then
        return false
    end
    if a == b then
        return true
    end
    return scene_object_key(a) == scene_object_key(b)
end

local function matches_player_instance(character, root_obj, player, label)
    if not player then
        return false, nil
    end
    if same_runtime_object(character, player) then
        return true, "character=" .. label
    end
    local ok_character, player_character = safe_call(player, "get_Character")
    if not ok_character or not player_character then
        return false, nil
    end
    if same_runtime_object(character, player_character) then
        return true, "character=" .. label .. ".get_Character"
    end
    local ok_object, player_root = safe_call(player_character, "get_Object")
    if not ok_object or not player_root then
        player_root = get_game_object(player_character)
    end
    if same_runtime_object(root_obj, player_root) then
        return true, "root=" .. label .. ".get_Character().get_Object"
    end
    return false, nil
end

-- 先排除玩家根对象，再按需核对原生玩家集合；不能假设联机玩家按固定顺序出现。
local function is_any_player_character(character, root_obj, check_player_manager)
    local root_name = get_game_object_name(root_obj)
    local lower_root_name = string.lower(tostring(root_name or ""))
    if lower_root_name == "masterplayer" then
        return true, "root_name=MasterPlayer"
    end
    if string.match(lower_root_name, "^player_replica_") then
        return true, "root_name=" .. tostring(root_name)
    end
    if check_player_manager == false or not sdk or type(sdk.get_managed_singleton) ~= "function" then
        return false, nil
    end
    local ok_manager, manager = pcall(sdk.get_managed_singleton, "app.PlayerManager")
    if not ok_manager or not manager then
        return false, nil
    end

    local ok_master, master = safe_call(manager, "getMasterPlayer")
    if ok_master and master then
        local matched, reason = matches_player_instance(character, root_obj, master, "PlayerManager.getMasterPlayer")
        if matched then
            return true, reason
        end
    end

    local ok_count, raw_count = safe_call(manager, "get_InstancedPlayerNum")
    local count = ok_count and tonumber(raw_count) or 0
    if count then
        count = math.max(0, math.min(math.floor(count), 16))
        for index = 0, count - 1 do
            local ok_player, player = safe_call(manager, "getInstancedPlayer", index)
            if ok_player and player then
                local label = "PlayerManager.getInstancedPlayer(" .. tostring(index) .. ")"
                local matched, reason = matches_player_instance(character, root_obj, player, label)
                if matched then
                    return true, reason
                end
            end
        end
    end
    return false, nil
end

local function reject_normal_player_character(character, root_obj, entry, reason)
    local key = tostring(character or "")
    if key ~= "" and not normal_player_rejections[key] then
        normal_player_rejections[key] = true
        performance.player_character_rejections = performance.player_character_rejections + 1
        record_event(
            "player_character_rejected",
            tostring(reason or "player identity")
                .. "; root=" .. tostring(get_game_object_name(root_obj))
                .. "; character=" .. key
        )
    end
    if entry then
        entry.player_character_rejected = true
        entry.match_status = "player_character_rejected"
    end
end

-- =============================================================================
-- 目标解析与未命中缓存
-- =============================================================================
-- 保留显式目标优先级；自动候选按身体编号查字典，不逐套装匹配。

-- 男女猎人装备使用同一字典；原生脸、NPC本体和其他模型前缀不参与自动匹配。
local function body_id_from_object_name(name)
    return string.match(tostring(name or ""), "(ch0[23]_%d%d%d_%d%d%d%d)")
end

local function resolve_named_part_object(part)
    if not part then
        return nil, ""
    end
    local direct_name = get_game_object_name(part)
    if direct_name ~= "" then
        return part, direct_name
    end
    local game_obj = get_game_object(part)
    if not game_obj then
        return part, ""
    end
    return game_obj, get_game_object_name(game_obj)
end

local function read_chest_state(character)
    performance.chest_reads = performance.chest_reads + 1
    local state = {
        chest_object = nil,
        chest_name = "",
        chest_body_id = nil,
        source = "direct_chest",
        cache_route = "direct"
    }
    local ok_part, part = safe_call(character, "getParts", 1)
    if not ok_part or not part then
        return state
    end
    state.chest_object, state.chest_name = resolve_named_part_object(part)
    state.chest_body_id = body_id_from_object_name(state.chest_name)
    return state
end

local function clear_fallback_cache(entry)
    entry.fallback_object = nil
    entry.fallback_name = ""
    entry.fallback_body_id = nil
    entry.fallback_source = nil
end

local function read_cached_fallback(entry, expected_body_id)
    if entry.dictionary_generation ~= dictionary_generation
        or not entry.fallback_object
        or not is_valid_managed_object(entry.fallback_object) then
        return nil
    end
    local current_name = get_game_object_name(entry.fallback_object)
    if current_name == "" or current_name ~= entry.fallback_name then
        clear_fallback_cache(entry)
        return nil
    end
    local body_id = body_id_from_object_name(current_name) or entry.fallback_body_id
    if expected_body_id then
        if body_id ~= expected_body_id then
            return nil
        end
    elseif not auto_by_body_id[body_id] then
        return nil
    end
    performance.fallback_cache_hits = performance.fallback_cache_hits + 1
    return {
        chest_object = entry.fallback_object,
        chest_name = current_name,
        chest_body_id = body_id,
        source = "fallback_cache",
        cache_route = "fallback"
    }
end

local function collect_scan_roots(root_obj, extra_roots)
    local roots = {}
    local seen = {}
    local function add(obj)
        if not obj then
            return
        end
        local key = tostring(obj)
        if seen[key] then
            return
        end
        seen[key] = true
        table.insert(roots, obj)
    end
    add(root_obj)
    for _, obj in ipairs(extra_roots or {}) do
        add(obj)
    end
    return roots
end

-- 仅普通登记的单根 GameObject/Transform 树使用已核对的取值方法。
-- 不缓存子对象或结果，仍在每次原有复查时从当前根完整遍历。
do
    local methods
    local function invoke(method, obj) return method:call(obj) end
    function API.registration_read(obj, name)
        if not methods then
            local bind = API.registration_method
            methods = {
                get_Transform = bind("via.GameObject", "get_Transform", "via.Transform"),
                get_Name = bind("via.GameObject", "get_Name", "System.String"),
                get_Child = bind("via.Transform", "get_Child", "via.Transform"),
                get_Next = bind("via.Transform", "get_Next", "via.Transform"),
                get_GameObject = bind("via.Transform", "get_GameObject", "via.GameObject")
            }
        end
        local method = methods[name]
        if method then
            local ok, value = pcall(invoke, method, obj)
            if ok then return true, value end
            methods[name] = false
        end
        return safe_call(obj, name)
    end
end

-- 直接 Chest 不可用时才遍历有限子树，已找到的载体按对象身份复用。
local function scan_fallback_outfit(root_obj, expected_body_id, entry, extra_roots)
    performance.fallback_scans = performance.fallback_scans + 1
    local scanned = {}
    local read = entry.registration_key and not extra_roots and API.registration_read or nil
    local roots = extra_roots and collect_scan_roots(root_obj, extra_roots) or {root_obj}
    for _, scan_root in ipairs(roots) do
        for _, obj in ipairs(collect_child_game_objects(scan_root, read)) do
            local key = tostring(obj)
            if not scanned[key] then
                scanned[key] = true
                local name = get_game_object_name(obj, read)
                if not name:find("ch0", 1, true) then goto next_child end
                for body_id in string.gmatch(name, "(ch0[23]_%d%d%d_%d%d%d%d)") do
                    local matched = expected_body_id and body_id == expected_body_id
                        or (not expected_body_id and auto_by_body_id[body_id] ~= nil)
                    if matched then
                        entry.fallback_object = obj
                        entry.fallback_name = name
                        entry.fallback_body_id = body_id
                        entry.fallback_source = expected_body_id and "manual" or "auto"
                        return {
                            chest_object = obj,
                            chest_name = name,
                            chest_body_id = body_id,
                            source = scan_root == root_obj and "fallback_child" or "event_model_target",
                            cache_route = "fallback"
                        }
                    end
                end
            end
            ::next_child::
        end
    end
    clear_fallback_cache(entry)
    return nil
end

local function update_resolution_cache(entry, npc_id, outfit_state)
    outfit_state = outfit_state or {
        chest_object = nil,
        chest_name = "",
        chest_body_id = nil,
        source = "none",
        cache_route = "none"
    }
    local cache_changed = entry.dictionary_generation ~= dictionary_generation
        or entry.npc_id ~= npc_id
        or entry.chest_object ~= outfit_state.chest_object
        or entry.chest_name ~= outfit_state.chest_name
        or entry.chest_body_id ~= outfit_state.chest_body_id
        or entry.outfit_source ~= outfit_state.cache_route
    if cache_changed then
        entry.applied = false
        entry.target = nil
        entry.body_id = nil
        entry.bone_body_id = nil
        entry.resolved_target = nil
        entry.pending_target = nil
        entry.pending_body_id = nil
        entry.pending_bone_body_id = nil
        entry.pending_match_source = nil
        entry.pending_dictionary_generation = nil
        entry.pending_key = nil
        entry.outfit_wait = nil
        entry.readiness_signature = nil
        entry.readiness_stable_frames = 0
        entry.readiness_burst_checks = 0
        entry.readiness_holder_address = nil
        entry.next_readiness_probe = nil
        entry.readiness_status = "resolution cache changed"
        entry.session_unmatched_key = nil
        entry.session_unmatched_generation = nil
        entry.unmatched_attempts = 0
    end
    entry.npc_id = npc_id
    entry.chest_object = outfit_state.chest_object
    entry.chest_name = outfit_state.chest_name
    entry.chest_body_id = outfit_state.chest_body_id
    entry.outfit_source = outfit_state.cache_route
    entry.dictionary_generation = dictionary_generation
    return cache_changed
end

local function remember_unmatched(npc_id, chest_state, status)
    local entry = {
        time = os.clock(),
        npc_id = tostring(npc_id or ""),
        chest_name = trim_text(chest_state and chest_state.chest_name or "", 180),
        chest_body_id = tostring(chest_state and chest_state.chest_body_id or ""),
        source = tostring(chest_state and chest_state.source or ""),
        status = tostring(status or "unmatched")
    }
    local last = diagnostics.recent_unmatched[#diagnostics.recent_unmatched]
    if last and last.npc_id == entry.npc_id and last.chest_name == entry.chest_name and last.status == entry.status then
        last.time = entry.time
        return
    end
    table.insert(diagnostics.recent_unmatched, entry)
    while #diagnostics.recent_unmatched > 16 do
        table.remove(diagnostics.recent_unmatched, 1)
    end
end

local function npc_is_auto_blocked(npc_id)
    if not npc_id or type(config.auto_target_npc_blocklist) ~= "table" then
        return false
    end
    for _, blocked in ipairs(config.auto_target_npc_blocklist) do
        if tostring(blocked) == npc_id then
            return true
        end
    end
    return false
end

-- 空 Chest 的未命中键包含根对象，避免艺术馆中的空模型污染正常场景的同名 NPC。
local function make_session_unmatched_key(npc_id, chest_state, root_obj, entry)
    local identity = tostring(npc_id or "")
    local body = tostring(chest_state.chest_body_id or "")
    local name = tostring(chest_state.chest_name or "")
    if body == "" and name == "" then
        -- 同一根物体可能被 REF 重新包装。空槽的未命中只属于本次登记。
        local root = scene_object_key(root_obj)
        if not root or root == "" then return nil end
        local last = entry.empty_chest
        if not last or last.root ~= root or last.id ~= identity or last.generation ~= dictionary_generation then
            entry.empty_chest = { root = root, id = identity, generation = dictionary_generation }
            entry.unmatched_attempts = 0
        end
        return entry.empty_chest
    end
    entry.empty_chest = nil
    if identity == "" then identity = scene_object_key(root_obj) end
    if not identity or identity == "" then return nil end
    return table.concat({ tostring(dictionary_generation), identity, body, name }, "|")
end

function API.unmatched_cached(entry, key)
    if type(key) == "table" then return key == entry.empty_chest and key == entry.session_unmatched_key end
    return session_unmatched_cache[key]
end

do
    local function read_owned_profile(character, root, retry_empty)
        -- 确认当前根没有登记时，空胸甲的例行复查可以省去整条外观控制器查询。
        -- 已登记、接口不支持或状态未知时，仍按当前可视表和现役部件逐项核对。
        if retry_empty and API.owned_wyverian_lookup(0x42534638, 4, root:get_address(), 0, 0, 0, 0)==1 then
            return
        end
        local context = character:call("get_NpcContext")
        if not API.owned_wyverian_metadata then
            local values = assert(sdk.find_type_definition("app.NpcDef.SPECIES"))
            API.owned_wyverian_metadata = {
                species = assert(values:get_field("RYUJIN")):get_data(nil),
                core = assert(sdk.typeof("app.NpcCharacterCore")),
            }
        end
        local metadata = API.owned_wyverian_metadata
        if not context or context:get_field("Species") ~= metadata.species then return end
        local core = root:call("getComponent(System.Type)", metadata.core)
        local access = core and core:call("get_Access")
        local link = access and access:get_field("<Controller>k__BackingField")
        if not link or not link:get_field("<ControllerEntityHolders>k__BackingField") then return end
        local entity = access:call("get_NpcEntity")
        local controller = entity and entity:get_field("_EntityCore") and entity:call("get_VisualController")
        if not controller or controller:get_field("_IsDestroy") ~= false
            or not same_runtime_object(controller:get_field("_Owner"), root) then return end
        local visual = controller:get_field("_VisualSetting")
        if not visual then return end
        local code = API.owned_wyverian_lookup(0x42534638, 3, root:get_address(), visual:get_address(), 0, 0, 0)
        if code == 0 then return end
        local hunter = controller:get_field("_HunterEquipCreator")
        local creators = hunter and hunter:get_field("_ArmorCreator")
        local chest_creator = creators and creators:get_element(1)
        local object = chest_creator and chest_creator:get_field("_Object")
        if not object or not same_runtime_object(chest_creator:get_field("_VisualSetting"), visual)
            or chest_creator:call("get_IsReady()") ~= true or object:call("get_Valid") ~= true then return end
        local armor = visual:get_field("_HunterEquipData")
        armor = armor and armor:get_field("_ArmorData")
        local slots = armor and armor:get_field("_ArmorParts")
        local part = slots and slots:get_element(1)
        local gender = visual:get_field("_Gender")
        local set = part and part:get_field("_ArmorID")
        local sub = part and part:get_field("_ArmorSubID")
        if not set or not sub or (gender ~= 0 and gender ~= 1)
            or code ~= (gender + 2) * 10000000 + set * 10000 + sub * 10 + 2 then return end
        return string.format("ch0%d_%03d_%03d2", gender + 2, set, sub), object, object:call("get_Name")
    end

    function API.owned_wyverian(character, root, entry)
        if not entry then return nil end
        if API.owned_wyverian_lookup == nil then
            API.owned_wyverian_lookup = API.native("wmp_owned_wyverian") or false
        end
        if not API.owned_wyverian_lookup then return nil end
        local retry_empty = entry.empty_chest and entry.empty_chest == entry.session_unmatched_key
        local ok, body_id, chest, chest_name = pcall(read_owned_profile, character, root, retry_empty)
        if not ok or not body_id then return nil end
        local target = entry.owned_wyverian_target
        if not target or target.body_id ~= body_id then
            target = { body_id = body_id, bone_system_body_id = body_id, wyverian_fallback = {
                FbxPath = body_id:sub(3, 4) == "03" and "WMP_StockHumanFemale" or "WMP_StockHumanMale",
                Enable = true, FixBone = true, HideFace = false, HideHair = false, BindFace = false,
                HideSlinger = false, DispOffOutDoorCookingHelmChange = false,
            } }
            entry.owned_wyverian_target = target
        end
        return target, { chest_object = chest, chest_name = chest_name, chest_body_id = body_id,
            source = "wmp_owned_armor_creator", cache_route = "direct" }
    end
end

-- 玩家隔离 -> 专属规则 -> 自动字典；未命中缓存和艺术馆隔离选项在同一处执行。
local function resolve_target(character, root_obj, entry, options)
    options = options or {}
    local npc_id = options.npc_id or entry.wmp_context_npc_id or read_npc_id(character, root_obj)
    local is_player, player_reason = is_any_player_character(character, root_obj, npc_id == nil)
    if is_player then
        reject_normal_player_character(character, root_obj, entry, player_reason)
        return nil, "player_character_rejected"
    end
    performance.match_attempts = performance.match_attempts + 1
    local manual_target = npc_id and manual_by_npc_id[npc_id] or nil
    local hot_chest, hot_gender, awaiting_chest
    if not options.chest_state then
        hot_chest, hot_gender, awaiting_chest = API.read_reload_chest(character, root_obj, npc_id)
        if awaiting_chest then return nil, "waiting_for_current_armor_creator" end
    end
    local chest_state = options.chest_state or hot_chest or read_chest_state(character)
    local extra_roots = options.extra_roots
    local ubs_profile
    if API.outfit_profile then
        local data, part, name = API.outfit_profile(root_obj, chest_state.chest_object)
        if hot_chest then
            if same_runtime_object(part, hot_chest.chest_object) then ubs_profile = data end
        else
            local body = data and body_id_from_object_name(name)
            if body then
                ubs_profile = data
                if not same_runtime_object(part, chest_state.chest_object) then
                    chest_state = {chest_object = part, chest_name = name, chest_body_id = body,
                        source = "ubs_selected_equipment", cache_route = "direct"}
                end
            end
        end
    end

    if manual_target then
        local expected_body_id = manual_target.body_id and tostring(manual_target.body_id) or nil
        local matched_state = nil
        if manual_target.require_body_id == false then
            matched_state = chest_state
        elseif expected_body_id and chest_state.chest_body_id == expected_body_id then
            clear_fallback_cache(entry)
            matched_state = chest_state
        else
            matched_state = read_cached_fallback(entry, expected_body_id)
                or scan_fallback_outfit(root_obj, expected_body_id, entry, extra_roots)
            if matched_state then
                performance.manual_fallback_hits = performance.manual_fallback_hits + 1
            end
        end
        if matched_state then
            local cache_changed = update_resolution_cache(entry, npc_id, matched_state)
            performance.manual_hits = performance.manual_hits + 1
            entry.resolved_target = manual_target
            if matched_state ~= chest_state and API.outfit_profile then
                ubs_profile = API.outfit_profile(root_obj, matched_state.chest_object)
            end
            bs_log("[Match] source=manual npc_id=" .. tostring(npc_id)
                .. " body_id=" .. tostring(matched_state.chest_body_id or expected_body_id or "")
                .. " route=" .. tostring(matched_state.source))
            return {
                target = manual_target,
                body_id = matched_state.chest_body_id or expected_body_id,
                match_source = "manual_by_npc_id",
                ubs_profile = ubs_profile,
                npc_id = npc_id,
                chest_state = matched_state,
                cache_changed = cache_changed
            }
        end
        update_resolution_cache(entry, npc_id, chest_state)
        performance.manual_pending = performance.manual_pending + 1
        remember_unmatched(npc_id, chest_state, "manual_pending")
        bs_log("[Match] source=manual_pending npc_id=" .. tostring(npc_id)
            .. " expected=" .. tostring(expected_body_id or "")
            .. " actual=" .. tostring(chest_state.chest_body_id or ""))
        return nil, "manual_pending"
    end

    local owned, owned_chest
    if not options.disable_session_cache and not npc_is_auto_blocked(npc_id)
        and (not ubs_profile or ubs_profile.Enable ~= false and not ubs_profile.FbxPath)
        and not API.has_active_auto_bone_profile(auto_by_body_id[chest_state.chest_body_id]) then
        owned, owned_chest = API.owned_wyverian(character, root_obj, entry)
        if owned and hot_chest then
            if owned_chest.chest_body_id == hot_chest.chest_body_id
                and same_runtime_object(owned_chest.chest_object, hot_chest.chest_object) then
                owned_chest = hot_chest
            else
                owned, owned_chest = nil, nil
            end
        end
    end
    if owned then
        clear_fallback_cache(entry)
        local changed = update_resolution_cache(entry, npc_id, owned_chest)
        entry.resolved_target = owned
        return { target = owned, body_id = owned.body_id, match_source = "wmp_owned_wyverian",
            npc_id = npc_id, chest_state = owned_chest, cache_changed = changed,
            ubs_profile = ubs_profile }
    end

    -- UBS 专用配置由作者按实际装备选出，同一实例可以没有 CBS 字典项。
    if ubs_profile and chest_state.chest_body_id and not npc_is_auto_blocked(npc_id) then
        local body_id = chest_state.chest_body_id
        local target
        if hot_chest and not ubs_profile.FbxPath and ubs_profile.Enable ~= false then
            -- UBS 允许只配置显隐。需要恢复普通骨架时仍采用已验证的装备槽。
            target = API.ordinary_reload_target(entry, body_id, hot_gender, true)
        else
            target = auto_by_body_id[body_id] or entry.ubs_outfit_target
            if not target or target.body_id ~= body_id then
                target = {body_id = body_id, bone_system_body_id = body_id}
                entry.ubs_outfit_target = target
            end
        end
        clear_fallback_cache(entry)
        local changed = update_resolution_cache(entry, npc_id, chest_state)
        entry.resolved_target = target
        return {target = target, body_id = body_id, match_source = "ubs_selected_outfit",
            ubs_profile = ubs_profile, npc_id = npc_id, chest_state = chest_state, cache_changed = changed}
    end

    -- 热换装的胸甲由当前装配器验证，可直接匹配作者配置或原装骨架。
    if hot_chest and not npc_is_auto_blocked(npc_id) then
        local target, source = API.ordinary_reload_target(entry, hot_chest.chest_body_id, hot_gender)
        clear_fallback_cache(entry)
        local changed = update_resolution_cache(entry, npc_id, hot_chest)
        entry.resolved_target = target
        if source == "auto_by_body_id" then performance.auto_hits = performance.auto_hits + 1 end
        return {target = target, body_id = target.body_id, npc_id = npc_id,
            chest_state = hot_chest, cache_changed = changed, match_source = source}
    end

    -- 胸甲、作者配置、热切换和 WMP 接管已在上方复核。这里只复用子树搜索结果。
    local existing_session_key = not options.disable_session_cache
        and make_session_unmatched_key(npc_id, chest_state, root_obj, entry)
    if existing_session_key and API.unmatched_cached(entry, existing_session_key) then
        update_resolution_cache(entry, npc_id, chest_state)
        entry.session_unmatched_key = existing_session_key
        entry.session_unmatched_generation = dictionary_generation
        performance.session_unmatched_cache_hits = performance.session_unmatched_cache_hits + 1
        remember_unmatched(npc_id, chest_state, "unmatched_session_cache")
        return nil, "unmatched_session_cache"
    end

    local matched_state = chest_state
    local auto_target = nil
    if not npc_is_auto_blocked(npc_id) then
        if chest_state.chest_body_id then
            auto_target = auto_by_body_id[chest_state.chest_body_id]
        end
        if auto_target then
            clear_fallback_cache(entry)
        else
            matched_state = read_cached_fallback(entry, nil)
                or scan_fallback_outfit(root_obj, nil, entry, extra_roots)
            if matched_state then
                auto_target = auto_by_body_id[matched_state.chest_body_id]
                if auto_target then
                    performance.auto_fallback_hits = performance.auto_fallback_hits + 1
                end
            end
        end
    end

    local effective_state = matched_state or chest_state
    local cache_changed = update_resolution_cache(entry, npc_id, effective_state)
    if auto_target then
        performance.auto_hits = performance.auto_hits + 1
        entry.resolved_target = auto_target
        bs_log("[Match] source=auto body_id=" .. tostring(matched_state.chest_body_id)
            .. " route=" .. tostring(matched_state.source))
        return {
            target = auto_target,
            body_id = matched_state.chest_body_id,
            match_source = "auto_by_body_id",
            npc_id = npc_id,
            chest_state = matched_state,
            cache_changed = cache_changed
        }
    end

    performance.unmatched = performance.unmatched + 1
    entry.unmatched_attempts = (entry.unmatched_attempts or 0) + 1
    if options.disable_session_cache == true then
        remember_unmatched(npc_id, effective_state, "event_model_unmatched")
        return nil, "event_model_unmatched"
    end
    local session_key = existing_session_key
    if session_key and (session_key ~= entry.empty_chest or entry.unmatched_attempts >= 3) then
        if session_key ~= entry.empty_chest then session_unmatched_cache[session_key] = true end
        entry.session_unmatched_key = session_key
        entry.session_unmatched_generation = dictionary_generation
        performance.session_unmatched_cached = performance.session_unmatched_cached + 1
        remember_unmatched(npc_id, effective_state, "unmatched_session_cached")
        return nil, "unmatched_session_cached"
    end
    performance.unmatched_load_retries = performance.unmatched_load_retries + 1
    remember_unmatched(npc_id, effective_state, "unmatched_loading_retry")
    return nil, "unmatched_loading_retry"
end

-- =============================================================================
-- 骨骼候选与就绪验证
-- =============================================================================
-- 只对未就绪候选重试；构建完成后在同帧应用，并在写入前重新核对身份。

local managed = assert(loadfile("reframework/autorun/WildsMakeoverProject/ManagedAccess.lua", "t", _ENV))()
-- 只在已确定是托管实例的读取点复用 REF 类方法。值类型、尾部空参数等仍走 safe_call。
function managed.read(object, method, ...)
    if not object then return nil end
    local ok, value = pcall(managed.call, object, method, ...)
    if ok then return value end
    stats.last_error = tostring(value)
    return nil
end
local get_component = (function()
    local function fallback(obj, rt) return obj:getComponent(rt) end
    return function(game_obj, type_name)
        local rt = get_runtime_type(type_name)
        if not rt or not game_obj then return nil end
        local ok, component = pcall(managed.call, game_obj, "getComponent(System.Type)", rt)
        if ok and component then return component end
        if not ok then stats.last_error = tostring(component) end
        ok, component = pcall(fallback, game_obj, rt)
        if ok then return component end
        return nil
    end
end)()

local function inspect_candidate(game_obj, label, current_state)
    local motion, custom
    if current_state then
        motion, custom = current_state.motion, current_state.custom_skeleton
    else
        motion = get_component(game_obj, "via.motion.Motion")
        custom = get_component(game_obj, "via.motion.CustomSkeleton")
    end
    local ready = motion ~= nil and custom ~= nil
    if ready then
        stats.candidates_ready = stats.candidates_ready + 1
    end
    return {
        label = label,
        object = tostring(game_obj),
        name = current_state and current_state.candidate_name or get_game_object_name(game_obj),
        has_motion = motion ~= nil,
        has_custom_skeleton = custom ~= nil,
        ready_for_stage = ready
    }, motion, custom
end

-- Root success avoids child discovery; each application owns a fresh candidate list.
local function build_candidates(root_obj, body_id, extra_roots, defer_children)
    local result = {}
    local state = { expanded = false }
    local seen = {}
    local function add(game_obj, label)
        if not game_obj then
            return
        end
        local key = tostring(game_obj)
        if seen[key] then
            return
        end
        seen[key] = true
        table.insert(result, { obj = game_obj, label = label, name = get_game_object_name(game_obj) })
    end
    add(root_obj, "root")
    local function expand()
        if state.expanded then return end
        state.expanded = true
        local scan_roots = collect_scan_roots(root_obj, extra_roots)
        for _, scan_root in ipairs(scan_roots) do
            if scan_root ~= root_obj then
                add(scan_root, "event_model_target")
            end
        end
        local children = {}
        local child_seen = {}
        for _, scan_root in ipairs(scan_roots) do
            for _, obj in ipairs(collect_child_game_objects(scan_root)) do
                local key = tostring(obj)
                if not child_seen[key] then
                    child_seen[key] = true
                    table.insert(children, obj)
                end
            end
        end
        -- Keep the original mixed hint order; do not rank all body matches first.
        for _, obj in ipairs(children) do
            local name = get_game_object_name(obj)
            if body_id and lower_contains(name, body_id) then
                add(obj, "body_match")
            elseif string.find(name, "^ch0[23]_") then
                add(obj, "armor_child")
            end
        end
        for _, obj in ipairs(children) do
            add(obj, "child")
        end
    end
    if not defer_children then expand() end
    local function next_candidate(_, index)
        index = index + 1
        if not result[index] then expand() end
        if result[index] then return index, result[index] end
    end
    return result, next_candidate, state
end

local function load_bone_config(body_id)
    if not body_id or body_id == "" then
        return nil, "empty body id"
    end
    if bone_config_cache[body_id] then
        return bone_config_cache[body_id], "cache"
    end
    local path = "BoneSystem/" .. tostring(body_id) .. ".json"
    local ok, data = pcall(function()
        return json.load_file(path)
    end)
    if ok and type(data) == "table" then
        bone_config_cache[body_id] = data
        return data, path
    end
    return nil, "failed to load " .. path .. ": " .. tostring(data)
end

-- 普通、艺术馆和结算共用同一份已选配置。未观测到 UBS 配置时沿用旧后端。
function API.resolve_bone_data(resolution, bone_body_id)
    local target, selected = resolution.target, resolution.ubs_profile
    if selected then
        local fallback = target.wyverian_fallback or target.stock_fallback
        if fallback and not selected.FbxPath and selected.Enable ~= false then
            local data = copy_table(selected)
            data.FbxPath = fallback.FbxPath
            return data, "ubs_selected_native_skeleton"
        end
        return selected, "ubs_selected_outfit"
    end
    if target.wyverian_fallback or target.stock_fallback then
        return target.wyverian_fallback or target.stock_fallback, "wmp_stock_human"
    end
    return load_bone_config(bone_body_id)
end

function API.has_active_auto_bone_profile(target)
    if not target then return false end
    if target.active_profile == nil then
        -- The dictionary can include disabled files or a preserved index.
        -- Memoize per dictionary entry; the owner check still admits the fallback.
        local data = load_bone_config(target.bone_system_body_id)
        target.active_profile = data ~= nil and data.Enable ~= false
    end
    return target.active_profile
end

local function parse_pointer_text(obj)
    local text = tostring(obj or "")
    local hex = string.match(text, "0x([0-9a-fA-F]+)") or string.match(text, ":%s*([0-9a-fA-F]+)") or string.match(text, "([0-9a-fA-F]+)$")
    if hex then
        local value = tonumber(hex, 16)
        if value then
            return "0x" .. hex, value
        end
    end
    return "", nil
end

local function get_address_text(obj)
    local ok, addr = call_any(obj, "get_address")
    if ok and addr then
        return tostring(addr), addr
    end
    return parse_pointer_text(obj)
end

local function resource_path_from_bone_data(bone_data)
    if API.resource_path then return API.resource_path(bone_data) end
    if type(bone_data) ~= "table" then
        return nil
    end
    local fbx_path = bone_data.FbxPath
    if type(fbx_path) ~= "string" or fbx_path == "" then
        return nil
    end
    -- 与 BoneSystem 的资源创建规则一致，名称中的后缀也属于原始文件名。
    return string.format("BoneSystem/%s.fbxskel", fbx_path)
end

local function clear_entry_readiness(entry, status, clear_pending)
    if not entry then
        return
    end
    if entry.readiness_signature or (entry.readiness_stable_frames or 0) > 0 then
        performance.readiness_resets = performance.readiness_resets + 1
    end
    entry.readiness_signature = nil
    entry.readiness_stable_frames = 0
    entry.readiness_burst_checks = 0
    entry.readiness_holder_address = nil
    entry.readiness_status = tostring(status or "reset")
    if clear_pending then
        entry.next_readiness_probe = nil
        entry.pending_key = nil
        entry.outfit_wait = nil
        entry.pending_target = nil
        entry.pending_body_id = nil
        entry.pending_bone_body_id = nil
        entry.pending_match_source = nil
        entry.pending_dictionary_generation = nil
    end
end

local function begin_entry_readiness(entry, resolution)
    if not entry or not resolution or not resolution.target then
        return false
    end
    local target = resolution.target
    local body_id = resolution.body_id or target.body_id
    local bone_body_id = target.bone_system_body_id or body_id or target.body_id
    local bone_data, bone_source = API.resolve_bone_data(resolution, bone_body_id)
    if type(bone_data) ~= "table" then
        clear_entry_readiness(entry, "bone config unavailable: " .. tostring(bone_source), true)
        return false
    end
    local pending_key = table.concat({
        tostring(target.npc_id or target.display_name or "target"),
        tostring(body_id or ""),
        tostring(bone_body_id or ""),
        tostring(dictionary_generation),
        tostring(scene_generation)
    }, "|")
    if entry.pending_key ~= pending_key then
        clear_entry_readiness(entry, "new pending target", false)
    end
    entry.pending_key = pending_key
    entry.pending_target = target
    entry.pending_body_id = body_id
    entry.pending_bone_body_id = bone_body_id
    entry.pending_match_source = resolution.match_source
    entry.pending_dictionary_generation = dictionary_generation
    entry.next_readiness_probe = nil
    entry.readiness_status = "waiting for constructed skeleton"
    return true
end

-- 构造完成标志、资源路径与对象身份共同组成证据，不把非 nil 包装对象当作已就绪。
local function probe_candidate_bone_state(game_obj, label)
    if not game_obj then
        return nil, "nil candidate"
    end
    local motion = get_component(game_obj, "via.motion.Motion")
    local custom_skeleton = get_component(game_obj, "via.motion.CustomSkeleton")
    if not motion or not custom_skeleton then
        return nil, "missing Motion or CustomSkeleton"
    end
    local joints_ok, joints_constructed = call_any(motion, "get_JointsConstructed")
    if not joints_ok or joints_constructed ~= true then
        return nil, "joints not constructed"
    end
    local holder_ok, holder = call_any(custom_skeleton, "get_SkeletonResourceHandle")
    if not holder_ok or not holder then
        return nil, "missing SkeletonResourceHandle"
    end
    local path_ok, resource_path
    if API.skeleton_path then path_ok, resource_path = pcall(API.skeleton_path, custom_skeleton)
    else path_ok, resource_path = call_any(holder, "get_ResourcePath") end
    resource_path = path_ok and tostring(resource_path or "") or ""
    if resource_path == "" then
        return nil, "unreadable SkeletonResourceHandle path"
    end
    local game_object_address = select(1, get_address_text(game_obj))
    local motion_address = select(1, get_address_text(motion))
    local custom_skeleton_address = select(1, get_address_text(custom_skeleton))
    local holder_address = select(1, get_address_text(holder))
    if game_object_address == "" or motion_address == "" or custom_skeleton_address == "" then
        return nil, "missing runtime address"
    end
    local candidate_name = get_game_object_name(game_obj)
    local signature = table.concat({
        tostring(scene_generation),
        tostring(game_object_address),
        tostring(motion_address),
        tostring(custom_skeleton_address),
        tostring(candidate_name),
        tostring(resource_path)
    }, "|")
    return {
        signature = signature,
        scene_generation = scene_generation,
        candidate = game_obj,
        candidate_label = tostring(label or "candidate"),
        candidate_name = candidate_name,
        motion = motion,
        custom_skeleton = custom_skeleton,
        holder = holder,
        resource_path = resource_path,
        joints_constructed = true,
        game_object_address = game_object_address,
        motion_address = motion_address,
        custom_skeleton_address = custom_skeleton_address,
        holder_address = holder_address
    }
end

local function find_current_ready_bone_state(entry)
    if not entry or not entry.character or not entry.pending_target then
        return nil, "no pending target"
    end
    local root_obj = get_game_object(entry.character)
    if not root_obj then
        return nil, "no current root GameObject"
    end
    local body_id = entry.pending_body_id or entry.pending_target.body_id
    local candidates, next_candidate = build_candidates(root_obj, body_id, nil, true)
    local first_reason = "no candidate"
    for _, candidate in next_candidate, nil, 0 do
        local state, reason = probe_candidate_bone_state(candidate.obj, candidate.label)
        if state then
            state.root_obj = root_obj
            return state
        end
        if first_reason == "no candidate" and reason then
            first_reason = tostring(reason)
        end
    end
    return nil, first_reason
end

-- 仅等待中的 NPC 使用 0.1 秒重试；代际变化或长时间未被原生更新时不得继续写入。
local function update_entry_readiness(entry, now)
    if entry.scene_generation ~= scene_generation then
        clear_entry_readiness(entry, "scene generation changed", true)
        return nil, "scene generation changed"
    end
    if entry.pending_dictionary_generation ~= dictionary_generation then
        clear_entry_readiness(entry, "dictionary generation changed", true)
        return nil, "dictionary generation changed"
    end
    local recent_window = tonumber(config.readiness_recent_seen_window) or 0.5
    if recent_window < 0.1 then
        recent_window = 0.1
    end
    if now - entry.last_seen > recent_window then
        clear_entry_readiness(entry, "NpcCharacter update not recent", false)
        entry.next_readiness_probe = now + (tonumber(config.readiness_retry_interval) or 0.1)
        performance.readiness_waits = performance.readiness_waits + 1
        return nil, entry.readiness_status
    end
    local retry_interval = tonumber(config.readiness_retry_interval) or 0.1
    if retry_interval < 0.1 then
        retry_interval = 0.1
    end
    if not entry.readiness_signature and entry.next_readiness_probe and now < entry.next_readiness_probe then
        performance.readiness_throttled = performance.readiness_throttled + 1
        return nil, entry.readiness_status
    end
    performance.readiness_checks = performance.readiness_checks + 1
    local state, reason = find_current_ready_bone_state(entry)
    if not state then
        clear_entry_readiness(entry, reason or "not ready", false)
        entry.next_readiness_probe = now + retry_interval
        performance.readiness_waits = performance.readiness_waits + 1
        return nil, entry.readiness_status
    end
    entry.next_readiness_probe = nil
    if entry.readiness_holder_address and state.holder_address
        and entry.readiness_holder_address ~= state.holder_address then
        performance.readiness_holder_identity_changes = performance.readiness_holder_identity_changes + 1
    end
    entry.readiness_holder_address = state.holder_address
    entry.readiness_burst_checks = (entry.readiness_burst_checks or 0) + 1
    local max_burst_checks = math.floor(tonumber(config.readiness_max_burst_checks) or 12)
    if max_burst_checks < 3 then
        max_burst_checks = 3
    end
    if entry.readiness_burst_checks > max_burst_checks then
        clear_entry_readiness(entry, "unstable readiness burst; retry throttled", false)
        entry.next_readiness_probe = now + retry_interval
        performance.readiness_throttled = performance.readiness_throttled + 1
        return nil, entry.readiness_status
    end
    if entry.readiness_signature == state.signature then
        entry.readiness_stable_frames = (entry.readiness_stable_frames or 0) + 1
    else
        if entry.readiness_signature then
            performance.readiness_resets = performance.readiness_resets + 1
        end
        entry.readiness_signature = state.signature
        entry.readiness_stable_frames = 1
    end
    local required_frames = math.floor(tonumber(config.readiness_stable_frames) or 1)
    if required_frames < 1 then
        required_frames = 1
    end
    if required_frames == 1 then
        entry.readiness_status = "ready in current frame"
    else
        entry.readiness_status = "stable " .. tostring(entry.readiness_stable_frames) .. "/" .. tostring(required_frames)
    end
    if entry.readiness_stable_frames < required_frames then
        performance.readiness_waits = performance.readiness_waits + 1
        return nil, entry.readiness_status
    end
    performance.readiness_stable = performance.readiness_stable + 1
    return state, entry.readiness_status
end

-- =============================================================================
-- 表情策略与可选诊断
-- =============================================================================
-- 只在需要覆盖表情策略时复制源配置；不改写 BoneSystem 原配置。

local function use_private_face_mode(target)
    if config.auto_apply_face_mapping == false then
        return true
    end
    if target and target.private_face_mode ~= nil then
        return target.private_face_mode == true
    end
    return config.default_private_face_mode == true
end

-- 特殊脸或全局关闭映射时创建局部副本，源表仍供其他 NPC 和玩家共用。
local function make_target_bone_data(bone_data, target)
    if type(bone_data) ~= "table" then
        return bone_data, false, "bonesystem"
    end
    local private_mode = use_private_face_mode(target)
    if not private_mode then
        return bone_data, false, "bonesystem"
    end
    local api_bone_data = {}
    for key, value in pairs(bone_data) do
        api_bone_data[key] = value
    end
    api_bone_data.HideFace = false
    api_bone_data.BindFace = false
    return api_bone_data, true, "private"
end

local function probe_call(obj, method_name, ...)
    if not obj or type(method_name) ~= "string" then
        return false, nil
    end
    local args = { ... }
    local ok, result = pcall(function()
        return obj:call(method_name, unpack_args(args))
    end)
    if ok then
        return true, result
    end
    local ok_direct, direct_result = pcall(function()
        local fn = obj[method_name]
        if type(fn) == "function" then
            return fn(obj, unpack_args(args))
        end
        return nil
    end)
    if ok_direct then
        return true, direct_result
    end
    return false, result or direct_result
end

local function get_component_quiet(game_obj, type_name)
    local rt = get_runtime_type(type_name)
    if not rt then
        return nil
    end
    local ok, component = probe_call(game_obj, "getComponent(System.Type)", rt)
    if ok and component then
        return component
    end
    ok, component = pcall(function()
        return game_obj:getComponent(rt)
    end)
    if ok and component then
        return component
    end
    return nil
end

local function get_game_object_quiet(obj)
    if not obj then
        return nil
    end
    local ok, game_obj = probe_call(obj, "get_GameObject")
    if ok and game_obj then
        return game_obj
    end
    ok, game_obj = pcall(function()
        return obj:get_field("_GameObject")
    end)
    if ok and game_obj then
        return game_obj
    end
    return nil
end

local function get_game_object_name_quiet(game_obj)
    if not game_obj then
        return ""
    end
    local ok, name = probe_call(game_obj, "get_Name")
    if ok and name then
        return tostring(name)
    end
    ok, name = probe_call(game_obj, "get_name")
    if ok and name then
        return tostring(name)
    end
    return ""
end

local function summarize_object_for_trace(obj)
    local game_obj = get_game_object_quiet(obj) or obj
    return {
        object = tostring(obj),
        game_object = tostring(game_obj),
        name = get_game_object_name_quiet(game_obj),
        has_motion = get_component_quiet(game_obj, "via.motion.Motion") ~= nil,
        has_child_secondary = get_component_quiet(game_obj, "via.motion.ChildSecondary") ~= nil,
        has_custom_skeleton = get_component_quiet(game_obj, "via.motion.CustomSkeleton") ~= nil,
        has_edit_region = get_component_quiet(game_obj, "app.CharacterEditRegion") ~= nil,
        has_edit_region_root = get_component_quiet(game_obj, "app.CharacterEditRegionRoot") ~= nil
    }
end

local function probe_character_edit_root(root, label, bind_part_name)
    local report = {
        label = tostring(label or "root"),
        object = tostring(root),
        face_part_ok = false,
        bind_part_name = tostring(bind_part_name or ""),
        bind_part_ok = false,
        parts = {}
    }
    if not root then
        report.error = "no CharacterEditRegionRoot"
        return report
    end
    for _, spec in ipairs(CHARACTER_EDIT_HASHES) do
        local entry = { hash = spec.hash, ok = false }
        local ok_part, part = probe_call(root, "getPartsObject", spec.hash)
        if ok_part and part then
            entry.ok = true
            entry.part = summarize_object_for_trace(part)
        else
            entry.error = trim_text(part, 180)
        end
        report.parts[spec.name] = entry
        if spec.name == "Face" and entry.ok then
            report.face_part_ok = true
        end
        if spec.name == bind_part_name and entry.ok then
            report.bind_part_ok = true
        end
    end
    return report
end

local function probe_edit_region_source(obj, label, bind_part_name)
    local game_obj = get_game_object_quiet(obj) or obj
    local source = {
        label = tostring(label or ""),
        object = tostring(obj),
        game_object = tostring(game_obj),
        name = get_game_object_name_quiet(game_obj),
        components = {},
        roots = {},
        face_part_ok = false,
        bind_part_name = tostring(bind_part_name or ""),
        bind_part_ok = false
    }
    if not game_obj then
        source.error = "no game object"
        return source
    end
    local root_component = get_component_quiet(game_obj, "app.CharacterEditRegionRoot")
    source.components.CharacterEditRegionRoot = root_component ~= nil
    if root_component then
        local root_report = probe_character_edit_root(root_component, "component:CharacterEditRegionRoot", bind_part_name)
        table.insert(source.roots, root_report)
        source.face_part_ok = source.face_part_ok or root_report.face_part_ok
        source.bind_part_ok = source.bind_part_ok or root_report.bind_part_ok
    end
    local region = get_component_quiet(game_obj, "app.CharacterEditRegion")
    source.components.CharacterEditRegion = region ~= nil
    if region then
        local ok_root, region_root = probe_call(region, "getRoot")
        source.region_getRoot_ok = ok_root and region_root ~= nil
        if ok_root and region_root then
            local root_report = probe_character_edit_root(region_root, "component:CharacterEditRegion.getRoot", bind_part_name)
            table.insert(source.roots, root_report)
            source.face_part_ok = source.face_part_ok or root_report.face_part_ok
            source.bind_part_ok = source.bind_part_ok or root_report.bind_part_ok
        else
            source.region_getRoot_error = trim_text(region_root, 180)
        end
    end
    return source
end

-- 默认关闭的诊断路径；仅用于核对 Face 与 BindPart 的真实注册位置。
local function build_edit_region_trace(character, root_obj, candidates, bone_data, target)
    if config.edit_region_trace == false then
        return nil
    end
    local bind_part = 1
    if type(bone_data) == "table" and tonumber(bone_data.BindPart) then
        bind_part = tonumber(bone_data.BindPart)
    end
    local bind_part_name = FACE_BIND_PART_NAMES[bind_part] or tostring(bind_part)
    local trace = {
        enabled = true,
        auto_apply_face_mapping = config.auto_apply_face_mapping ~= false,
        private_face_mode = use_private_face_mode(target),
        bind_part = bind_part,
        bind_part_name = bind_part_name,
        root = probe_edit_region_source(root_obj, "root_game_object", bind_part_name),
        character_parts = {},
        candidates = {}
    }
    for index = 0, 5 do
        local entry = { index = index, ok = false }
        local ok_part, part = probe_call(character, "getParts", index)
        if ok_part and part then
            entry.ok = true
            entry.part = summarize_object_for_trace(part)
            entry.edit_region = probe_edit_region_source(part, "character.getParts(" .. tostring(index) .. ")", bind_part_name)
        else
            entry.error = trim_text(part, 180)
        end
        table.insert(trace.character_parts, entry)
    end
    local limit = tonumber(config.edit_region_trace_candidates) or 8
    for index, candidate in ipairs(candidates or {}) do
        if index > limit then
            break
        end
        table.insert(trace.candidates, probe_edit_region_source(candidate.obj, tostring(candidate.label), bind_part_name))
    end
    return trace
end

-- =============================================================================
-- 差分文件与实际材质载体
-- =============================================================================
-- 按材质名称选择实际承载部件，兼容头发和身体合并模型；不用旧的纯后缀选槽路径。

-- 进场分帧挂骨时，同一服装和同一份 WMP 设置可能由多个角色读取。
-- 每批仍读取磁盘原文，只复用字节完全相同的解析结果。只在本次加载内保留，
-- 按角色选差分、查当下部件、实际写入都沿用原流程。常态和手动刷新不保留文件。
function API.read_arrival_source(path, sources)
    local contents = fs.read(path)
    if type(contents) ~= "string" or contents == "" then return nil, "missing or empty file" end
    local item = sources and sources[path]
    if item and item.raw == contents then return item.data end
    local data = json.load_string(contents)
    if type(data) ~= "table" then return nil, "invalid ArmorVariant JSON" end
    if sources then sources[path] = {raw = contents, data = data} end
    return data
end

local function load_armor_variant_config(body_id, cache)
    if not body_id or body_id == "" then
        return nil, "empty body id"
    end
    local path = "ArmorVariantManager/" .. tostring(body_id) .. ".json"
    local cached = cache and cache[body_id]
    if type(cached) == "string" then return nil, cached end
    if cached then return cached, path end
    local ok, data = pcall(function()
        -- 部件没有独立配置是正常情况。REF 的 load_file 会把它写成错误日志。
        local decoded, issue = API.read_arrival_source(path, cache and cache.arrival_sources)
        return decoded or issue
    end)
    if ok and type(data) == "table" then
        if cache then cache[body_id] = data end
        return data, path
    end
    local failure = "failed to load " .. path .. ": " .. tostring(data)
    if cache then cache[body_id] = failure end
    return nil, failure
end

local function get_armor_variant_manager_api()
    local ok_global, api = pcall(function()
        return _G and _G.NPCModelBridge_ArmorVariantManager
    end)
    if ok_global and type(api) == "table" then
        return api
    end
    return nil
end


local function collection_count(collection)
    if not collection then
        return nil
    end
    if type(collection) == "table" then
        return #collection
    end
    local ok_count, count = safe_call(collection, "get_Count")
    if ok_count and tonumber(count) then
        return tonumber(count)
    end
    local ok_len, len = safe_call(collection, "get_Length")
    if ok_len and tonumber(len) then
        return tonumber(len)
    end
    return nil
end

local function collection_item(collection, index)
    if not collection then
        return nil
    end
    if type(collection) == "table" then
        return collection[index + 1]
    end
    local ok_item, item = safe_call(collection, "get_Item", index)
    if ok_item then
        return item
    end
    return nil
end

local function is_mesh_component(component)
    if not component then
        return false, false
    end
    local ok_type, type_def = pcall(function()
        return component:get_type_definition()
    end)
    if ok_type and type_def then
        local ok_name, full_name = pcall(function()
            return type_def:get_full_name()
        end)
        return ok_name and full_name == "via.render.Mesh", ok_name and type(full_name) == "string"
    end
    return false, false
end

local function collect_mesh_components_recursive(game_obj, limit)
    local meshes, complete = {}, true
    local seen_meshes = {}
    local visited = {}
    local count = 0
    limit = tonumber(limit) or 128
    local mesh_type = get_runtime_type("via.render.Mesh")
    local function remember(mesh)
        if not mesh then
            return
        end
        local key = tostring(mesh)
        if seen_meshes[key] then
            return
        end
        seen_meshes[key] = true
        table.insert(meshes, mesh)
    end
    local function remember_all_mesh_components(actual)
        local ok_components, components = safe_call(actual, "get_Components")
        if ok_components and components then
            local total = collection_count(components)
            if not total or total < 0 or total % 1 ~= 0 then complete = false end
            if total and total > 0 then
                for i = 0, total - 1 do
                    local component = collection_item(components, i)
                    local is_mesh, known = is_mesh_component(component)
                    if not known then complete = false end
                    if is_mesh then remember(component) end
                end
            end
        else complete = false end
        if mesh_type then
            local ok_mesh, mesh = safe_call(actual, "getComponent(System.Type)", mesh_type)
            if not ok_mesh then complete = false end
            if ok_mesh and mesh then
                remember(mesh)
            end
        else complete = false end
    end
    local function visit(obj, depth)
        if not is_valid_managed_object(obj) or depth > 6 or count >= limit then
            complete = false
            return
        end
        local key = tostring(obj)
        if visited[key] then
            return
        end
        visited[key] = true
        count = count + 1
        local actual = get_game_object(obj) or obj
        remember_all_mesh_components(actual)
        local transform = get_transform(actual)
        if not transform then
            complete = false
            return
        end
        local ok_child, child = safe_call(transform, "get_Child")
        if not ok_child then complete = false end
        while ok_child and child and count < limit do
            local ok_obj, child_obj = safe_call(child, "get_GameObject")
            if ok_obj and child_obj then
                visit(child_obj, depth + 1)
            else complete = false end
            ok_child, child = safe_call(child, "get_Next")
            if not ok_child then complete = false end
        end
        if child then complete = false end
    end
    visit(game_obj, 0)
    return meshes, complete
end

local ARMOR_VARIANT_PART_SUFFIX_BY_INDEX = {
    [0] = "3",
    [1] = "2",
    [2] = "1",
    [3] = "5",
    [4] = "4",
    [5] = "6"
}

local function build_armor_variant_part_name(body_id, part_index)
    local suffix = ARMOR_VARIANT_PART_SUFFIX_BY_INDEX[tonumber(part_index)]
    if not suffix then
        return nil
    end
    local prefix = string.match(tostring(body_id or ""), "^(ch%d%d_%d%d%d_%d%d%d)")
    if not prefix then
        return nil
    end
    return prefix .. suffix
end

local function is_private_face_or_native_chain_name(name)
    local text = tostring(name or "")
    local prefix = string.sub(text, 1, 4)
    return prefix == "ch00" or prefix == "ch01" or prefix == "ch04"
end

local function count_material_matches_for_part(part_obj, part_data, pass)
    if pass then return pass:matches(part_obj, part_data) end
    local result = {
        mesh_count = 0,
        materials_checked = 0,
        material_matches = 0
    }
    if not part_obj or type(part_data) ~= "table" then
        return result
    end
    local meshes = collect_mesh_components_recursive(part_obj)
    result.mesh_count = #meshes
    if type(part_data.materials) ~= "table" then
        return result
    end
    for _, mesh in ipairs(meshes) do
        local ok_count, material_count = safe_call(mesh, "get_MaterialNum")
        local count = tonumber(material_count) or 0
        if ok_count and count > 0 then
            for material_index = 0, count - 1 do
                result.materials_checked = result.materials_checked + 1
                local ok_name, material_name = safe_call(mesh, "getMaterialName", material_index)
                if ok_name and material_name ~= nil and part_data.materials[tostring(material_name)] ~= nil then
                    result.material_matches = result.material_matches + 1
                end
            end
        end
    end
    return result
end

-- 同时考虑原生装备槽、艺术馆最终部件和合并模型；不把私有脸或隐藏辅助体当作可见服装。
local function collect_armor_variant_part_candidates(character, root_obj, body_id, part_index, part_data, options, pass)
    local candidates = {}
    local seen = {}
    local expected_name = build_armor_variant_part_name(body_id, part_index)
    local function identity(obj)
        if pass then return pass:identity(obj, get_game_object, get_game_object_name) end
        return get_game_object(obj) or obj
    end
    local function add(obj, source)
        if not obj then
            return
        end
        local actual, name = identity(obj)
        if not actual then
            return
        end
        local key = tostring(actual)
        if seen[key] then
            return
        end
        seen[key] = true
        name = name or get_game_object_name(actual)
        local match_counts = count_material_matches_for_part(actual, part_data, pass)
        local exact_part_name = expected_name and lower_contains(name, expected_name) or false
        local prefix = string.sub(tostring(name or ""), 1, 4)
        local is_hunter_armor = prefix == "ch02" or prefix == "ch03"
        local blocked_private_chain = is_private_face_or_native_chain_name(name)
        local score = 0
        if exact_part_name then
            score = score + 1000
        elseif is_hunter_armor then
            score = score + 250
        elseif blocked_private_chain then
            score = score - 500
        end
        score = score + (match_counts.material_matches * 20) + match_counts.mesh_count
        if blocked_private_chain and match_counts.material_matches == 0 then
            score = score - 500
        end
        table.insert(candidates, {
            obj = actual,
            name = name,
            source = source,
            expected_name = expected_name or "",
            exact_part_name = exact_part_name,
            is_hunter_armor = is_hunter_armor,
            blocked_private_chain = blocked_private_chain,
            mesh_count = match_counts.mesh_count,
            materials_checked = match_counts.materials_checked,
            material_matches = match_counts.material_matches,
            score = score
        })
    end
    if options.current_armor then
        for _, obj in ipairs(options.current_armor) do add(obj,"npc.current_armor") end
        return candidates
    end
    local ok_part, part = safe_call(character, "getParts", part_index)
    if ok_part and part then
        add(part, "character.getParts")
    end
    if root_obj then
        local children = pass and pass:children(root_obj) or collect_child_game_objects(root_obj)
        for _, obj in ipairs(children) do
            local actual, name = identity(obj)
            name = name or get_game_object_name(actual)
            local prefix = string.sub(tostring(name or ""), 1, 4)
            if (expected_name and lower_contains(name, expected_name)) or prefix == "ch02" or prefix == "ch03" then
                add(actual, "root.armor")
            end
        end
    end
    if type(options.extra_roots) == "table" then
        for _, obj in ipairs(options.extra_roots) do
            add(obj, "event.pl_equip")
        end
    end
    return candidates
end

local function is_usable_armor_variant_candidate(candidate, part_data)
    if not candidate or candidate.mesh_count <= 0 then
        return false
    end
    if candidate.material_matches > 0 then
        return true
    end
    if type(part_data) == "table" and type(part_data.materials) == "table" and next(part_data.materials) ~= nil then
        return candidate.exact_part_name and not candidate.blocked_private_chain
    end
    return (candidate.exact_part_name or candidate.is_hunter_armor) and not candidate.blocked_private_chain
end

-- 材质匹配验证实际载体，避免名称像 Helm 而头发实际上已合并到 Body 的误选。
local function choose_armor_variant_part_for_index(character, root_obj, body_id, part_index, part_data, operation, options, pass)
    local candidates = collect_armor_variant_part_candidates(character, root_obj, body_id, part_index, part_data, options, pass)
    local best = nil
    for _, candidate in ipairs(candidates) do
        if is_usable_armor_variant_candidate(candidate, part_data) then
            if not best or candidate.score > best.score then
                best = candidate
            end
        end
    end
    if operation then
        if type(operation.part_candidate_trace) ~= "table" then
            operation.part_candidate_trace = {}
        end
        local trace = {}
        for _, candidate in ipairs(candidates) do
            table.insert(trace, {
                name = tostring(candidate.name or ""),
                source = tostring(candidate.source or ""),
                expected_name = tostring(candidate.expected_name or ""),
                exact_part_name = candidate.exact_part_name == true,
                is_hunter_armor = candidate.is_hunter_armor == true,
                blocked_private_chain = candidate.blocked_private_chain == true,
                mesh_count = candidate.mesh_count,
                materials_checked = candidate.materials_checked,
                material_matches = candidate.material_matches,
                score = candidate.score
            })
        end
        operation.part_candidate_trace[tostring(part_index)] = trace
        if best then
            operation.part_object_names[tostring(part_index)] = get_game_object_name(best.obj)
            operation.part_match_counts[tostring(part_index)] = best.material_matches
            operation.part_selection_sources[tostring(part_index)] = tostring(best.source or "")
            if best.material_matches > 0 then
                operation.armor_variant_carrier_strategy = "material_match"
            elseif operation.armor_variant_carrier_strategy == "" then
                operation.armor_variant_carrier_strategy = "exact_armor_part"
            end
        end
    end
    return best and best.obj or nil
end

-- =============================================================================
-- 静态预设合并与差分应用
-- =============================================================================
-- 使用差分管理器的已保存预设与 NPC 的分组选择合成显隐。

local avm_presets = assert(loadfile("reframework/autorun/WildsMakeoverProject/AvmPresets.lua"))()
local avm_identity = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcIdentity.lua"))()
local avm_baselines, avm_generation = {}, scene_generation

local function selected_avm_presets(options, body_id, batch)
    if not options.avm_npc_id or options.avm_body ~= body_id then return nil end
    local settings = batch and batch.settings
    if settings == nil then
        local ok, document = pcall(function()
            local sources = batch and batch.configs and batch.configs.arrival_sources
            return API.read_arrival_source("WildsMakeoverProject/Settings.json", sources)
        end)
        settings = ok and type(document) == "table" and document or false
        if batch then batch.settings = settings end
    end
    return avm_presets.choices(settings, avm_identity.rule_id(options.avm_npc_id), body_id)
end

local function avm_baseline(root, body, options, overridden)
    if avm_generation ~= scene_generation then avm_baselines, avm_generation = {}, scene_generation end
    local key = scene_object_key(root)
    local current = avm_baselines[key]
    if not overridden and not current then return end
    local input = options.avm_input
    if not input then return end
    if current and (current.input ~= input or current.body ~= body) then
        avm_baselines[key], current = nil, nil
    end
    if overridden and not current then
        current = {input=input,body=body,parts={}}
        avm_baselines[key] = current
    end
    return current, key
end

-- 使用已保存数据同步材质显隐，不读取 NPC 血量，也不运行差分管理器变身条件。
local function apply_builtin_armor_variant(character, target, body_id, avm_data, avm_source, options, variant_batch)
    local operation = {
        time = os.clock(),
        mode = "armor_variant_builtin",
        body_id = tostring(body_id or ""),
        target = tostring(target and (target.display_name or target.npc_id or target.body_id) or "target"),
        config_source = tostring(avm_source or ""),
        armor_variant_mode = tostring(config.armor_variant_mode or "static_defaults"),
        parts_checked = 0,
        parts_found = 0,
        parts_with_mesh = 0,
        mesh_components_checked = 0,
        mesh_requests = 0,
        mesh_changed = 0,
        mesh_set_failed = 0,
        materials_checked = 0,
        materials_matched = 0,
        materials_changed = 0,
        material_set_failed = 0,
        material_trace = {},
        part_object_names = {},
        part_match_counts = {},
        part_selection_sources = {},
        part_candidate_trace = {},
        armor_variant_carrier_strategy = "",
        status = "not attempted"
    }
    local trace_lookup = {}
    local trace_list = config.armor_variant_trace_materials
    if type(trace_list) ~= "table" then
        trace_list = default_config.armor_variant_trace_materials
    end
    if type(trace_list) == "table" then
        for _, material_name in pairs(trace_list) do
            trace_lookup[tostring(material_name)] = true
        end
    end
    local trace_limit = tonumber(config.armor_variant_trace_limit) or 64
    local function trace_material(part_index, part_obj, material_index, material_name, desired_material, ok_current, current_material, set_attempted, ok_set)
        if not material_name or not trace_lookup[tostring(material_name)] then
            return
        end
        if #operation.material_trace >= trace_limit then
            return
        end
        table.insert(operation.material_trace, {
            part_index = part_index,
            part_object = get_game_object_name(part_obj),
            material_index = material_index,
            material_name = tostring(material_name),
            desired = desired_material,
            current_ok = ok_current == true,
            current = current_material,
            set_attempted = set_attempted == true,
            set_ok = ok_set == true
        })
    end
    if operation.armor_variant_mode ~= "static_defaults" then
        operation.status = "builtin ArmorVariant mode unsupported: " .. operation.armor_variant_mode
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return false, operation.status
    end
    stats.armor_variant_attempts = stats.armor_variant_attempts + 1
    options = options or {}
    local root_obj = options.root_obj or get_game_object(character) or character
    if not root_obj then
        operation.status = "no character game object"
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return false, operation.status
    end
    local choices = selected_avm_presets(options,body_id,variant_batch)
    if choices and not options.current_armor and not options.result_avm_delivery then
        options.current_armor, options.avm_input = API.current_avm_armor(options.avm_npc_id,root_obj,body_id)
        if not options.current_armor then return false,"avm_parts_pending" end
    end
    local presets = not choices and variant_batch and variant_batch.presets
    local prepared = presets and presets[avm_data]
    local preset, used
    if prepared then
        preset, used = prepared.preset, prepared.used
    else
        preset, used = avm_presets.compose(avm_data,choices)
        if presets then presets[avm_data] = {preset = preset, used = used} end
    end
    operation.default_preset = tostring(used.default_preset or "")
    operation.npc_id, operation.overridden = options.avm_npc_id, used.overridden
    operation.group_presets = presets and table.move(used.group_presets, 1, #used.group_presets, 1, {})
        or used.group_presets
    local baseline, baseline_key = avm_baseline(root_obj,body_id,options,used.overridden)
    if not next(preset) and not baseline then
        operation.status = "no ArmorVariant preset data"
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return false, operation.status
    end
    local material_pass = API.new_variant_pass(
        collect_child_game_objects, collect_mesh_components_recursive, safe_call)
    -- The first native write may rebuild a later part. Read its live meshes after that point.
    local can_reuse_meshes = true
    local verify = options.result_avm_delivery or options.avm_refresh or used.overridden
    for part_index = 0, 5 do
        local part_data = preset[tostring(part_index)]
        local saved = baseline and baseline.parts[part_index]
        if part_data or saved then
            part_data = part_data or {materials={}}
            local carrier_data = part_data
            if saved and next(saved.names) then
                carrier_data = {materials={}}
                for name in pairs(saved.names) do carrier_data.materials[name] = false end
                for name, value in pairs(part_data.materials) do carrier_data.materials[name] = value end
            end
            operation.parts_checked = operation.parts_checked + 1
            local part_obj = choose_armor_variant_part_for_index(character, root_obj, body_id, part_index, carrier_data,
                operation, options, material_pass)
            if part_obj then
                operation.parts_found = operation.parts_found + 1
                local meshes = (can_reuse_meshes and material_pass:matched_meshes(part_obj))
                    or collect_mesh_components_recursive(part_obj)
                if #meshes > 0 then
                    operation.parts_with_mesh = operation.parts_with_mesh + 1
                    operation.mesh_components_checked = operation.mesh_components_checked + #meshes
                    if baseline and not saved then
                        saved = {names={}, meshes={}}
                        baseline.parts[part_index] = saved
                    end
                    for _, mesh in ipairs(meshes) do
                        local mesh_key = saved and scene_object_key(mesh)
                        local original = mesh_key and saved.meshes[mesh_key]
                        if mesh_key and not original and used.overridden then
                            original = {materials={}}
                            saved.meshes[mesh_key] = original
                        end
                        local desired_mesh = part_data.mesh_enabled
                        if desired_mesh == nil and original then desired_mesh = original.enabled end
                        if desired_mesh ~= nil then
                            operation.mesh_requests = operation.mesh_requests + 1
                            local ok_enabled, current_enabled = safe_call(mesh, "get_Enabled")
                            if part_data.mesh_enabled ~= nil and original and original.enabled == nil
                                and type(current_enabled) == "boolean" then original.enabled = current_enabled end
                            if not ok_enabled or current_enabled ~= desired_mesh then
                                can_reuse_meshes = false
                                local ok_set = safe_call(mesh, "set_Enabled", desired_mesh)
                                if ok_set and verify then
                                    local read_ok, read_value = safe_call(mesh, "get_Enabled")
                                    ok_set = read_ok and read_value == desired_mesh
                                end
                                if ok_set then
                                    operation.mesh_changed = operation.mesh_changed + 1
                                else
                                    operation.mesh_set_failed = operation.mesh_set_failed + 1
                                end
                            end
                        end
                        if next(part_data.materials) or original and next(original.materials) or next(trace_lookup) then
                            local ok_count, material_count = safe_call(mesh, "get_MaterialNum")
                            local count = tonumber(material_count) or 0
                            if ok_count and count > 0 then
                                for material_index = 0, count - 1 do
                                    operation.materials_checked = operation.materials_checked + 1
                                    local ok_name, material_name = safe_call(mesh, "getMaterialName", material_index)
                                    local material_text = nil
                                    local desired_material = nil
                                    if ok_name and material_name ~= nil then
                                        material_text = tostring(material_name)
                                        desired_material = part_data.materials[material_text]
                                        if desired_material == nil and original then
                                            desired_material = original.materials[material_index .. ":" .. material_text]
                                        end
                                    end
                                    if desired_material ~= nil then
                                        desired_material = desired_material == true
                                        operation.materials_matched = operation.materials_matched + 1
                                        local ok_current, current_material = safe_call(mesh, "getMaterialsEnable", material_index)
                                        if original and part_data.materials[material_text] ~= nil and type(current_material) == "boolean" then
                                            local key = material_index .. ":" .. material_text
                                            if original.materials[key] == nil then original.materials[key] = current_material end
                                            saved.names[material_text] = true
                                        end
                                        local set_attempted = false
                                        local ok_set = nil
                                        if not ok_current or current_material ~= desired_material then
                                            set_attempted = true
                                            can_reuse_meshes = false
                                            ok_set = safe_call(mesh, "setMaterialsEnable", material_index, desired_material)
                                            if ok_set and verify then
                                                local read_ok, read_value = safe_call(mesh, "getMaterialsEnable", material_index)
                                                ok_set = read_ok and read_value == desired_material
                                            end
                                            if ok_set then
                                                operation.materials_changed = operation.materials_changed + 1
                                            else
                                                operation.material_set_failed = operation.material_set_failed + 1
                                            end
                                        end
                                        trace_material(part_index, part_obj, material_index, material_text, desired_material, ok_current, current_material, set_attempted, ok_set)
                                    elseif material_text and trace_lookup[material_text] then
                                        local ok_current, current_material = safe_call(mesh, "getMaterialsEnable", material_index)
                                        trace_material(part_index, part_obj, material_index, material_text, nil, ok_current, current_material, false, nil)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if verify and (operation.material_set_failed > 0 or operation.mesh_set_failed > 0) then
        operation.status = "npc_avm_native_setter_incomplete"
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return false, operation.status
    end
    if operation.materials_matched > 0 or operation.mesh_requests > operation.mesh_set_failed then
        if baseline and not used.overridden and operation.material_set_failed == 0 and operation.mesh_set_failed == 0 then
            avm_baselines[baseline_key] = nil
        end
        operation.status = "builtin static ArmorVariant applied parts=" .. tostring(operation.parts_with_mesh) .. " material_matches=" .. tostring(operation.materials_matched) .. " material_changes=" .. tostring(operation.materials_changed) .. " carrier=" .. tostring(operation.armor_variant_carrier_strategy or "")
        stats.armor_variant_ok = stats.armor_variant_ok + 1
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return true, operation.status
    end
    if operation.parts_with_mesh > 0 then
        operation.status = "builtin static ArmorVariant found parts but no matching material; possible wrong carrier"
    else
        operation.status = "builtin static ArmorVariant found no matching part/material"
    end
    diagnostics.armor_variant = operation
    remember_operation(operation)
    return false, operation.status
end
-- 空配置名直接查 body_id；static 保留包内状态；明确文件名则只读取该配置。
-- 名称沿用旧接口，默认实际走内置静态同步；外部 API 分支仅保留给已有高级配置。
local function apply_armor_variant_with_api(character, target, body_id, options)
    local operation = {
        time = os.clock(),
        mode = "armor_variant",
        body_id = tostring(body_id or ""),
        target = tostring(target and (target.display_name or target.npc_id or target.body_id) or "target"),
        status = "not attempted"
    }
    if config.auto_sync_armor_variant == false then
        operation.status = "disabled by config"
        diagnostics.armor_variant = operation
        return false, operation.status
    end
    local configured_avm_body_id = target and target.armor_variant_body_id or nil
    local avm_body_id = nil
    local configured_avm_id_empty = configured_avm_body_id == nil
    if type(configured_avm_body_id) == "string" then
        configured_avm_body_id = string.match(configured_avm_body_id, "^%s*(.-)%s*$") or ""
        configured_avm_id_empty = configured_avm_body_id == ""
        if string.lower(configured_avm_body_id) == "static" then
            operation.mode = "armor_variant_static_package"
            operation.status = "static package materials; AVM sync skipped"
            diagnostics.armor_variant = operation
            remember_operation(operation)
            return not (options and options.avm_refresh), operation.status
        elseif configured_avm_body_id ~= "" then
            avm_body_id = configured_avm_body_id
        end
    elseif configured_avm_body_id ~= nil then
        avm_body_id = tostring(configured_avm_body_id)
        configured_avm_id_empty = avm_body_id == ""
    end

    if not avm_body_id or avm_body_id == "" then
        local owned = options and options.result_avm_source
        if type(owned) == "string" and owned:match("^ch0[23]_%d%d%d_%d%d%d%d$") then avm_body_id = owned end
    end
    if not avm_body_id or avm_body_id == "" then
        if target then
            avm_body_id = target.body_id or body_id or target.bone_system_body_id
        else
            avm_body_id = body_id
        end
        if configured_avm_id_empty and avm_body_id and avm_body_id ~= "" then
            operation.config_id_resolution = "empty ArmorVariant config id; using body_id: " .. tostring(avm_body_id)
        end
    end
    if not avm_body_id or avm_body_id == "" then
        operation.mode = "armor_variant_default_state"
        operation.status = "ArmorVariant config id unavailable; using default material state"
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return true, operation.status
    end

    operation.body_id = tostring(avm_body_id)
    -- Share only immutable preset preparation in a synchronous normal update.
    local variant_batch = config.use_builtin_armor_variant_sync ~= false and options and options.variant_batch
    local config_cache = variant_batch and variant_batch.configs
    local avm_data, avm_source = load_armor_variant_config(operation.body_id, config_cache)
    -- A discovered Helm/Arms/etc. BoneSystem entry is not necessarily an AVM preset.
    -- Keep explicit or existing independent configs; only a missing implicit part
    -- config may inherit its matching outfit Body config. No actor queries here.
    if not avm_data and configured_avm_id_empty then
        local outfit = operation.body_id:match("^(ch0[23]_%d%d%d_%d%d%d)[13456]$")
        if outfit then
            local body_config_id = outfit .. "2"
            local body_data, body_source = load_armor_variant_config(body_config_id, config_cache)
            if body_data then
                operation.body_id = body_config_id
                avm_data, avm_source = body_data, body_source
            end
        end
    end
    operation.config_source = tostring(avm_source or "")
    operation.config_loaded = type(avm_data) == "table"
    if options and options.avm_refresh and (not avm_data or operation.body_id ~= options.avm_body
        or config.use_builtin_armor_variant_sync == false) then
        return false, "npc_avm_config_unavailable"
    end
    if not avm_data then
        operation.mode = "armor_variant_default_state"
        operation.status = "ArmorVariant config not found; using default material state: " .. tostring(avm_source)
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return true, operation.status
    end
    if config.use_builtin_armor_variant_sync ~= false then
        return apply_builtin_armor_variant(character, target, operation.body_id, avm_data, avm_source, options, variant_batch)
    end
    if config.use_armor_variant_manager_api == false then
        operation.status = "ArmorVariantManager API disabled"
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return false, operation.status
    end
    local api = get_armor_variant_manager_api()
    operation.api_present = type(api) == "table"
    operation.api_apply_body_to_character_type = api and type(api.apply_body_to_character) or "nil"
    if not api or type(api.apply_body_to_character) ~= "function" then
        operation.status = "ArmorVariantManager API unavailable"
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return false, operation.status
    end
    stats.armor_variant_attempts = stats.armor_variant_attempts + 1
    local ok, applied, status = pcall(api.apply_body_to_character, operation.body_id, character, true)
    operation.api_call_ok = ok
    operation.api_applied = applied == true
    operation.api_status = trim_text(status, 300)
    if not ok then
        operation.status = "ArmorVariantManager API error: " .. trim_text(applied, 300)
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return false, operation.status
    end
    if applied then
        operation.status = "ArmorVariantManager API " .. tostring(status or "applied")
        stats.armor_variant_ok = stats.armor_variant_ok + 1
        diagnostics.armor_variant = operation
        remember_operation(operation)
        return true, operation.status
    end
    operation.status = "ArmorVariantManager API " .. tostring(status or "not applied")
    diagnostics.armor_variant = operation
    remember_operation(operation)
    return false, operation.status
end

-- =============================================================================
-- 骨架提交、表情归属与角色专属修正
-- =============================================================================

API.expression_sequence = 0
function API.expression_scope(entry, root)
    if not entry or not entry.character then return end
    local event_key = entry.event_face_key
    local key = not event_key and tostring(entry.character)
    local function current_entry()
        if event_key then return API.event_face_entries[event_key] end
        return registered[key]
    end
    if current_entry() ~= entry then return end
    API.retire_expression_scope(entry)
    local generation = scene_generation
    local expected_root = root and managed.address(root)
    API.expression_sequence = API.expression_sequence + 1
    local life = API.expression_sequence
    entry.expression_life = life
    entry.expression_retirement = { sequence = 0, callbacks = {} }
    -- 已经登记的根只作弱引用。仍在每一次调用中检查角色和当前根，
    -- 旧包装释放或控制器变化时，按原顺序解析。播片演员继续核对控制器与输入。
    local inspect = not event_key and API.native("wmp_actor_root_current")
    local pointer = inspect and sdk.to_ptr
    local weak_root
    if type(pointer) == "function" and type(root) == "userdata" and managed.has_address then
        weak_root = setmetatable({root}, {__mode="v"})
    end
    local function resolve(validating)
        local current = current_entry()
        if scene_transition.active or generation ~= scene_generation or not current
            or current.expression_life ~= life or not current.character then return end
        if not validating and not current.applied then return end
        local known = weak_root and weak_root[1]
        if known and sdk.to_ptr == pointer and type(current.character) == "userdata"
            and inspect(pointer(current.character), pointer(known), expected_root) then
            return known, expected_root
        end
        if not is_valid_managed_object(current.character) then return end
        if managed.call(current.character, "get_Valid") ~= true then return end
        if event_key then
            if not config.enabled or config.auto_apply_bone == false then return end
            local _, controller = safe_field(current.character, "_VisualController")
            local _, input = safe_field(controller, "_VisualSetting")
            if scene_object_key(controller) ~= current.controller_id
                or scene_object_key(input) ~= current.input_id then return end
        end
        local current_root = managed.call(current.character, "get_GameObject")
        local actual_root = current_root and managed.address(current_root)
        if actual_root == expected_root then
            -- 只在这次调用内传回刚核对过的根地址。脚本代理仍逐次取值。
            if managed.has_address and type(current_root) == "userdata" then
                if weak_root then weak_root[1] = current_root end
                return current_root, actual_root
            end
            return current_root
        end
    end
    return { life = life, event = event_key ~= nil, resolve = resolve,
        receiver_current = API.native("wmp_npc_receiver_current"),
        checked_resolver = resolve, subscribe_retirement = function(callback)
        local current = current_entry()
        if type(callback) ~= 'function' or scene_transition.active or generation ~= scene_generation
            or not current or current.expression_life ~= life then return end
        local subscriptions = current.expression_retirement
        if not subscriptions then return end
        subscriptions.sequence = subscriptions.sequence + 1
        local id = subscriptions.sequence
        subscriptions.callbacks[id] = callback
        return function()
            local owner = current_entry()
            if owner and owner.expression_life == life and owner.expression_retirement then
                owner.expression_retirement.callbacks[id] = nil
            end
        end
    end }
end

-- 播片的原生根不在普通 NPC 注册表中，表情仍按实际根、输入和场景代次释放。
function API.bind_event_expression(setupper, root, data)
    local key, root_id = scene_object_key(setupper), scene_object_key(root)
    local _, controller = safe_field(setupper, "_VisualController")
    local _, input = safe_field(controller, "_VisualSetting")
    local controller_id, input_id = scene_object_key(controller), scene_object_key(input)
    if not key or not root_id or not controller_id or not input_id then return end
    local previous = API.event_face_entries[key]
    if previous and previous.root_id == root_id and previous.controller_id == controller_id
        and previous.input_id == input_id then return end
    API.retire_event_face(key)
    local entry = { character = setupper, event_face_key = key, applied = true,
        root_id = root_id, controller_id = controller_id, input_id = input_id }
    API.event_face_entries[key] = entry
    local scope = API.expression_scope(entry, root)
    local ok, accepted = pcall(API.bind_npc_face, root, data, scope)
    if not ok or accepted ~= true then
        API.retire_event_face(key)
        if not ok then stats.last_error = tostring(accepted) end
        return
    end
    performance.event_face_registrations = (performance.event_face_registrations or 0) + 1
end

local function perform_stage(candidate, motion, custom_skeleton, target, bone_body_id, bone_data,
    original_path, expression_scope, event_setupper, event_root, cache_entry)
    local data, private_mode, face_route = make_target_bone_data(bone_data, target)
    local operation = {
        time = os.clock(), mode = API.name, target = tostring(target.display_name or target.npc_id or "target"),
        candidate_label = tostring(candidate.label), candidate_name = tostring(candidate.name),
        candidate_object = tostring(candidate.obj), bone_body_id = tostring(bone_body_id or ""),
        resource_owner = API.name, desired_resource_path = resource_path_from_bone_data(data),
        private_face_mode = private_mode, face_route = tostring(face_route),
    }

    if cache_entry and candidate.label == "root" and config.mode ~= "probe" then
        local saved, reason = API.capture_npc_bone(candidate.obj, motion, custom_skeleton, cache_entry)
        if not saved then return false, reason end
        if target.stock_fallback then
            local prepared, reason = API.prepare_npc_stock(candidate.obj, motion, custom_skeleton, cache_entry, target.body_id)
            if not prepared then return false, reason end
        end
    end
    local accepted, status = API.apply_skeleton(candidate, motion, custom_skeleton, target, data,
        original_path, expression_scope, operation, not event_setupper and cache_entry or nil)
    if accepted and cache_entry and candidate.label == "root" and config.mode ~= "probe" then
        accepted, status = API.record_npc_bone(candidate.obj, motion, custom_skeleton,
            operation.desired_resource_path, status)
    end
    operation.status = status
    remember_operation(operation)
    -- 支持单独绑定的后端在实际部件提交后才登记表情。
    if accepted and API.bind_npc_face and (not target.wyverian_fallback or data.ubs_selected) then
        local bound, message
        if event_setupper then
            bound, message = pcall(API.bind_event_expression, event_setupper, event_root, data)
        elseif expression_scope then
            bound, message = pcall(API.bind_npc_face, candidate.obj, data, expression_scope)
        end
        if bound == false then stats.last_error = tostring(message) end
    end
    return accepted, status
end

local function measure_bone_call(operation, callback, ...)
    local started = config.wmp_measure_load == true and os.clock()
    local called, result, detail = pcall(callback, ...)
    if started then
        local elapsed = os.clock() - started
        operation.api_elapsed_seconds = elapsed
        performance.wmp_root_calls = (performance.wmp_root_calls or 0) + 1
        performance.wmp_root_seconds = (performance.wmp_root_seconds or 0) + elapsed
        performance.wmp_root_max_seconds = math.max(performance.wmp_root_max_seconds or 0, elapsed)
    end
    return called, result, detail
end

API.initialize_skeleton({
    config = config, sdk = sdk, call_any = call_any, get_address_text = get_address_text,
    get_component = get_component, safe_call = safe_call, trim_text = trim_text,
    resource_path = resource_path_from_bone_data, measure_root = measure_bone_call,
})

-- =============================================================================
-- 种族和骨架类型必须同时匹配；名字、性别、身高和资源文件名都不是种族标签。
local nonhuman_family = (function()
    local helper = {}
    local resource = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcNeckResource.lua"))()
        .with_private_mount(true)
    local cache = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcNeckCache.lua"))()
    local metrics = {}
    performance.nonhuman_neck_resource = metrics
    local files = cache.files(io)
    local resolve_neck, retain_neck = cache.new(resource, files, "WMP_Neck_r114_", metrics)
    local heel = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcSmallHeelResource.lua"))()
    local adult_leg = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcAdultLegResource.lua"))()
    local head_metrics = { active = 0, submitted = 0, consumed = 0, recovered = 0, recent = {}, blocked = {} }
    performance.nonhuman_head_control = head_metrics
    local attach_head = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcHeadMotionBasis.lua"))()
        .new(sdk, thread, head_metrics, function()
            if config.enabled and config.auto_apply_bone ~= false and not scene_transition.active then
                return scene_generation
            end
        end, managed)
    local select_heel, retain_heel = heel.new(files, resource, false, nil, true)
    local load_prefix = "reframework/autorun/WildsMakeoverProject/"
    helper.adult_sole_reference = assert(loadfile(load_prefix.."NpcAdultSoleReference.lua"))().idle
    helper.prepare_adult_placement = assert(loadfile(load_prefix.."NpcAdultSolePlacement.lua"))().new(files,resource)
    local select_adult_sole, retain_adult_sole = heel.new(files, resource, true, adult_leg.derive_wyverian,
        false, true, helper.adult_sole_reference)
    local select_neck, remember_neck = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcNeckSelector.lua"))().new({
        valid = function(object) return sdk.is_managed_object(object) == true end,
        id = function(object) return object:get_address() end,
        cache = resolve_neck, retain = retain_neck,
        generation = function() return scene_generation end,
        authored_bound = function(data, state)
            return API.matches and API.matches(state.resource_path, resource_path_from_bone_data(data))
        end,
        current_name = function(path) return resource.private_name(path, "WMP_Neck_r114_") end,
    })
    helper.heel_resource = heel.current_name
    helper.adult_forward_offsets = heel.forward_for_resource(files, resource)
    helper.adult_sole_resource = function(path) return heel.current_name(path, true) end
    helper.select_adult_sole = function(data) return select_adult_sole(data, data.FbxPath) end
    function helper.select_neck_resource(profile, root, data, state, entry, native_basis)
        if profile == "RYUJIN_NML" then
            return retain_adult_sole(data, state.resource_path)
        end
        if profile == "RYUJIN_SML" and heel.current_name(state.resource_path) then
            return retain_heel(data, state.resource_path)
        end
        return select_neck(profile, root, data, state, entry, native_basis)
    end
    local enum_values
    local metrics = { inspected = 0, eligible = 0, skipped = 0, recent = {} }
    performance.nonhuman_family = metrics

    local function read(object, method, ...)
        if not object then return nil end
        local ok, value = safe_call(object, method, ...)
        if ok then return value end
        return nil
    end

    local character_type, head_getter
    local function native_character_head(character)
        if not character then return nil end
        if head_getter == nil then
            head_getter = false
            character_type = safe_sdk_type("app.NpcCharacter")
            local expected = safe_sdk_type("app.mcHumanHeadControl")
            if character_type and expected then
                local ok, method = pcall(function()
                    local getter = character_type:get_method("get_HeadCtrl()")
                    if getter and not getter:is_static() and getter:get_num_params() == 0
                        and getter:get_declaring_type() == character_type and getter:get_return_type() == expected then
                        return getter
                    end
                end)
                if ok and method then head_getter = method end
            end
        end
        if not head_getter then return nil end
        local ok, head = pcall(function()
            local actual = character:get_type_definition()
            if actual and (actual == character_type or actual:is_a(character_type)) then
                return head_getter:call(character)
            end
        end)
        return ok and head or nil
    end

    function helper.bind_adult_head(root, entry, pending)
        -- A new native assembly can replace HeadCtrl while keeping the actor.
        local previous_release = entry.retire_adult_head
        -- 定期复查只复用本登记的解析函数。每次仍重新取得角色和实际控制器。
        local owns_actor, direct = entry.head_owner, entry.head_resolver
        if not owns_actor then
            local key = tostring(entry.character)
            owns_actor = function() return registered[key] == entry end
            direct = function(current)
                if current() then return native_character_head(entry.character) end
            end
            entry.head_owner, entry.head_resolver = owns_actor, direct
        end
        local release, reason, actual_type = attach_head(direct, entry.scene_generation, owns_actor, entry)
        local source, direct_reason, direct_type = "native_character", reason, actual_type
        if not release and (reason == "controller_unavailable" or reason == "controller_type_mismatch") then
            source = "core_worker"
            release, reason, actual_type = attach_head(function(current)
                local core = get_component(root, "app.NpcCharacterCore")
                if not current() then return end
                local worker = read(core, "get_LookAtWorker")
                if not current() then return end
                return read(worker, "get_HeadCtrl")
            end, entry.scene_generation, owns_actor, entry)
        end
        if release then
            if release == previous_release then return true end
            entry.retire_adult_head, entry.adult_head_failure = release, nil
            if previous_release then
                previous_release()
                head_metrics.rebound = (head_metrics.rebound or 0) + 1
            end
            head_metrics.last_binding = "bound"
            local recent = head_metrics.recent
            recent[#recent + 1] = {
                npc_id = entry.npc_id, generation = entry.scene_generation, source = source,
                retries = pending and pending.checks or 0,
                first_unavailable = pending and pending.first_unavailable or nil,
            }
            if #recent > 32 then table.remove(recent, 1) end
            if pending then head_metrics.recovered = head_metrics.recovered + 1 end
            return true
        end
        if previous_release and reason ~= "controller_bind_reentered" then
            entry.retire_adult_head = nil
            previous_release()
        end
        head_metrics.last_binding = reason
        local worker_type = source == "core_worker" and actual_type or nil
        local previous = entry.adult_head_failure
        if not previous or previous.reason ~= reason or previous.direct_reason ~= direct_reason
            or previous.worker_type ~= worker_type or previous.direct_type ~= direct_type then
            entry.adult_head_failure = {reason = reason, direct_reason = direct_reason,
                direct_type = direct_type, worker_type = worker_type}
            local function type_name(definition)
                local ok, name = pcall(function() return definition and definition:get_full_name() end)
                return ok and name or nil
            end
            local blocked = head_metrics.blocked
            blocked[#blocked + 1] = {npc_id = entry.npc_id, generation = entry.scene_generation,
                reason = reason, direct_reason = direct_reason, direct_type = type_name(direct_type),
                worker_type = type_name(worker_type)}
            if #blocked > 32 then table.remove(blocked, 1) end
        end
        return false, reason
    end

    local function address(object)
        if not object then return nil end
        local ok, value = pcall(function() return object:get_address() end)
        if ok and type(value) == "number" and value > 0 and value % 1 == 0 then return value end
        return nil
    end

    -- 使用当前游戏枚举的常量值，不混用普通枚举与 FixedID，也不猜测数值。
    local function constants()
        if enum_values ~= nil then return enum_values end
        local ok, values = pcall(function()
            local function value(kind, name)
                local definition = assert(safe_sdk_type(kind), "enum type unavailable")
                local field = assert(definition:get_field(name), "enum field unavailable")
                local result = field:get_data(nil)
                assert(type(result) == "number" and result == result and result % 1 == 0, "invalid enum value")
                return result
            end
            return {
                species = value("app.NpcDef.SPECIES", "RYUJIN"),
                normal = value("app.NpcDef.SKELETON_TYPE", "RYUJIN_NML"),
                small = value("app.NpcDef.SKELETON_TYPE", "RYUJIN_SML")
            }
        end)
        enum_values = ok and values or false
        return enum_values
    end

    local function joint(transform, name)
        local object = read(transform, "getJointByName", name)
        if object and read(object, "get_Valid") == true then return object end
        return nil
    end

    function helper.select_small_sole(data, already_bound, root, state, entry)
        local selected, reason = helper.select_neck_resource("RYUJIN_SML", root, data, state, entry, resource.small_native_basis)
        local native, native_path = helper.read_small_basis(root, state)
        if native then entry.small_native_sockets = native.sockets end
        if reason == "private_resource_retained" and data.FixBone ~= false then
            -- 同一骨架可复用，换下来的装备已退役，新装备仍要重建自己的蒙皮映射。
            local helpers = copy_table(selected)
            helpers.FixBone = data.FixBone
            return selected, helpers
        end
        if native then
            return select_heel(selected, data.FbxPath, native_path, function(name) return native.names[name] == true end)
        end
        -- 未取得原生快照时，不能把已经挂上的作者骨架当成原生骨架。
        if already_bound then return select_heel(selected, data.FbxPath, state.resource_path) end
        local transform = get_transform(root)
        return select_heel(selected, data.FbxPath, state.resource_path, function(name)
            return joint(transform,name) ~= nil
        end)
    end

    function helper.upgrade_small_sole(data, native, native_path)
        return select_heel(data, data.FbxPath, native_path, function(name) return native.names[name] == true end)
    end

    -- 原链与标签交叉检查；目标链仍由原有延后任务在引擎提交后独立验证。
    local function source_legs(transform, profile)
        local chain = profile == "RYUJIN_NML" and { "Thigh", "Knee", "Shin", "Foot", "Toe" }
            or { "Thigh", "Shin", "Foot", "Toe" }
        for _, side in ipairs({ "L", "R" }) do
            if joint(transform, side .. "_Instep") then return false end
            if profile == "RYUJIN_SML" and joint(transform, side .. "_Knee") then return false end
            local previous
            for _, suffix in ipairs(chain) do
                local name = side .. "_" .. suffix
                local current = joint(transform, name)
                if not current or previous and read(read(current, "get_Parent"), "get_Name") ~= previous then
                    return false
                end
                previous = name
            end
        end
        return true
    end

    local small_bases, small_roots, small_generation = {}, {}, scene_generation
    function helper.read_small_basis(root, state)
        local motion, skeleton = address(state.motion), address(state.custom_skeleton)
        local root_id = address(root)
        if not motion or not skeleton or not root_id then return end
        if small_generation ~= scene_generation then
            small_roots, small_generation = {}, scene_generation
        end
        local witness = small_roots[root_id]
        if witness and witness.motion == motion and witness.skeleton == skeleton then
            return small_bases[witness.path], witness.path
        end
        local original = API.original_npc_bone_path(root, state.motion, state.custom_skeleton)
        local native_path = (original or state.resource_path or ""):lower():gsub("\\", "/"):gsub("^@", "")
            :gsub("%.fbxskel%.%d+$", ".fbxskel")
        if native_path == "" then return end
        local basis = small_bases[native_path]
        if not basis then
            local transform = get_transform(root)
            local epoch = read(state.motion, "get_SkeletonConstructCount")
            if type(epoch) ~= "number" or read(state.motion, "get_JointsConstructed") ~= true
                or not source_legs(transform, "RYUJIN_SML") then return end
            basis = heel.capture_native_basis(transform, read)
            if not basis or read(state.motion, "get_JointsConstructed") ~= true
                or read(state.motion, "get_SkeletonConstructCount") ~= epoch
                or address(get_transform(root)) ~= address(transform) then return end
            small_bases[native_path] = basis
        end
        small_roots[root_id] = {motion=motion, skeleton=skeleton, path=native_path}
        return basis, native_path
    end

    -- 仅补原骨架缺失的小指，不覆盖已有小指动画；两侧无名指必须完整。
    local function source_fingers(transform)
        for _, side in ipairs({ "L", "R" }) do
            local previous = side .. "_Palm"
            if not joint(transform, previous) then return false end
            for index = 1, 3 do
                if joint(transform, side .. "_PinkyF" .. index) then return false end
                local name = side .. "_RingF" .. index
                local current = joint(transform, name)
                if not current or read(read(current, "get_Parent"), "get_Name") ~= previous then return false end
                previous = name
            end
        end
        return true
    end

    function helper.cached_profile(candidate, state, entry)
        local family = entry and entry.nonhuman_family
        if not family or not family.ik_asset or not state then return nil end
        if family.generation == scene_generation and family.root == address(candidate.obj)
            and family.motion == address(state.motion) and family.skeleton == address(state.custom_skeleton) then
            return family.profile
        end
    end

    local admission = rawget(_G, "WMPNpcAdmission") or {}
    local function disabled_ids(settings)
        local result = {}
        for id, disabled in pairs(type(settings.disabled_ids) == "table" and settings.disabled_ids or {}) do
            if disabled == true and type(id) == "string" and id:match("^NPC%d%d%d_%d%d_%d%d%d$") then
                result[id] = true
                if id == "NPC101_00_003" or id == "NPC101_00_004" then
                    result.NPC101_00_003, result.NPC101_00_004 = true, true
                end
            end
        end
        return result
    end
    admission.disabled_ids = disabled_ids(admission)
    local small_foot_pose = admission.small_foot_pose
    function helper.configure_admission(settings)
        if type(settings) ~= "table" then return false, "invalid_admission" end
        admission = { enabled = settings.enabled ~= false, wyverian_enabled = settings.wyverian_enabled ~= false,
            small_wyverian_enabled = settings.small_wyverian_enabled ~= false,
            disabled_ids = disabled_ids(settings) }
        return true, "next_load"
    end

    function helper.event_admitted(entry, creator, root, visual, result_creator)
        if entry.wmp_admitted ~= nil then return entry.wmp_admitted end
        if not entry.npc_id then
            local strict = next(admission.disabled_ids) ~= nil
            if strict and entry.wmp_id_retry and normal_runtime_clock() < entry.wmp_id_retry then return false end
            entry.npc_id = API.event_npc_id(creator, root, visual, result_creator, strict)
            if strict and not entry.npc_id then
                -- An alias cannot disprove a disabled identity. Retry only at the existing inspection cadence.
                entry.wmp_id_retry = normal_runtime_clock() + (tonumber(config.inspect_interval) or 1.0)
                return false
            end
            entry.wmp_id_retry = nil
        end
        return helper.admitted(entry, visual)
    end

    local function admission_context(character)
        local context = read(character, "get_NpcContext")
        if context then return context end
        -- 部分常驻 NPC 的 Character 不直接暴露上下文。从现役控制器核对同一角色后读取。
        local root = get_game_object_quiet(character)
        local core = root and get_component(root, "app.NpcCharacterCore")
        if not core or not same_runtime_object(read(core, "get_GameObject"), root) then return end
        local access = read(core, "get_Access")
        if not access or not same_runtime_object(read(access, "get_Character"), character) then return end
        local controller = read(read(access, "get_NpcEntity"), "get_VisualController")
        local _, owner = safe_field(controller, "_Owner")
        local _, owner_access = safe_field(controller, "_Access")
        local _, destroying = safe_field(controller, "_IsDestroy")
        if destroying ~= false or not same_runtime_object(owner, root)
            or not same_runtime_object(owner_access, access) then return end
        local holder = read(access, "get_ContextHolder")
        if read(holder, "get_Valid") ~= true or read(holder, "get_IsDestroyed") ~= false then return end
        context = read(holder, "get_Npc")
        local _, fixed = safe_field(context, "NpcID_Fixed")
        return type(fixed) == "number" and context or nil
    end

    function helper.admitted(entry, visual)
        if entry.wmp_admitted ~= nil then return entry.wmp_admitted end
        local allowed = admission.enabled ~= false
        local context
        if allowed and next(admission.disabled_ids) then
            local id = entry.npc_id
            if not id then
                local now = normal_runtime_clock()
                if entry.wmp_id_retry and now < entry.wmp_id_retry then return false end
                entry.wmp_id_retry = now + (tonumber(config.inspect_interval) or 1.0)
                context = admission_context(entry.character)
                local _, fixed = safe_field(context, "NpcID_Fixed")
                id = fixed and build_npc_id_value_map("app.NpcDef.ID_Fixed")[fixed]
                if not id then return false end
                entry.npc_id, entry.wmp_id_retry = id, nil
                entry.wmp_context_npc_id = id
            end
            allowed = not admission.disabled_ids[id]
        end
        if allowed and (admission.wyverian_enabled == false or admission.small_wyverian_enabled == false) then
            local now = normal_runtime_clock()
            if entry.wmp_admission_retry and now < entry.wmp_admission_retry then return false end
            entry.wmp_admission_retry = now + (tonumber(config.inspect_interval) or 1.0)
            local values = constants()
            if not values then return false end
            local species
            if visual then
                species = read(visual, "get_Species")
            else
                context = context or admission_context(entry.character)
                local found
                found, species = safe_field(context, "Species")
                if not found then return false end
                if context and not entry.wmp_context_npc_id then
                    local _, fixed = safe_field(context, "NpcID_Fixed")
                    local id = fixed and build_npc_id_value_map("app.NpcDef.ID_Fixed")[fixed]
                    if id then entry.wmp_context_npc_id, entry.npc_id = id, id end
                end
            end
            if species == nil then return false end
            if species == values.species then
                allowed = admission.wyverian_enabled ~= false
                if allowed and admission.small_wyverian_enabled == false then
                    local skeleton
                    if visual then
                        skeleton = read(visual, "get_SkeletonType")
                    else
                        local found
                        found, skeleton = safe_field(context, "SkeletonType")
                        if not found then return false end
                    end
                    if skeleton == nil then return false end
                    if skeleton == values.small then
                        local npc_id = entry.npc_id or read_npc_id(entry.character, get_game_object(entry.character))
                        allowed = npc_id == "NPC201_00_035"
                    end
                end
            end
        end
        -- Admission is fixed for this native lifetime. Settings never interrupt
        -- an already committed skeleton half-way through its finishing work.
        entry.wmp_admitted = allowed
        entry.wmp_small_foot_pose = small_foot_pose
        entry.wmp_admission_retry = nil
        return allowed
    end

    function helper.enabled()
        return admission.enabled ~= false
    end

    function helper.can_take_owned_wyverian(entry)
        if entry.wmp_owned_family ~= nil then return entry.wmp_owned_family end
        local values = constants()
        local context = values and read(entry.character, "get_NpcContext")
        if not context then return false end
        local valid, species = safe_field(context, "Species")
        if not valid then return false end
        entry.wmp_owned_family = species == values.species
        return entry.wmp_owned_family
    end

    -- Called only when UBS prepares a rig. The ordinary WMP policy
    -- determines which native Wyverian instances keep their own controller.
    function API.owns_wyverian_rig(root, npc_id)
        if not config.enabled or config.auto_apply_bone == false or config.mode ~= "api_fix_bone" then return false end
        local values = constants()
        local character = values and get_component(root, "app.NpcCharacter")
        if not character or not same_runtime_object(read(character, "get_GameObject"), root) then return false end
        local context = read(character, "get_NpcContext")
        if not context then return false end
        local species_ok, species = safe_field(context, "Species")
        local skeleton_ok, skeleton = safe_field(context, "SkeletonType")
        if not species_ok or species ~= values.species or not skeleton_ok
            or (skeleton ~= values.normal and skeleton ~= values.small) then return false end
        local entry = registered[tostring(character)]
        local accepted = helper.admitted(entry or {character = character, npc_id = npc_id})
        if accepted and skeleton == values.small and not scene_transition.active then
            local motion = get_component(root, "via.motion.Motion")
            if motion then
                remember_neck(root, motion)
                local state = probe_candidate_bone_state(root, "root")
                if state then helper.read_small_basis(root, state) end
            end
        end
        return accepted, accepted and entry and entry.ubs_private_skeleton
    end

    function helper.classify(candidate, state, entry)
        -- 子部件不能抢先缓存主角色的分类；只采样当前注册 NPC 根节点。
        if not same_runtime_object(read(entry.character, "get_GameObject"), candidate.obj) then
            return { profile = "unsupported", leg_ok = false, fingers_ok = false, reason = "not the NPC root" }
        end
        local root_id, motion_id, skeleton_id = address(candidate.obj), address(state.motion), address(state.custom_skeleton)
        if not root_id or not motion_id or not skeleton_id then
            return { profile = "unsupported", leg_ok = false, fingers_ok = false, reason = "native identity unavailable" }
        end
        local cached = entry.nonhuman_family
        if cached and cached.root == root_id and cached.motion == motion_id and cached.skeleton == skeleton_id
            and cached.generation == scene_generation then return cached end
        -- 准备失败后原生对象可能更换；不可让旧龙人标签授权一个新的角色实例。
        -- 不把资源路径作为失效条件：同实例换骨成功后路径本来就应改变。
        local result = { profile = "unsupported", leg_ok = false, fingers_ok = false, reason = "native tags unavailable",
            root = root_id, motion = motion_id, skeleton = skeleton_id, generation = scene_generation }
        entry.nonhuman_family = result
        metrics.inspected = metrics.inspected + 1
        local values = constants()
        local context = values and read(entry.character, "get_NpcContext")
        if context then
            local species_ok, species = safe_field(context, "Species")
            local skeleton_ok, skeleton = safe_field(context, "SkeletonType")
            if species_ok and type(species) == "number" then result.species = species end
            if skeleton_ok and type(skeleton) == "number" then result.skeleton_type = skeleton end
            if species_ok and skeleton_ok and species == values.species
                and (skeleton == values.normal or skeleton == values.small) then
                result.profile = skeleton == values.normal and "RYUJIN_NML" or "RYUJIN_SML"
                result.ik_asset = skeleton == values.normal and "NpcIkLeg_Ryujin.ikleg2" or "NpcIkLeg_RyujinSmall.ikleg2"
                local transform = get_transform(candidate.obj)
                if transform and read(state.motion, "get_JointsConstructed") == true then
                    result.leg_ok = source_legs(transform, result.profile)
                    result.fingers_ok = source_fingers(transform)
                    result.reason = "native tags and original joint topology checked"
                else
                    result.reason = "original joints unavailable; no speculative correction"
                end
                metrics.eligible = metrics.eligible + 1
            else
                result.reason = "species/skeleton family not supported"
            end
        end
        if not result.leg_ok and not result.fingers_ok then metrics.skipped = metrics.skipped + 1 end
        -- 报告只保留最近十六份纯标量，不保存 Context/Joint，不主动写盘。
        local row = { npc_id = tostring(entry.npc_id), generation = scene_generation }
        for key, value in pairs(result) do row[key] = value end
        metrics.recent[#metrics.recent + 1] = row
        if #metrics.recent > 16 then table.remove(metrics.recent, 1) end
        bs_log("[NonhumanFamily] " .. row.npc_id .. " " .. result.profile .. " " .. result.reason)
        return result
    end

    -- 只在原始腿骨已不在、目标骨架已提交时恢复收尾；新加载和稳态不多查关节。
    local reload = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcReloadRepair.lua"))()
    helper.choose_repair = reload.choose
    helper.prepare_resume = reload.new({
        classify = function(...) return helper.classify(...) end,
        path = resource_path_from_bone_data,
        normalized = function(path) return tostring(path or ""):gsub("\\", "/"):lower():gsub("^@", ""):gsub("%.%d+$", "") end,
        owns_previous_bone = function(root, state, entry) return API.owns_previous_npc_bone(root, state, entry) end,
        current_name = function(path, profile)
            if profile == "RYUJIN_NML" then return helper.adult_sole_resource(path) end
            return heel.current_name(path) or resource.private_name(path, "WMP_Neck_r114_")
        end,
        select_neck = helper.select_neck_resource,
        read = read, transform = get_transform,
        joint = function(transform, name) return read(transform, "getJointByName", name) end,
        owner_valid = function(candidate, state, entry)
            local cached = entry and entry.nonhuman_family
            return config.enabled and config.auto_apply_bone ~= false and config.mode == "api_fix_bone"
                and not scene_transition.active and not normal_runtime_menu_suspended
                and not entry.player_character_rejected and entry.scene_generation == scene_generation
                and registered[entry.registration_key] == entry and cached
                and cached.generation == scene_generation and cached.root == address(candidate.obj)
                and cached.motion == address(state.motion) and cached.skeleton == address(state.custom_skeleton)
                and same_runtime_object(read(entry.character, "get_GameObject"), candidate.obj)
        end,
    })

    return helper
end)()

-- =============================================================================
-- 非人类适配就绪等待：复用普通注册表、运行时钟和暂停入口
-- =============================================================================
-- 短时就绪检查耗尽后降频，不把尚未就绪记作永久失败；不保存原生对象。
-- 加载时旧 entry 随正常场景隔离丢弃，菜单期间时钟冻结，成功后不再进入。
local nonhuman_retry = (function()
    local helper = {}

    function helper.ready(plan, now)
        return plan ~= nil and config.enabled and not scene_transition.active
            and not normal_runtime_menu_suspended and now >= plan.next_check
    end

    -- 使用原有检查间隔作为低频下限；配置异常时也不能形成逐帧轮询。
    local function slow_interval()
        local value = tonumber(config.inspect_interval) or 1.0
        if value ~= value or value == math.huge or value == -math.huge then value = 1.0 end
        return math.max(0.5, value)
    end

    function helper.defer(plan, state, detail, now, limit, checks)
        local slow = checks >= limit
        plan.next_check = now + (slow and slow_interval() or 0.05)
        state.status, state.detail = "pending", tostring(detail or "not ready")
        state.checks, state.retry_mode = plan.checks, slow and "throttled" or "initial"
    end

    -- 待办的下次检查时间沿用各自的计划。IK 完成前，脚掌只能等待同一腿部计划。
    -- 装备和原生构建仍可能在下一帧就绪，由原有入口逐帧跟进。
    function helper.next_due(entry, due)
        if entry.pending_target or entry.outfit_refresh_task then return nil end
        local legs = entry.nonhuman_ik_pending or entry.nonhuman_forefoot_pending
        local head, fingers, aux = entry.adult_head_pending, entry.nonhuman_fingers_pending, entry.human_aux_pending
        if not (legs or head or fingers or aux) then return nil end
        if legs then due = math.min(due, legs.next_check) end
        if head then due = math.min(due, head.next_check) end
        if fingers then due = math.min(due, fingers.next_check) end
        if aux then due = math.min(due, aux.next_check) end
        return due
    end
    return helper
end)()

-- =============================================================================
-- 普通场景龙人腿部 IK：等待目标骨链真正提交后修正当前实例
-- =============================================================================
-- 沿用注册表和加载暂停；成功后不再检查，不进入艺术馆或结算分支。
-- 新建 holder/layer 不进入 Lua 包装缓存；原生模块在一次调用内持有、交付并释放。
-- 这里只缓存函数，不缓存场景对象或资源，也不新增回调。
local nonhuman_resources = (function()
    local exports, load_errors = {}, {}
    return function(kind, root, component, count)
        if load_errors[kind] then error(load_errors[kind]) end
        if not exports[kind] then
            local ok, result = pcall(function()
                assert(_VERSION == "Lua 5.4", "Lua 5.4 required")
                local probe = assert(API.native("wmp_resource_probe"))
                assert(probe(0x42534638, 0, 0, 0, 0, 0, 0) == 1, "native resource ABI refused")
                if kind == "fingers" then
                    -- Optional before dispatch only; a missing export must not poison IK.
                    local optional = API.native("wmp_resource_fingers_helpers")
                    if optional then return optional end
                end
                return assert(API.native("wmp_resource_" .. kind))
            end)
            if not ok then load_errors[kind] = tostring(result); error(load_errors[kind]) end
            exports[kind] = result
        end
        return exports[kind](0x42534638, root, component, count or 0, 0, 0, 0)
    end
end)()

local nonhuman_ik = (function()
    local helper = {}
    local destination = "Motion/NPC/Decorate/IkLeg/NpcIkLeg_Default.ikleg2"
    local max_checks, max_setup_checks, retry_interval = 12, 4, 0.05
    local metrics = { prepared = 0, applied = 0, skipped = 0, errors = 0, checks = 0, assigned = 0, recent = {} }
    performance.nonhuman_ik = metrics
    local retarget = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcWyverianLegs.lua"))()

    local function normalized(path)
        return tostring(path or ""):gsub("\\", "/"):lower():gsub("^@", ""):gsub("%.%d+$", "")
    end

    local function read(object, method, ...)
        if not object then return nil end
        local ok, value = safe_call(object, method, ...)
        if ok then return value end
        return nil
    end

    local function resource_path(component, method)
        return read(read(component, method), "get_ResourcePath")
    end

    -- get_address 是 REFramework 的 Lua 绑定，不是可用 obj:call 反射的游戏方法。
    -- tostring(obj) 是 Lua 包装身份，跨帧可变；不可把它当作原生指针的回退值。
    local function native_address(object)
        if not object then return nil end
        local ok, value = pcall(managed.address, object)
        if ok and type(value) == "number" and value > 0 and value % 1 == 0 then return value end
        return nil
    end
    local native_leg_env = {
        address = native_address, component = get_component, read = read, call = safe_call,
        vector = Vector3f.new, with_backend_rig = API.with_backend_rig,
        load = API.native,
    }
    local apply_retarget = retarget.new(native_leg_env)
    API.release_npc_retarget = retarget.new_release(native_leg_env)
    native_leg_env.prepare_placement = nonhuman_family.prepare_adult_placement
    -- 每次复查仍读取当前的两个约束层、控制模式和足部位置。
    local check = API.native("wmp_ground_current")
    if check and type(sdk.to_ptr) == "function" then
        native_leg_env.check = function(object, ...)
            if type(object) == "userdata" then return check(sdk.to_ptr(object), ...) end
        end
    end
    local apply_adult_support = retarget.new_support(native_leg_env)
    if re and re.on_script_reset then
        re.on_script_reset(function()
            if scene_transition.active then return end
            for _, entry in pairs(registered) do
                if entry.retire_adult_support then entry.retire_adult_support() end
            end
        end)
    end

    performance.adult_forward = {}

    function helper.forward_enabled(value)
        if scene_transition.active then return end
        for _, entry in pairs(registered) do
            local binding = entry.adult_support
            if binding and binding.forward and entry.scene_generation == scene_generation
                and is_valid_managed_object(entry.character) then
                local root = read(entry.character,"get_GameObject")
                if is_valid_managed_object(root) then binding.forward(root, value) end
            end
        end
    end

    -- 报告只存字符串和计数，最多十六条，不保留场景对象或主动写磁盘。
    local function record(entry, profile, status, detail, plan)
        entry.nonhuman_ik_pending = nil
        entry.nonhuman_ik = { profile = profile, status = status, detail = tostring(detail or ""),
            retarget_ready = status == "applied" and plan and plan.retarget_ready or nil,
            retarget_rig = status == "applied" and plan and plan.retarget_rig or nil,
            component = plan and plan.component or nil,
            motion_epoch = status == "applied" and plan and plan.motion_epoch or nil }
        local item = {
            generation = scene_generation, npc_id = tostring(entry.npc_id or ""),
            profile = profile, status = status, detail = tostring(detail or "")
        }
        metrics.recent[#metrics.recent + 1] = item
        if #metrics.recent > 16 then table.remove(metrics.recent, 1) end
        if status == "applied" then metrics.applied = metrics.applied + 1
        elseif status == "error" then metrics.errors = metrics.errors + 1
        else metrics.skipped = metrics.skipped + 1 end
        bs_log("[NonhumanIK] " .. item.npc_id .. " " .. status .. " " .. item.detail)
    end

    -- 原始就绪样本已经由普通路径最终重取并校验；此处不额外遍历场景或部件树。
    function helper.prepare(candidate, state, entry, bone_data, body_id)
        if not state or not entry or entry.nonhuman_ik or not config.enabled
            or config.mode ~= "api_fix_bone" or config.auto_apply_bone == false
            or scene_transition.active or normal_runtime_menu_suspended
            or entry.scene_generation ~= scene_generation or bone_data.FixBone == false then
            return nil
        end
        local source_path = normalized(state.resource_path)
        local family = nonhuman_family.classify(candidate, state, entry)
        local profile, expected = family.profile, family.ik_asset
        if not expected then return nil end
        local resume = not family.leg_ok and nonhuman_family.prepare_resume(candidate, state, entry, bone_data)
        -- UBS may have attached the authored skeleton before our first update.
        -- The live native species and exact IkLeg2 below still identify the source.
        local backend_base = API.matches and API.matches(state.resource_path, resource_path_from_bone_data(bone_data))
        if not family.leg_ok and not resume and not backend_base then
            record(entry, profile, "skipped", "native tag/source leg topology mismatch")
            return nil
        end
        if not same_runtime_object(read(entry.character, "get_GameObject"), candidate.obj) then
            record(entry, profile, "skipped", "IK candidate is not the registered NPC root")
            return nil
        end
        local desired = resource_path_from_bone_data(resume and resume.repair_data or bone_data)
        if not desired or normalized(desired) == source_path and not resume and not backend_base then
            record(entry, profile, "skipped", "no distinct target skeleton")
            return nil
        end
        local component = get_component(candidate.obj, "via.motion.IkLeg2")
        local path = resource_path(component, "get_IkLeg2Asset")
        if not path then
            record(entry, profile, "skipped", "native IkLeg2 asset unavailable")
            return nil
        end
        local assigned = normalized(path) == normalized(destination)
        if assigned and not resume and not API.owns_npc_ik(candidate.obj, component, path) then
            record(entry, profile, "skipped", "already uses human IK; check old Core overrides")
            return nil
        end
        local expected_path = "@Motion/NPC/Decorate/IkLeg/" .. expected
        if not assigned and normalized(path) ~= normalized(expected_path) then
            record(entry, profile, "skipped", "unexpected native IK: " .. tostring(path))
            return nil
        end
        local candidate_address = native_address(candidate.obj)
        local motion_address = native_address(state.motion)
        local skeleton_address = native_address(state.custom_skeleton)
        local component_address = native_address(component)
        if not candidate_address or not motion_address or not skeleton_address or not component_address then
            record(entry, profile, "skipped", "native component address unavailable; no display-text fallback")
            return nil
        end
        metrics.prepared = metrics.prepared + 1
        -- 延后任务只保存标量身份；场景对象仍由原有 registered 缓存统一管理。
        return {
            profile = profile, candidate = candidate_address,
            component = component_address, motion = motion_address,
            skeleton = skeleton_address, desired = normalized(desired),
            original_ik_path = path, original_ik_ready = not assigned and read(component, "get_Setuped") == true,
            generation = scene_generation,
            dictionary = dictionary_generation, checks = 0, next_check = 0,
            resume = resume or nil, assigned = assigned or nil,
            retarget_sex = retarget.sex(profile, body_id, entry.npc_id),
            source_skeleton = resource_path_from_bone_data(bone_data),
        }
    end

    function helper.retarget(plan, data)
        plan.desired = normalized(resource_path_from_bone_data(data))
    end

    -- 检查当前实例的完整父链，不能只凭目标文件名推断它一定属于人类骨架。
    local function human_leg_chain(candidate)
        local transform = get_transform(candidate)
        if not transform then return false, "missing current Transform" end
        for _, side in ipairs({ "L", "R" }) do
            local previous
            for _, suffix in ipairs({ "Thigh", "Knee", "Shin", "Foot", "Instep", "Toe" }) do
                local name = side .. "_" .. suffix
                local joint = read(transform, "getJointByName", name)
                if not joint or read(joint, "get_Valid") ~= true then return false, "missing joint " .. name end
                if previous and read(read(joint, "get_Parent"), "get_Name") ~= previous then
                    return false, "unexpected parent " .. name
                end
                previous = name
            end
        end
        for _, name in ipairs({ "COG", "Ground_Angle" }) do
            local joint = read(transform, "getJointByName", name)
            if not joint or read(joint, "get_Valid") ~= true then return false, "missing IK joint " .. name end
        end
        return true
    end

    -- setter 只换资源并标记待构建；不能在 fix_bone 返回的同一调用里判定永久缺骨。
    function helper.finish(plan, bone_ok, entry)
        if not plan or not bone_ok then return end
        entry.nonhuman_ik_pending = plan
        entry.nonhuman_ik = { profile = plan.profile, status = "pending", detail = "waiting for native skeleton commit" }
    end

    local head_not_ready = {
        controller_unavailable = true,
        controller_type_mismatch = true,
        controller_bind_reentered = true,
    }

    local function motion_epoch(motion)
        local value = motion and read(motion, "get_SkeletonConstructCount")
        if type(value) == "number" and value >= 0 and value % 1 == 0 then return value end
    end

    function helper.queue_adult_head(candidate, entry, bone_data)
        if bone_data.FixBone == false then return end
        local root = native_address(candidate)
        local desired = resource_path_from_bone_data(bone_data)
        if not (root and desired) then return end
        -- The neck needs a committed body skeleton. Leg2 may finish later or use a different asset.
        entry.adult_head_root, entry.adult_head_body = root, nil
        entry.adult_head_pending = {
            root = root, desired = normalized(desired),
            dictionary = dictionary_generation, checks = 0, next_check = 0,
        }
    end

    function helper.update_head(entry, now)
        local pending = entry.adult_head_pending
        if not nonhuman_retry.ready(pending, now) then return end
        if config.mode ~= "api_fix_bone" or config.auto_apply_bone == false
            or dictionary_generation ~= pending.dictionary then
            entry.adult_head_pending = nil
            return
        end
        -- Only the still-live owner of the committed skeleton can finish this binding.
        if now - entry.last_seen > (tonumber(config.readiness_recent_seen_window) or 0.5) then
            pending.next_check = now + 0.5
            return
        end
        local root = read(entry.character, "get_GameObject")
        if not is_valid_managed_object(root) then
            pending.next_check = now + 0.5
            return
        end
        if native_address(root) ~= pending.root then
            entry.adult_head_pending = nil
            return
        end
        if pending.desired then
            local motion = get_component(root, "via.motion.Motion")
            local skeleton = get_component(root, "via.motion.CustomSkeleton")
            if not motion or not skeleton or read(motion, "get_JointsConstructed") ~= true
                or normalized(resource_path(skeleton, "get_SkeletonResourceHandle")) ~= pending.desired then
                pending.checks = pending.checks + 1
                pending.next_check = now + (pending.checks < max_setup_checks and retry_interval or 0.5)
                return
            end
            -- Keep the committed body's identity even when there is no leg plan.
            entry.adult_head_body = {
                motion = native_address(motion), skeleton = native_address(skeleton),
                motion_epoch = motion_epoch(motion),
            }
            pending.desired, pending.checks = nil, 0
        end
        local retry = pending.first_unavailable and pending or nil
        if retry then pending.checks = pending.checks + 1 end
        local bound, reason = nonhuman_family.bind_adult_head(root, entry, retry)
        if bound or not head_not_ready[reason] then
            entry.adult_head_pending = nil
            return
        end
        pending.first_unavailable = pending.first_unavailable or reason
        pending.next_check = now + (pending.checks < max_setup_checks and retry_interval or 0.5)
    end

    local function bind_head(root, entry, dictionary, now)
        local bound, reason = nonhuman_family.bind_adult_head(root, entry)
        if not bound and head_not_ready[reason] then
            entry.adult_head_pending = {
                root = entry.adult_head_root, dictionary = dictionary,
                checks = 0, next_check = now + retry_interval, first_unavailable = reason,
            }
            return "pending"
        end
        entry.adult_head_pending = nil
        return bound and "bound" or "unavailable"
    end

    local function component_replaced(root, type_name, previous)
        if not previous then return false end
        local address = native_address(get_component(root, type_name))
        return address ~= nil and address ~= previous
    end

    function helper.refresh_bound_instance(entry, now, expected_root, family)
        if config.mode ~= "api_fix_bone" or config.auto_apply_bone == false
            or scene_transition.active or normal_runtime_menu_suspended
            or now - entry.last_seen > (tonumber(config.readiness_recent_seen_window) or 0.5) then
            return false
        end
        local root = managed.read(entry.character, "get_GameObject")
        local id = is_valid_managed_object(root) and native_address(root)
        if not id then return false end
        if id ~= expected_root then return true end
        -- A native controller may take over the targets. Restore the original
        -- placement phase at the existing ownership check, without reapplying offsets.
        local placement = entry.adult_support
        if placement and not placement.current(root, true) and placement.restore(root) then
            entry.adult_support = nil
        end

        local legs = entry.nonhuman_ik_pending or entry.nonhuman_ik
        local leg_component = family and family.ik_asset and family.root == id and legs and legs.component
        local head_body = entry.adult_head_body
        local body = leg_component and family or head_body
        if body then
            -- 成功时只跨一次 Lua 边界。部件正在重建或接口不可用时，
            -- 保持旧逻辑，只有看到不同的新组件才重新登记。
            local previous_epoch = (leg_component and legs.motion_epoch)
                or (head_body and head_body.motion == body.motion and head_body.motion_epoch)
            local rig = leg_component and legs.retarget_rig
            local check = API.native("wmp_rig_current")
            local current = check and body.motion and sdk.to_ptr
                and check(sdk.to_ptr(root), body.motion, body.skeleton or nil, leg_component or nil,
                    rig or nil, previous_epoch or nil)
            if not current then
                local motion = body.motion and get_component(root, "via.motion.Motion")
                local motion_id = native_address(motion)
                if motion_id and motion_id ~= body.motion then return true end
                local epoch = previous_epoch and motion_epoch(motion)
                if epoch and epoch ~= previous_epoch then return true end
                if component_replaced(root, "via.motion.CustomSkeleton", body.skeleton)
                    or component_replaced(root, "via.motion.IkLeg2", leg_component)
                    or component_replaced(root, "via.motion.RetargetRig", rig) then
                    return true
                end
            end
        end

        -- An accepted body can outlive its HeadCtrl. Reuse the existing inspection
        -- interval. The readiness loop still handles temporarily unavailable controllers.
        if entry.retire_adult_head and not entry.adult_head_pending then
            bind_head(root, entry, dictionary_generation, now)
        end
        return false
    end

    local function complete(plan, candidate, motion)
        local detail = "native_setup=true; checks=" .. plan.checks
        if plan.retarget_sex then
            local ok, result, rig, native_empty = pcall(apply_retarget, candidate, plan.retarget_sex, plan.source_skeleton)
            if ok and result == "no_owned_rig" then
                return "pending", "waiting for native leg retarget rig"
            end
            if ok and result == "scene_busy" then
                plan.retarget_tries = (plan.retarget_tries or 0) + 1
                if plan.retarget_tries < 4 then return "pending", "native leg retarget: scene busy" end
            end
            detail = detail .. "; human_leg_retarget=" .. (ok and result or "call_failed")
            plan.retarget_ready = ok and (result == "applied" or result == "existing_profile")
            plan.retarget_rig = plan.retarget_ready and rig or nil
            if ok and native_empty then API.record_npc_retarget(candidate, rig, plan.retarget_sex) end
        end
        -- Small linked poses already watch their own construction epoch.
        if plan.profile == "RYUJIN_NML" then plan.motion_epoch = motion_epoch(motion) end
        return "applied", detail
    end

    -- 脚底补偿属于装备映射的提交阶段。回退映射或换掉 IK 实例时不能只抬高脚。
    function helper.apply_sole(entry, plan, root, root_transform, component, parts)
        if plan.profile ~= "RYUJIN_NML" then return nil end
        if plan.adult_sole ~= "3" and plan.adult_sole ~= "4" and plan.adult_sole ~= "5" and plan.adult_sole ~= "8" and plan.adult_sole ~= "7" and plan.adult_sole ~= "9" then return nil end
        local binding = entry.nonhuman_ik
        if not binding or not binding.retarget_ready then return "retarget_not_ready" end
        if binding.component ~= native_address(component) then return "ik_changed" end
        if not retarget.contact_admitted(parts) then return "fallback_only" end
        if plan.adult_sole == "4" or plan.adult_sole == "5" or plan.adult_sole == "8"
            or plan.adult_sole == "7" or plan.adult_sole == "9" then
            local measured = plan.adult_sole == "9"
            if measured and plan.measured_lift == nil then return "sole_geometry_unavailable" end
            -- 直接把鞋形投影交给本人的落脚控制器，左右前移与整体抬升一起提交和撤销。
            local shifts = nonhuman_family.adult_forward_offsets(plan.desired)
            local ok, status, lift, timing, placement = pcall(apply_adult_support, root, root_transform, component, managed.read,
                measured and plan.measured_lift or nil, shifts, entry.adult_support)
            if not ok then return "call_failed" end
            if placement and placement ~= entry.adult_support then
                local owner = native_address(root)
                entry.adult_support = placement
                entry.retire_adult_support = function(release)
                    if scene_transition.active or entry.scene_generation ~= scene_generation
                        or not is_valid_managed_object(entry.character) then return end
                    local current = read(entry.character, "get_GameObject")
                    if is_valid_managed_object(current) and native_address(current) == owner then
                        if release then placement.release(current) else placement.restore(current) end
                    end
                end
            end
            if timing == "last" and (plan.support_attempts or 0) < 3 then
                return "timing_pending", lift, timing
            end
            if shifts then
                local log = performance.adult_forward
                log[#log+1] = {root=plan.root, npc=entry.npc_id, left=shifts.L, right=shifts.R,
                    status=placement and placement.forward and "bound" or timing or status, method="ik_leg_local"}
                if #log > 24 then table.remove(log,1) end
            end
            return status, lift, timing
        end
        local ok, status, lift = pcall(retarget.sole_contact, root_transform,
            component, read, safe_call, Vector3f.new)
        if not ok then return "call_failed" end
        return status, lift
    end

    -- 骨链十二次、setup 四次为短时检查额度；未就绪后降频，成功或身份失效才结束。
    function helper.update(entry, now)
        local plan = entry.nonhuman_ik_pending
        if not nonhuman_retry.ready(plan, now) then return end
        local profile = plan.profile
        plan.checks = plan.checks + 1
        plan.root_only = nil
        if plan.assigned then plan.setup_checks = (plan.setup_checks or 0) + 1 end
        metrics.checks = metrics.checks + 1
        plan.next_check = now + retry_interval
        local ok, status, detail = pcall(function()
            if not config.enabled or scene_transition.active or normal_runtime_menu_suspended
                or config.auto_apply_bone == false or config.mode ~= "api_fix_bone"
                or scene_generation ~= plan.generation or entry.scene_generation ~= plan.generation
                or dictionary_generation ~= plan.dictionary or entry.player_character_rejected
                or registered[entry.registration_key] ~= entry then
                return "skipped", "lifecycle/configuration changed before IK commit"
            end
            local recent_window = tonumber(config.readiness_recent_seen_window) or 0.5
            if now - entry.last_seen > recent_window then
                return "pending", "NPC no longer recently updated; no IK write"
            end
            local candidate = read(entry.character, "get_GameObject")
            if not is_valid_managed_object(candidate) then
                return "skipped", "current root is unavailable or invalid"
            end
            local current_address = native_address(candidate)
            if current_address ~= plan.candidate then
                return "skipped", "native root changed: expected=" .. tostring(plan.candidate)
                    .. "; current=" .. tostring(current_address)
            end
            local motion = get_component(candidate, "via.motion.Motion")
            local skeleton = get_component(candidate, "via.motion.CustomSkeleton")
            local component = get_component(candidate, "via.motion.IkLeg2")
            if not motion or not skeleton or not component
                or native_address(motion) ~= plan.motion
                or native_address(skeleton) ~= plan.skeleton
                or native_address(component) ~= plan.component
                or not same_runtime_object(read(motion, "get_GameObject"), candidate)
                or not same_runtime_object(read(skeleton, "get_GameObject"), candidate)
                or not same_runtime_object(read(component, "get_GameObject"), candidate) then
                return "skipped", "candidate/component identity changed"
            end
            if normalized(resource_path(skeleton, "get_SkeletonResourceHandle")) ~= plan.desired then
                return "skipped", "target skeleton path not applied"
            end
            local expected_ik = plan.assigned and destination or plan.original_ik_path
            if normalized(resource_path(component, "get_IkLeg2Asset")) ~= normalized(expected_ik) then
                return "skipped", "native IK changed during bone application"
            end
            if read(motion, "get_JointsConstructed") ~= true then return "pending", "target joints not constructed" end
            if plan.assigned then
                local setup = read(component, "get_Setuped")
                if setup ~= true then
                    -- 只更新根节点时，游戏可暂停腿部求解。沿用现有的低频复查，
                    -- 不强制唤醒动作，也不让菜单一直重复提交已换好的模型。
                    if setup == false and not plan.handed_off and entry.npc_bone_input
                        and plan.setup_checks >= max_setup_checks and read(motion, "get_UpdateRootOnly") == true then
                        plan.root_only = true
                        return "pending", "native_motion_root_only"
                    end
                    return "pending", "asset assigned; waiting for native IK setup"
                end
            end
            local chain_ok, chain_error = human_leg_chain(candidate)
            if not chain_ok then
                return plan.assigned and "skipped" or "pending", chain_error
            end
            if plan.assigned then return complete(plan, candidate, motion) end
            -- 已验证的同一实例交给原生辅助器；锁忙沿用原节流，其他失败不重复写入。
            local result = nonhuman_resources("ik", plan.candidate, plan.component)
            if result == 2 then return "pending", "native Scene lock busy; throttled retry" end
            assert(result == 0, "native IK resource guard=" .. tostring(result))
            plan.assigned = true
            metrics.assigned = metrics.assigned + 1
            local applied = resource_path(component, "get_IkLeg2Asset")
            assert(normalized(applied) == normalized(destination), "IK setter readback mismatch")
            API.record_npc_ik(candidate, component, plan.original_ik_path, applied, plan.original_ik_ready)
            if read(component, "get_Setuped") == true then
                return complete(plan, candidate, motion)
            end
            return "pending", "asset assigned; waiting for native IK setup"
        end)
        if not ok then detail, status = tostring(status), "error" end
        if status == "pending" then
            nonhuman_retry.defer(plan, entry.nonhuman_ik, detail, now,
                plan.assigned and max_setup_checks or max_checks,
                plan.assigned and (plan.setup_checks or 0) or plan.checks)
            return
        end
        record(entry, profile, status, detail, plan)
    end

    return helper
end)()

-- =============================================================================
-- 四指原生角色的小指跟随：实例私有约束层，等待目标骨架提交后安装一次
-- =============================================================================
-- 不改原生层，不保留 Joint/Layer 包装，不添加帧回调；只进入普通 NPC 路径。
-- 儿童、老人保留原生 Core；只在已替换的根骨架补缺失肩部辅助驱动。
local human_aux = (function()
    local values, append
    local resource = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcNeckResource.lua"))()
        .with_private_mount(true)
    local cache = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcNeckCache.lua"))()
    local select_legs = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcAdultLegResource.lua"))()
    local leg_metrics = {}
    local select_adult = select_legs.new(resource, cache, cache.files(io), leg_metrics)
    local adult_references = {}
    local function adult_reference(candidate, state)
        local path = tostring(state.resource_path or ""):lower():gsub("\\", "/"):gsub("^@", ""):gsub("%.7$", "")
        -- Read only the native character rig, never a BoneSystem/WMP replacement.
        if not path:match("^art/model/character/[%w_/%-]+%.fbxskel$") then
            local original = API.original_npc_bone_path(candidate.obj, state.motion, state.custom_skeleton)
            local key = original and original:lower():gsub("\\", "/"):gsub("^@", ""):gsub("%.7$", "")
            return key and adult_references[key]
        end
        local reference = adult_references[path]
        if reference then return reference end
        reference = select_legs.reference(get_transform(candidate.obj), function(obj, method, ...)
            local ok, value = safe_call(obj, method, ...)
            if ok then return value end
        end)
        adult_references[path] = reference
        return reference
    end
    local function profile(entry)
        if not values then
            local function constant(kind, name)
                local definition = assert(safe_sdk_type(kind), "human enum unavailable")
                return assert(definition:get_field(name), "human enum field unavailable"):get_data(nil)
            end
            values = { human = constant("app.NpcDef.SPECIES", "HUMAN"),
                child = constant("app.NpcDef.SKELETON_TYPE", "HUMAN_CLD"),
                adult = constant("app.NpcDef.SKELETON_TYPE", "HUMAN_ADL"),
                old = constant("app.NpcDef.SKELETON_TYPE", "HUMAN_OLD") }
        end
        local ok, context = safe_call(entry.character, "get_NpcContext")
        if not ok or not context then return nil end
        local species_ok, species = safe_field(context, "Species")
        local skeleton_ok, skeleton = safe_field(context, "SkeletonType")
        if species_ok and skeleton_ok and species == values.human then
            return skeleton == values.child and "child" or skeleton == values.old and "old"
                or skeleton == values.adult and "adult" or nil
        end
    end
    local helper = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcHumanAux.lua"))().new({
        enabled = function()
            return config.enabled and config.mode == "api_fix_bone" and config.auto_apply_bone ~= false
                and not scene_transition.active and not normal_runtime_menu_suspended
        end,
        profile = profile, component = get_component, desired = resource_path_from_bone_data,
        scene = function() return scene_generation end,
        registered = function(entry) return registered[entry.registration_key] == entry end,
        recent_window = function() return tonumber(config.readiness_recent_seen_window) or 0.5 end,
        retry_interval = function() return tonumber(config.inspect_interval) or 1.0 end,
        append = function(root, component, count, gender)
            if not append then append = assert(API.native("wmp_resource_human_aux")) end
            return append(0x42534638, root, component, count, gender, 0, 0)
        end,
    })
    function helper.select_adult_legs(candidate, state, entry, data)
        if not state or not entry or entry.scene_generation ~= scene_generation
            or config.mode ~= "api_fix_bone"
            or not same_runtime_object(candidate.obj, get_game_object(entry.character)) then return data end
        local ok, selected = pcall(select_adult, data, state.resource_path, function()
            if profile(entry) ~= "adult" then return false end
            local rig = get_component(candidate.obj, "via.motion.RetargetRig")
            local readable, mode = call_any(rig, "get_IkCalcType")
            return readable and mode == 3
        end, function() return adult_reference(candidate, state) end)
        return ok and selected or data
    end
    performance.human_leg_bind = leg_metrics
    performance.human_aux = helper.metrics
    return helper
end)()

local nonhuman_fingers = (function()
    local helper = {}
    local destination = "WildsMakeoverProject/Constraints/WyverianPinky_DSG.jcns"
    local max_checks, retry_interval, max_layers = 12, 0.05, 16
    local metrics = { prepared = 0, applied = 0, skipped = 0, errors = 0, checks = 0, recent = {} }
    performance.nonhuman_fingers = metrics

    local function normalized(path)
        return tostring(path or ""):gsub("\\", "/"):lower():gsub("^@", ""):gsub("%.%d+$", "")
    end

    local function read(object, method, ...)
        if not object then return nil end
        local ok, value = safe_call(object, method, ...)
        if ok then return value end
        return nil
    end

    local function address(object)
        if not object then return nil end
        local ok, value = pcall(function() return object:get_address() end)
        if ok and type(value) == "number" and value > 0 and value % 1 == 0 then return value end
        return nil
    end

    local function path_of(object, method)
        return normalized(read(read(object, method), "get_ResourcePath"))
    end

    local function record(entry, status, detail)
        entry.nonhuman_fingers_pending = nil
        entry.nonhuman_fingers = { status = status, detail = tostring(detail or "") }
        metrics.recent[#metrics.recent + 1] = {
            generation = scene_generation, npc_id = entry.npc_id, status = status,
            detail = tostring(detail or "")
        }
        if #metrics.recent > 16 then table.remove(metrics.recent, 1) end
        if status == "applied" then metrics.applied = metrics.applied + 1
        elseif status == "error" then metrics.errors = metrics.errors + 1
        else metrics.skipped = metrics.skipped + 1 end
        bs_log("[NonhumanFingers] " .. tostring(entry.npc_id) .. " " .. status .. " " .. tostring(detail))
    end

    -- 验证完整父链和有效绑定旋转；原生约束提取 Ring 的相对动作并保留 Pinky 自身初始姿态。
    function helper.prepare(candidate, state, entry, bone_data, resume)
        if not state or not entry or entry.nonhuman_fingers or not config.enabled
            or config.mode ~= "api_fix_bone" or config.auto_apply_bone == false
            or scene_transition.active or normal_runtime_menu_suspended
            or entry.scene_generation ~= scene_generation or bone_data.FixBone == false then return nil end
        local family = nonhuman_family.classify(candidate, state, entry)
        if not family.ik_asset then return nil end
        if not family.fingers_ok and not resume then
            record(entry, "skipped", "native four-finger topology not verified")
            return nil
        end
        local desired = resource_path_from_bone_data(bone_data)
        if not desired or normalized(desired) == normalized(state.resource_path) and not resume then return nil end
        if not same_runtime_object(read(entry.character, "get_GameObject"), candidate.obj) then
            record(entry, "skipped", "candidate is not the registered NPC root")
            return nil
        end
        local component = get_component(candidate.obj, "via.motion.JointConstraints")
        local root, motion, skeleton, constraints = address(candidate.obj), address(state.motion),
            address(state.custom_skeleton), address(component)
        if not root or not motion or not skeleton or not constraints then
            record(entry, "skipped", "native component identity unavailable")
            return nil
        end
        if not same_runtime_object(read(component, "get_GameObject"), candidate.obj) then
            record(entry, "skipped", "constraints owner mismatch")
            return nil
        end
        metrics.prepared = metrics.prepared + 1
        return { root = root, motion = motion, skeleton = skeleton, constraints = constraints,
            desired = normalized(desired), profile = family.profile,
            generation = scene_generation, dictionary = dictionary_generation, checks = 0, next_check = 0 }
    end

    function helper.finish(plan, bone_ok, entry)
        if not plan or not bone_ok then return end
        entry.nonhuman_fingers_pending = plan
        entry.nonhuman_fingers = { status = "pending", detail = "waiting for target finger chain" }
    end

    -- 只验证静止基准，不限制当前手势。目标小指各自的位置、长度始终由原模型保留。
    local function valid_bind_rotation(rotation)
        if not rotation then return false end
        local ok, result = pcall(function()
            local x, y, z, w = rotation.x, rotation.y, rotation.z, rotation.w
            if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" or type(w) ~= "number" then return false end
            local norm = x * x + y * y + z * z + w * w
            -- NaN/Inf/退化四元数均不能进入原生相对旋转计算；不限制正常的初始张开角度。
            return norm == norm and math.abs(norm - 1) < 0.001
        end)
        return ok and result == true
    end

    local function finger_chain(root)
        local transform = get_transform(root)
        if not transform then return false, "missing transform" end
        for _, side in ipairs({ "L", "R" }) do
            local palm = read(transform, "getJointByName", side .. "_Palm")
            if not palm or read(palm, "get_Valid") ~= true then return false, "missing palm " .. side end
            for _, finger in ipairs({ "RingF", "PinkyF" }) do
                local previous = side .. "_Palm"
                for index = 1, 3 do
                    local name = side .. "_" .. finger .. index
                    local joint = read(transform, "getJointByName", name)
                    if not joint or read(joint, "get_Valid") ~= true then return false, "missing joint " .. name end
                    if read(read(joint, "get_Parent"), "get_Name") ~= previous then
                        return false, "unexpected parent " .. name
                    end
                    if not valid_bind_rotation(read(joint, "get_BaseLocalRotation")) then
                        return false, "invalid base rotation " .. name
                    end
                    previous = name
                end
            end
        end
        return true
    end

    -- 保留现有层和重复安装检查；新建层的引用、配置和尾槽回滚全部在原生调用内完成。
    local function append_layer(component, plan)
        local count = read(component, "getLayerCount")
        assert(type(count) == "number" and count >= 1 and count < max_layers and count % 1 == 0, "invalid layer count")
        for index = 0, count - 1 do
            local layer = assert(read(component, "getLayer", index), "original layer unavailable")
            local path = path_of(layer, "get_JointConstraintsAsset")
            if path == normalized(destination)
                or path == "wildsmakeoverproject/constraints/wyverianpinkyarmsfull.jcns"
                or path:match("^wildsmakeoverproject/constraints/wyverianpinkyarm_%x%x%.jcns$") then
                return "applied", "already attached; no additional layer"
            end
        end
        local result = nonhuman_resources("fingers", plan.root, plan.constraints, count)
        if result == 2 then return "pending", "native Scene lock busy; throttled retry" end
        assert(result == 0, "native constraint resource guard=" .. tostring(result))
        return "applied", "native constraint layer attached; index=" .. count
    end

    function helper.update(entry, now)
        local plan = entry.nonhuman_fingers_pending
        if not nonhuman_retry.ready(plan, now) then return end
        plan.checks = plan.checks + 1
        plan.next_check = now + retry_interval
        metrics.checks = metrics.checks + 1
        local ok, status, detail = pcall(function()
            if not config.enabled or config.mode ~= "api_fix_bone" or config.auto_apply_bone == false
                or scene_transition.active or normal_runtime_menu_suspended or entry.player_character_rejected
                or scene_generation ~= plan.generation or entry.scene_generation ~= plan.generation
                or dictionary_generation ~= plan.dictionary or registered[entry.registration_key] ~= entry then
                return "skipped", "lifecycle/configuration changed"
            end
            if now - entry.last_seen > (tonumber(config.readiness_recent_seen_window) or 0.5) then
                return "pending", "NPC no longer recently updated"
            end
            local root = read(entry.character, "get_GameObject")
            if not is_valid_managed_object(root) or address(root) ~= plan.root then return "skipped", "root identity changed" end
            local motion = get_component(root, "via.motion.Motion")
            local skeleton = get_component(root, "via.motion.CustomSkeleton")
            local component = get_component(root, "via.motion.JointConstraints")
            if address(motion) ~= plan.motion or address(skeleton) ~= plan.skeleton
                or address(component) ~= plan.constraints
                or not same_runtime_object(read(motion, "get_GameObject"), root)
                or not same_runtime_object(read(skeleton, "get_GameObject"), root)
                or not same_runtime_object(read(component, "get_GameObject"), root) then
                return "skipped", "component identity/owner changed"
            end
            if path_of(skeleton, "get_SkeletonResourceHandle") ~= plan.desired then
                return "skipped", "target skeleton changed"
            end
            if read(motion, "get_JointsConstructed") ~= true then return "pending", "joints not constructed" end
            local valid, reason = finger_chain(root)
            if not valid then return "pending", reason end
            local status, detail = append_layer(component, plan)
            return status, detail .. "; expression_lod=" .. tostring(read(motion, "get_ExpressionLOD"))
        end)
        if not ok then detail, status = tostring(status), "error" end
        if status == "pending" then
            nonhuman_retry.defer(plan, entry.nonhuman_fingers, detail, now, max_checks, plan.checks)
            return
        end
        record(entry, status, detail)
    end

    return helper
end)()

-- =============================================================================
-- 龙人外观模型前掌：换骨完成期的一次性实例绑定修正
-- =============================================================================
-- 不改 root 姿态、IK、共享资源或既有约束层；没有新 Hook/帧回调。
-- 装备部件各自持有渲染骨架；按实际骨链处理，不假定前掌位于 Body。
-- 骨架后续独立重建可能恢复原生映射，当前实现不添加轮询来维持这些映射。
local nonhuman_forefoot = (function()
    local helper = {}
    -- 前二十次短时确认之后按普通检查间隔降频；只在当前注册对象存活且近期更新时查询。
    local max_checks, interval = 20, 0.05
    local native_apply, native_error, native_inspect, native_check
    local adult_apply, adult_check
    local metrics = { prepared = 0, applied = 0, skipped = 0, errors = 0,
        checks = 0, native_calls = 0, native_checks = 0, carrier_scans = 0,
        partial = 0, recent = {}, lifecycle = "initial_apply_only", scope = "equipment_parts" }
    performance.nonhuman_forefoot = metrics

    local function read(object, method, ...)
        if not object then return nil end
        local ok, value = safe_call(object, method, ...)
        if ok then return value end
        return nil
    end

    local function address(object)
        if not object then return nil end
        local ok, value = pcall(function() return math.tointeger(object:get_address()) end)
        if ok and value and value > 0 then return value end
        return nil
    end

    local function normalized(path)
        return tostring(path or ""):gsub("\\", "/"):lower():gsub("^@", ""):gsub("%.%d+$", "")
    end

    local function path_of(object, method)
        return normalized(read(read(object, method), "get_ResourcePath"))
    end

    local linked, linked_pose
    local function linked_pose_module()
        if not linked_pose then
            linked_pose = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcSmallLinkedPose.lua"))()
        end
        return linked_pose
    end

    local adult_sole_math, adult_sole_binding, adult_contact, measured_soles
    local function load_adult_sole()
        if adult_sole_math then return end
        local prefix = "reframework/autorun/WildsMakeoverProject/"
        adult_sole_math = assert(loadfile(prefix.."NpcAdultSolePose.lua"))()
        adult_sole_binding = assert(loadfile(prefix.."NpcAdultSoleBinding.lua"))()
        adult_contact = assert(loadfile(prefix.."NpcAdultSoleContact.lua"))()
        measured_soles = assert(loadfile(prefix.."NpcAdultMeasuredSoles.lua"))()
    end

    local stock_small_sockets = {
        L = {x=.11299999803304672, y=-.11999999731779099, z=0},
        R = {x=-.11299999803304672, y=-.11999999731779099, z=0},
    }

    local read_linked = managed.read

    -- 只认当前状态中同一项 sol2 公开类型登记。脚本代理或缺少类型资料时沿用原调用。
    local function exact_value(class)
        if type(class) ~= "table" or not debug or not debug.getinfo then return end
        local ok, record = pcall(function() return class.__type end)
        if not ok or type(record) ~= "table" then return end
        local test = rawget(record,"is")
        if type(test) ~= "function" or debug.getinfo(test,"S").what ~= "C" then return end
        return test
    end
    local motion_value = exact_value(REManagedObject)
    -- 借用的地址只用于当前绑定，角色与动作仍由下方 owns_joints 的闭包保活。
    local function prepare_owner(root, motion, transform, epoch, adult)
        local inspect = API.native("wmp_pose_owner")
        if not inspect or type(sdk.to_ptr) ~= "function" then return end
        local obj, animation = sdk.to_ptr(root), sdk.to_ptr(motion)
        local owner
        if not adult then
            owner = sdk.to_ptr(transform)
            if not owner then return end
        end
        local sequence = math.tointeger(epoch)
        if not sequence or not obj or not animation then return end
        return function() return inspect(obj, animation, sequence, owner) end, obj, animation, sequence
    end
    local function linked_runtime()
        if linked then return linked end
        local directory = "reframework/autorun/WildsMakeoverProject/"
        local pose = linked_pose_module()
        local lifecycle = assert(loadfile(directory .. "NpcSmallLinkedRuntime.lua"))()
        local ground = assert(loadfile(directory .. "NpcSmallGroundSit.lua"))()
        local stats = {}
        performance.nonhuman_small_linked = stats
        linked = lifecycle.new(function(root, transform, carrier, sockets, current_carrier, options)
            local motion = get_component(root, "via.motion.Motion")
            if read_linked(motion, "get_JointsConstructed") ~= true then return end
            local epoch = tonumber(read_linked(motion, "get_SkeletonConstructCount"))
            local motion_id, carrier_id = address(motion), address(carrier)
            if not epoch or not motion_id or not carrier_id then return end
            local adult = options.adult_sole
            local prepared, probe, actor, animation, count = pcall(prepare_owner, root, motion, transform, epoch, adult)
            if not prepared then probe = nil end
            local function owns_joints(restoring, shoe)
                if adult and probe and not restoring and not shoe then
                    local active, why = probe()
                    if active ~= nil then return active, why end
                end
                -- 角色退场时，旧 Motion 仍可能报告已构建、代次不变。小型姿态已有自己的根检查。
                if adult then
                    local valid = read_linked(root, "get_Valid")
                    if valid ~= true then return false, valid == false and "retired" or "pending" end
                end
                -- 只在脚踝读空时重新核对这只脚与当前组件。有效角色的瞬时空值等下一帧。
                if shoe and (read_linked(shoe.ankle, "get_Valid") == false
                    or read_linked(shoe.heel, "get_Valid") == false) then return false end
                if restoring and (address(get_component(root, "via.motion.Motion")) ~= motion_id
                    or address(current_carrier()) ~= carrier_id) then return false end
                return read_linked(motion, "get_JointsConstructed") == true
                    and tonumber(read_linked(motion, "get_SkeletonConstructCount")) == epoch
            end
            if options.adult_sole then
                load_adult_sole()
                local tick, reset = adult_sole_binding.new(sdk,read_linked,transform,owns_joints,adult_sole_math,
                    nonhuman_family.adult_sole_reference, {
                        read_bind = API.native("wmp_joint_read_bind"),
                        read = API.native("wmp_joint_read_batch"),
                        rotate_bind = API.native("wmp_joint_rotation_bind"),
                        drive = API.native("wmp_heel_drive"),
                        actor = actor, motion = animation, sequence = count,
                    })
                if tick and tick() == "applied" then return tick,reset end
                return
            end
            options.frame_owner = probe
            options.root_address = managed.address
            -- 仅在本次挂接时获取宿主已登记的批处理接口，未提供时逐关节处理。
            options.joint_read_bind = API.native("wmp_joint_read_bind")
            options.joint_read_batch = API.native("wmp_joint_read_batch")
            options.joint_write_bind = API.native("wmp_joint_write_bind")
            options.joint_rotation_bind = API.native("wmp_joint_rotation_bind")
            options.seated_origin = API.native("wmp_seated_origin")
            options.seated_sample = API.native("wmp_seated_sample")
            options.seated_loop = API.native("wmp_seated_loop_bind")
            options.seated_hands = API.native("wmp_seated_hands")
            options.linked_walk = API.native("wmp_linked_walk")
            options.linked_drive = API.native("wmp_linked_drive")
            options.linked_sit = API.native("wmp_linked_sit")
            options.ground_track = ground
            options.ground_sample = ground.bind(motion, read, stats, true, read_linked, motion_value,
                API.native("wmp_ground_animation"), sdk.to_ptr)
            return pose.bind(sdk, read_linked, root, transform, carrier, sockets, nil, owns_joints, options)
        end, function(entry)
            return entry.scene_generation == scene_generation
                and entry.dictionary_generation == dictionary_generation and not entry.player_character_rejected
                and not entry.lifetime_ended
        end, stats)
        return linked
    end

    function helper.remember_small_sockets(plan, root, resumed, entry)
        if entry.small_native_sockets then
            plan.small_sockets = entry.small_native_sockets
            return
        end
        if resumed then
            -- The original socket is no longer on the loaded replacement after a script reset.
            plan.small_sockets = stock_small_sockets
            return
        end
        local tr = get_transform(root)
        local result = {}
        for _, side in ipairs({"L", "R"}) do
            local joint = read(tr, "getJointByName(System.String)", side .. "_Thigh")
            local p = read(joint, "get_BaseLocalPosition")
            if not p or read(read(joint, "get_Parent"), "get_Name") ~= "Hip" then return end
            result[side] = {x=p.x, y=p.y, z=p.z}
        end
        plan.small_sockets = result
    end

    function helper.update_small_linked()
        if not linked or not linked.has_active() or scene_transition.active or normal_runtime_menu_suspended then return end
        if not config.enabled or config.mode ~= "api_fix_bone" or config.auto_apply_bone == false then
            linked.pause()
            return
        end
        linked.update(config.wmp_measure_load == true, normal_runtime_clock())
    end

    if re and re.on_script_reset then
        re.on_script_reset(function()
            if linked then linked.shutdown(not scene_transition.active) end
        end)
    end

    local function record(entry, status, detail, parts)
        entry.nonhuman_forefoot_pending = nil
        entry.nonhuman_forefoot = { status = status, detail = tostring(detail or ""), parts = parts }
        metrics.recent[#metrics.recent + 1] = { generation = scene_generation,
            npc_id = entry.npc_id, status = status, detail = tostring(detail or ""), parts = parts }
        if #metrics.recent > 16 then table.remove(metrics.recent, 1) end
        if status == "applied" then metrics.applied = metrics.applied + 1
        elseif status == "partial" then metrics.partial = metrics.partial + 1
        elseif status == "error" then metrics.errors = metrics.errors + 1
        else metrics.skipped = metrics.skipped + 1 end
        bs_log("[NonhumanForefoot] " .. tostring(entry.npc_id) .. " " .. status .. " " .. tostring(detail))
    end

    local function get_native()
        if native_apply then return native_apply end
        if native_error then return nil, native_error end
        native_error = "native helper unavailable"
        local ok, result = pcall(function()
            assert(_VERSION == "Lua 5.4", "Lua 5.4 required")
            local probe = assert(API.native("wmp_forefoot_probe"))
            assert(probe(0x42534638, 0, 0, 0, 0, 0, 0) == 8, "native argument ABI refused")
            native_check = assert(API.native("wmp_forefoot_inspect"))
            return assert(API.native("wmp_forefoot_apply"))
        end)
        if not ok then native_error = tostring(result); return nil, native_error end
        native_apply, native_error = result, nil
        return native_apply
    end

    local function adult_operations()
        if adult_check == nil then
            adult_apply = API.native("wmp_adult_forefoot_apply") or false
            adult_check = adult_apply and API.native("wmp_adult_forefoot_inspect") or false
        end
        return adult_check, adult_apply
    end

    -- 与 IK/手指共用已缓存的原生分类，不能按人物名字或身体高度猜龙人。
    function helper.prepare(candidate, state, entry, bone_data, body_id, resume)
        if not state or not entry or entry.nonhuman_forefoot or not config.enabled
            or config.mode ~= "api_fix_bone" or config.auto_apply_bone == false
            or scene_transition.active or normal_runtime_menu_suspended
            or entry.scene_generation ~= scene_generation or bone_data.FixBone == false then return nil end
        local family = nonhuman_family.classify(candidate, state, entry)
        if not family.ik_asset or not family.leg_ok and not resume then return nil end
        local desired = resource_path_from_bone_data(bone_data)
        if not desired or normalized(desired) == normalized(state.resource_path) and not resume then return nil end
        if not same_runtime_object(read(entry.character, "get_GameObject"), candidate.obj) then return nil end
        local root, motion, skeleton = address(candidate.obj), address(state.motion), address(state.custom_skeleton)
        if not root or not motion or not skeleton or type(body_id) ~= "string" or body_id == "" then return nil end
        metrics.prepared = metrics.prepared + 1
        return { root = root, motion = motion, skeleton = skeleton, body_id = body_id,
            desired = normalized(desired), profile = family.profile, generation = scene_generation,
            dictionary = dictionary_generation, checks = 0, next_check = 0, completed = {},
            bind_part = FACE_BIND_PART_NAMES[tonumber(bone_data.BindPart) or 1] }
    end

    function helper.finish(plan, bone_ok, entry)
        if not plan or not bone_ok then return end
        -- 姿态更新阶段也会提交待处理任务，下次注册循环须立刻处理。
        if API.npc_lifetimes then API.npc_lifetimes.due = nil end
        entry.registration_idle = nil
        entry.nonhuman_forefoot_pending, entry.forefoot_root_failure = plan, nil
        entry.nonhuman_forefoot = { status = "pending", detail = "waiting for equipment bindings" }
    end

    -- WMP 猎人槽以当前 PartsBuilder 为准，作者可以给同一槽使用不同前缀和变体名。
    -- 胸部仍须是此前验证过的实例，具体部件的父节点和映射由 apply_part 核对。
    local function current_parts(root_transform, plan, builder, chest_address, chest_name)
        chest_address = chest_address or plan.chest_address
        chest_name = chest_name or plan.chest_name
        if chest_address then
            local found, slots = safe_field(builder, "_PartsDatas")
            local count = found and slots and slots:get_size()
            if type(count) == "number" and count >= 2 and count <= 6 then
                local parts, seen = {}, {}
                for index = 0, math.min(count, 5) - 1 do
                    local slot = slots:get_element(index)
                    local ok, object = safe_field(slot, "<Object>k__BackingField")
                    local id = ok and address(object)
                    if index == 1 and id ~= chest_address then return nil end
                    if id and not seen[id] then
                        seen[id] = true
                        parts[#parts + 1] = { object = object, transform = get_transform(object),
                            name = get_game_object_name(object), slot = index }
                    end
                end
                return parts
            end
        end

        if plan.hot_chest then return nil end
        -- 既有专属和作者路径以已识别的直系装备子对象为准。
        local transform = read(root_transform, "get_Child")
        local parts, seen, body_count = {}, {}, 0
        for _ = 1, 32 do
            if not transform then return body_count == 1 and parts or nil end
            local key = address(transform)
            if not key or seen[key] then return nil end
            seen[key] = true
            local object = read(transform, "get_GameObject")
            local name = object and get_game_object_name(object) or ""
            local chest = chest_address and address(object) == chest_address and name == chest_name
                or not chest_address and name == plan.body_id
            if chest then body_count = body_count + 1 end
            if chest or name:match("^ch0[23]_%d%d%d_%d%d%d[1-5]$") then
                parts[#parts + 1] = { object = object, transform = transform, name = name }
            end
            transform = read(transform, "get_Next")
        end
        return not transform and body_count == 1 and parts or nil
    end

    -- 原生输出表不覆盖所有约束类型，不能仅凭空输出表认定没有写入。
    -- DLL 在场景锁内读取已验证格式；SC 默认允许共存，不代表已确认没有脚骨写入。
    -- 仍拦截已识别的脚骨写入、未知格式和独立换骨，不修改作者原有约束。
    local function carrier_components(object)
        local custom = get_component(object, "via.motion.CustomSkeleton")
        if custom then
            return "skipped", "independent skeleton rebuild ordering not verified"
        end
        local motion = get_component(object, "via.motion.Motion")
        if motion then
            if read(motion, "get_JointsConstructed") ~= true then
                return "pending", "joints not constructed"
            end
            local active = read(motion, "getActiveMotionBankCount")
            local dynamic = read(motion, "getDynamicMotionBankCount")
            if active ~= 0 or dynamic ~= 0 then
                return "skipped", "authored Motion ordering not verified"
            end
        end
        local constraints = get_component(object, "via.motion.JointConstraints")
        if not constraints then return nil end
        if not native_inspect then
            native_inspect = assert(API.native("wmp_forefoot_constraint"))
        end
        local count = read(constraints, "getLayerCount")
        if type(count) ~= "number" or count % 1 ~= 0 or count < 0 or count > 16 then
            return "skipped", "constraint layer count unavailable"
        end
        local unchecked_skin, empty_layers = false, 0
        for index = 0, count - 1 do
            local layer = read(constraints, "getLayer", index)
            if not layer then return "pending", "constraint layer not ready" end
            local pointer = address(layer)
            if not pointer then return "skipped", "constraint identity unavailable" end
            local result = native_inspect(0x42534638, pointer, 0, 0, 0, 0, 0)
            if result == 31 then
                -- Expand a read-only unknown result, not a failed write.
                local part_id, component_id = address(object), address(constraints)
                if not part_id or not component_id then return "skipped", "constraint owner identity unavailable" end
                result = native_inspect(0x42534638, pointer, part_id, component_id, 0, 0, 0)
            end
            if result == 2 then return "pending", "constraint resource/Scene not ready" end
            if result == 30 then return "skipped", "constraint writes foot; ordering not verified" end
            -- 空层由原生检查确认；仍继续检查后续层，不能掩盖未加载或写脚骨的约束。
            if result ~= 0 and result ~= 33 and result ~= 34 then return "skipped", "constraint format not verified; native=" .. tostring(result) end
            if result == 33 then unchecked_skin = true end
            if result == 34 then empty_layers = empty_layers + 1 end
        end
        return nil, nil, unchecked_skin, empty_layers
    end

    local small_palette, packed_palette
    local function read_small_palette(path, measure_sole)
        if not small_palette then
            local geometry = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcSmallSkinPalette.lua"))()
            small_palette = geometry.new(io)
            -- 骨架脚本运行在各自的隔离环境，原包接口由宿主在启动时传入。
            if type(API.packed_foot_mesh) == "function" then
                packed_palette = geometry.packed(API.packed_foot_mesh)
            end
        end
        return small_palette(path,measure_sole)
    end

    local function read_packed_palette(path)
        if packed_palette then return packed_palette(path) end
    end

    -- 先只读验证自身骨链，再检查作者组件；无脚骨的占位模型无需等待 Motion。
    -- 原生写入仍重新校验全部归属/骨架/映射，不复用探测时的 Joint 或映射地址。
    local function apply_part(plan, root, root_transform, part, apply)
        local object, transform = part.object, part.transform
        if not is_valid_managed_object(object) or read(transform, "get_SameJointsConstraint") ~= true
            or not same_runtime_object(read(transform, "get_Parent"), root_transform) then
            return "skipped", "equipment ownership/constraint changed"
        end
        local mesh = part.mesh
        if not mesh or read(mesh, "get_MeshReady") ~= true then return "pending", "equipment Mesh not ready" end
        if read(mesh, "get_HasJoint") == false then return "not_needed", "render mesh has no skeleton" end
        local root_id, object_id, transform_id, mesh_id = address(root_transform), address(object), address(transform), address(mesh)
        if not root_id or not object_id or not transform_id or not mesh_id then return "skipped", "native identity unavailable" end
        metrics.native_checks = metrics.native_checks + 1
        local wmp_check_started = config.wmp_measure_load == true and os.clock()
        local heel_mode = plan.heel_proxy or 0
        local inspect = native_check
        if heel_mode == 4 or plan.profile == "RYUJIN_NML" and plan.adult_sole then
            local adult_inspect, adult_commit = adult_operations()
            if adult_inspect then
                inspect, apply = adult_inspect, adult_commit
                if plan.adult_sole == "9" then heel_mode = 6
                elseif heel_mode ~= 4 then heel_mode = (plan.adult_sole == "8" or plan.adult_sole == "7") and 5 or 3 end
            else
                heel_mode = 0
            end
        end
        local map_mode = heel_mode
        if heel_mode == 4 and plan.shared_foot then
            local _, _, _, flags = read_small_palette(path_of(mesh,"getMesh"),true)
            if flags and flags > 0 then map_mode = 8+flags end
        end
        local checked = inspect(0x42534638,plan.root,root_id,object_id,transform_id,mesh_id,map_mode)
        local linked_fallback
        if (heel_mode == 3 or heel_mode == 4 or heel_mode == 5 or heel_mode == 6) and (checked == -2 or checked == -5 or checked == -7) then
            if heel_mode == 4 then linked_fallback = checked end
            -- Fall back to neutral forefoot repair, not the old Instep pitch.
            if checked == -2 then adult_check, adult_apply = false, false end
            apply,heel_mode,map_mode = native_apply,0,0
            checked = native_check(0x42534638,plan.root,root_id,object_id,transform_id,mesh_id,map_mode)
        end
        if heel_mode == 1 and (checked == nil or checked == -5 or checked == -7) then
            -- Optional mode failed before any write; retain ordinary forefoot repair.
            heel_mode,map_mode = 0,0
            checked = native_check(0x42534638,plan.root,root_id,object_id,transform_id,mesh_id,map_mode)
        end
        if wmp_check_started then
            local elapsed = os.clock() - wmp_check_started
            metrics.check_seconds = (metrics.check_seconds or 0) + elapsed
            metrics.check_max_seconds = math.max(metrics.check_max_seconds or 0, elapsed)
        end
        if checked == 2 then return "pending", "native Scene lock busy; throttled retry" end
        if checked == 3 then return "not_needed", "render skeleton has no forefoot chain" end
        if checked ~= 0 and checked ~= 1 then return "skipped", "native inspection guard=" .. tostring(checked) end
        local status, detail, unchecked_skin, empty_layers = carrier_components(object)
        if status then return status, detail end
        metrics.native_calls = metrics.native_calls + 1
        local wmp_apply_started = config.wmp_measure_load == true and os.clock()
        local result = apply(0x42534638,plan.root,root_id,object_id,transform_id,mesh_id,map_mode)
        if wmp_apply_started then
            local elapsed = os.clock() - wmp_apply_started
            metrics.apply_seconds = (metrics.apply_seconds or 0) + elapsed
            metrics.apply_max_seconds = math.max(metrics.apply_max_seconds or 0, elapsed)
        end
        if address(root) ~= plan.root or address(object) ~= object_id or address(mesh) ~= mesh_id then
            return "error", "identity changed across native call"
        end
        if result == 2 then return "pending", "native Scene lock busy; throttled retry" end
        if result ~= 0 and result ~= 1 then return "skipped", "native guard=" .. tostring(result) end
        return "applied", "own render skeleton forefoot mappings; native=" .. result
            .. (heel_mode == 1 and "; small_heel_proxy" or "")
            .. ((heel_mode == 3 or heel_mode == 5) and "; adult_sole_pitch" or "")
            .. (heel_mode == 6 and "; measured_adult_sole" or "")
            .. (heel_mode == 4 and "; small_native_foot" or "")
            .. (linked_fallback and "; linked_guard=" .. linked_fallback or "")
            .. (unchecked_skin and "; SC_allowed_unverified" or "")
            .. (empty_layers and empty_layers > 0 and "; empty_layers=" .. empty_layers or ""),
            heel_mode == 3 or heel_mode == 5 or heel_mode == 6, heel_mode == 4 and plan.small_sockets ~= nil
    end

    -- 完成记录只保存标量，等待其他部件时不重复检查/写入已完成部件。
    -- 每次仅保留本次仍存在的身份；单个部件失败不阻止其他部件完成。
    local function linked_part_name(root, slot)
        if not slot then return end
        local region = get_component(root, "app.CharacterEditRegionRoot")
        if not region then
            region = read(get_component(root, "app.CharacterEditRegion"), "getRoot()")
        end
        for _, part in ipairs(CHARACTER_EDIT_HASHES) do
            if part.name == slot then
                local object = read(region, "getPartsObject(System.UInt32)", part.hash)
                return object and get_game_object_name(object)
            end
        end
    end

    local function small_carrier_skin(part)
        return read_small_palette(path_of(part.mesh, "getMesh"), true)
    end

    local function update_parts(entry, plan, root, root_transform, ik, apply)
        -- NPC 不继承 HunterCharacter；装配完成状态来自自己的原生 PartsBuilder。
        local core = get_component(root, "app.NpcCharacterCore")
        local builder = read(core, "get_PartsBuilder")
        local builder_id = address(builder)
        if not builder_id or read(builder, "get_IsEnd") ~= true then
            plan.completed = {}
            return "pending", "equipment construction not finished"
        end
        if plan.builder ~= builder_id then
            plan.completed, plan.builder, plan.linked_attempts = {}, builder_id, nil
            plan.sole_measured,plan.measured_lift,plan.sole_source,plan.sole_pose_checks = nil,nil,nil,nil
        end
        local parts
        if not plan.recheck_body then
            parts = current_parts(root_transform, plan, builder)
            metrics.carrier_scans = metrics.carrier_scans + 1
        end
        if not parts and plan.chest_address then
            -- Core can retain the previous Body during a rebuild. Require
            -- agreement with the currently accepted outfit and its loaded slot.
            local chest
            if plan.hot_chest then
                chest = API.read_reload_chest(entry.character, root, entry.wmp_context_npc_id or entry.npc_id)
            else
                local _, owned_chest = API.owned_wyverian(entry.character, root, entry)
                chest = owned_chest
            end
            local id = chest and address(chest.chest_object)
            if id and chest.chest_body_id == plan.body_id
                and (plan.recheck_body or id ~= plan.chest_address or chest.chest_name ~= plan.chest_name) then
                parts = current_parts(root_transform, plan, builder, id, chest.chest_name)
                metrics.carrier_scans = metrics.carrier_scans + 1
                if parts then
                    plan.chest_address, plan.chest_name = id, chest.chest_name
                end
            end
        end
        if not parts then return "pending", "equipment children/Body identity not ready" end
        local completed, rows, linked_parts = {}, {}, {}
        local applied, skipped, errors, waiting = 0, 0, 0, 0
        for _, part in ipairs(parts) do
            local object_id, transform_id = address(part.object), address(part.transform)
            if not object_id or not transform_id then return "pending", "equipment identity not ready" end
            part.mesh = get_component(part.object, "via.render.Mesh")
            local key = tostring(object_id) .. ":" .. tostring(transform_id) .. ":" .. tostring(address(part.mesh)) .. ":" .. part.name
            local row = plan.completed[key]
            if not row then
                local ok, status, detail, adult_sole, small_linked = pcall(apply_part, plan, root, root_transform, part, apply)
                if not ok then detail, status = tostring(status), "error" end
                row = { name = part.name, status = status, detail = tostring(detail or ""),
                    adult_sole = adult_sole or nil, small_linked = small_linked or nil }
            end
            if row.small_linked then linked_parts[#linked_parts + 1] = part end
            part.adult_sole = row.adult_sole
            rows[#rows + 1] = row
            if row.status == "pending" then waiting = waiting + 1
            else completed[key] = row end
            if row.status == "applied" then applied = applied + 1
            elseif row.status == "skipped" then skipped = skipped + 1
            elseif row.status == "error" then errors = errors + 1 end
        end
        plan.completed = completed
        entry.nonhuman_forefoot.parts = rows
        if read(builder, "get_IsEnd") ~= true or address(read(core, "get_PartsBuilder")) ~= builder_id then
            plan.completed = {}
            return "pending", "equipment construction changed", rows
        end
        if waiting > 0 then
            return "pending", "waiting for equipment render bindings; pending=" .. waiting, rows
        end
        local carrier, heights, supports
        local pose_mode = entry.wmp_small_foot_pose == "toe" and "toe" or "ankle"
        if #linked_parts > 0 then
            local preferred = #linked_parts > 1 and linked_part_name(root, plan.bind_part)
            carrier, heights, supports = linked_pose_module().select_carrier(
                linked_parts, read, small_carrier_skin, preferred, plan.body_id, pose_mode == "ankle")
        end
        local bound
        if carrier then
            local linked_name = carrier.part.name
            local function current_carrier()
                local active_builder = read(get_component(root, "app.NpcCharacterCore"), "get_PartsBuilder")
                for _, part in ipairs(current_parts(root_transform, plan, active_builder) or {}) do
                    if part.name == linked_name then return part.transform end
                end
            end
            local function rebind()
                -- A rebuilt Motion invalidates all joint handles and may replace its equipment maps.
                -- Send this owner back through the existing bounded readiness check, not a scene scan.
                if entry.nonhuman_forefoot_pending then return end
                plan.completed, plan.builder = {}, nil
                plan.recheck_body = plan.chest_address ~= nil
                plan.checks, plan.next_check = 0, 0
                helper.finish(plan, true, entry)
            end
            bound = linked_runtime().register(entry, root, root_transform, carrier.part.transform, plan.small_sockets,
                current_carrier, rebind, {mode=pose_mode,heights=heights,render_joints=carrier.joints,supports=supports})
        end
        if #linked_parts > 0 then
            if not bound then
                -- 已完成的映射保留，等待装备关节完整后再绑定。
                plan.linked_attempts = (plan.linked_attempts or 0) + 1
                local detail = carrier and "linked leg carrier could not bind" or "no complete render leg chain"
                if plan.linked_attempts < 4 then return "pending", detail, rows end
                return "partial", detail, rows
            end
            plan.linked_attempts = nil
        end
        if plan.adult_sole == "9" then
            local ready = false
            for _,row in ipairs(rows) do if row.adult_sole then ready = true; break end end
            if ready then
                load_adult_sole()
                if not linked_runtime().register(entry,root,root_transform,root_transform,nil,
                    function() return get_transform(root) end, function()
                        if entry.nonhuman_forefoot_pending then return end
                        plan.completed,plan.builder = {},nil
                        plan.checks,plan.next_check = 0,0
                        helper.finish(plan,true,entry)
                    end, {adult_sole=true}) then
                    return "pending", "adult shoe joints not ready", rows
                end
                local _,rig_key = nonhuman_family.adult_sole_resource(plan.desired)
                if not plan.sole_measured then
                    plan.measured_lift,plan.sole_source = adult_contact.measure({
                        transform=root_transform, parts=parts, read=read, path=path_of,
                        palette=read_small_palette, packed_palette=read_packed_palette,
                        catalog=measured_soles, body=plan.body_id,
                        rig_key=rig_key, sole=adult_sole_math, reference=nonhuman_family.adult_sole_reference,
                    })
                    if plan.sole_source == "packed_sole_pending" then
                        return "pending", "waiting for packed shoe geometry", rows
                    end
                    if plan.sole_source == "skin_bounds_off_ground" then
                        -- 沿用当前实例的装配队列，拒绝把过渡帧固定成持久位移。
                        plan.sole_pose_checks = (plan.sole_pose_checks or 0) + 1
                        if plan.sole_pose_checks < 4 then
                            return "pending", "waiting for grounded adult shoe pose", rows
                        end
                    end
                    plan.sole_measured = true
                end
            end
        end
        -- The native binding is ready before visibility is committed. A stock
        -- mapping on another slot does not invalidate a successful adult one.
        local detail = "equipment render bindings; applied=" .. applied .. "; skipped=" .. skipped .. "; errors=" .. errors
        if carrier then detail = detail .. "; linked_reference=" .. carrier.part.name
            .. "; linked_palette=" .. tostring(carrier.count or "unknown") .. "; foot_pose=" .. pose_mode end
        local contact, lift, timing = nonhuman_ik.apply_sole(entry, plan, root, root_transform, ik, rows)
        if contact == "scene_busy" or contact == "timing_pending" then
            plan.support_attempts = (plan.support_attempts or 0) + 1
            if plan.support_attempts < 4 then return "pending", "adult support " .. contact, rows end
        end
        if contact then
            detail = detail .. "; sole_contact=" .. contact
            if plan.sole_source then detail = detail .. "; sole_geometry=" .. plan.sole_source end
            if lift then detail = detail .. ("; lift_mm=%.1f"):format(lift * 1000) end
            if timing then detail = detail .. "; sole_placement=" .. timing end
        end
        plan.recheck_body = nil
        if skipped + errors > 0 then return applied > 0 and "partial" or (errors > 0 and "error" or "skipped"), detail, rows end
        return applied > 0 and "applied" or "not_needed", detail, rows
    end

    function API.forefoot_root_ready(entry, plan, root, motion, skeleton)
        local motion_id, skeleton_id = address(motion), address(skeleton)
        if motion_id ~= plan.motion or skeleton_id ~= plan.skeleton then
            return "skipped", "forefoot root components changed"
        end
        local active, prior_epoch = API.forefoot_reload_witness(entry, plan, root, motion, skeleton, normalized)
        local current
        if API.skeleton_path then
            local ok, path = pcall(API.skeleton_path, skeleton)
            if ok then current = normalized(path) end
        else
            current = path_of(skeleton, "get_SkeletonResourceHandle")
        end
        if current ~= plan.desired then
            local detail = "forefoot skeleton not ready; expected=" .. plan.desired
                .. "; current=" .. (current and current ~= "" and current or "<unavailable>")
            return active and plan.checks < max_checks and "pending" or "skipped", detail
        end
        local epoch = prior_epoch and read(motion, "get_SkeletonConstructCount")
        if read(motion, "get_JointsConstructed") ~= true
            or prior_epoch and (type(epoch) ~= "number" or epoch == prior_epoch) then
            return active and plan.checks >= max_checks and "skipped" or "pending", "waiting for target skeleton/IK"
        end
        return "ready"
    end

    function helper.update(entry, now)
        local plan = entry.nonhuman_forefoot_pending
        -- IK 在同一注册轮次先更新。等待 IK 时不消耗装备检查次数。
        if entry.nonhuman_ik_pending or not nonhuman_retry.ready(plan, now) then return end
        plan.checks, plan.next_check = plan.checks + 1, now + interval
        metrics.checks = metrics.checks + 1
        local ok, status, detail, parts = pcall(function()
            if not config.enabled or config.mode ~= "api_fix_bone" or config.auto_apply_bone == false
                or scene_transition.active or normal_runtime_menu_suspended or entry.player_character_rejected
                or scene_generation ~= plan.generation or entry.scene_generation ~= plan.generation
                or dictionary_generation ~= plan.dictionary or registered[entry.registration_key] ~= entry then
                return "skipped", "lifecycle/configuration changed"
            end
            if now - entry.last_seen > (tonumber(config.readiness_recent_seen_window) or 0.5) then
                return "pending", "NPC no longer recently updated"
            end
            if entry.nonhuman_ik and entry.nonhuman_ik.status == "error" then
                return "skipped", "IK application failed; no automatic write retry"
            end
            local root = read(entry.character, "get_GameObject")
            if not is_valid_managed_object(root) or address(root) ~= plan.root then return "skipped", "root changed" end
            local motion, skeleton = get_component(root, "via.motion.Motion"), get_component(root, "via.motion.CustomSkeleton")
            local ready, reason = API.forefoot_root_ready(entry, plan, root, motion, skeleton)
            if ready ~= "ready" then
                if ready == "skipped" then entry.forefoot_root_failure = reason end
                return ready, reason
            end
            local ik = get_component(root, "via.motion.IkLeg2")
            if path_of(ik, "get_IkLeg2Asset") ~= "motion/npc/decorate/ikleg/npcikleg_default.ikleg2" then
                return "skipped", "human IK asset changed or unavailable"
            end
            if read(ik, "get_Setuped") ~= true then return "pending", "human IK not ready" end
            local apply, why = get_native()
            if not apply then return "skipped", why end
            local root_transform = get_transform(root)
            return update_parts(entry, plan, root, root_transform, ik, apply)
        end)
        if not ok then detail, status = tostring(status), "error" end
        if status == "pending" then
            nonhuman_retry.defer(plan, entry.nonhuman_forefoot, detail, now, max_checks, plan.checks)
            return
        end
        record(entry, status, detail, parts)
    end
    return helper
end)()

-- =============================================================================
-- 一次目标处理
-- =============================================================================
-- 统一执行身份检查、骨骼和差分应用；普通场景与艺术馆各自提供模型上下文。

-- 真正应用前再次验证身份与就绪签名；一次骨骼成功后才尝试同步差分。
local function inspect_character(character, source, resolution, cache_entry, options)
    if not config.enabled or not character then
        return false, "disabled or nil character"
    end
    options = options or {}
    local root_obj = options.root_obj or get_game_object(character)
    if not root_obj then
        return false, "no root game object"
    end
    local resolution_npc_id = resolution and resolution.npc_id or nil
    local is_player, player_reason = is_any_player_character(character, root_obj, resolution_npc_id == nil)
    if is_player then
        reject_normal_player_character(character, root_obj, cache_entry, player_reason)
        return false, "player_character_rejected"
    end
    local match_status = nil
    if not resolution then
        cache_entry = cache_entry or {}
        resolution, match_status = resolve_target(character, root_obj, cache_entry, options.resolve_options)
    end
    if not resolution or not resolution.target then
        return false, tostring(match_status or "unmatched")
    end
    local target = resolution.target
    local body_id = resolution.body_id
    local match_source = resolution.match_source
    local identity = "npc_id=" .. tostring(resolution.npc_id or "") .. ";chest=" .. tostring(resolution.chest_state and resolution.chest_state.chest_name or "")
    stats.matched = stats.matched + 1
    stats.inspected = stats.inspected + 1
    stats.candidates_ready = 0

    local bone_body_id = target.bone_system_body_id or body_id or target.body_id
    local bone_data, bone_source = API.resolve_bone_data(resolution, bone_body_id)
    local original_path = resource_path_from_bone_data(bone_data)
    local candidates, next_candidate, candidate_state = build_candidates(
        root_obj, body_id or target.body_id, options.extra_roots,
        options.defer_candidate_children == true and config.edit_region_trace == false
            and options.expected_readiness_signature
    )
    local edit_region_trace = build_edit_region_trace(character, root_obj, candidates, bone_data, target)
    local candidate_reports = {}
    local final_ok = false
    local final_status = "no ready candidate"
    local expected_readiness_signature = options.expected_readiness_signature

    for _, candidate in next_candidate, nil, 0 do
        local normal_bone_state
        local current_state, readiness_error
        if expected_readiness_signature then
            current_state, readiness_error = probe_candidate_bone_state(candidate.obj, candidate.label)
        end
        local report, motion, custom_skeleton = inspect_candidate(candidate.obj, candidate.label, current_state)
        if expected_readiness_signature then
            report.joints_constructed = current_state and current_state.joints_constructed == true or false
            report.readiness_status = current_state and "ready" or tostring(readiness_error or "not ready")
            report.readiness_signature_match = current_state and current_state.signature == expected_readiness_signature or false
            if current_state and current_state.signature == expected_readiness_signature then
                motion = current_state.motion
                custom_skeleton = current_state.custom_skeleton
                normal_bone_state = current_state
            else
                motion = nil
                custom_skeleton = nil
                if current_state then
                    final_status = "bone readiness changed before apply"
                end
            end
        end
        table.insert(candidate_reports, report)
        if not final_ok and motion and custom_skeleton and bone_data then
            if config.auto_apply_bone == false or options.armor_only then
                final_ok = true
                final_status = options.armor_only and "provider_npc_disabled" or "bone disabled by config"
            else
                local waiting = normal_bone_state and candidate.label == "root" and not candidate_state.expanded
                    and cache_entry and cache_entry.outfit_wait and API.waiting_on_outfit
                    and API.waiting_on_outfit(cache_entry, normal_bone_state, original_path, target, bone_data)
                if waiting then
                    -- 仍按原有周期重试。等候时保留已登记的状态，不重复准备尚不能提交的腿部修正。
                    performance.outfit_retry_reused = (performance.outfit_retry_reused or 0) + 1
                    candidate_state.confirmed_root = true
                    final_status = waiting
                    break
                end
                stats.stage_attempts = stats.stage_attempts + 1
                local nonhuman_plan = cache_entry and registered[tostring(character)] == cache_entry
                    and expected_readiness_signature
                    and nonhuman_ik.prepare(candidate, normal_bone_state, cache_entry, bone_data, bone_body_id)
                if target.wyverian_fallback and not nonhuman_plan then
                    final_status = "native Wyverian skeleton not verified"
                    break
                end
                local neck_profile = nonhuman_plan and nonhuman_plan.profile
                    or cache_entry and registered[tostring(character)] == cache_entry and expected_readiness_signature
                    and nonhuman_family.cached_profile(candidate, normal_bone_state, cache_entry)
                local resume = nonhuman_plan and nonhuman_plan.resume
                local root_data, helper_data = bone_data, bone_data
                if nonhuman_plan then
                    -- 两种后端都可能先挂上作者原骨架。只有经过文件校验的私有骨架才跳过派生。
                    local select_resource = neck_profile == "RYUJIN_NML" and nonhuman_family.select_adult_sole
                        or nonhuman_family.select_small_sole
                    root_data, helper_data = nonhuman_family.choose_repair(bone_data, resume, select_resource,
                        candidate.obj, normal_bone_state, cache_entry)
                    if neck_profile == "RYUJIN_SML" and resume and resume.private_resource then
                        local basis, native_path = nonhuman_family.read_small_basis(candidate.obj, normal_bone_state)
                        if basis then
                            cache_entry.small_native_sockets = basis.sockets
                            local _, _, _, previous_mode = nonhuman_family.heel_resource(normal_bone_state.resource_path)
                            if previous_mode == "9" then
                                local next_data = nonhuman_family.upgrade_small_sole(bone_data, basis, native_path)
                                local _, _, _, next_mode = nonhuman_family.heel_resource(resource_path_from_bone_data(next_data))
                                if next_mode == "11" or next_mode == "12" then root_data, helper_data = next_data, next_data end
                            end
                        end
                    end
                    nonhuman_ik.retarget(nonhuman_plan, helper_data)
                    if resume then
                        performance.nonhuman_reload_resumed = (performance.nonhuman_reload_resumed or 0) + 1
                    end
                elseif neck_profile == "RYUJIN_SML" then
                    root_data = nonhuman_family.select_neck_resource(neck_profile, candidate.obj,
                        bone_data, normal_bone_state, cache_entry)
                    helper_data = root_data
                elseif not neck_profile and expected_readiness_signature and cache_entry
                    and registered[tostring(character)] == cache_entry then
                    root_data = human_aux.select_adult_legs(candidate, normal_bone_state, cache_entry, bone_data)
                    helper_data = root_data
                end
                bone_data = root_data
                local human_plan = cache_entry and registered[tostring(character)] == cache_entry
                    and expected_readiness_signature and human_aux.prepare(candidate, normal_bone_state, cache_entry,
                        helper_data, body_id or target.body_id)
                local fingers_plan = cache_entry and registered[tostring(character)] == cache_entry
                    and expected_readiness_signature and nonhuman_fingers.prepare(candidate, normal_bone_state, cache_entry, helper_data, resume)
                local forefoot_plan = cache_entry and registered[tostring(character)] == cache_entry
                    and expected_readiness_signature and nonhuman_forefoot.prepare(candidate, normal_bone_state, cache_entry, helper_data, body_id or target.body_id, resume)
                if forefoot_plan then
                    local chest = resolution.chest_state
                    if target.wyverian_fallback or chest.source == "wmp_hot_armor_creator" then
                        forefoot_plan.chest_name = chest.chest_name
                        forefoot_plan.chest_address = chest.chest_object:get_address()
                        forefoot_plan.hot_chest = chest.source == "wmp_hot_armor_creator"
                    end
                end
                if forefoot_plan and neck_profile == "RYUJIN_SML" then
                    local path, _, _, version = nonhuman_family.heel_resource(forefoot_plan.desired)
                    if path then
                        local linked = version == "9" or version == "11" or version == "12"
                        forefoot_plan.shared_foot = version == "12"
                        forefoot_plan.heel_proxy = (version == "8" or linked) and 4 or 1
                        if linked then
                            nonhuman_forefoot.remember_small_sockets(forefoot_plan, candidate.obj, resume, cache_entry)
                        end
                    end
                end
                if forefoot_plan and neck_profile == "RYUJIN_NML" then
                    local _, _, _, version = nonhuman_family.adult_sole_resource(forefoot_plan.desired)
                    forefoot_plan.adult_sole = version
                end
                final_ok, final_status = perform_stage(candidate, motion, custom_skeleton, target, bone_body_id, bone_data,
                    original_path, not options.event_setupper and API.expression_scope(cache_entry, candidate.obj),
                    options.event_setupper, root_obj, cache_entry)
                if final_ok and neck_profile and cache_entry and API.record_wyverian_skeleton then
                    local stock_body = (target.wyverian_fallback or target.stock_fallback) and target.body_id or nil
                    API.record_wyverian_skeleton(cache_entry, resolution.chest_state.chest_name,
                        original_path, resource_path_from_bone_data(helper_data), stock_body,
                        resolution.chest_state.chest_object)
                end
                if final_ok and neck_profile == "RYUJIN_NML" then
                    -- A retained root skips the repeat bone write and still needs its head controller.
                    nonhuman_ik.queue_adult_head(candidate.obj, cache_entry, helper_data)
                end
                if nonhuman_plan then nonhuman_ik.finish(nonhuman_plan, final_ok, cache_entry) end
                if fingers_plan then nonhuman_fingers.finish(fingers_plan, final_ok, cache_entry) end
                if forefoot_plan then nonhuman_forefoot.finish(forefoot_plan, final_ok, cache_entry) end
                if human_plan then human_aux.finish(human_plan, final_ok, cache_entry) end
                if final_ok then
                    stats.stage_ok = stats.stage_ok + 1
                end
            end
        end
        if final_ok then break end
        -- 本次重试只允许提交刚才验过的骨架。签名含根对象地址，子对象不可能匹配。
        -- 尚未确认根、完整诊断和没有指定签名的入口仍按原顺序查找。下一次照常重新取样。
        if normal_bone_state and candidate.label == "root" and not candidate_state.expanded then
            candidate_state.confirmed_root = true
            performance.confirmed_root_stops = (performance.confirmed_root_stops or 0) + 1
            break
        end
    end

    if not bone_data then
        final_status = tostring(bone_source)
    end

    local armor_variant_ok = false
    local armor_variant_status = "not attempted"
    if final_ok and not options.skip_armor_variant then
        options.avm_npc_id, options.avm_body = resolution.npc_id, body_id
        armor_variant_ok, armor_variant_status = apply_armor_variant_with_api(character, target, bone_body_id or body_id or target.body_id, options)
    end

    local inspection = {
        time = os.clock(),
        source = source,
        target = target.display_name or target.npc_id,
        body_id = body_id or target.body_id,
        bone_body_id = bone_body_id,
        bone_source = tostring(bone_source),
        root = tostring(root_obj),
        root_name = get_game_object_name(root_obj),
        identity = trim_text(identity, 1200),
        candidate_count = #candidates,
        candidate_count_scope = candidate_state.expanded and "all_candidates" or "root_only",
        inspected_candidate_count = #candidate_reports,
        candidate_inspection_scope = final_ok and "through_first_success"
            or candidate_state.confirmed_root and "confirmed_root_only" or "all_candidates",
        candidates = candidate_reports,
        edit_region_trace = edit_region_trace,
        status = tostring(final_status),
        armor_variant_status = tostring(armor_variant_status),
        armor_variant_ok = armor_variant_ok,
        private_face_mode = use_private_face_mode(target),
        ok = final_ok
    }
    table.insert(diagnostics.inspections, inspection)
    while #diagnostics.inspections > 8 do
        table.remove(diagnostics.inspections, 1)
    end

    local label = tostring(target.display_name or target.npc_id or "target")
    stats.last_status = label .. " via " .. tostring(match_source or source) .. ": " .. tostring(final_status)
    if not final_ok then
        stats.last_error = tostring(final_status)
    end
    record_event(final_ok and "stage_ok" or "stage_failed", stats.last_status)
    if options.defer_report ~= true then
        write_report(true)
    end
    bs_log(stats.last_status)
    return final_ok, stats.last_status, target, body_id or target.body_id, bone_body_id, armor_variant_status, armor_variant_ok
end

-- =============================================================================
-- 艺术馆完成模型入口
-- =============================================================================
-- 仅在原生模型装配完成回调处理，使用独立上下文；不建立普通场景轮询会话。

local function probe_field_quiet(obj, field_name)
    if not obj or type(field_name) ~= "string" then
        return false, nil
    end
    local ok, result = pcall(function()
        return obj:get_field(field_name)
    end)
    return ok, result
end

local EVENT_GAME_OBJECT_METHODS = {
    "get_GameObject",
    "get_GameObjectRefValue",
    "get_BodyGameObject",
    "get_FaceGameObject",
    "get_TargetGameObject",
    "get_OwnerGameObject",
    "get_ValidGameObject",
    "get_Value"
}

local function accept_event_game_object(value)
    if not value then
        return nil, nil
    end
    if get_game_object_name_quiet(value) ~= "" then
        return value, "self"
    end
    local nested = get_game_object_quiet(value)
    if nested and get_game_object_name_quiet(nested) ~= "" then
        return nested, "get_GameObject"
    end
    return nil, nil
end

local function resolve_event_game_object(value)
    if not value then
        return nil, "nil"
    end
    local direct, direct_route = accept_event_game_object(value)
    if direct then
        return direct, direct_route
    end
    for _, method_name in ipairs(EVENT_GAME_OBJECT_METHODS) do
        local ok, candidate = probe_call(value, method_name)
        if ok and candidate and candidate ~= value then
            local game_obj = accept_event_game_object(candidate)
            if game_obj then
                return game_obj, method_name
            end
        end
    end
    for _, field_name in ipairs({ "_GameObject", "GameObject", "_Value", "Value" }) do
        local ok, candidate = probe_field_quiet(value, field_name)
        if ok and candidate and candidate ~= value then
            local game_obj = accept_event_game_object(candidate)
            if game_obj then
                return game_obj, field_name
            end
        end
    end
    return nil, "unresolved"
end

-- 使用装配器最终 _PlEquip，而不是可能尚未装配或已经被替换的普通角色装备引用。
local function build_event_model_context(setupper, owner, npc_id)
    local context = {
        owner = owner,
        npc_id = npc_id,
        npc_raw = "",
        model_parts_data = nil,
        pl_equip = nil,
        pl_equip_objects = {},
        body_object = nil,
        body_name = "",
        body_id = nil,
        body_source = "none",
        extra_roots = {},
        reference_routes = {}
    }
    local object_seen = {}
    local function add_object(label, obj, route)
        if not obj then
            return
        end
        local key = tostring(obj)
        context.reference_routes[label] = tostring(route or "")
        if not object_seen[key] and obj ~= context.owner then
            object_seen[key] = true
            table.insert(context.extra_roots, obj)
        end
    end

    local ok_npc, npc_value = probe_field_quiet(setupper, "_NpcID")
    if ok_npc and npc_value ~= nil then
        context.npc_raw = tostring(npc_value)
    end

    local ok_equip, pl_equip = probe_field_quiet(setupper, "_PlEquip")
    if ok_equip and pl_equip then
        context.pl_equip = pl_equip
        for part_index = 0, 5 do
            local ok_part, part = pcall(function()
                return pl_equip[part_index]
            end)
            if ok_part and part then
                local game_obj, route = resolve_event_game_object(part)
                context.pl_equip_objects[tostring(part_index)] = {
                    raw = trim_text(part, 180),
                    object = tostring(game_obj),
                    name = get_game_object_name_quiet(game_obj),
                    route = tostring(route or "")
                }
                add_object("pl_equip_" .. tostring(part_index), game_obj,
                    "_PlEquip[" .. tostring(part_index) .. "]:" .. tostring(route or ""))
                if part_index == 1 and game_obj then
                    context.body_object = game_obj
                    context.body_source = "event_model_pl_equip"
                end
            end
        end
    end

    if not context.body_object then
        local ok_parts, model_parts_data = probe_field_quiet(setupper, "_ModelPartsData")
        if ok_parts then
            context.model_parts_data = model_parts_data
        end
        if model_parts_data then
            local ok_ref, reference = probe_field_quiet(model_parts_data, "_BodyTarget")
            if ok_ref and reference then
                local game_obj, route = resolve_event_game_object(reference)
                add_object("body", game_obj, "_BodyTarget:" .. tostring(route or ""))
                if game_obj then
                    context.body_object = game_obj
                    context.body_source = "event_model_body_target"
                end
            end
        end
    end

    if context.body_object then
        context.body_name = get_game_object_name_quiet(context.body_object)
        context.body_id = body_id_from_object_name(context.body_name)
    end
    context.chest_state = {
        chest_object = context.body_object,
        chest_name = context.body_name,
        chest_body_id = context.body_id,
        source = context.body_source,
        cache_route = "event_model"
    }
    return context
end

local function new_event_cache_entry()
    return {
        dictionary_generation = 0,
        npc_id = nil,
        chest_object = nil,
        chest_name = "",
        chest_body_id = nil,
        outfit_source = "none",
        fallback_object = nil,
        fallback_name = "",
        fallback_body_id = nil,
        fallback_source = nil,
        resolved_target = nil,
        session_unmatched_key = nil,
        session_unmatched_generation = nil,
        unmatched_attempts = 0,
        applied = false
    }
end

local function remember_event_model_setup(item)
    table.insert(diagnostics.event_model_setups, item)
    while #diagnostics.event_model_setups > 16 do
        table.remove(diagnostics.event_model_setups, 1)
    end
end

-- 单次已完成事件使用独立缓存，不能登记进普通 registered 或污染普通未命中缓存。
local function process_event_model_setupper(setupper)
    local cache_entry = new_event_cache_entry()
    cache_entry.character = setupper
    local owner = get_game_object_quiet(setupper)
    local _, visual = safe_field(setupper, "_NPCVisualSetting")
    if not nonhuman_family.event_admitted(cache_entry, setupper, owner, visual) then
        return false, "npc_admission_disabled"
    end
    local context = build_event_model_context(setupper, owner, cache_entry.npc_id)
    local diagnostic = {
        time = os.clock(),
        setupper = tostring(setupper),
        owner = tostring(context.owner),
        owner_name = get_game_object_name_quiet(context.owner),
        npc_id = tostring(context.npc_id or ""),
        npc_raw = trim_text(context.npc_raw, 180),
        model_parts_data = tostring(context.model_parts_data),
        pl_equip = tostring(context.pl_equip),
        pl_equip_objects = context.pl_equip_objects,
        body_object = tostring(context.body_object),
        body_name = tostring(context.body_name or ""),
        body_id = tostring(context.body_id or ""),
        body_source = tostring(context.body_source or ""),
        reference_routes = context.reference_routes,
        status = "started",
        ok = false
    }
    if not context.owner then
        diagnostic.status = "no EventModelSetupper owner"
        performance.event_model_errors = performance.event_model_errors + 1
        remember_event_model_setup(diagnostic)
        write_report(false)
        return false, diagnostic.status
    end

    if API.outfit_profile_observed and API.outfit_profile_observed()
        and context.chest_state and context.chest_state.chest_object then
        -- 只有 setup 完成的实际播片演员才能在 UBS 稍后装配时重入原入口。
        API.ubs_event_outfits[scene_object_key(setupper)] = {
            setupper = setupper, root = scene_object_key(context.owner),
            chest = scene_object_key(context.chest_state.chest_object),
        }
    end

    local resolution, match_status = resolve_target(setupper, context.owner, cache_entry, {
        npc_id = context.npc_id,
        chest_state = context.chest_state,
        extra_roots = context.extra_roots,
        disable_session_cache = true
    })
    diagnostic.match_status = tostring(match_status or (resolution and resolution.match_source) or "unmatched")
    if not resolution then
        diagnostic.status = diagnostic.match_status
        performance.event_model_unmatched = performance.event_model_unmatched + 1
        remember_event_model_setup(diagnostic)
        record_event("event_model_unmatched", diagnostic.status .. " npc_id=" .. diagnostic.npc_id)
        write_report(false)
        return false, diagnostic.status
    end

    diagnostic.target = tostring(resolution.target and (resolution.target.display_name or resolution.target.npc_id) or "")
    diagnostic.resolved_body_id = tostring(resolution.body_id or "")
    performance.event_model_apply_attempts = performance.event_model_apply_attempts + 1
    local ok, detail, _, _, _, armor_variant_status, armor_variant_ok = inspect_character(
        setupper,
        "app.EventModelSetupper.setupModelPartsNpc",
        resolution,
        cache_entry,
        {
            root_obj = context.owner,
            event_setupper = setupper,
            extra_roots = context.extra_roots,
            defer_report = true
        }
    )
    diagnostic.ok = ok == true
    diagnostic.status = tostring(detail or "")
    diagnostic.armor_variant_status = tostring(armor_variant_status or "")
    diagnostic.armor_variant_ok = armor_variant_ok == true
    if ok then
        performance.event_model_apply_ok = performance.event_model_apply_ok + 1
    else
        performance.event_model_errors = performance.event_model_errors + 1
    end
    if armor_variant_ok then
        performance.event_model_variant_ok = performance.event_model_variant_ok + 1
    end
    remember_event_model_setup(diagnostic)
    record_event(ok and "event_model_stage_ok" or "event_model_stage_failed", diagnostic.status)
    write_report(false)
    return ok, diagnostic.status
end

local function event_setup_completed(retval)
    if not sdk or type(sdk.to_int64) ~= "function" then
        return false, "sdk.to_int64 unavailable"
    end
    local ok, complete, raw = pcall(function()
        local value = sdk.to_int64(retval)
        return (value & 1) ~= 0, tostring(value)
    end)
    if not ok then
        return false, tostring(complete)
    end
    return complete == true, tostring(raw or "")
end

-- pre/post 通过线程本地 Hook Storage 配对，过渡期两端均提前退出。
local function install_event_model_npc_hook()
    if not thread or type(thread.get_hook_storage) ~= "function" then
        hook_state.event_model_npc = "thread.get_hook_storage unavailable"
        return false
    end
    local type_name = "app.EventModelSetupper"
    local td = safe_sdk_type(type_name)
    if not td then
        hook_state.event_model_npc = type_name .. " not found"
        return false
    end
    local method = nil
    local ok_method = pcall(function()
        method = td:get_method("setupModelPartsNpc") or td:get_method("setupModelPartsNpc()")
    end)
    if not ok_method or not method then
        hook_state.event_model_npc = "no hookable method app.EventModelSetupper.setupModelPartsNpc"
        return false
    end
    local storage_key = "bsfn_setup_model_parts_npc_this"
    local suppressed_storage_key = "bsfn_setup_model_parts_npc_suppressed"
    local ok_hook, err = pcall(function()
        sdk.hook(method, function(args)
            local ok_storage, storage = pcall(thread.get_hook_storage)
            if not ok_storage or not storage then
                return
            end
            storage[storage_key] = nil
            storage[suppressed_storage_key] = nil
            if scene_transition.active then
                storage[suppressed_storage_key] = true
                performance.scene_event_model_suppressed = performance.scene_event_model_suppressed + 1
                return
            end
            local ok_obj, setupper = pcall(function()
                return sdk.to_managed_object(args[2])
            end)
            if ok_obj and setupper then
                storage[storage_key] = setupper
            end
        end, function(retval)
            performance.event_model_hook_hits = performance.event_model_hook_hits + 1
            local ok_storage, storage = pcall(thread.get_hook_storage)
            local setupper = ok_storage and storage and storage[storage_key] or nil
            local suppressed = ok_storage and storage and storage[suppressed_storage_key] == true
            if storage then
                storage[storage_key] = nil
                storage[suppressed_storage_key] = nil
            end
            if suppressed or scene_transition.active then
                return retval
            end
            local completed, raw_result = event_setup_completed(retval)
            if not completed then
                performance.event_model_incomplete_skips = performance.event_model_incomplete_skips + 1
                return retval
            end
            if config.enabled == false then
                return retval
            end
            performance.event_model_completed_hits = performance.event_model_completed_hits + 1
            if not setupper then
                performance.event_model_errors = performance.event_model_errors + 1
                record_event("event_model_error", "completed setup without saved this; ret=" .. tostring(raw_result))
                write_report(false)
                return retval
            end
            local ok_process, process_error = pcall(process_event_model_setupper, setupper)
            if not ok_process then
                performance.event_model_errors = performance.event_model_errors + 1
                stats.last_error = tostring(process_error)
                record_event("event_model_error", tostring(process_error))
                write_report(false)
            end
            return retval
        end)
    end)
    if not ok_hook then
        hook_state.event_model_npc = tostring(err)
        return false
    end
    hook_state.event_model_npc = "installed app.EventModelSetupper.setupModelPartsNpc"
    local ok_destroy, installed
    if API.bind_npc_face then
        ok_destroy, installed = pcall(function()
            local destroy = td:get_method("doOnDestroy()")
            if not destroy then return false end
            return sdk.hook(destroy, function(args)
                local key = tostring(sdk.to_int64(args[2]))
                API.ubs_event_outfits[key] = nil
                if API.event_face_entries[key] then API.retire_event_face(key) end
            end) ~= false
        end)
        hook_state.event_face_destroy = ok_destroy and installed and "installed" or "unavailable"
        if re and re.on_script_reset then re.on_script_reset(API.retire_event_faces) end
    end
    record_event("hook", hook_state.event_model_npc)
    write_report(false)
    return true
end

-- =============================================================================
-- 普通 NPC 注册与更新
-- =============================================================================
-- 保留稳定版 Hook 和 UpdateMotion 路径；完成应用后命中 apply_once 快速路径。

-- 原生更新只登记或刷新 last_seen，不在此 Hook 内执行资源替换。
local function register_character(character, source, replace_entry, restore_current)
    if not character or scene_transition.active then
        return
    end
    local key = tostring(character)
    if normal_player_rejections[key] then
        return
    end
    if API.npc_lifetimes then API.npc_lifetimes.due = nil end
    local entry = registered[key]
    if entry and entry.ignored_runtime_type and entry.character ~= character then entry = nil end
    local now = normal_runtime_clock()
    if not entry or entry == replace_entry or entry.scene_generation ~= scene_generation then
        -- Shared native update bodies may also dispatch non-NPC character types.
        -- Check only a new registration; unknown metadata keeps the original path.
        local type_ok, type_name = pcall(function()
            local definition = character:get_type_definition()
            return definition and definition:get_full_name()
        end)
        local ignored_type = type_ok and (type_name == "app.PorterCharacter" or type_name == "app.OtomoCharacter")
            and type_name or nil
        stats.seen = stats.seen + 1
        API.retire_registered_entry(registered[key], restore_current, replace_entry ~= nil)
        entry = {
            character = character,
            registration_key = key,
            ignored_runtime_type = ignored_type,
            source = source or "unknown",
            first_seen = now,
            last_seen = now,
            last_inspect = -9999,
            scene_generation = scene_generation,
            dictionary_generation = 0,
            npc_id = nil,
            chest_object = nil,
            chest_name = "",
            chest_body_id = nil,
            outfit_source = "none",
            fallback_object = nil,
            fallback_name = "",
            fallback_body_id = nil,
            fallback_source = nil,
            resolved_target = nil,
            session_unmatched_key = nil,
            session_unmatched_generation = nil,
            unmatched_attempts = 0,
            pending_target = nil,
            pending_body_id = nil,
            pending_bone_body_id = nil,
            pending_match_source = nil,
            pending_dictionary_generation = nil,
            pending_key = nil,
            readiness_signature = nil,
            readiness_stable_frames = 0,
            readiness_burst_checks = 0,
            readiness_holder_address = nil,
            next_readiness_probe = nil,
            readiness_status = "not started",
            player_character_rejected = false,
            applied = false
        }
        registered[key] = entry
        if API.npc_lifetimes then API.npc_lifetimes.track(entry) end
        if ignored_type then
            performance.ignored_runtime_types = (performance.ignored_runtime_types or 0) + 1
            record_event("ignored_runtime_type", ignored_type .. "; character=" .. key)
        end
    else
        entry.character = character
        entry.source = source or entry.source
        entry.last_seen = now
    end
    return entry
end

function API.npc_update_identity(character)
    return character:get_address(), character:get_reference_count()
end

-- 只有可由 Lua 保活的对象才缓存原生 this。局部对象与未知包装沿用原登记路径。
function API.register_npc_update(pointer, source)
    local ok, character = pcall(sdk.to_managed_object, pointer)
    if not ok or not character then return end
    local entry = register_character(character, source)
    if not entry or entry.ignored_runtime_type or type(sdk.to_int64) ~= "function" then return end
    local converted, address = pcall(sdk.to_int64, pointer)
    local checked, actual, references = pcall(API.npc_update_identity, character)
    -- REFramework 按有符号 32 位引用计数区分局部对象，旧接口可能返回无符号值。
    if converted and checked and type(address) == "number" and address > 0 and address == actual
        and type(references) == "number" and references > 0 and references <= 0x7fffffff
        and not entry.registration_retiring and not entry.player_character_rejected
        and entry.scene_generation == scene_generation and registered[entry.registration_key] == entry then
        if entry.update_pointer then API.npc_update_entries[entry.update_pointer] = nil end
        API.npc_update_entries[pointer], entry.update_pointer = entry, pointer
    end
end

if API.outfit_profile then
    -- UBS 重新应用同一套装备时，单独唤醒这个 NPC 的装配与表情登记。
    function API.outfit_profile_changed(root, chest, previous, current)
        if scene_transition.active or not config.enabled then return end
        local root_key, chest_key = scene_object_key(root), scene_object_key(chest)
        for key, event in pairs(API.ubs_event_outfits) do
            if event.root == root_key and event.chest == chest_key then
                API.retire_event_face(key)
                process_event_model_setupper(event.setupper)
                return
            end
        end
        local character = get_component(root, "app.NpcCharacter")
        local entry = character and registered[tostring(character)]
        if not entry or entry.scene_generation ~= scene_generation
            or not same_runtime_object(get_game_object(character), root) then return end
        if previous and current and previous.FbxPath == current.FbxPath and previous.Enable == current.Enable then
            API.retire_expression_scope(entry)
            clear_entry_readiness(entry, "UBS outfit settings changed", true)
            if API.npc_lifetimes then API.npc_lifetimes.due = nil end
            entry.applied, entry.last_inspect = false, -9999
            entry.session_unmatched_key, entry.session_unmatched_generation = nil, nil
            return
        end
        register_character(character, entry.source, entry)
    end
end

-- 普通 NPC 以角色实例的创建和销毁为准。共享的 update 还会为玩家和随从调用。
-- 创建时只保存有所有权的包装，装配仍由 UpdateMotion 处理，销毁时不解引用旧指针。
function API.begin_npc_lifetimes()
    if type(sdk.to_ptr) ~= "function" or type(sdk.to_managed_object) ~= "function" then return false end
    local td = safe_sdk_type("app.NpcCharacter")
    local function event(name)
        local m = td and td:get_method(name .. "()")
        if m and not m:is_static() and m:get_num_params() == 0
            and m:get_declaring_type():get_full_name() == "app.NpcCharacter"
            and m:get_return_type():get_full_name() == "System.Void" then return m end
    end
    local begin, finish = event("doStartBegin"), event("doOnDestroy")
    if not (begin and finish) then return false end

    local enabled, pending, generation, bootstrap_at = false, {}, nil, 0
    local lifecycle = {}
    local function enqueue(args)
        local k = args[2]
        if not enabled or not k or API.uninstall_pending then return end
        local ok, actor = pcall(sdk.to_managed_object, k)
        if ok and actor then
            local just_started = lifecycle.warming or (scene_transition.active and scene_transition.end_seen
                and not scene_transition.requires_fade_in)
            pending[k] = {actor=actor, generation=scene_generation, arriving=just_started}
        end
    end
    local function finish_actor(args)
        if not enabled then return end
        local k = args[2]
        if not k then return end
        pending[k] = nil
        local e = API.npc_update_entries[k]
        if e then e.lifetime_ended, lifecycle.due = true, nil end
    end
    local function forget(e)
        local key = e.registration_key
        if registered[key] ~= e then return end
        API.forget_npc_bone(e)
        API.retire_registered_entry(e)
        if registered[key] == e then registered[key] = nil end
    end
    function lifecycle.track(entry)
        local ok, k = pcall(sdk.to_ptr, entry.character)
        if not ok or not k then return end
        entry.update_pointer = k
        API.npc_update_entries[k] = entry
    end
    -- 后端开关改变时，已在场的角色不会再次触发创建事件。复用同一待办表，
    -- 保留期间真正新建的实例，销毁仍走 finish_actor，重查前按原条件验证。
    function lifecycle.resume(entry)
        local key = entry.update_pointer
        if key and not entry.lifetime_ended and entry.scene_generation == scene_generation
            and API.npc_update_entries[key] == entry and not pending[key] then
            pending[key] = {actor=entry.character, generation=scene_generation, source=entry.source}
        end
    end
    local function accept(actor, source)
        if not actor or not is_valid_managed_object(actor) then return end
        local ok, alive = pcall(managed.call, actor, "get_Valid")
        if not ok or alive ~= true then return "waiting" end
        local cached = registered[tostring(actor)]
        if cached and (cached.lifetime_ended or cached.character ~= actor) then forget(cached) end
        register_character(actor, source)
    end
    -- 重载脚本或同一场景快速移动时，有些实例会沿用。每代只向原生管理器补查一次。
    local function discover(manager, fixed)
        local info = managed.call(manager, "findNpcInfo_NpcId(app.NpcDef.ID_Fixed)", fixed)
        if not info or managed.call(info, "get_CharacterValid") ~= true then return end
        local accessor = managed.call(info, "get_NpcAccessor")
        if accessor then accept(managed.call(accessor, "get_Character"), "app.NpcManager") end
    end
    -- 只认本轮 load-end 后发生的新建通知。旧名单与复用实例留到装载结束再补。
    function lifecycle.has_arrival()
        for _, request in pairs(pending) do
            if request.arriving and request.generation == scene_generation
                and is_valid_managed_object(request.actor) then
                local ok, valid = pcall(managed.call, request.actor, "get_Valid")
                if ok and valid == true then return true end
            end
        end
    end
    function lifecycle.drain(now)
        local current = scene_generation
        if lifecycle.warming then
            if scene_transition.read_loading() == true then
                -- 每帧只接一位新就绪者，保留原装配条件、复查和销毁路径。未就绪请求不消耗常规重试时间。
                for pointer, request in pairs(pending) do
                    if request.arriving and request.generation == current and (not request.due or now >= request.due) then
                        local state = accept(request.actor, "app.NpcCharacter.doStartBegin")
                        if current ~= scene_generation or pending[pointer] ~= request then return end
                        if state ~= "waiting" then
                            pending[pointer] = nil
                            return
                        end
                        request.due = now + (tonumber(config.readiness_retry_interval) or 0.1)
                    end
                end
                return
            end
            lifecycle.warming, lifecycle.arrival_sources = nil, nil
            lifecycle.rejoin, lifecycle.due = true, nil
        end
        if generation ~= current and now >= bootstrap_at then
            local ok, manager = pcall(sdk.get_managed_singleton, "app.NpcManager")
            if ok and manager then
                generation = current
                for fixed in pairs(build_npc_id_value_map("app.NpcDef.ID_Fixed")) do
                    if current ~= scene_generation or scene_transition.active then return end
                    pcall(discover, manager, fixed)
                end
            else
                bootstrap_at = now + (tonumber(config.inspect_interval) or 1.0)
            end
        end
        if next(pending) == nil then return end
        local batch = pending
        pending = {}
        for pointer, request in pairs(batch) do
            if request.generation == current and scene_generation == current and not scene_transition.active then
                local status = accept(request.actor, request.source or "app.NpcCharacter.doStartBegin")
                if status == "waiting" then
                    -- 开始事件可能比根对象就绪早。同一个请求沿用原本的登记寿命。
                    request.first = request.first or now
                    if now-request.first <= (tonumber(config.registered_entry_ttl) or 3.0)
                        and scene_generation == current and not pending[pointer] then pending[pointer] = request end
                end
            end
        end
    end
    function lifecycle.transition()
        pending, bootstrap_at, lifecycle.due, lifecycle.warming, lifecycle.rejoin = {}, 0, nil, nil, nil
        lifecycle.cohort, lifecycle.arrival_sources = nil, nil
    end
    function lifecycle.alive(entry)
        local ok, valid = pcall(managed.call, entry.character, "get_Valid")
        return ok and valid == true
    end
    -- 两个事件均就绪才接管。若宿主少一个入口，残留回调为空操作，仍用旧登记路径。
    if sdk.hook(finish, finish_actor) == false or sdk.hook(begin, enqueue) == false then return false end
    API.npc_lifetimes, enabled = lifecycle, true
    hook_state.npc = "installed app.NpcCharacter.doStartBegin + doOnDestroy"
    record_event("hook", hook_state.npc)
    return true
end

local function install_hook(type_name, method_names, state_key)
    local td = safe_sdk_type(type_name)
    if not td then
        hook_state[state_key] = type_name .. " not found"
        return
    end
    for _, method_name in ipairs(method_names) do
        local ok_method, method = pcall(function()
            return td:get_method(method_name)
        end)
        if ok_method and method then
            local source = type_name .. "." .. method_name
            local ok_hook, err = pcall(function()
                sdk.hook(method, function(args)
                    if scene_transition.active then
                        performance.scene_registration_suppressed = performance.scene_registration_suppressed + 1
                        return
                    end
                    if normal_runtime_menu_suspended then return end
                    local pointer = args[2]
                    if not pointer then return end
                    -- 只有当前登记持有的引用才能进入此表。所有替换/退场先撤销指针，
                    -- 切场期间由上方门禁隔离，直到新场景使用独立的空表。
                    local entry = API.npc_update_entries[pointer]
                    if entry then
                        if not entry.player_character_rejected then
                            entry.observed_update, entry.source = true, source
                        end
                    else
                        API.register_npc_update(pointer, source)
                    end
                end)
            end)
            if ok_hook then
                hook_state[state_key] = "installed " .. source
                record_event("hook", hook_state[state_key])
                write_report(true)
                return
            end
            hook_state[state_key] = tostring(err)
        end
    end
    if hook_state[state_key] == "not attempted" then
        hook_state[state_key] = "no hookable method on " .. type_name
    end
end

local function apply_registered_armor_variants(now)
    if config.auto_sync_armor_variant == false then
        return
    end
    local interval = tonumber(config.armor_variant_reapply_interval) or 0.7
    if interval <= 0 or now - last_armor_variant_sync_time < interval then
        return
    end
    last_armor_variant_sync_time = now
    local recent_window = tonumber(config.armor_variant_recent_seen_window) or 1.0
    for key, entry in pairs(registered) do
        if not entry.character or not is_valid_managed_object(entry.character) or now - entry.last_seen > recent_window then
            entry.armor_variant_status = "skipped stale registered entry"
            record_event("stale registered entry", tostring(key))
        elseif entry.applied and entry.character and entry.target then
            local ok, status = apply_armor_variant_with_api(entry.character, entry.target, entry.bone_body_id or entry.body_id,
                {avm_npc_id=entry.npc_id, avm_body=entry.body_id})
            entry.armor_variant_ok = ok
            entry.armor_variant_status = status
        end
    end
end

-- 就绪样本不能替代最终校验：重新取当前对象，再核对相同的骨骼签名。
local function apply_ready_registered_entry(entry, ready_state, variant_batch)
    local pending_target = entry.pending_target
    local pending_body_id = entry.pending_body_id
    local pending_bone_body_id = entry.pending_bone_body_id
    local expected_signature = ready_state and ready_state.signature or entry.readiness_signature
    if not expected_signature then
        clear_entry_readiness(entry, "missing final readiness signature", false)
        entry.next_readiness_probe = normal_runtime_clock() + (tonumber(config.readiness_retry_interval) or 0.1)
        return false
    end

    -- Final application never trusts the wrappers used by the preceding readiness frames.
    -- Reacquire the character root, outfit carrier, candidate, Motion, CustomSkeleton and
    -- holder, then require an exact signature match inside inspect_character().
    local root_ok, root_obj = safe_call(entry.character, "get_GameObject")
    if not root_ok or not root_obj then
        performance.game_object_failures = performance.game_object_failures + 1
        clear_entry_readiness(entry, "final root GameObject unavailable", false)
        entry.next_readiness_probe = normal_runtime_clock() + (tonumber(config.readiness_retry_interval) or 0.1)
        return false
    end
    clear_fallback_cache(entry)
    if entry.session_unmatched_key then
        session_unmatched_cache[entry.session_unmatched_key] = nil
    end
    entry.session_unmatched_key = nil
    entry.session_unmatched_generation = nil
    local resolution, match_status = resolve_target(entry.character, root_obj, entry)
    entry.match_status = match_status or (resolution and resolution.match_source) or "unmatched"
    if not resolution then
        clear_entry_readiness(entry, "final target resolution failed: " .. tostring(entry.match_status), true)
        return false
    end
    local target = resolution.target
    local current_body_id = resolution.body_id or (target and target.body_id)
    local current_bone_body_id = target and (target.bone_system_body_id or current_body_id or target.body_id) or nil
    if target ~= pending_target
        or tostring(current_body_id or "") ~= tostring(pending_body_id or "")
        or tostring(current_bone_body_id or "") ~= tostring(pending_bone_body_id or "") then
        performance.readiness_final_mismatches = performance.readiness_final_mismatches + 1
        clear_entry_readiness(entry, "target changed before final apply", true)
        return false
    end

    local ok, detail, matched_target, matched_body_id, matched_bone_body_id, armor_variant_status =
        inspect_character(entry.character, entry.source, resolution, entry, {
            root_obj = root_obj,
            expected_readiness_signature = expected_signature,
            defer_candidate_children = true,
            variant_batch = variant_batch
        })
    if not ok then
        performance.readiness_final_mismatches = performance.readiness_final_mismatches + 1
        begin_entry_readiness(entry, resolution)
        clear_entry_readiness(entry, "final apply deferred: " .. tostring(detail), false)
        entry.next_readiness_probe = normal_runtime_clock() + (tonumber(config.readiness_retry_interval) or 0.1)
        return false
    end
    entry.applied = true
    entry.target = matched_target
    entry.resolved_target = matched_target
    entry.body_id = matched_body_id
    entry.bone_body_id = matched_bone_body_id
    entry.armor_variant_status = armor_variant_status
    clear_entry_readiness(entry, "applied", true)
    return true
end

-- 已应用目标和明确未命中目标均快速跳过；周期差分重同步默认关闭。
local function update_registered()
    local now = normal_runtime_clock()
    local variant_batch
    local inspect_interval = tonumber(config.inspect_interval) or 1.0
    local entry_ttl = tonumber(config.registered_entry_ttl) or 3.0
    -- 没有新实例和待办理事项时，直接等原有的下一次复查。姿态解算仍由
    -- LateUpdateBehavior 逐帧执行，手动改装、脚部重绑和销毁均会立刻唤醒登记。
    local life = API.npc_lifetimes
    local regroup = life and life.rejoin
    if life then
        life.rejoin = nil
        local periodic = config.auto_sync_armor_variant ~= false and (tonumber(config.armor_variant_reapply_interval) or 0.7) > 0
        if not periodic and life.due and life.at <= now and now < life.due
            and life.interval == inspect_interval and life.dictionary == dictionary_generation
            and life.enabled == config.enabled and life.apply == config.auto_apply_bone then
            write_report(false)
            return
        end
        life.at, life.due = now, now + inspect_interval
        -- 各个部件和空装备的确认时机可能晚于第一次名册检查。借下一次
        -- 正常到期的遍历将已完成项重新对齐，不另设轮询，不推迟任何更新。
        if regroup or life.cohort and (now >= life.cohort or life.interval ~= inspect_interval) then
            regroup, life.cohort = true, life.due
        end
        life.interval, life.dictionary = inspect_interval, dictionary_generation
        life.enabled, life.apply = config.enabled, config.auto_apply_bone
    end
    for key, entry in pairs(registered) do
        if entry.scene_generation ~= scene_generation then
            record_event("stale_scene_generation", tostring(key))
            API.retire_registered_entry(entry)
            registered[key] = nil
        elseif entry.lifetime_ended or entry.player_character_rejected then
            if entry.lifetime_ended then API.forget_npc_bone(entry) end
            API.retire_registered_entry(entry)
            registered[key] = nil
        else
            if entry.observed_update or API.npc_lifetimes then
                entry.observed_update, entry.last_seen = nil, now
            end
            -- 分帧建立的登记会有不同的复查时钟。淡入时借原生名册补查，
            -- 同步核对一次已完成的缓存项，避免进场后每秒唤醒几十轮遍历。
            -- 首次装配、未就绪对象及重新装配中的对象保留自己的时机。
            local together = regroup and entry.registration_idle and not entry.outfit_refresh_task
            if together then entry.next_lifetime_check = now end
            local inspect_due = now - entry.last_inspect >= inspect_interval
                or together and (entry.session_unmatched_key ~= nil
                    or config.apply_once == true and entry.applied and entry.target ~= nil)
            local expired = now - entry.last_seen > entry_ttl
            -- 空闲项无需逐帧遍历装配阶段。沿用原时钟、过期及复查条件。
            -- 换装会重置 last_inspect，重绑脚部时清除空闲标记。
            if entry.registration_idle and not inspect_due and not expired
                and now < entry.next_lifetime_check then
                goto next_registration
            end
            entry.registration_idle = nil
            local pending_bone = entry.pending_target and config.auto_apply_bone ~= false
            local work_due = config.enabled and not entry.ignored_runtime_type and entry.wmp_admitted ~= false
                and (inspect_due or pending_bone or entry.nonhuman_ik_pending or entry.adult_head_pending
                    or entry.nonhuman_fingers_pending or entry.human_aux_pending or entry.nonhuman_forefoot_pending)
            local valid = entry.character ~= nil
            -- 无装配工作的一帧只使用 Lua 心跳。即将调用游戏或到达原检查间隔时核对包装。
            if valid and (work_due or expired or now >= (entry.next_lifetime_check or 0)) then
                valid = is_valid_managed_object(entry.character)
                if valid and API.npc_lifetimes and now >= (entry.next_lifetime_check or 0) then
                    valid = API.npc_lifetimes.alive(entry)
                end
                entry.next_lifetime_check = now + inspect_interval
            end
            if not valid or expired then
                record_event("stale_registered_entry", tostring(key))
                if not valid then API.forget_npc_bone(entry) end
                API.retire_registered_entry(entry)
                registered[key] = nil
            elseif work_due and nonhuman_family.admitted(entry)
                and not (entry.outfit_refresh_task and API.waits_for_outfit_refresh(entry.outfit_refresh_task)) then
                if entry.nonhuman_ik_pending then nonhuman_ik.update(entry, now) end
                if entry.adult_head_pending then nonhuman_ik.update_head(entry, now) end
                if entry.nonhuman_fingers_pending then nonhuman_fingers.update(entry, now) end
                if entry.human_aux_pending then human_aux.update(entry, now) end
                if entry.nonhuman_forefoot_pending then nonhuman_forefoot.update(entry, now) end
                if entry.pending_target and config.auto_apply_bone ~= false then
                    local ready_state = update_entry_readiness(entry, now)
                    if ready_state then
                        variant_batch = variant_batch or {configs = {arrival_sources = life and life.arrival_sources}, presets = {}}
                        apply_ready_registered_entry(entry, ready_state, variant_batch)
                    end
                elseif inspect_due then
                    entry.last_inspect = now
                    local same_generation = entry.dictionary_generation == dictionary_generation
                    local session_cached = entry.session_unmatched_key
                        and entry.session_unmatched_generation == dictionary_generation
                        and API.unmatched_cached(entry, entry.session_unmatched_key)
                    -- Refresh established bone ownership at the existing inspection cadence.
                    local family = entry.applied and entry.nonhuman_family
                    local bound_root = entry.adult_head_root or (family and family.ik_asset and family.root)
                    if bound_root and nonhuman_ik.refresh_bound_instance(entry, now, bound_root, family) then
                        if registered[key] == entry then register_character(entry.character, entry.source, entry) end
                    elseif session_cached and not nonhuman_family.can_take_owned_wyverian(entry) then
                        performance.session_unmatched_cache_hits = performance.session_unmatched_cache_hits + 1
                        entry.match_status = "unmatched_session_cache"
                    elseif config.apply_once == true and entry.applied and entry.target and same_generation then
                        performance.apply_once_fast_skips = performance.apply_once_fast_skips + 1
                        entry.match_status = "apply_once_cached"
                    else
                        local root_ok, root_obj = safe_call(entry.character, "get_GameObject")
                        if not root_ok or not root_obj then
                            performance.game_object_failures = performance.game_object_failures + 1
                            record_event("registered_game_object_failed", tostring(key))
                            API.retire_registered_entry(entry)
                            registered[key] = nil
                        else
                            local resolution, match_status = resolve_target(entry.character, root_obj, entry)
                            entry.match_status = match_status or (resolution and resolution.match_source) or "unmatched"
                            if resolution and (config.apply_once ~= true or not entry.applied or resolution.cache_changed) then
                                if config.auto_apply_bone == false or API.npc_bones_paused then
                                    local ok, _, matched_target, matched_body_id, matched_bone_body_id, armor_variant_status =
                                        inspect_character(entry.character, entry.source, resolution, entry, {armor_only=API.npc_bones_paused})
                                    if ok then
                                        entry.applied = true
                                        entry.target = matched_target
                                        entry.resolved_target = matched_target
                                        entry.body_id = matched_body_id
                                        entry.bone_body_id = matched_bone_body_id
                                        entry.armor_variant_status = armor_variant_status
                                    end
                                else
                                    if begin_entry_readiness(entry, resolution) then
                                        local ready_state = update_entry_readiness(entry, now)
                                        if ready_state then
                                            variant_batch = variant_batch or {configs = {arrival_sources = life and life.arrival_sources}, presets = {}}
                                            apply_ready_registered_entry(entry, ready_state, variant_batch)
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
            if not (entry.pending_target or entry.nonhuman_ik_pending or entry.adult_head_pending
                or entry.nonhuman_fingers_pending or entry.human_aux_pending or entry.nonhuman_forefoot_pending) then
                entry.registration_idle = true
            end
        end
        ::next_registration::
        if life and life.due and registered[key] == entry then
            if not entry.registration_idle then life.due = nonhuman_retry.next_due(entry, life.due) end
            if not life.due or not entry.next_lifetime_check then
                life.due = nil
            else
                life.due = math.min(life.due, entry.next_lifetime_check)
                if entry.wmp_admitted ~= false and not entry.ignored_runtime_type and config.enabled then
                    life.due = math.min(life.due, entry.last_inspect + inspect_interval)
                end
            end
        end
    end
    apply_registered_armor_variants(now)
    write_report(false)
end

-- 菜单重建保留人物根；只唤醒对应注册项，并保留首次挂骨前的独立资源用于取消。
(function()
    local identity = avm_identity
    local Armor = assert(loadfile("reframework/autorun/WildsMakeoverProject/ArmorProfile.lua"))()
    local requests, variants, originals, generation, scope = {}, {}, {}, scene_generation
    local pending = {}
    local terminal = { ready = true, native_restored = true, native_unmodified = true,
        motion_deferred = true, failed = true, superseded = true }

    local function address(object)
        if not object then return nil end
        local ok, value = pcall(function() return object:get_address() end)
        return ok and type(value) == "number" and value > 0 and string.format("%x", value) or nil
    end

    local function read(object, method, ...)
        local ok, value = safe_call(object, method, ...)
        if ok then return value end
    end

    local function path(skeleton)
        if API.skeleton_path then return API.skeleton_path(skeleton) end
        local holder = read(skeleton, "get_SkeletonResourceHandle")
        return holder and read(holder, "get_ResourcePath")
    end

    local function same_path(left, right)
        return type(left) == "string" and type(right) == "string"
            and left:lower():gsub("\\", "/") == right:lower():gsub("\\", "/")
    end

    local function protected(callback)
        if not scope then
            local api = _G.WMPStaticSession
            scope = api and api.with_global_frame
        end
        if type(scope) ~= "function" then return nil, "native_global_frame_unavailable" end
        return scope(callback)
    end

    local function same(request, other)
        return other and request.npc_id == other.npc_id and request.root == other.root
            and request.input == other.input and request.outfit == other.outfit
            and request.revision == other.revision and request.variant_only == other.variant_only
    end

    local function receipt(task, status, reason)
        local value = { npc_id = task.npc_id, root = task.root, input = task.input,
            outfit = task.outfit, revision = task.revision, variant_only = task.variant_only,
            status = status or task.status, reason = reason or task.reason }
        if task.path then value.path = task.path end
        return true, value.reason, value
    end

    local function set(task, status, reason)
        if terminal[task.status] then return end
        task.status, task.reason = status, reason
        if terminal[status] then pending[task] = nil end
    end

    function API.npc_reload(request)
        if type(request) ~= "table" or type(request.npc_id) ~= "string"
            or type(request.root) ~= "string" or not request.root:match("^[0-9a-f]+$")
            or type(request.input) ~= "string" or not request.input:match("^[0-9a-f]+$")
            or type(request.revision) ~= "number"
            or request.variant_only ~= nil and (request.variant_only ~= true or not avm_presets.body_id(request.outfit))
            or request.outfit ~= nil and type(request.outfit) ~= "string" then
            return false, "invalid_npc_reload_request"
        end
        local queue = request.variant_only and variants or requests
        local previous = queue[request.npc_id]
        if same(request, previous) then return receipt(previous) end
        if previous then set(previous, "superseded", "request_superseded") end
        local task = { npc_id = request.npc_id, root = request.root, input = request.input,
            outfit = request.outfit, revision = request.revision, generation = scene_generation,
            status = "queued", reason = "queued", variant_only = request.variant_only,
            deadline = normal_runtime_clock() + 15 }
        queue[task.npc_id], pending[task] = task, true
        return receipt(task)
    end

    function API.npc_reload_status(request)
        if type(request) ~= "table" then return false, "invalid_npc_reload_request" end
        local task = (request.variant_only and variants or requests)[request.npc_id]
        if not same(request, task) then return receipt(request, "superseded", "request_superseded") end
        return receipt(task)
    end

    function API.npc_reload_cancel(request)
        if type(request) ~= "table" then return false, "invalid_npc_reload_request" end
        local task = (request.variant_only and variants or requests)[request.npc_id]
        if not same(request, task) then return receipt(request, "superseded", "request_superseded") end
        if not terminal[task.status] then set(task, "superseded", "request_cancelled") end
        return receipt(task)
    end

    local resolve

    local function original_for_input(root, motion, skeleton, key, motion_id, skeleton_id, input)
        local original = originals[key]
        if not original or (original.motion == motion_id and original.skeleton == skeleton_id) then return original end
        -- 同一 NPC 换了原生部件时，以当前控制器的新输入和已验证的骨架归属接续。
        if not input or not original.input or input == original.input then
            return nil, "bone_components_changed"
        end
        local actual = path(skeleton)
        local baseline = original.path or original.backend and original.backend.path
        if not same_path(actual, baseline) and not same_path(actual, original.owned_path) then
            if not API.capture_original then return nil, "bone_resource_changed" end
        end
        if API.capture_original then
            local source, reason = protected(function() return API.capture_original(root, motion, skeleton) end)
            if not source then return nil, reason or "restore_baseline_unavailable" end
            if baseline and not same_path(source.path, baseline) then return nil, "bone_resource_changed" end
            original.backend, original.backend_reason = source, nil
        elseif original.unavailable then
            return nil, "restore_baseline_unavailable"
        end
        original.motion, original.skeleton = motion_id, skeleton_id
        return original
    end

    local function ik_key(path)
        if type(path) == "string" then
            return path:gsub("^@", ""):lower():gsub("\\", "/"):gsub("%.ikleg2%.%d+$", ".ikleg2")
        end
    end

    local function ik_owner(root, component)
        local key = address(root)
        local component_id = address(component)
        if key and component_id and address(read(component, "get_GameObject")) == key then
            return originals[key], component_id
        end
    end

    -- 只登记 WMP 已提交且读回的写入。同一根重建骨架时，原生腿部组件可能没有随之更换。
    function API.record_npc_ik(root, component, before, applied, ready)
        local original, component_id = ik_owner(root, component)
        if not original or not ik_key(before) or not ik_key(applied) or ik_key(before) == ik_key(applied) then return end
        original.ik = {component=component_id, path=before, applied=ik_key(applied), ready=ready}
    end

    function API.owns_npc_ik(root, component, path)
        local original, component_id = ik_owner(root, component)
        local ik = original and original.ik
        return ik and ik.component == component_id and ik.applied == ik_key(path)
    end

    function API.record_npc_retarget(root, rig, sex)
        local original = originals[address(root)]
        if original then original.retarget = {component=rig, sex=sex} end
    end

    function API.owns_previous_npc_bone(root, state, entry)
        local original = originals[address(root)]
        return entry.npc_bone_input ~= nil and original and original.input
            and original.input ~= entry.npc_bone_input
            and same_path(path(state.custom_skeleton), original.owned_path)
    end

    function API.capture_npc_bone(root, motion, skeleton, entry, input)
        local key, motion_id, skeleton_id = address(root), address(motion), address(skeleton)
        if not key or not motion_id or not skeleton_id then return nil, "bone_identity_unavailable" end
        if entry then entry.npc_bone_root = key end
        if not input and entry then
            input = entry.npc_bone_input
            if not input and not originals[key] and entry.npc_id then
                local owner = resolve({npc_id=entry.npc_id,root=key})
                input = owner and address(owner.input)
            end
        end
        local original, changed = original_for_input(root, motion, skeleton, key, motion_id, skeleton_id, input)
        if changed then return nil, changed end
        if API.capture_original then
            local first_mount = original == nil and entry ~= nil and registered[entry.registration_key] == entry
            original = original or {motion=motion_id, skeleton=skeleton_id, input=input, unavailable=true}
            if not original.backend then
                original.backend, original.backend_reason = protected(function()
                    return API.capture_original(root, motion, skeleton, first_mount)
                end)
            end
            original.stage_path, original.stage_epoch = path(skeleton), read(motion, "get_SkeletonConstructCount")
            originals[key] = original
            return true
        end
        if original then
            if not original.unavailable and not same_path(path(skeleton), original.path)
                and not same_path(path(skeleton), original.owned_path) then return nil, "bone_resource_changed" end
            original.stage_path, original.stage_epoch = path(skeleton), read(motion, "get_SkeletonConstructCount")
            return true
        end
        -- UBS 的已选配置公布前上游可能已经挂骨；此处不能把作者资源当作原装。
        if API.outfit_profile then
            originals[key] = { motion = motion_id, skeleton = skeleton_id, input = input, unavailable = true,
                stage_path = path(skeleton), stage_epoch = read(motion, "get_SkeletonConstructCount") }
            return true
        end
        local original_path = path(skeleton)
        if type(original_path) ~= "string" or original_path == "" then return nil, "native_bone_path_pending" end
        return protected(function()
            local resource = sdk.create_resource("via.motion.SkeletonResource", original_path)
            if not resource then return nil, "native_bone_resource_pending" end
            local holder = resource:create_holder_global("via.motion.SkeletonResourceHolder")
            if not holder then return nil, "native_bone_holder_pending" end
            holder:add_ref()
            if read(holder, "get_ResourcePath") ~= original_path then return nil, "native_bone_holder_mismatch" end
            originals[key] = { motion = motion_id, skeleton = skeleton_id, input = input,
                path = original_path, holder = holder, resource = resource,
                joint_count = read(motion, "get_JointCount"),
                stage_path = original_path, stage_epoch = read(motion, "get_SkeletonConstructCount") }
            return true
        end)
    end

    function API.forget_npc_bone(entry)
        if entry and entry.npc_bone_root then originals[entry.npc_bone_root] = nil end
    end

    function API.original_npc_bone_path(root, motion, skeleton)
        local original = originals[address(root)]
        if original and original.motion == address(motion) and original.skeleton == address(skeleton) then
            return original.path or original.backend and original.backend.path
        end
    end

    local function release_owned_retarget(root, original)
        local retarget = original and original.retarget
        if not retarget then return "ready" end
        local status, detail = API.release_npc_retarget(root, retarget.component, retarget.sex)
        if status == "ready" then original.retarget = nil end
        return status, detail
    end

    function API.prepare_npc_stock(root, motion, skeleton, entry, body)
        if not API.prepare_stock then return true end
        local original = originals[address(root)]
        if not original or not original.backend then
            entry.stock_prepare_status = "failed"
            entry.stock_prepare_reason = original and original.backend_reason or "restore_baseline_unavailable"
            return false, entry.stock_prepare_reason
        end
        -- 切回普通装备时只收回 WMP 原先装到空槽的 Rig。
        local status, reason = release_owned_retarget(root, original)
        if status == "ready" then
            status, reason = API.prepare_stock(root, motion, skeleton, original.backend, entry, body)
        end
        entry.stock_prepare_status, entry.stock_prepare_reason = status, reason
        return status == "ready", reason
    end

    function API.forefoot_reload_witness(entry, plan, root, motion, skeleton, normalize)
        local task = entry.npc_bone_input and requests[entry.wmp_context_npc_id]
        if not task or terminal[task.status] or task.generation ~= scene_generation
            or task.root ~= address(root) or task.input ~= entry.npc_bone_input or task.outfit ~= plan.body_id then return end
        local original = originals[task.root]
        if not original or original.motion ~= address(motion) or original.skeleton ~= address(skeleton)
            or normalize(original.owned_path) ~= plan.desired then return end
        return true, original.reconstructing and original.stage_epoch or nil
    end

    function API.record_npc_bone(root, motion, skeleton, expected, status)
        local original = originals[address(root)]
        if original and original.motion == address(motion) and original.skeleton == address(skeleton) then
            local actual = path(skeleton)
            if not same_path(actual, expected) then return false, "bone_readback_mismatch" end
            original.owned_path = actual
            original.reconstructing = not same_path(original.stage_path, actual)
            return true, status
        end
        return false, "bone_owner_unavailable"
    end

    -- 每次从当前 NpcManager 取对象；请求只包含跨 VM 的标量身份。
    resolve = function(task)
        local manager = sdk.get_managed_singleton("app.NpcManager")
        if not manager then return nil, "npc_manager_pending" end
        local members = {}
        for _, id in ipairs(identity.members(task.npc_id)) do members[id] = true end
        for fixed, id in pairs(build_npc_id_value_map("app.NpcDef.ID_Fixed")) do
            if members[id] then
                local info = read(manager, "findNpcInfo_NpcId(app.NpcDef.ID_Fixed)", fixed)
                if info and read(info, "get_CharacterValid") == true then
                    local accessor = read(info, "get_NpcAccessor")
                    local entity = read(accessor, "get_NpcEntity")
                    local controller = read(entity, "get_VisualController")
                    local _, root = safe_field(controller, "_Owner")
                    local _, input = safe_field(controller, "_VisualSetting")
                    local _, destroying = safe_field(controller, "_IsDestroy")
                    if destroying == false and address(root) == task.root and input
                        and (not task.input or address(input) == task.input)
                        and is_valid_managed_object(root) then
                        local character = read(accessor, "get_Character")
                        if is_valid_managed_object(character) and address(get_game_object(character)) == task.root then
                            return { root = root, character = character, input = input, controller = controller }
                        end
                    end
                end
            end
        end
        return nil, "npc_owner_or_input_changed"
    end

    local function equipped_chest(current)
        local _, hunter = safe_field(current.controller, "_HunterEquipCreator")
        local _, creators = safe_field(hunter, "_ArmorCreator")
        local ok, creator = pcall(function()
            if creators and creators:get_size() >= 2 then return creators:get_element(1) end
        end)
        if not ok or not creator or read(creator, "get_IsReady()") ~= true then return end
        local _, visual = safe_field(creator, "_VisualSetting")
        local _, object = safe_field(creator, "_Object")
        if not same_runtime_object(visual, current.input) or not is_valid_managed_object(object)
            or read(object, "get_Valid") ~= true then return end
        return object, creators
    end

    local function current_input_body(input)
        local ok, body, instantiated = pcall(Armor.source_body_id, input, true)
        if ok and body and instantiated == body then return body end
    end

    local function reload_chest(current, outfit)
        local object = equipped_chest(current)
        if not object then return end
        -- 创建器归属已核对。套装身份取同一输入的胸甲编号，保留实际对象名供诊断。
        local body = current_input_body(current.input)
        if body ~= outfit then return end
        local name = get_game_object_name(object)
        local gender = body:sub(3, 4) == "03" and 1 or 0
        return {chest_object=object, chest_name=name, chest_body_id=body,
            source="wmp_hot_armor_creator", cache_route="direct"}, gender
    end

    function API.read_reload_chest(character, root, npc_id)
        local task = requests[npc_id]
        if not task or not task.outfit or task.generation ~= scene_generation or task.root ~= address(root)
            or task.status == "superseded" then return end
        local current = resolve(task)
        if not current or not same_runtime_object(current.character, character) then return end
        local chest, gender = reload_chest(current, task.outfit)
        -- 已接收的换装不能再从尚未换掉的旧模型判断骨架。
        return chest, gender, not chest
    end

    function API.ordinary_reload_target(entry, outfit, gender, stock_only)
        local authored = auto_by_body_id[outfit]
        -- getParts 可能仍取不到新胸甲。已验证的组件不需要再经过未命中缓存。
        if not stock_only and API.has_active_auto_bone_profile(authored) then return authored, "auto_by_body_id" end
        local target = entry.stock_reload_target
        if not target or target.body_id ~= outfit then
            local fallback = {
                FbxPath = gender == 1 and "WMP_StockHumanFemale" or "WMP_StockHumanMale",
                Enable = true, FixBone = true, HideFace = false, HideHair = false, BindFace = false,
                HideSlinger = false, DispOffOutDoorCookingHelmChange = false,
            }
            target = {body_id = outfit, bone_system_body_id = outfit, stock_fallback = fallback}
            if nonhuman_family.can_take_owned_wyverian(entry) then target.wyverian_fallback = fallback end
            entry.stock_reload_target = target
        end
        return target, "wmp_stock_reload"
    end

    function API.waits_for_outfit_refresh(task)
        return requests[task.npc_id] == task and not terminal[task.status] and task.backend_refresh_wait == true
    end

    local function refresh_backend_outfit(task, current)
        if not API.refresh_outfit or task.backend_refresh_done then return end
        local chest = reload_chest(current, task.outfit)
        if not chest then return end
        if task.backend_refresh_wait then
            local called, ready = pcall(API.outfit_refresh_ready, current.root, chest.chest_object)
            if not called then record_event("outfit_backend_refresh_error", tostring(ready)) end
            if called and not ready then return end
            task.backend_refresh_wait, task.backend_refresh_done = nil, true
            return
        end
        local called, result = pcall(API.refresh_outfit, current.root, chest.chest_object)
        if not called then record_event("outfit_backend_refresh_error", tostring(result)) end
        -- UBS publishes its selected profile in its own update. Let it finish
        -- before WMP can interpret the temporarily missing profile as stock.
        task.backend_refresh_wait = called and result == "queued" and type(API.outfit_refresh_ready) == "function" or nil
        task.backend_refresh_done = not task.backend_refresh_wait and (not called or result ~= "pending")
    end

    local function ready_armor(current,body_id)
        if read(current.controller,"isBodyReady()") ~= true or read(current.controller,"get_IsEnd()") ~= true then
            return nil,"avm_model_pending"
        end
        local object, creators = equipped_chest(current)
        if not object then return nil,"avm_chest_pending" end
        local body = current_input_body(current.input)
        if body ~= body_id then return nil,"request_superseded" end
        local parts, has_mesh = {}, false
        for slot = 0, math.min(creators:get_size()-1,5) do
            local creator = creators:get_element(slot)
            local _, part = safe_field(creator,"_Object")
            if part and read(part,"get_Valid") == true then
                local _, input = safe_field(creator,"_VisualSetting")
                if not same_runtime_object(input,current.input) or read(creator,"get_IsReady()") ~= true then
                    return nil,"avm_parts_pending"
                end
                for _, mesh in ipairs(collect_mesh_components_recursive(part)) do
                    if read(mesh,"get_MeshReady()") ~= true or read(mesh,"get_MaterialReady()") ~= true then
                        return nil,"avm_materials_pending"
                    end
                    has_mesh = true
                end
                parts[#parts+1] = part
            end
        end
        if not has_mesh then return nil,"avm_materials_pending" end
        return parts,{chest_object=object,chest_name=get_game_object_name(object),chest_body_id=body,
            source="npc_avm",cache_route="direct"}
    end

    function API.current_avm_armor(id,root,body)
        local current = resolve({npc_id=identity.rule_id(id),root=address(root)})
        local parts = current and ready_armor(current,body)
        if parts then return parts,address(current.input) end
    end

    local function refresh_variant(task,current)
        local kind_ok, kind = pcall(function() return current.character:get_type_definition():get_full_name() end)
        if kind_ok and (kind == "app.PorterCharacter" or kind == "app.OtomoCharacter") then
            return set(task,"failed","npc_avm_unsupported_character")
        end
        if not config.enabled or not nonhuman_family.admitted({character=current.character,npc_id=task.npc_id}) then
            return set(task,"failed","npc_avm_disabled")
        end
        local body = task.outfit
        local parts, chest = ready_armor(current,body)
        if not parts then return set(task,chest=="request_superseded" and "superseded" or "variant_pending",chest) end
        local resolution = resolve_target(current.character,current.root,new_event_cache_entry(),{
            npc_id=task.npc_id, extra_roots=parts, disable_session_cache=true, chest_state=chest,
        })
        local target = resolution and resolution.target or {body_id=body}
        local ok, detail = apply_armor_variant_with_api(current.character,target,body,{
            root_obj=current.root,current_armor=parts,avm_npc_id=task.npc_id,avm_body=body,avm_refresh=true,avm_input=task.input,
        })
        set(task,ok and "ready" or detail == "npc_avm_native_setter_incomplete" and "variant_pending" or "failed",detail)
    end

    local function retire_restore_entry(current)
        local entry = registered[tostring(current.character)]
        if entry then
            if entry.session_unmatched_key then session_unmatched_cache[entry.session_unmatched_key] = nil end
            API.retire_registered_entry(entry, true)
            registered[tostring(current.character)] = nil
        end
    end

    local function restore_npc_ik(task, root, original)
        local ik = original.ik
        if not ik then return "ready" end
        local component = get_component(root, "via.motion.IkLeg2")
        local owner, component_id = ik_owner(root, component)
        if not owner then return "pending", "native_ik_component_pending" end
        if component_id ~= ik.component then
            original.ik = nil
            return "ready"
        end
        local current = ik_key(read(read(component, "get_IkLeg2Asset"), "get_ResourcePath"))
        if not current then return "pending", "native_ik_asset_pending" end
        if current == ik_key(ik.path) then
            if ik.ready and read(component, "get_Setuped") ~= true then
                return "pending", "waiting_for_native_ik_setup"
            end
            original.ik = nil
            return "ready"
        end
        if current ~= ik.applied then return "failed", "native_ik_resource_changed" end
        if not task.ik_restore_started then
            local resource = sdk.create_resource("via.motion.IkLeg2Resource", ik.path)
            local holder = resource and resource:create_holder_global("via.motion.IkLeg2ResourceHolder")
            if not holder then return "pending", "native_ik_resource_pending" end
            if ik_key(read(holder, "get_ResourcePath")) ~= ik_key(ik.path) then
                return "failed", "native_ik_holder_mismatch"
            end
            local verified = requests[task.npc_id] == task and not terminal[task.status] and resolve(task)
            local current_ik = verified and get_component(verified.root, "via.motion.IkLeg2")
            local current_path = read(read(current_ik, "get_IkLeg2Asset"), "get_ResourcePath")
            if not verified or not API.owns_npc_ik(verified.root, current_ik, current_path) then
                return "failed", "native_ik_owner_changed"
            end
            holder:add_ref()
            task.ik_restore_started = true
            safe_call(current_ik, "set_IkLeg2Asset(via.motion.IkLeg2ResourceHolder)", holder)
        end
        return "pending", "waiting_for_native_ik_asset"
    end

    local function finish_restore(task, current, input, original, restored_path)
        local status, detail = restore_npc_ik(task, current.root, original)
        if requests[task.npc_id] ~= task or terminal[task.status] then return end
        if status ~= "ready" then
            set(task, status == "pending" and "restore_pending" or "failed", detail)
            return
        end
        original.owned_path, original.input, task.path = nil, input, restored_path
        set(task, "native_restored", "native_restored")
    end

    local function declares_hunter_chest(input)
        local ok, equip = safe_field(input, "_HunterEquipData")
        if not ok then return end
        if not equip then return false end
        local _, armor = safe_field(equip, "_ArmorData")
        local _, slots = safe_field(armor, "_ArmorParts")
        local got, chest = pcall(function()
            return slots and slots:get_size() >= 2 and slots:get_element(1)
        end)
        if not got or not chest then return end
        local _, instantiated = safe_field(chest, "_IsInstantiate")
        return instantiated
    end

    local function original_input_witness(task, current)
        if declares_hunter_chest(current.input) ~= false or equipped_chest(current) then return end
        local identity = {npc_id=task.npc_id, root=task.root, input=task.input}
        local generation = task.generation
        return function()
            return generation == scene_generation and not scene_transition.active and resolve(identity) ~= nil
        end
    end

    local function restore(task, current)
        local state, reason = probe_candidate_bone_state(current.root, "root")
        if not state then set(task, "restore_pending", reason); return end
        local input = address(current.input)
        local held = originals[task.root]
        local status, detail = release_owned_retarget(current.root, held)
        if status ~= "ready" then
            set(task, status == "pending" and "restore_pending" or "failed", detail)
            return
        end
        -- 原装也可以穿猎人装备。只将同一装配器已就绪的真实胸甲交给作者后端验证。
        local chest = API.native_outfit_readback and declares_hunter_chest(current.input) == true
            and equipped_chest(current)
        if chest then
            local checked, mounted, derived = pcall(API.native_outfit_readback,
                current.root, chest, state.custom_skeleton)
            if checked and mounted then
                if not task.restoring then retire_restore_entry(current) end
                if held then held.owned_path, held.input = derived and mounted or nil, input end
                task.path = mounted
                record_event("native_outfit_delegated", task.npc_id .. " " .. mounted)
                set(task, "native_restored", "native_outfit_delegated")
                return
            end
        end
        local original, changed = original_for_input(current.root, state.motion, state.custom_skeleton,
            task.root, address(state.motion), address(state.custom_skeleton), input)
        if changed then
            set(task, changed:find("pending", 1, true) and "restore_pending" or "failed", changed)
            return
        end
        if API.restore_original then
            if not original or not original.backend then
                API.capture_npc_bone(current.root, state.motion, state.custom_skeleton, nil, input)
                original = originals[task.root]
            end
            if not original or not original.backend then
                local detail = original and original.backend_reason or "restore_baseline_unavailable"
                set(task, detail and detail:find("pending",1,true) and "restore_pending" or "failed", detail); return
            end
            if original.motion ~= address(state.motion) or original.skeleton ~= address(state.custom_skeleton) then
                set(task, "failed", "bone_components_changed"); return
            end
            if not task.restoring then retire_restore_entry(current); task.restoring = true end
            local witness = not task.backend_restore_epoch and original_input_witness(task, current) or nil
            local status, detail, restored_path = API.restore_original(current.root, state.motion,
                state.custom_skeleton, original.backend, task, witness)
            if status == "ready" then
                finish_restore(task, current, input, original, restored_path)
            else
                set(task, status == "pending" and "restore_pending" or "failed", detail)
            end
            return
        end
        if original and original.unavailable or not original and API.outfit_profile then
            set(task, "failed", "restore_baseline_unavailable"); return
        end
        if not original then set(task, "native_unmodified", "native_unmodified"); return end
        if original.motion ~= address(state.motion) or original.skeleton ~= address(state.custom_skeleton) then
            set(task, "failed", "bone_components_changed"); return
        end
        if not same_path(state.resource_path, original.path) and not same_path(state.resource_path, original.owned_path) then
            set(task, "failed", "bone_resource_changed"); return
        end
        if not task.restoring then
            retire_restore_entry(current)
            if not same_path(state.resource_path, original.path) then
                task.restore_epoch = read(state.motion, "get_SkeletonConstructCount")
                if type(task.restore_epoch) ~= "number" then
                    set(task, "failed", "native_bone_epoch_unavailable"); return
                end
                state.custom_skeleton:call("set_SkeletonResourceHandle", original.holder)
                state.custom_skeleton:call("applyCustomJoint")
            end
            task.restoring = true
        end
        local verified, detail = probe_candidate_bone_state(current.root, "root")
        if not verified then set(task, "restore_pending", detail); return end
        if not same_path(verified.resource_path, original.path) then set(task, "failed", "native_bone_readback_mismatch"); return end
        if task.restore_epoch and read(verified.motion, "get_SkeletonConstructCount") == task.restore_epoch
            or original.joint_count and read(verified.motion, "get_JointCount") ~= original.joint_count then
            set(task, "restore_pending", "waiting_for_native_joint_construction"); return
        end
        finish_restore(task, current, input, original, verified.resource_path)
    end

    function API.has_npc_reload_originals()
        return next(originals) ~= nil
    end

    function API.retire_npc_reload_generation()
        if generation == scene_generation then return end
        originals, generation = {}, scene_generation
        for task in pairs(pending) do
            if task.generation ~= generation then set(task, "superseded", "scene_changed") end
        end
    end

    -- 切换接管时只重建仍在场的普通角色。旧宿主由下一次原生更新重新登记。
    -- 关闭期间仍允许换装、应用差分。联机猎人和播片有各自的入口。
    local function sync_npc_policy()
        local paused = not API.npc_bones_enabled()
        if paused == (API.npc_bones_paused == true) then return end
        API.npc_bones_paused = paused
        for key, entry in pairs(registered) do
            if not entry.ignored_runtime_type and not entry.player_character_rejected then
                if entry.session_unmatched_key then session_unmatched_cache[entry.session_unmatched_key] = nil end
                if API.npc_lifetimes then API.npc_lifetimes.resume(entry) end
                API.retire_registered_entry(entry, true)
                registered[key] = nil
            end
        end
    end

    function API.update_npc_reloads(update)
        API.retire_npc_reload_generation()
        if API.npc_bones_enabled then sync_npc_policy() end
        if API.npc_lifetimes then API.npc_lifetimes.drain(normal_runtime_clock()) end
        if not next(pending) then return update() end
        local now = normal_runtime_clock()
        for task in pairs(pending) do
            if now >= task.deadline then set(task, "failed", "npc_reload_expired") end
        end
        if not next(pending) then return update() end
        local called, ran, reason = pcall(protected, function()
            local active = {}
            for _, task in pairs(requests) do
                if not terminal[task.status] then
                    local current, detail = resolve(task)
                    if not current then
                        set(task, detail == "npc_manager_pending" and "bone_pending" or "superseded", detail)
                    elseif is_any_player_character(current.character, current.root, true) then
                        set(task, "failed", "player_character_rejected")
                    elseif not task.outfit then
                        restore(task, current)
                    elseif not config.enabled or config.auto_apply_bone == false then
                        set(task, "failed", "bone_backend_disabled")
                    elseif API.npc_bones_paused then
                        -- 调用方已核对本次模型。只刷新这身衣服，不能等已禁用的挂骨回执。
                        retire_restore_entry(current)
                        local entry = register_character(current.character, "WMP.menu_reload")
                        if entry then entry.wmp_context_npc_id = task.npc_id end
                        set(task, "native_unmodified", "provider_npc_disabled")
                    else
                        refresh_backend_outfit(task, current)
                        if not task.started then
                            normal_player_rejections[tostring(current.character)] = nil
                            local previous = registered[tostring(current.character)]
                            if previous and previous.session_unmatched_key then
                                session_unmatched_cache[previous.session_unmatched_key] = nil
                            end
                            register_character(current.character, "WMP.menu_reload", previous, true)
                            task.started = true
                        else
                            register_character(current.character, "WMP.menu_reload")
                        end
                        local entry = registered[tostring(current.character)]
                        if entry then
                            entry.wmp_context_npc_id = task.npc_id
                            entry.npc_bone_input = address(current.input)
                            entry.outfit_refresh_task = task.backend_refresh_wait and task or nil
                        end
                        active[#active + 1] = { task = task, current = current, entry = entry }
                        set(task, "bone_pending",
                            task.backend_refresh_wait and "waiting_for_ubs_outfit_selection" or "waiting_for_bone_stage")
                    end
                end
            end
            update()
            for _, task in pairs(variants) do
                if not terminal[task.status] then
                    local current, detail = resolve(task)
                    if not current then
                        set(task,detail == "npc_manager_pending" and "variant_pending" or "superseded",detail)
                    elseif is_any_player_character(current.character,current.root,true) then
                        set(task,"failed","player_character_rejected")
                    else
                        refresh_variant(task,current)
                    end
                end
            end
            for _, row in ipairs(active) do
                local task, entry = row.task, row.entry
                if requests[task.npc_id] == task and not terminal[task.status]
                    and entry and entry.stock_prepare_status == "failed" then
                    set(task, "failed", entry.stock_prepare_reason)
                elseif requests[task.npc_id] == task and not terminal[task.status]
                    and entry and entry.stock_prepare_status == "pending" then
                    set(task, "bone_pending", entry.stock_prepare_reason)
                elseif requests[task.npc_id] == task and not terminal[task.status]
                    and entry and entry.forefoot_root_failure then
                    set(task, "failed", entry.forefoot_root_failure)
                end
                local legs = entry and entry.nonhuman_ik_pending
                local root_only = legs and legs.root_only
                if requests[task.npc_id] == task and not terminal[task.status] and entry and entry.applied
                    and registered[entry.registration_key] == entry
                    and entry.body_id == task.outfit
                    and not (entry.adult_head_pending or entry.nonhuman_fingers_pending or entry.human_aux_pending)
                    and (root_only or not (legs or entry.nonhuman_forefoot_pending)) then
                    local current = resolve(task)
                    local state = current and probe_candidate_bone_state(current.root, "root")
                    local original = originals[task.root]
                    if state and original and same_path(original.owned_path, state.resource_path)
                        and original.motion == address(state.motion)
                        and original.skeleton == address(state.custom_skeleton)
                        and (not original.reconstructing or original.stage_epoch
                            and read(state.motion, "get_SkeletonConstructCount") ~= original.stage_epoch) then
                        original.input, task.path = address(current.input), state.resource_path
                        -- 装配已验收。接地和前脚掌仍留在本实例的普通登记中，随游戏恢复完整动作。
                        if root_only then
                            legs.handed_off, legs.root_only = true, nil
                            set(task, "motion_deferred", "native_motion_root_only")
                        else
                            set(task, "ready", "bone_ready")
                        end
                    end
                end
            end
            return true
        end)
        if not called or ran ~= true then
            for task in pairs(pending) do
                set(task, "failed", not called and tostring(ran) or reason or "native_global_frame_not_accepted")
            end
        end
    end
end)()

-- =============================================================================
-- 配置保存与界面
-- =============================================================================
-- 仅保存用户选项；接管路径固定启用，不保存生成目标列表或已废弃的模式开关。

local function make_persisted_config()
    local persisted = copy_table(config or {})
    persisted.targets = nil
    persisted.manual_targets_enabled = nil
    persisted.auto_discover_bonesystem_outfits = nil
    return persisted
end

local function save_config()
    if not json or type(json.dump_file) ~= "function" then
        return
    end
    local ok, err = pcall(function()
        json.dump_file(CONFIG_PATH, make_persisted_config())
    end)
    if not ok then
        stats.last_error = "save_config: " .. tostring(err)
        record_event("save_config_failed", stats.last_error)
    end
end

local function checkbox(label, value)
    if not imgui or type(imgui.checkbox) ~= "function" then
        return false, value
    end
    local ok, a, b = pcall(imgui.checkbox, label, value)
    if ok and type(a) == "boolean" and type(b) == "boolean" then
        return a, b
    end
    if ok and type(a) == "boolean" then
        return a ~= value, a
    end
    return false, value
end

local function set_skeleton_enabled(value)
    assert(type(value) == "boolean", "boolean enabled setting required")
    config.enabled = value
    if API.set_instance_enabled then API.set_instance_enabled(value) end
    nonhuman_ik.forward_enabled(value)
    return true
end

local function draw_bool(label, key)
    local changed, value = checkbox(label, config[key] == true)
    if changed then
        if key == "enabled" then set_skeleton_enabled(value) else config[key] = value end
        save_config()
        write_report(true)
    end
end

local function draw_ui()
    if not config.ui_enabled or not imgui or type(imgui.tree_node) ~= "function" then
        return
    end
    if not imgui.tree_node(MOD_NAME .. " v" .. VERSION) then
        return
    end

    draw_bool(T("enabled"), "enabled")

    if imgui.tree_node(T("language")) then
        local changed_zh, new_zh = checkbox(T("language_zh"), config.language == "zh")
        if changed_zh and new_zh then
            config.language = "zh"
            save_config()
        end
        local changed_en, new_en = checkbox(T("language_en"), config.language == "en")
        if changed_en and new_en then
            config.language = "en"
            save_config()
        end
        imgui.tree_pop()
    end

    if imgui.tree_node(T("advanced")) then
        draw_bool(T("auto_apply_face_mapping"), "auto_apply_face_mapping")
        draw_bool(T("auto_sync_armor_variant"), "auto_sync_armor_variant")
        imgui.tree_pop()
    end

    if imgui.tree_node(T("debug")) then
        draw_bool(T("write_report"), "write_report")
        draw_bool(T("debug_log"), "debug_log")
        if imgui.button(T("reload_config")) then
            load_config()
            write_report(true)
        end
        if imgui.button(T("write_report_now")) then
            local old_write_report = config.write_report
            config.write_report = true
            write_report(true)
            config.write_report = old_write_report
        end
        imgui.text(T("status") .. ": " .. tostring(stats.last_status))
        imgui.text(T("targets") .. ": manual=" .. tostring(stats.manual_targets) .. ", auto=" .. tostring(stats.auto_targets))
        imgui.text(T("scan") .. ": " .. tostring(stats.bone_system_configs))
        imgui.text(T("avm") .. ": " .. tostring(diagnostics.armor_variant and diagnostics.armor_variant.status or ""))
        imgui.tree_pop()
    end

    imgui.tree_pop()
end

-- =============================================================================
-- 启动注册与对外诊断接口
-- =============================================================================
-- 普通角色优先使用创建和销毁事件。脚本重载或场景更换后，从当前角色管理器补齐已有实例。

load_config()
if API.set_instance_enabled then API.set_instance_enabled(config.enabled) end
record_event("loaded", "outfit target loader active; mode=" .. tostring(config.mode) .. "; targets=" .. tostring(#get_targets()))
install_scene_transition_hook()
do
    local ok, active = pcall(API.begin_npc_lifetimes)
    if not ok or not active then
        install_hook("app.NpcCharacter", { "update", "doStartBegin", "doStartEnd" }, "npc")
    end
end
install_event_model_npc_hook()

if re and re.on_application_entry then
    re.on_application_entry("LateUpdateBehavior", nonhuman_forefoot.update_small_linked)
    -- 只在启动初期分摊已有校验。未就绪、旧版接口和辅助模块缺失时均走原装配入口。
    local prime = config.enabled and config.auto_apply_bone and API.native("wmp_forefoot_probe")
    local function prime_step()
        local ok, more = pcall(prime, 0x42534638, 1, 0, 0, 0, 0, 0)
        if not ok or more ~= 9 then prime = nil end
    end
    if scene_transition_hook_installed then
        re.on_application_entry("UpdateMotion", function()
            if API.uninstall_pending then return end
            if prime then prime_step() end
            scene_transition.initialize_context()
            if scene_transition.update() then
                return
            end
            if not update_normal_runtime_menu_pause() then
                API.update_npc_reloads(update_registered)
            end
        end)
        hook_state.update = "installed UpdateMotion with deferred scene quarantine release, constructed-skeleton readiness, and GUI050000 quest-list pause"
    else
        re.on_application_entry("UpdateMotion", function()
            if API.uninstall_pending then return end
            if prime then prime_step() end
            update_scene_generation_fallback()
            if scene_transition.update() then
                return
            end
            if not update_normal_runtime_menu_pause() then
                API.update_npc_reloads(update_registered)
            end
        end)
        hook_state.update = "installed UpdateMotion with one-second SceneManager fallback, constructed-skeleton readiness, and GUI050000 quest-list pause"
    end
else
    hook_state.update = "re.on_application_entry unavailable"
    record_event("error", hook_state.update)
end

if re and re.on_draw_ui then
    re.on_draw_ui(function()
        local ok, err = pcall(draw_ui)
        if not ok then
            stats.last_error = tostring(err)
        end
    end)
end

_G.WMPSkeleton = {
    version = VERSION,
    stats = stats,
    performance = performance,
    diagnostics = diagnostics,
    hook_state = hook_state,
    inspect_character = inspect_character,
    resolve_target = resolve_target,
    process_event_model_setupper = process_event_model_setupper,
    load_config = load_config,
    install_identity = API.install_identity,
    npc_reload = API.npc_reload,
    npc_reload_status = API.npc_reload_status,
    npc_reload_cancel = API.npc_reload_cancel,
    configure_admission = nonhuman_family.configure_admission,
    configure_performance = function(settings)
        if type(API.configure_expressions) ~= "function" then return false, "expression_api_unavailable" end
        return API.configure_expressions(settings)
    end,
    set_enabled = set_skeleton_enabled,
    stop_for_uninstall = function()
        if API.uninstall_pending then return end
        API.uninstall_pending = true
        if API.npc_lifetimes then API.npc_lifetimes.transition() end
        config.write_report = false
        scene_transition.active = true
        set_skeleton_enabled(false)
        scene_generation = scene_generation + 1
        scene_transition.detach_cache("uninstall_pending")
        API.retire_npc_reload_generation()
        scene_transition.drop_quarantine()
    end,
    export_report = function()
        local previous = config.write_report
        config.write_report = true
        local ok, err = pcall(write_report, true)
        config.write_report = previous
        if not ok then error(err, 0) end
        return true
    end,
    scan_bone_system_configs = scan_bone_system_configs,
    has_scene_references = API.has_scene_references,
    retire_loading_scene = API.retire_loading_scene,
    get_scene_generation = function() return scene_generation end,
    is_scene_transition_active = function() return scene_transition.active end
}
if re and re.on_pre_application_entry and type(API.update_expressions) == "function" then
    re.on_pre_application_entry("LockScene", function()
        if config.enabled and config.auto_apply_face_mapping ~= false and not scene_transition.active then
            API.update_expressions()
        end
    end)
end
write_report(true)
bs_log("loaded")

-- 结算身份使用原生地址；Lua 弱缓存重建包装后，tostring 不能用于跨回调比较。
-- 地址只作标量身份，不据此还原或保活对象；每次仍从当前原生动作取得对象。
local function quest_object_address(object)
    if not object then return end
    local ok, address = pcall(function() return object:get_address() end)
    if not ok or type(address) ~= "number" then return end
    address = math.tointeger(address)
    if address and address > 0 then return address end
end

-- 结算专用表情传递：只保留骨名、基准差和身份标量，不持有场景对象。
-- LockScene 前重新取得本机当前动作，避开胸部 ChildSecondary 回调的调度差异。
local function make_quest_face_relay(field, call, edit_root_for, quest, can_forward)
    local ticket
    local relay = {}
    local properties = { "LocalPosition", "LocalRotation", "LocalScale" }
    local axes = { "x", "y", "z", "w" }

    local function finite(value)
        return type(value) == "number" and value == value and math.abs(value) < math.huge
    end

    local function quaternion_polarity(q)
        -- An exactly orthogonal pair has no preferred hemisphere. Use one
        -- fixed component order so either sign of the same input still works.
        local first = q.w ~= 0 and q.w or q.x ~= 0 and q.x or q.y ~= 0 and q.y or q.z
        return first < 0 and -1 or 1
    end

    local function rotation_sign(q, reference)
        local dot = q.x * reference.x + q.y * reference.y + q.z * reference.z + q.w * reference.w
        if dot == 0 then return quaternion_polarity(q) * quaternion_polarity(reference) end
        return dot < 0 and -1 or 1
    end

    -- 仅接收原生脸中的表情骨；不能沿用原 DLL 的“所有同名骨”到人物根。
    local function facial_name(name)
        if type(name) ~= "string" or #name > 96 then return false end
        if name == "L_Eye" or name == "R_Eye" then return true end
        if name == "L_Eye_Master" or name == "R_Eye_Master" or name == "C_Mouth_Master" then return true end
        local stem = name:match("^[LRC]_(.-)_LOD%d%d$")
        if not stem then return false end
        stem = stem:lower()
        for _, token in ipairs({ "eye", "brow", "lip", "jaw", "cheek", "nose",
            "nostril", "chin", "mouth", "tongue", "teeth", "forehead" }) do
            if stem:find(token, 1, true) then return true end
        end
        return false
    end

    local function stop(state, reason)
        if ticket == state then ticket = nil end
        state.relay_enabled = nil
        state.relay_map = nil
        if state.face_relay then state.face_relay.status = reason end
    end

    -- 只在首次有效渲染帧建立映射；不缓存 Joint、Transform 或 Motion。
    local function build_map(source, target)
        local joints = call(source, "get_Joints")
        local count = tonumber(joints and call(joints, "get_Length"))
        assert(count and count > 0 and count <= 768 and count % 1 == 0, "invalid source joint count")
        local result, seen = {}, {}
        for index = 0, count - 1 do
            local joint = call(joints, "get_Item", index)
            local name = joint and call(joint, "get_Name")
            if facial_name(name) and not seen[name] then
                seen[name] = true
                local other = call(target, "getJointByName", name)
                if other and call(joint, "get_Valid") == true and call(other, "get_Valid") == true then
                    local item = { name = name, deltas = {} }
                    for _, property in ipairs(properties) do
                        local a = assert(call(joint, "get_Base" .. property), "missing source base")
                        local b = assert(call(other, "get_Base" .. property), "missing target base")
                        local delta, sign = {}, 1
                        if property == "LocalRotation" then
                            -- Keep only numeric rest data. Quaternion signs can
                            -- differ even when the two rest orientations agree.
                            item.source_rotation = { x = a.x, y = a.y, z = a.z, w = a.w }
                            sign = rotation_sign(b, item.source_rotation)
                        end
                        for axis = 1, property == "LocalRotation" and 4 or 3 do
                            local key = axes[axis]
                            assert(finite(a[key]) and finite(b[key]), "nonfinite base pose")
                            delta[key] = b[key] * sign - a[key]
                        end
                        item.deltas[property] = delta
                    end
                    result[#result + 1] = item
                    assert(#result <= 192, "facial map budget exceeded")
                end
            end
        end
        assert(#result > 0, "no matching facial joints")
        return result
    end

    local function current_action()
        local manager = sdk.get_managed_singleton("app.PlayerManager")
        local player = manager and call(manager, "getMasterPlayer")
        local character = player and call(player, "get_Character")
        local controller = character and call(character, "get_BaseActionController")
        return controller and call(controller, "get_CurrentAction")
    end

    local function transfer(state)
        local action = current_action()
        if not action or quest_object_address(action) ~= state.key then return stop(state, "current action changed") end
        local phase = tonumber(field(action, "_Phase"))
        if phase ~= 1 and phase ~= 2 and phase ~= 3 then return stop(state, "result phase ended") end
        local motion = field(action, "_NpcMotionComponent")
        local owner = motion and get_game_object_quiet(motion)
        local creator = field(action, "_NpcVisualCreator")
        local player = field(action, "_Chara")
        if not owner or quest_object_address(owner) ~= state.owner_address
            or quest_object_address(motion) ~= state.motion_address
            or not same_runtime_object(owner, get_game_object_quiet(creator))
            or get_component(owner, "app.HunterCharacter")
            or (player and same_runtime_object(owner, get_game_object_quiet(player))) then
            return stop(state, "NPC owner changed")
        end
        local root = edit_root_for(owner)
        local face = root and call(root, "getPartsObject", 935285574)
        local part = root and call(root, "getPartsObject", state.relay_bind_hash)
        if not face or not part or same_runtime_object(face, part) or same_runtime_object(owner, part)
            or quest_object_address(face) ~= state.relay_face or quest_object_address(part) ~= state.relay_part then
            return stop(state, "face or outfit part changed")
        end
        if can_forward and not can_forward(owner, face, part) then return end
        local part_motion = get_component(part, "via.motion.Motion")
        local driver = part_motion or get_component(part, "via.motion.ChildSecondary")
        if not driver or quest_object_address(driver) ~= state.face_bind_driver_address then
            return stop(state, "binding driver changed")
        end
        local part_construction = part_motion and tonumber(call(part_motion, "get_SkeletonConstructCount")) or -1
        if part_motion and (part_construction == -1 or call(part_motion, "get_JointsConstructed") ~= true) then
            return stop(state, "outfit joints not ready")
        end
        local face_motion = get_component(face, "via.motion.Motion")
        local source_motion_address = quest_object_address(face_motion)
        if not source_motion_address then return stop(state, "source motion identity unavailable") end
        local constructed = call(motion, "get_JointsConstructed")
        local source_ready = face_motion and call(face_motion, "get_JointsConstructed")
        if constructed ~= true or source_ready ~= true then return stop(state, "joints no longer constructed") end
        local construction = tonumber(call(motion, "get_SkeletonConstructCount"))
        local source_construction = tonumber(call(face_motion, "get_SkeletonConstructCount"))
        if not construction or not source_construction then return stop(state, "missing construction identity") end
        local source, target = get_transform(face), get_transform(part)
        if not source or not target then return stop(state, "missing current transform") end
        if not state.relay_map then
            state.relay_map = build_map(source, target)
            state.relay_construction, state.relay_source_construction = construction, source_construction
            state.relay_part_construction = part_construction
            state.relay_source_motion = source_motion_address
            state.face_relay.joint_count = #state.relay_map
            state.face_relay.joints = {}
            for _, item in ipairs(state.relay_map) do state.face_relay.joints[#state.face_relay.joints + 1] = item.name end
        elseif state.relay_construction ~= construction or state.relay_source_construction ~= source_construction
            or state.relay_source_motion ~= source_motion_address or state.relay_part_construction ~= part_construction then
            return stop(state, "skeleton reconstructed; old map discarded")
        end

        -- Values are copies. Keep the BoneSystem rest offset and align the
        -- animated quaternion to the same hemisphere before adding that offset.
        local writes = 0
        for _, item in ipairs(state.relay_map) do
            local a = call(source, "getJointByName", item.name)
            local b = call(target, "getJointByName", item.name)
            assert(a and b and call(a, "get_Valid") == true and call(b, "get_Valid") == true,
                "mapped joint became invalid")
            for _, property in ipairs(properties) do
                local value = assert(call(a, "get_" .. property), "missing animated pose")
                local sign = property == "LocalRotation" and rotation_sign(value, item.source_rotation) or 1
                for axis = 1, property == "LocalRotation" and 4 or 3 do
                    local key = axes[axis]
                    assert(finite(value[key]), "nonfinite animated pose")
                    value[key] = value[key] * sign + item.deltas[property][key]
                    assert(finite(value[key]), "nonfinite transferred pose")
                end
                local ok, err = call_any(b, "set_" .. property, value)
                assert(ok, tostring(err))
                writes = writes + 1
            end
        end
        local info = state.face_relay
        info.frames, info.writes, info.status = info.frames + 1, info.writes + writes, "copying facial joints"
        -- 三次少量回读留在同一份 BSFN 报告，避免只凭 API 成功宣称面部已动。
        if state.diagnostics and (info.frames == 1 or info.frames == 30 or info.frames == 120) then
            local sample = { frame = info.frames, time = os.clock(), joints = {} }
            for _, name in ipairs({ "L_UpEyeLidJ_LOD02", "C_upLip_LOD02", "C_Jaw_LOD02" }) do
                local joint = call(target, "getJointByName", name)
                local rotation = joint and call(joint, "get_LocalRotation")
                if rotation then
                    sample.joints[name] = { x = rotation.x, y = rotation.y, z = rotation.z, w = rotation.w }
                end
            end
            info.samples[#info.samples + 1] = sample
        end
    end

    function relay.arm(state, face, part, bind_hash)
        state.relay_bind_hash = bind_hash
        state.relay_face, state.relay_part = quest_object_address(face), quest_object_address(part)
        state.face_relay = { action = state.key, owner = state.owner, body_id = state.body_id,
            owner_address = state.owner_address, motion_address = state.motion_address,
            face_address = state.relay_face, part_address = state.relay_part,
            driver_address = state.face_bind_driver_address,
            status = "waiting for late animation phase", frames = 0, writes = 0, samples = {},
            started = os.clock(), timing_enabled = state.diagnostics == true,
            total_ms = state.diagnostics and 0 or nil, peak_ms = state.diagnostics and 0 or nil }
        quest.face_relays[#quest.face_relays + 1] = state.face_relay
        if #quest.face_relays > 4 then table.remove(quest.face_relays, 1) end
        if not state.relay_face or not state.relay_part or not state.face_bind_driver_address then
            return stop(state, "face or binding identity unavailable")
        end
        state.relay_enabled = true
    end

    function relay.queue(state)
        if state.relay_enabled then ticket = state end
    end

    relay.stop = stop
    if re and re.on_pre_application_entry then
        re.on_pre_application_entry("LockScene", function()
            -- 一张票只消费一次。没有本帧结算 doUpdate 就不会查找角色或重放旧姿态。
            local state = ticket
            if not state then return end
            ticket = nil
            if not state.relay_enabled or not config.enabled or config.auto_apply_face_mapping == false or scene_transition.active
                or state.generation ~= scene_generation then
                stop(state, "result relay suspended")
                return
            end
            if os.clock() - state.face_relay.started > 60 or state.face_relay.frames >= 20000 then
                stop(state, "result relay budget ended")
                return
            end
            local started = os.clock()
            local ok, err = pcall(transfer, state)
            local info = state.face_relay
            if state.diagnostics then
                local elapsed = (os.clock() - started) * 1000
                info.total_ms, info.peak_ms = info.total_ms + elapsed, math.max(info.peak_ms, elapsed)
            end
            if not ok then
                info.error = tostring(err)
                quest.relay_errors = quest.relay_errors + 1
                stop(state, "relay failed; no retry for this action")
            end
        end)
        relay.available = true
    end
    return relay
end

-- =============================================================================
-- 结算动画接管：独立于普通 NPC 和艺术馆，不增加普通帧扫描。
-- =============================================================================
-- 在 WAIT-pre 应用骨架；结算动作内等待最终槽表后仅补全隐藏/表情。
-- 不写动作阶段、计时器、播放速度、根位移，也不保留任何 managed 对象。
local function install_quest_result_hooks()
    local states, state_order = {}, {}
    local paused = false
    local report_key = "quest_result"
    local quest = { calls = 0, attempts = 0, succeeded = 0, errors = 0, face_attempts = 0, hide_attempts = 0,
        recent_results = {},
        face_traces = {}, trace_samples = 0, trace_errors = 0, face_relays = {}, relay_errors = 0,
        face_visibility = {}, visibility_errors = 0 }
    performance[report_key] = quest

    local function field(object, name)
        local ok, value = probe_field_quiet(object, name)
        if ok then return value end
    end

    local function call(object, name, ...)
        local ok, value = call_any(object, name, ...)
        if ok then return value end
    end

    -- 仅结算动作内采样；不枚举关节、不写姿态、不保存 managed 包装对象。
    local trace_offsets = { 0, 0, 0.15, 0.4, 0.8, 1.5, 3, 5 }
    local trace_joints = { "L_UpEyeLidJ_LOD02", "R_UpEyeLidJ_LOD02",
        "C_upLip_LOD02", "C_loLip_LOD02", "C_Jaw_LOD02" }

    local function vector_snapshot(value)
        if not value then return end
        local ok, result = pcall(function()
            local item = { x = tonumber(value.x), y = tonumber(value.y), z = tonumber(value.z) }
            -- Vector3 没有 w；不能因此丢弃整个位置/缩放快照。
            local has_w, w = pcall(function() return value.w end)
            if has_w then item.w = tonumber(w) end
            return item
        end)
        if ok then return result end
    end

    local function joint_snapshot(transform, name)
        local joint = transform and call(transform, "getJointByName", name)
        local item = { present = joint ~= nil }
        if not joint then return item end
        item.valid = tostring(call(joint, "get_Valid"))
        for _, property in ipairs({ "LocalPosition", "LocalRotation", "LocalScale",
            "BaseLocalPosition", "BaseLocalRotation", "BaseLocalScale" }) do
            item[property] = vector_snapshot(call(joint, "get_" .. property))
        end
        return item
    end

    local function motion_snapshot(motion, with_layers)
        local item = { object = tostring(motion) }
        if not motion then return item end
        for _, property in ipairs({ "Enabled", "EnabledConstraints", "EnabledJointExpression" }) do
            item[property] = tostring(call(motion, "get_" .. property))
        end
        if not with_layers then return item end
        item.joint_map = tostring(call(motion, "get_JointMap"))
        item.joints_constructed = tostring(call(motion, "get_JointsConstructed"))
        item.joint_count = tonumber(call(motion, "get_JointCount"))
        local layers = call(motion, "get_Layer")
        local count = tonumber(layers and call(layers, "get_Count")) or 0
        item.layer_count, item.layers = count, {}
        for index = 0, math.min(count, 12) - 1 do
            local layer = call(layers, "get_Item", index)
            local entry = { index = index }
            for _, property in ipairs({ "Frame", "MotionBankID", "MotionID", "BlendRate", "Speed",
                "Enabled", "Running", "StopUpdate", "UpdateRootOnly", "AnimatedJointCount" }) do
                entry[property] = tostring(layer and call(layer, "get_" .. property))
            end
            item.layers[#item.layers + 1] = entry
        end
        return item
    end

    local function edit_root_for(object)
        local root = object and get_component(object, "app.CharacterEditRegionRoot")
        if root then return root, "root" end
        local region = object and get_component(object, "app.CharacterEditRegion")
        return region and call(region, "getRoot"), region and "region.getRoot" or "missing"
    end

    local face_relay = make_quest_face_relay(field, call, edit_root_for, quest, API.allow_result_face)
    local result_hair, result_facial_regions

    local function result_face_data(authored, mapped)
        if type(authored) ~= "table" or authored.Enable == false or type(mapped) ~= "table" then return end
        local data = { FixBone = false }
        for _, name in ipairs({ "Enable", "HideFace", "HideHair", "HideSlinger", "BindFace",
            "BindPart", "DispOffOutDoorCookingHelm" }) do
            data[name] = mapped[name]
        end
        return data
    end

    local function queue_result_face(state, authored, mapped, bone_ready)
        state.face_data = result_face_data(authored, mapped)
        if not state.face_data then return end
        -- Visibility is an outfit decision, not evidence that a receiver can bind.
        state.face_visibility_only = not bone_ready or nil
        state.face_deadline = os.clock() + 60
        state.face_checks = 0
    end

    local function stop_face_visibility(state, reason)
        state.visibility_enabled = nil
        if state.face_visibility then state.face_visibility.status = reason end
    end

    -- 缺少组件是正常结果；使用精确重载，不为 nil 结果再次尝试无签名调用。
    local function visibility_component(object, name)
        local rt = assert(get_runtime_type(name), "visibility component type unavailable")
        local ok, component = safe_call(object, "getComponent(System.Type)", rt)
        assert(ok, "visibility component access failed")
        return component
    end

    -- 只维护当前结算的原生头脸槽，不禁用表情组件，也不遍历模型子树。
    -- 保存身份标量；每次由原生动作重新取对象，不能用旧地址还原对象。
    local function arm_face_visibility(state, data, root, face, bind_hash)
        -- Only result_face_data admits a profile. Stock flags still control the
        -- stock call; the result guard certifies and hides native slots itself.
        if state.face_visibility or not data or data.Enable == false then return end
        local info = { action = state.key, generation = state.generation, started = os.clock(),
            root_address = quest_object_address(root), face_address = quest_object_address(face),
            face_name = get_game_object_name_quiet(face), checks = 0, material_reads = 0,
            material_writes = 0, repairs = 0, face_changes = 0, mesh_changes = 0,
            status = "waiting for visibility readback" }
        state.face_visibility = info
        quest.face_visibility[#quest.face_visibility + 1] = info
        if #quest.face_visibility > 8 then table.remove(quest.face_visibility, 1) end
        if not info.root_address or not info.face_address or not info.face_name or info.face_name == "" then
            stop_face_visibility(state, "face identity unavailable")
            return
        end
        state.visibility_bind_hash, state.visibility_enabled = bind_hash, true
        state.next_visibility_probe = nil
    end

    local function check_result_head(action, state, creator, owner, motion, root, face, now)
        if not result_hair then
            local hashes = assert(safe_sdk_type("app.characteredit.Definition.RegionNameHash"))
            local module = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcResultHair.lua"))()
            local hash, regions = module.region_hashes(hashes)
            result_hair = module.new({
                hash = hash, call = call, set = call_any, field = field, component = visibility_component,
                same = same_runtime_object, identity = quest_object_address,
            })
            result_facial_regions = regions
        end
        local function active()
            return config.enabled and not scene_transition.active and state.generation == scene_generation
                and states[state.key] == state and state.visibility_enabled == true
        end
        local context = { root = root, face = face, owner = owner, creator = creator,
            current = function()
                if not active() then return false end
                local phase = tonumber(field(action, "_Phase"))
                local mot_phase = tonumber(field(action, "_MotPhase"))
                return (phase == 1 or phase == 2 or phase == 3) and (mot_phase == 1 or mot_phase == 2)
                    and same_runtime_object(field(action, "_NpcMotionComponent"), motion)
                    and same_runtime_object(get_game_object_quiet(motion), owner)
                    and same_runtime_object(field(action, "_NpcVisualCreator"), creator)
                    and same_runtime_object(get_game_object_quiet(creator), owner)
                    and same_runtime_object(edit_root_for(owner), root)
                    and same_runtime_object(call(root, "getPartsObject", 935285574), face)
                    and active()
            end }
        local hair_ok, hair
        if not state.result_hair_failed then hair_ok, hair = pcall(result_hair.check, result_hair, context) end
        for _, region in ipairs(result_facial_regions) do
            if not active() then break end
            local errors = state.facial_hair_errors
            if not errors or not errors[region.name] then
                local ok, result = pcall(result_hair.check, result_hair, context, region)
                local report = state.face_visibility
                if ok then
                    report.facial_hair = report.facial_hair or {}
                    report.facial_hair[region.name] = result
                else
                    errors = errors or {}
                    state.facial_hair_errors, report.facial_hair_errors = errors, errors
                    errors[region.name] = tostring(result)
                    quest.visibility_errors = quest.visibility_errors + 1
                end
            end
        end
        local info = state.face_visibility
        if hair_ok and hair then
            info.hair = hair
            info.hair_writes = (info.hair_writes or 0) + hair.writes
        elseif hair_ok == false then
            state.result_hair_failed = true
            info.hair_error = tostring(hair)
            quest.visibility_errors = quest.visibility_errors + 1
        end
        if not active() or state.result_face_failed then return end
        local ok, result = pcall(result_hair.check_face, result_hair, context)
        if not ok then
            state.result_face_failed, info.error = true, tostring(result)
            info.status = "result Face access failed; no stale-object retry"
            quest.visibility_errors = quest.visibility_errors + 1
            return
        end
        info.status = result.status
        if result.object_address and result.after_visible ~= nil and result.object_address ~= info.face_address then
            info.face_changes, info.face_address = info.face_changes + 1, result.object_address
        end
        if result.mesh_address and result.after_visible ~= nil then
            if info.mesh_address and info.mesh_address ~= result.mesh_address then info.mesh_changes = info.mesh_changes + 1 end
            info.mesh_address, info.material_count = result.mesh_address, result.material_count
        end
        info.material_reads = info.material_reads + (result.reads or 0)
        info.material_writes = info.material_writes + result.writes
        info.last_before_visible, info.last_after_visible = result.before_visible, result.after_visible
        if result.writes > 0 then
            info.repairs, info.last_repair = info.repairs + 1, now
            info.repair_before_visible, info.repair_after_visible = result.before_visible, result.after_visible
        end
    end

    -- API 返回成功不等于材质已隐藏；首次立即回读，之后同一结算最多每秒五次。
    -- 仅补写仍可见的原生脸材质，不再次调用骨架/差分/表情绑定 API。
    local function maintain_face_visibility(action, state)
        if not state.visibility_enabled then return end
        if not config.enabled or scene_transition.active or state.generation ~= scene_generation then
            stop_face_visibility(state, "visibility suspended by lifecycle")
            return
        end
        local now, info = os.clock(), state.face_visibility
        if now - info.started > 60 or info.checks >= 320 then
            stop_face_visibility(state, "visibility action budget ended")
            return
        end
        if state.next_visibility_probe and now < state.next_visibility_probe then return end
        state.next_visibility_probe = now + 0.2
        info.checks, info.last_check = info.checks + 1, now
        local phase, mot_phase = tonumber(field(action, "_Phase")), tonumber(field(action, "_MotPhase"))
        if phase ~= 1 and phase ~= 2 and phase ~= 3 then
            stop_face_visibility(state, "visibility result phase ended")
            return
        end
        if mot_phase == 0 then info.status = "waiting for native motion setup"; return end
        if mot_phase ~= 1 and mot_phase ~= 2 then
            stop_face_visibility(state, "visibility motion phase unsupported")
            return
        end
        local motion, creator = field(action, "_NpcMotionComponent"), field(action, "_NpcVisualCreator")
        local owner = motion and get_game_object_quiet(motion)
        local player = field(action, "_Chara")
        if quest_object_address(action) ~= state.key or quest_object_address(owner) ~= state.owner_address
            or quest_object_address(motion) ~= state.motion_address
            or not same_runtime_object(owner, get_game_object_quiet(creator))
            or visibility_component(owner, "app.HunterCharacter")
            or (player and same_runtime_object(owner, get_game_object_quiet(player))) then
            stop_face_visibility(state, "visibility owner changed or player rejected")
            return
        end
        if not state.face_visibility_only and call(motion, "get_JointsConstructed") ~= true then
            info.status = "waiting for constructed NPC joints"
            return
        end
        local root = visibility_component(owner, "app.CharacterEditRegionRoot")
        if not root then
            local region = visibility_component(owner, "app.CharacterEditRegion")
            root = region and call(region, "getRoot")
        end
        if quest_object_address(root) ~= info.root_address then
            stop_face_visibility(state, "visibility region root changed")
            return
        end
        local face = call(root, "getPartsObject", 935285574)
        if not face then info.status = "waiting for current Face slot"; return end
        local face_address = quest_object_address(face)
        local chest = call(root, "getPartsObject", 3471977595)
        local bind_part = state.visibility_bind_hash == 3471977595 and chest
            or (state.visibility_bind_hash and call(root, "getPartsObject", state.visibility_bind_hash))
        if not face_address or same_runtime_object(face, owner) or same_runtime_object(face, chest)
            or same_runtime_object(face, bind_part) then
            stop_face_visibility(state, "visibility Face aliases owner or outfit")
            return
        end
        check_result_head(action, state, creator, owner, motion, root, face, now)
    end

    local function check_face_visibility(action, state)
        local ok, message = pcall(maintain_face_visibility, action, state)
        if not ok then
            quest.visibility_errors = quest.visibility_errors + 1
            state.face_visibility.error = tostring(message)
            stop_face_visibility(state, "visibility access failed; no stale-object retry")
        end
    end

    -- 精确复现 DLL 回调的查找方向：驱动所属对象 -> RegionRoot -> Face。
    -- owner 槽只能作为对照，不能替代 DLL 实际读取的源脸。
    local function face_trace_snapshot(action, state, stage)
        local motion = field(action, "_NpcMotionComponent")
        local owner = motion and get_game_object_quiet(motion)
        local root = edit_root_for(owner)
        local expected_face = root and call(root, "getPartsObject", 935285574)
        local bind_part = root and call(root, "getPartsObject", state.trace_bind_hash)
        local driver = bind_part and get_component(bind_part, "via.motion.Motion")
        local driver_kind = driver and "via.motion.Motion" or "via.motion.ChildSecondary"
        driver = driver or (bind_part and get_component(bind_part, driver_kind))
        local driver_owner = driver and get_game_object_quiet(driver)
        local bind_root, route = edit_root_for(driver_owner)
        local source_face = bind_root and call(bind_root, "getPartsObject", 935285574)
        local source_transform = source_face and get_transform(source_face)
        local target_transform = driver_owner and get_transform(driver_owner)
        local item = {
            stage = stage, time = os.clock(), offset = os.clock() - state.face_trace.started,
            phase = tonumber(field(action, "_Phase")), mot_phase = tonumber(field(action, "_MotPhase")),
            elapsed = tonumber(field(action, "_RawTotalElapsedSecond")),
            owner = tostring(owner), owner_root = tostring(root), expected_face = tostring(expected_face),
            bind_part = tostring(bind_part), driver = tostring(driver), driver_kind = driver_kind,
            driver_owner = tostring(driver_owner), bind_route = route, bind_root = tostring(bind_root),
            source_face = tostring(source_face), source_name = get_game_object_name_quiet(source_face),
            roots_agree = root ~= nil and bind_root ~= nil and same_runtime_object(root, bind_root),
            faces_agree = expected_face ~= nil and source_face ~= nil and same_runtime_object(expected_face, source_face),
            driver_unchanged = driver ~= nil and state.face_bind_driver_address ~= nil
                and quest_object_address(driver) == state.face_bind_driver_address,
            joints = {}, binding_motion = motion_snapshot(driver, driver_kind == "via.motion.Motion")
        }
        local face_motion = source_face and get_component(source_face, "via.motion.Motion")
        item.face_motion = motion_snapshot(face_motion, true)
        local controller = source_face and get_component(source_face, "app.FacialController")
        item.facial_controller = { object = tostring(controller) }
        if controller then
            for _, property in ipairs({ "_IsSetupDone", "_FaceObj", "_Motion", "_ParentObj",
                "_FacialMode", "_CurrentMotionSeqLayerNo", "_SeqMotionID", "_SeqMotionBankID",
                "_CurrentLodLevel", "_IsEventObj", "_SusependReduceFacial" }) do
                item.facial_controller[property] = tostring(field(controller, property))
            end
        end
        for _, name in ipairs(trace_joints) do
            item.joints[name] = { source = joint_snapshot(source_transform, name),
                target = joint_snapshot(target_transform, name) }
        end
        -- 查找链不一致时，仍保留 owner 原生脸的同名骨骼，避免把“查错脸”误判为不播放表情。
        if expected_face and not item.faces_agree then
            item.expected_face_joints = {}
            local transform = get_transform(expected_face)
            for _, name in ipairs(trace_joints) do item.expected_face_joints[name] = joint_snapshot(transform, name) end
        end
        return item
    end

    local function stop_face_trace(state, reason)
        state.trace_pending = nil
        if state.face_trace and state.face_trace.status == "sampling" then state.face_trace.status = reason end
    end

    local function sample_face_trace(action, state, stage)
        if not state.trace_pending then return end
        local trace = state.face_trace
        state.trace_checks = state.trace_checks + 1
        if not config.enabled or scene_transition.active or state.generation ~= scene_generation then
            stop_face_trace(state, "cancelled by lifecycle")
            return
        end
        if os.clock() - trace.started > 6 or state.trace_checks > 3000 then
            stop_face_trace(state, "sample budget ended")
            return
        end
        if os.clock() - trace.started < trace_offsets[#trace.samples + 1] then return end
        local phase = tonumber(field(action, "_Phase"))
        local motion = field(action, "_NpcMotionComponent")
        local owner = motion and get_game_object_quiet(motion)
        local creator = field(action, "_NpcVisualCreator")
        local player = field(action, "_Chara")
        if (phase ~= 1 and phase ~= 2 and phase ~= 3) or quest_object_address(owner) ~= state.owner_address
            or quest_object_address(motion) ~= state.motion_address
            or not same_runtime_object(owner, get_game_object_quiet(creator))
            or get_component(owner, "app.HunterCharacter")
            or (player and same_runtime_object(owner, get_game_object_quiet(player))) then
            stop_face_trace(state, "action or owner changed")
            return
        end
        local ok, sample = pcall(face_trace_snapshot, action, state, stage)
        if not ok then
            trace.error = tostring(sample)
            quest.trace_errors = quest.trace_errors + 1
            stop_face_trace(state, "read failed")
            return
        end
        trace.samples[#trace.samples + 1] = sample
        quest.trace_samples = quest.trace_samples + 1
        if #trace.samples == #trace_offsets then stop_face_trace(state, "sampled") end
    end

    local function begin_face_trace(action, state, bind_hash)
        state.trace_bind_hash, state.trace_pending, state.trace_checks = bind_hash, true, 0
        state.face_trace = { action = state.key, owner = state.owner, body_id = state.body_id,
            generation = state.generation, started = os.clock(), status = "sampling", samples = {} }
        quest.face_traces[#quest.face_traces + 1] = state.face_trace
        if #quest.face_traces > 4 then table.remove(quest.face_traces, 1) end
        sample_face_trace(action, state, "before_face_api")
    end

    -- 只读最终部件，不保留 Mesh；最多三个部件、每部件128个材质。
    local function part_snapshot(part)
        local item = { object = tostring(part), name = get_game_object_name_quiet(part) }
        if not part then return item end
        local mesh = get_component(part, "via.render.Mesh")
        if not mesh then return item end
        item.mesh = tostring(mesh)
        item.enabled = tostring(call(mesh, "get_Enabled"))
        item.materials = {}
        local count = tonumber(call(mesh, "get_MaterialNum")) or 0
        item.material_count = count
        for index = 0, math.min(count, 128) - 1 do
            item.materials[#item.materials + 1] = {
                name = tostring(call(mesh, "getMaterialName", index)),
                enabled = tostring(call(mesh, "getMaterialsEnable", index))
            }
        end
        return item
    end

    -- 快照只含标量；报告按钮可在动画结束后使用，不会因此留住旧场景对象。
    local function snapshot(action, motion)
        local result = {
            phase = tonumber(field(action, "_Phase")),
            mot_phase = tonumber(field(action, "_MotPhase")),
            first_update = tostring(field(action, "_IsFirstUpdate")),
            elapsed = tonumber(field(action, "_RawTotalElapsedSecond"))
        }
        if motion then
            result.motion = tostring(motion)
            local owner = get_game_object_quiet(motion)
            local transform = owner and get_transform(owner)
            result.owner = tostring(owner)
            for _, name in ipairs({ "Position", "LocalPosition" }) do
                local value = transform and call(transform, "get_" .. name)
                if value then
                    local ok, xyz = pcall(function() return { x = value.x, y = value.y, z = value.z } end)
                    if ok then result[name] = xyz end
                end
            end
            local skeleton = owner and get_component(owner, "via.motion.CustomSkeleton")
            local holder = skeleton and call(skeleton, "get_SkeletonResourceHandle")
            -- getter 每次创建包装对象，包装地址不能用于证明资源被覆盖。
            result.resource_path = tostring(call(holder, "get_ResourcePath"))
            result.custom_skeleton = tostring(skeleton)
            result.auto_apply = tostring(call(skeleton, "get_AutoApply"))
            local edit_root = get_component(owner, "app.CharacterEditRegionRoot")
            local edit_region = get_component(owner, "app.CharacterEditRegion")
            result.edit_root_present = edit_root ~= nil
            result.edit_region_present = edit_region ~= nil
            edit_root = edit_root or (edit_region and call(edit_region, "getRoot"))
            result.bone_api_root = tostring(edit_root)
            result.bone_api_slots = {}
            for label, hash in pairs({ main = 4175418299, face = 935285574, chest = 3471977595 }) do
                local part = edit_root and call(edit_root, "getPartsObject", hash)
                result.bone_api_slots[label] = {
                    object = tostring(part), name = get_game_object_name_quiet(part),
                    mesh = tostring(part and get_component(part, "via.render.Mesh"))
                }
            end
            for _, name in ipairs({ "RootMotion", "RootScaleDisabled", "JointsConstructed", "SkeletonConstructCount", "JointCount" }) do
                result[name] = tostring(call(motion, "get_" .. name))
            end
            for _, name in ipairs({ "RootMotionTranslation", "OriginalRootMotionTranslation" }) do
                local value = call(motion, "get_" .. name)
                if value then
                    local ok, xyz = pcall(function() return { x = value.x, y = value.y, z = value.z } end)
                    if ok then result[name] = xyz end
                end
            end
        end
        local creator = field(action, "_NpcVisualCreator")
        local controller = creator and call(creator, "get_CharaMakeController")
        if controller then
            result.parts = {}
            for label, hash in pairs({ main = 4175418299, face = 935285574, chest = 3471977595 }) do
                result.parts[label] = part_snapshot(call(controller, "getPartsObject(System.UInt32)", hash))
            end
        end
        return result
    end

    local function remember(state, status)
        state.status = status
        quest.last_status = status
        -- 每个动作仅留一条有限标量摘要，后一次成功不能覆盖前一次取消原因。
        if not state.summary then
            state.summary = { action = state.key, scene_generation = state.generation, started = state.started }
            quest.recent_results[#quest.recent_results + 1] = state.summary
            if #quest.recent_results > 8 then table.remove(quest.recent_results, 1) end
        end
        local summary = state.summary
        summary.time, summary.status = os.clock(), status
        summary.owner, summary.npc_name, summary.body_id = state.owner, state.npc_name, state.body_id
        summary.owner_address, summary.motion_address = state.owner_address, state.motion_address
        summary.bone_ok, summary.face_status = state.bone_ok, state.face_status
        summary.face_checks, summary.face_attempts = state.face_checks or 0, state.face_attempts or 0
        summary.hide_attempts, summary.hide_status = state.hide_attempts or 0, state.hide_status
        summary.phase, summary.mot_phase = state.face_phase, state.face_mot_phase
        summary.native_update_result = state.native_update_result
        summary.variant = state.variant
        summary.variant_ok = state.variant and state.variant.ok
        local item = {
            time = os.clock(), mode = report_key, status = status,
            action = state.key, scene_generation = state.generation,
            attempts = state.attempts, owner = state.owner,
            owner_address = state.owner_address, motion_address = state.motion_address,
            native_after = state.native_after, before = state.before, after = state.after,
            next_callback = state.next_callback, settled = state.settled, variant = state.variant,
            body_id = state.body_id, actual_resource = state.actual_resource,
            face_status = state.face_status, face_after = state.face_after,
            face_checks = state.face_checks, face_ready = state.face_ready,
            face_bind_driver = state.face_bind_driver,
            face_bind_driver_address = state.face_bind_driver_address,
            hide_attempts = state.hide_attempts, hide_status = state.hide_status,
            face_trace_started = state.face_trace and state.face_trace.started
        }
        quest.last_result = item
        remember_operation(item)
        record_event(report_key, status)
    end

    local function observe_variant(action, state)
        local creator = field(action, "_NpcVisualCreator")
        local motion = field(action, "_NpcMotionComponent")
        local owner = motion and get_game_object_quiet(motion)
        if not creator or not owner then return nil, "result_variant_actor_missing" end
        if not same_runtime_object(owner, get_game_object_quiet(creator)) then
            return nil, "result_variant_actor_mismatch", true
        end
        local player = field(action, "_Chara")
        if get_component(owner, "app.HunterCharacter")
            or (player and same_runtime_object(owner, get_game_object_quiet(player))) then
            return nil, "result_variant_player_rejected", true
        end
        local owner_id, motion_id, creator_id = quest_object_address(owner), quest_object_address(motion), quest_object_address(creator)
        if not owner_id or not motion_id or not creator_id then return nil, "result_variant_identity_missing" end
        local identity = table.concat({owner_id, motion_id, creator_id}, ":")
        if state.variant_identity and state.variant_identity ~= identity then
            return nil, "result_variant_actor_replaced", true
        end
        state.variant_identity = identity
        if not nonhuman_family.event_admitted(state, creator, nil, field(creator, "_VisualSetting"), true) then
            return nil, "result_variant_actor_excluded", state.wmp_admitted == false
        end
        if call(creator, "get_IsCreated") ~= true then return nil, "result_variant_creator_pending" end
        local controller = call(creator, "get_CharaMakeController")
        if not controller or call(controller, "isFinishPartsSetup") ~= true then
            return nil, "result_variant_parts_pending"
        end

        local parts, chest = {}, nil
        for index = 0, 5 do
            local part = call(controller, "getPartsObject(app.ArmorDef.ARMOR_PARTS)", index)
            if part then parts[#parts + 1] = part end
            if index == 1 then chest = part end
        end
        local chest_name = get_game_object_name_quiet(chest)
        local body_id = body_id_from_object_name(chest_name)
        local project = rawget(_G, "WildsMakeoverProject")
        local source = body_id and project and project.result_variant_source
        local avm_source = type(source) == "function" and source(owner, body_id) or nil
        local resolution = resolve_target(creator, owner, new_event_cache_entry(), {
            npc_id = state.npc_id,
            chest_state = {chest_object = chest, chest_name = chest_name, chest_body_id = body_id,
                source = report_key, cache_route = report_key},
            extra_roots = parts, disable_session_cache = true,
        })
        local target = resolution and resolution.target
        body_id = body_id or (resolution and resolution.body_id)
        if not target and not avm_source then return nil, "result_variant_outfit_unverified" end
        if not body_id then return nil, "result_variant_body_missing" end

        -- Reacquire the actual component tree each attempt. A good resource holder or a
        -- completed skeleton is no substitute for materials on this result actor.
        local has_material = false
        for _, part in ipairs(parts) do
            for _, mesh in ipairs(collect_mesh_components_recursive(part)) do
                local mesh_ready = call(mesh, "get_MeshReady")
                local material_ready = call(mesh, "get_MaterialReady")
                if mesh_ready == false or material_ready == false then
                    return nil, "result_variant_materials_pending"
                end
                if (tonumber(call(mesh, "get_MaterialNum")) or 0) > 0 then has_material = true end
            end
        end
        if not has_material then return nil, "result_variant_materials_pending" end
        return {character = creator, root = owner, parts = parts, target = target or {body_id = body_id},
            body_id = body_id, avm_source = avm_source, identity = identity, npc_id=state.npc_id}
    end

    local result_variant = assert(loadfile("reframework/autorun/WildsMakeoverProject/NpcResultVariant.lua"))().new({
        enabled = function() return config.auto_sync_armor_variant ~= false end,
        current_scene = function(state) return state.generation == scene_generation end,
        phase = function(action) return tonumber(field(action, "_Phase")) end,
        clock = os.clock,
        interval = function() return tonumber(config.readiness_retry_interval) or 0.1 end,
        max_attempts = function() return tonumber(config.readiness_max_burst_checks) or 12 end,
        observe = observe_variant,
        apply = function(actor)
            local ok, status = apply_armor_variant_with_api(actor.character, actor.target, actor.body_id, {
                root_obj = actor.root, extra_roots = actor.parts, result_avm_source = actor.avm_source, result_avm_delivery = true,
                avm_npc_id=actor.npc_id,avm_body=actor.body_id,
            })
            return ok, status, diagnostics.armor_variant and diagnostics.armor_variant.config_source
        end,
    })


    local function new_state(key)
        local state = { key = key, generation = scene_generation, attempts = 0, checks = 0,
            finished = false, started = os.clock(), diagnostics = config.debug_log == true }
        if not states[key] then
            state_order[#state_order + 1] = key
            if #state_order > 16 then
                local oldest = table.remove(state_order, 1)
                if states[oldest] then
                    stop_face_trace(states[oldest], "state budget evicted")
                    face_relay.stop(states[oldest], "state budget evicted")
                    stop_face_visibility(states[oldest], "state budget evicted")
                    states[oldest].face_data = nil
                    states[oldest].face_status = "state budget evicted"
                    remember(states[oldest], "state budget evicted")
                end
                states[oldest] = nil
            end
        end
        states[key] = state
        return state
    end

    local function process(action, state)
        if not config.enabled or scene_transition.active then return end
        if state.finished or state.generation ~= scene_generation then return end
        local phase = tonumber(field(action, "_Phase"))
        if phase ~= 0 then return end
        local creator = field(action, "_NpcVisualCreator")
        if not creator or call(creator, "get_IsCreated") ~= true then return end
        local visual = field(creator, "_VisualSetting")
        if not nonhuman_family.event_admitted(state, creator, nil, visual, true) then
            if state.wmp_admitted == false then state.finished = true end
            return
        end

        -- 必须使用动作明确持有的 NPC Motion，禁止回退到玩家或全场景搜索。
        local motion = field(action, "_NpcMotionComponent")
        local owner = motion and get_game_object_quiet(motion)
        if not owner or not same_runtime_object(owner, get_game_object_quiet(creator)) then
            state.finished = true
            remember(state, "creator and NPC Motion owner do not agree")
            return
        end
        state.owner_address, state.motion_address = quest_object_address(owner), quest_object_address(motion)
        if not state.owner_address or not state.motion_address then
            state.finished = true
            remember(state, "NPC identity unavailable; no skeleton write")
            return
        end
        local player = field(action, "_Chara")
        if get_component(owner, "app.HunterCharacter")
            or (player and same_runtime_object(owner, get_game_object_quiet(player))) then
            state.finished = true
            remember(state, "player owner rejected before any skeleton write")
            return
        end
        local ready, reason = probe_candidate_bone_state(owner, "quest_result_owner")
        if ready and not same_runtime_object(ready.motion, motion) then
            state.finished = true
            remember(state, "native creator resolved a different skeleton owner")
            return
        end
        local controller = call(creator, "get_CharaMakeController")
        if not controller or call(controller, "isFinishPartsSetup") ~= true then
            state.finished = true
            remember(state, "native creator completed but parts not ready; no late retry")
            return
        end
        local parts, chest = {}, nil
        for index = 0, 5 do
            local part = call(controller, "getPartsObject(app.ArmorDef.ARMOR_PARTS)", index)
            if part then parts[#parts + 1] = part end
            if index == 1 then chest = part end
        end
        local name = get_game_object_name_quiet(chest)
        local cache = new_event_cache_entry()
        local resolution, match_status = resolve_target(creator, owner, cache, {
            npc_id = state.npc_id,
            chest_state = {
                chest_object = chest, chest_name = name, chest_body_id = body_id_from_object_name(name),
                source = report_key, cache_route = report_key
            }, extra_roots = parts, disable_session_cache = true
        })
        state.finished = true
        if not resolution then
            remember(state, "no configured outfit: " .. tostring(match_status))
            return
        end
        state.owner = tostring(owner)
        state.npc_name = get_game_object_name_quiet(owner)
        state.body_id = resolution.body_id
        local authored = API.resolve_bone_data(resolution, resolution.target.bone_system_body_id or resolution.body_id)
        if not ready then
            queue_result_face(state, authored, authored, false)
            remember(state, "native creator completed but skeleton not ready: " .. tostring(reason))
            return state.face_data and state or nil
        end
        state.before = state.diagnostics and snapshot(action, motion) or { motion = tostring(motion) }
        state.attempts = 1
        quest.attempts = quest.attempts + 1
        local ok, status = inspect_character(
            creator, report_key, resolution, cache, {
                root_obj = owner, extra_roots = parts, defer_report = true, skip_armor_variant = true,
                expected_readiness_signature = ready.signature
            }
        )
        if state.diagnostics then
            state.after = snapshot(action, motion)
            state.sample_next = true
            state.sample_settled_at = os.clock() + 0.25
        end
        state.bone_ok = ok == true
        local read_holder, holder = safe_call(ready.custom_skeleton, "get_SkeletonResourceHandle")
        if read_holder and holder then
            local read_path, path = safe_call(holder, "get_ResourcePath")
            if read_path and path then state.actual_resource = tostring(path) end
        end
        if ok then quest.succeeded = quest.succeeded + 1 end
        local mapped = ok and make_target_bone_data(authored, resolution.target) or authored
        queue_result_face(state, authored, mapped, ok == true)
        remember(state, tostring(status))
        return state
    end

    -- 骨架和差分时机不变；仅未完成的面部项可继续进入同一结算动作的 post。
    local function prepare(action)
        quest.calls = quest.calls + 1
        local key = quest_object_address(action)
        if not key then return end
        local state = states[key]
        local variant_retired = state and state.generation ~= scene_generation
        if variant_retired then
            stop_face_trace(state, "scene generation changed")
            face_relay.stop(state, "scene generation changed")
            stop_face_visibility(state, "scene generation changed")
            state.face_data = nil
            result_variant.cancel(state, "result_variant_scene_changed")
            state.face_status = "scene generation changed; face wait cancelled"
            remember(state, state.status)
            state = nil
        end
        if state and state.finished then
            if state.sample_next then
                state.sample_next = false
                state.next_callback = snapshot(action, field(action, "_NpcMotionComponent"))
                remember(state, "next callback readback; " .. state.status)
            elseif state.sample_settled_at and os.clock() >= state.sample_settled_at then
                state.sample_settled_at = nil
                state.settled = snapshot(action, field(action, "_NpcMotionComponent"))
                remember(state, "settled readback; " .. state.status)
            end
            if state.face_data or state.trace_pending or state.relay_enabled or state.visibility_enabled
                or result_variant.pending(state) then return state end
            return
        end
        state = state or new_state(key)
        if variant_retired then result_variant.cancel(state, "result_variant_scene_changed") end
        if tonumber(field(action, "_Phase")) ~= 0 then
            state.finished = true
            remember(state, "WAIT exit not observed; no late skeleton write")
            return result_variant.pending(state) and state or nil
        end
        state.checks = state.checks + 1
        if state.checks > 2400 or os.clock() - state.started > 15 then
            state.finished = true
            remember(state, "bounded WAIT budget exceeded; no late skeleton write")
            result_variant.cancel(state, "result_variant_wait_expired")
            return
        end
        local prepared = process(action, state)
        return prepared or (result_variant.pending(state) and state or nil)
    end

    local function face_status(state, message, stop)
        if stop then state.face_data = nil end
        if state.face_status ~= message then
            state.face_status = message
            remember(state, state.status)
        end
    end

    -- Face 已就绪而绑定部件尚未注册时，先登记结算显隐。
    local function hide_ready_face(owner, state, root, face, bind_hash)
        local data = state.face_data
        if not data then return end
        arm_face_visibility(state, data, root, face, bind_hash)
        if state.hide_attempts or data.Enable == false or data.HideFace ~= true then return end
        state.hide_attempts = 1
        quest.hide_attempts = quest.hide_attempts + 1
        if API.apply_result_face then
            local hide_data = {}
            for name, value in pairs(data) do hide_data[name] = value end
            hide_data.BindFace = false
            local ok, message = API.apply_result_face(owner, hide_data)
            state.hide_status = ok and "hide-only API returned; binding still pending" or tostring(message)
            if not ok then quest.errors = quest.errors + 1 end
        else
            state.hide_status = "WMP visibility registered; binding still pending"
        end
        remember(state, state.status)
    end

    -- 结算显隐和表情转发按当前结算实例独立登记。
    -- creator 完成不等于 hash 槽已注册；只等槽表，不重复调用绑定 API。
    local function finish_face(action, state)
        local face_data = state.face_data
        if not face_data then return end
        if state.generation ~= scene_generation then
            face_status(state, "scene generation changed; face wait cancelled", true)
            return
        end
        local now = os.clock()
        if state.face_checks >= 1200 or now > state.face_deadline then
            face_status(state, "face slot wait budget exceeded; no late retry", true)
            return
        end
        local phase = tonumber(field(action, "_Phase"))
        local mot_phase = tonumber(field(action, "_MotPhase"))
        if state.face_phase ~= phase or state.face_mot_phase ~= mot_phase then state.next_face_probe = nil end
        state.face_phase, state.face_mot_phase = phase, mot_phase
        if phase == 0 and not state.face_wait_confirmed then
            face_status(state, "waiting for native WAIT exit", false)
            return
        end
        if phase ~= 1 and phase ~= 2 and phase ~= 3 then
            face_status(state, "native result phase ended; face wait cancelled", true)
            return
        end
        state.face_wait_confirmed = true
        -- 原生 MotPhase.NONE 是准备态，不是结束态；实际 doExit 仍立即撤销待办。
        if mot_phase == 0 then
            face_status(state, "waiting for native motion setup", false)
            return
        end
        if mot_phase ~= 1 and mot_phase ~= 2 then
            face_status(state, "unsupported native motion phase; face wait cancelled", true)
            return
        end
        if state.next_face_probe and now < state.next_face_probe then return end
        state.face_checks = state.face_checks + 1
        -- 同一等待原因可能持续多帧；更新现有标量摘要，不追加事件或写报告。
        if state.summary then
            state.summary.face_checks, state.summary.face_last_check = state.face_checks, now
        end
        -- 常见的下一回调就绪仍立即完成；慢路径每秒最多约20次，不在普通帧扫描。
        state.next_face_probe = state.face_checks >= 4 and now + 0.05 or nil
        local motion = field(action, "_NpcMotionComponent")
        local owner = motion and get_game_object_quiet(motion)
        local creator = field(action, "_NpcVisualCreator")
        if quest_object_address(owner) ~= state.owner_address or quest_object_address(motion) ~= state.motion_address
            or not same_runtime_object(owner, get_game_object_quiet(creator)) then
            face_status(state, "native owner changed; no cross-object face write", true)
            return
        end
        local player = field(action, "_Chara")
        if get_component(owner, "app.HunterCharacter")
            or (player and same_runtime_object(owner, get_game_object_quiet(player))) then
            face_status(state, "player owner rejected", true)
            return
        end
        if state.diagnostics and not state.native_after then state.native_after = snapshot(action, motion) end
        if not state.face_visibility_only and call(motion, "get_JointsConstructed") ~= true then
            face_status(state, "waiting for constructed NPC joints", false)
            return
        end
        local edit_root = get_component(owner, "app.CharacterEditRegionRoot")
        local edit_region = not edit_root and get_component(owner, "app.CharacterEditRegion")
        edit_root = edit_root or (edit_region and call(edit_region, "getRoot"))
        local face = edit_root and call(edit_root, "getPartsObject", 935285574)
        local mesh = face and get_component(face, "via.render.Mesh")
        if not mesh or (tonumber(call(mesh, "get_MaterialNum")) or 0) <= 0 then
            face_status(state, "waiting for stock BoneSystem Face slot and materials", false)
            return
        end
        if state.face_visibility_only then
            state.face_data = nil
            arm_face_visibility(state, face_data, edit_root, face, nil)
            face_status(state, "visibility only; no face or skeleton binding retry", false)
            return
        end
        local chest = call(edit_root, "getPartsObject", 3471977595)
        face_data = API.prepare_face(owner, face_data, get_component, safe_call)
        local bind_hashes = { 3471977595, 2156620752, 639293466, 1274174449 }
        local bind_hash = bind_hashes[tonumber(face_data.BindPart) or 1]
        local bind_part = bind_hash and call(edit_root, "getPartsObject", bind_hash)
        if not chest or (face_data.BindFace == true and not bind_part) then
            hide_ready_face(owner, state, edit_root, face, bind_hash)
            face_status(state, "waiting for stock BoneSystem Chest/bind slot", false)
            return
        end
        if face_data.BindFace == true then
            local bind_motion = get_component(bind_part, "via.motion.Motion")
                or get_component(bind_part, "via.motion.ChildSecondary")
            if not bind_motion then
                hide_ready_face(owner, state, edit_root, face, bind_hash)
                face_status(state, "waiting for stock BoneSystem binding Motion/ChildSecondary", false)
                return
            end
            state.face_bind_driver_address = quest_object_address(bind_motion)
            if not state.face_bind_driver_address then
                face_status(state, "binding identity unavailable; face wait cancelled", true)
                return
            end
            state.face_bind_driver = tostring(bind_motion)
        end
        if state.diagnostics then state.face_ready = snapshot(action, motion) end
        if state.diagnostics and face_data.BindFace == true then
            -- 诊断失败不能取消已经就绪的原版显隐/绑定调用。
            local traced, trace_error = pcall(begin_face_trace, action, state, bind_hash)
            if not traced then
                quest.trace_errors = quest.trace_errors + 1
                if state.face_trace then state.face_trace.error = tostring(trace_error) end
                stop_face_trace(state, "trace initialization failed")
            end
        end
        -- 先关闭待办；异常也不能引发下一帧重复绑定。
        state.face_data = nil
        state.face_attempts = (state.face_attempts or 0) + 1
        quest.face_attempts = quest.face_attempts + 1
        local ok = true
        if API.apply_result_face then
            local message
            ok, message = API.apply_result_face(owner, face_data)
            state.face_status = ok and "face-only API returned; check material readback" or tostring(message)
            if not ok then quest.errors = quest.errors + 1 end
        else
            state.face_status = "WMP result visibility and expression relay registered"
        end
        arm_face_visibility(state, face_data, edit_root, face, bind_hash)
        state.next_visibility_probe = nil
        if ok and face_data.Enable ~= false and face_data.BindFace == true and face_relay.available then
            face_relay.arm(state, face, bind_part, bind_hash)
        end
        if not ok then stop_face_trace(state, "face API failed") end
        if state.diagnostics then state.face_after = snapshot(action, motion) end
        if state.diagnostics then state.sample_settled_at = os.clock() + 0.25 end
        remember(state, state.status)
    end

    local function record_error(action, message)
        quest.errors = quest.errors + 1
        local key = quest_object_address(action)
        if not key then
            quest.last_status = "caught error without action identity: " .. tostring(message)
            return
        end
        local state = states[key] or new_state(key)
        state.finished = true
        state.face_data = nil
        face_relay.stop(state, "result callback failed")
        stop_face_visibility(state, "result callback failed")
        stop_face_trace(state, "result callback failed")
        state.sample_next, state.sample_settled_at = nil, nil
        remember(state, "caught error: " .. tostring(message))
    end

    local function storage_or_nil()
        local ok, storage = pcall(thread.get_hook_storage)
        if ok then return storage end
    end

    -- 原生 UPDATE_RESULT.END=1；结束时阶段字段未必改变，不能据旧阶段继续补脸。
    local function native_update_result(retval)
        local value = type(retval) == "number" and retval or nil
        if not value and sdk.to_int64 then
            local ok, raw = pcall(sdk.to_int64, retval)
            if ok then value = math.tointeger(raw) end
        end
        return value and (value & 0xffffffff) or nil
    end

    local type_def = safe_sdk_type("app.PlayerCommonAction.cQuestClearBase")
    local update, exit_method
    local methods_ok = pcall(function()
        update = type_def and type_def:get_method("doUpdate")
        exit_method = type_def and type_def:get_method("doExit")
    end)
    if methods_ok and update and exit_method and thread and thread.get_hook_storage then
        local ok, err = pcall(function()
            sdk.hook(update, function(args)
                local storage = storage_or_nil()
                if not storage then return end
                storage.bsfn_quest_action = nil
                storage.bsfn_quest_state = nil
                if not config.enabled or scene_transition.active then
                    -- 不清除已执行标记；重新开启时不能重做骨架或恢复旧面部待办。
                    if not paused then
                        paused = true
                        for _, state in pairs(states) do
                            result_variant.cancel(state, "result_variant_suspended")
                            stop_face_trace(state, "result suspended")
                            face_relay.stop(state, "result suspended")
                            stop_face_visibility(state, "result suspended")
                            if state.face_data then
                                face_status(state, "result suspended; face wait cancelled", true)
                            end
                        end
                    end
                    return
                end
                paused = false
                local converted, action = pcall(sdk.to_managed_object, args[2])
                if not converted or not action then return end
                local success, state = pcall(prepare, action)
                if not success then
                    record_error(action, state)
                elseif state then
                    storage.bsfn_quest_action = action
                    storage.bsfn_quest_state = state
                end
            end, function(retval)
                local storage = storage_or_nil()
                if not storage then return retval end
                local action, state = storage.bsfn_quest_action, storage.bsfn_quest_state
                storage.bsfn_quest_action, storage.bsfn_quest_state = nil, nil
                if action and state then
                    state.native_update_result = native_update_result(retval)
                    if state.native_update_result == 1 then
                        result_variant.cancel(state, "result_variant_native_end")
                        if state.face_data then state.face_status = "native update ended before face completion" end
                        state.face_data = nil
                        state.sample_next, state.sample_settled_at = nil, nil
                        face_relay.stop(state, "native update ended")
                        stop_face_visibility(state, "native update ended")
                        stop_face_trace(state, "native update ended")
                        remember(state, "native update returned END; " .. tostring(state.status))
                        return retval
                    end
                    if config.enabled and not scene_transition.active then
                        local variant_ok, changed = pcall(result_variant.advance, action, state)
                        if not variant_ok then
                            result_variant.cancel(state, "result_variant_error: " .. tostring(changed))
                        end
                        if not variant_ok or changed then remember(state, state.status or "result variant observed") end
                        local ok, message = pcall(finish_face, action, state)
                        if not ok then record_error(action, message) end
                        if ok then
                            check_face_visibility(action, state)
                            face_relay.queue(state)
                            local sampled, sample_error = pcall(sample_face_trace, action, state, "after_native_update")
                            if not sampled then
                                quest.trace_errors = quest.trace_errors + 1
                                if state.face_trace then state.face_trace.error = tostring(sample_error) end
                                stop_face_trace(state, "read failed")
                            end
                        end
                    else
                        result_variant.cancel(state, "result_variant_suspended")
                        face_status(state, "result suspended in original callback", true)
                        face_relay.stop(state, "result suspended in original callback")
                        stop_face_visibility(state, "result suspended in original callback")
                        stop_face_trace(state, "result suspended in original callback")
                    end
                end
                return retval
            end)
            sdk.hook(exit_method, function(args)
                local converted, action = pcall(sdk.to_managed_object, args[2])
                if not converted or not action then return end
                local key = quest_object_address(action)
                if not key then return end
                local state = states[key]
                if state then
                    result_variant.cancel(state, "result_variant_action_exited")
                    if state.face_data then state.face_status = "action exited before face completion" end
                    state.face_data = nil
                    face_relay.stop(state, "action exited")
                    stop_face_visibility(state, "action exited")
                    stop_face_trace(state, "action exited")
                    remember(state, "action exited; " .. tostring(state.status))
                    states[key] = nil
                    for i = #state_order, 1, -1 do
                        if state_order[i] == key then table.remove(state_order, i) end
                    end
                end
            end, function(retval) return retval end)
        end)
        hook_state.quest_result = ok and "installed: bounded face-slot readiness; result-only facial relay before LockScene; no normal-scene scan" or tostring(err)
    else
        hook_state.quest_result = "unavailable: native action methods or hook storage missing"
    end
end
install_quest_result_hooks()
