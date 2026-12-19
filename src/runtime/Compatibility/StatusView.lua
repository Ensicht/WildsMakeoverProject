-- Cached receipts only. The owning menu handles switches and explicit refresh edges.
local wrap = require("WildsMakeoverProject.UI.Text").wrap
local M = {}

local words = {
    status = {"状态", "Status"}, message = {"状态详情", "Detail"},
    unknown = {"未识别状态", "Unrecognized state"}, missing = {"未提供", "Not reported"},
    yes = {"是", "Yes"}, no = {"否", "No"}, invalid = {"数据无效", "Invalid data"},
    requested = {"请求启用", "Requested enabled"}, active = {"本模块正在运行", "Module active"},
    wmp_active = {"WMP 原生保护仍在运行", "WMP native protection still active"},
    restart = {"需要重启游戏", "Game restart required"}, uncertain = {"实际活动状态未知", "Actual activity unknown"},
    source = {"状态来源", "Status source"}, wmp = {"WMP 内置保护", "WMP integrated guard"},
    standalone = {"独立保护器（WMP 让出控制）", "Independent provider (WMP yields control)"},
    bundled = {"WMP 内置", "Bundled with WMP"},
    read_only = {"由插件自动管理，此处只显示实际状态。", "Managed automatically by the plug-in. Read only."},
    normal_mode = {"正常游玩", "Gameplay"},
    runtime_available = {"只读运行状态可用", "Read-only runtime status available"},
    external_loaded = {"保护器已加载", "Guard loaded"},
    old_export = {"当前原生适配器未提供完整状态字段。", "Current native provider does not expose full status fields."},
    observation = {"观测方式", "Observation"}, last_native_receipt = {"最近一次原生回执", "Last native receipt"},
    last_native_observation = {"最近一次只读原生观测", "Last read-only native observation"},
    stats_abi = {"保护器统计接口", "Guard statistics ABI"},
    last_private_receipt = {"最近一次私有状态回执", "Last private-state receipt"},
    current_private_cells = {"私有状态单元读数", "Private-state cell observation"},
    mode = {"运行阶段", "Runtime phase"}, loading_mode = {"加载中，保护已启用", "Loading, protection active"},
    gameplay_mode = {"非加载期，保留失败纹理重读与清理配对", "Gameplay, failed-texture rereads and cleanup pairing"},
    idle_mode = {"非加载期，不接收新的加载保护请求", "Gameplay, not accepting new loading protection requests"},
    not_ready = {"保护未就绪", "Protection not ready"}, initializing = {"正在初始化", "Initializing"},
    file = {"文件寿命保护", "File lifetime protection"}, resource = {"纹理恢复保护", "Texture completion protection"},
    retry = {"失败纹理重读", "Failed texture reread"}, lifecycle = {"加载生命周期", "Loading lifecycle"},
    entry = {"纹理入口", "Texture entry"}, cleanup = {"松散纹理清理配对", "Loose-texture cleanup pairing"},
    native_hook = {"原生函数 Hook", "Native function hook"}, fallback_hook = {"任务表备用入口", "Task table fallback"},
    cleanup_ready = {"已就绪（仅原生清理事件）", "Ready (native cleanup events only)"},
    cleanup_unavailable = {"未启用，请查看故障报告", "Unavailable; see failure report"},
    available = {"已就绪", "Ready"}, unavailable = {"不可用", "Unavailable"},
    initialize_state = {"初始化状态码", "Initialization state code"}, iat_state = {"工厂接入状态码", "Factory interception state code"},
    cleanup_profile_failure = {"清理配对校验码", "Cleanup profile code"}, lifecycle_state = {"生命周期能力位", "Lifecycle capability bits"},
    loading_generation = {"加载代次", "Loading generation"}, loose_cleanup_pairs = {"本次清理引用配对", "Session cleanup reference pairs"},
    active_leases = {"正在排空的文件请求", "File requests draining"}, retry_inflight = {"重读在途", "Rereads in flight"},
    gameplay_queued = {"游玩期提交", "Gameplay submissions"}, retry_backoffs = {"重读退避", "Reread backoffs"},
    retry_events_dropped = {"诊断缓冲省略事件", "Diagnostic events omitted"}, retry_queued = {"纹理重读已提交", "Texture rereads submitted"},
    retry_recovered = {"纹理重读已恢复", "Texture rereads recovered"}, retry_failed = {"纹理重读再次失败", "Texture rereads failed again"},
    deferred_closes = {"本次延迟关闭", "Session deferred closes"}, texture_recoveries = {"纹理恢复", "Texture recoveries"},
    resource_create_status = {"纹理 Hook 创建记录", "Texture hook Create result"}, resource_enable_status = {"纹理 Hook 启用记录", "Texture hook Enable result"},
    retry_create_status = {"重读 Hook 创建记录", "Reread hook Create result"}, retry_enable_status = {"重读 Hook 启用记录", "Reread hook Enable result"},
    not_attempted = {"尚未尝试", "Not attempted"}, guarded_requests = {"累计保护请求", "Guarded requests"},
    completed_requests = {"累计完成请求", "Completed requests"}, replayed_closes = {"累计补行关闭", "Replayed closes"},
    unpaired_requests = {"未配对请求", "Unpaired requests"}, registry_collisions = {"登记冲突", "Registry collisions"},
    failure_log = {"故障报告", "Failure report"}, source_version = {"WMP 内置核心版本", "WMP integrated core version"},
    enabled = {"优化请求", "Optimization requested"}, installed = {"桥接已安装", "Bridge installed"},
    policy_active = {"NPC 距离策略生效", "NPC distance policy active"}, policy_bound = {"NPC 策略已绑定", "NPC policy bound"},
    companion = {"SKS 配套模块", "SKS companion"}, lazy_playback = {"回放监听按需启用", "On-demand playback listeners"},
    streaming_cleanup = {"移除角色清理中的强制完整回收", "Skip forced full collection during rig cleanup"},
    already_released = {"引用已释放", "References already released"},
    skipped_full_gc = {"已跳过强制完整回收", "Forced full collections skipped"},
    original_calls = {"保留原清理调用", "Original cleanup calls retained"},
    cleanup_reason = {"清理优化详情", "Cleanup optimization detail"},
    bone_signals = {"骨骼信号减负", "Bone-signal optimization"}, facehold_pairs = {"表情骨骼配对复用", "Face-bone pair reuse"},
    scalar_setter = {"原生标量写入", "Native scalar setters"}, outfit_name_plan = {"服装名称匹配计划复用", "Outfit-name plan reuse"},
    requested_feature = {"已请求（实际绑定未报告）", "Requested (actual binding not reported)"},
    original_path = {"原路径", "Original path"}, bound = {"已绑定", "Bound"}, checked = {"能力已检查", "Capability checked"},
    policy_calls = {"策略调用", "Policy calls"}, denied = {"距离策略暂停", "Distance-policy denials"},
    unknown_count = {"策略未知结果", "Unknown policy results"}, policy_errors = {"策略错误", "Policy errors"},
    denial_epoch_errors = {"策略代次读取错误", "Policy-epoch read errors"}, last_error = {"最近错误", "Last error"},
    parked_main = {"暂停的主监听", "Parked main listeners"}, parked_additional = {"暂停的附加监听", "Parked additional listeners"},
    parked_epoch_skips = {"策略代次跳过", "Policy-epoch skips"}, name_plan_hits = {"名称计划命中", "Name-plan hits"},
    name_plan_builds = {"名称计划构建", "Name-plan builds"}, name_plan_fallbacks = {"名称计划回退", "Name-plan fallbacks"},
    name_plans = {"保留名称计划", "Retained name plans"}, native_unload = {"原生 DLL 卸载", "Native DLL unload"},
    skipped_calls = {"省去的重复目录枚举", "Repeated directory enumerations skipped"},
    other_cells_unchanged = {"其他共享单元未改变", "Other shared cells unchanged"},
    original_cell_connected = {"原始共享单元已接回", "Original shared cell reconnected"},
    restored = {"原始路径已恢复", "Original path restored"}, external_active = {"查表补丁正在运行", "Lookup fix active"},
    closed = {"控制器已关闭", "Controller closed"},
}

local states = {
    not_started = {"尚未启动", "Not started"}, ready = {"已就绪", "Ready"}, working = {"运行中", "Working"},
    disabled = {"已停用", "Disabled"}, closed = {"已关闭", "Closed"}, waiting = {"等待就绪", "Waiting"},
    unavailable = {"不可用", "Unavailable"}, blocked = {"已阻止接管", "Takeover blocked"},
    incompatible = {"能力或结构不兼容", "Capability or layout incompatible"}, failed = {"失败", "Failed"},
    partial = {"保护不完整", "Partial protection"}, waiting_for_factory = {"等待 DirectStorage 初始化", "Waiting for DirectStorage initialization"},
    restart_required = {"需要重启游戏", "Game restart required"}, restore_pending = {"恢复尚未完成", "Restore pending"},
    outcome_unknown = {"调用结果未知，不能确认活动状态", "Outcome unknown; activity cannot be confirmed"},
    not_loaded = {"文件存在，未加载", "File present, not loaded"},
    loaded_unverified = {"已加载，状态未确认", "Loaded, status unconfirmed"},
    lifecycle_unavailable = {"加载保护未启用", "Loading protection unavailable"},
    installing = {"正在安装保护", "Installing protection"},
    guard_failed = {"文件保护未启用", "File protection inactive"},
    guard_file_and_retry = {"文件保护和纹理重读已启用", "File protection and texture retry active"},
    guard_file = {"文件保护已启用", "File protection active"},
    guard_retry_pending = {"文件保护已启用，纹理重读未就绪", "File protection active, texture retry not ready"},
    lookup_working = {"查表优化运行中", "Lookup optimization active"},
    lookup_inactive = {"查表优化未启用", "Lookup optimization inactive"},
    lookup_unverified = {"查表状态未确认", "Lookup status unconfirmed"},
    patch_not_installed = {"未安装补丁", "Patch not installed"},
    bonesystem_provider_missing = {"可安装优化兼容补丁或独立版", "Install the compatibility pack or standalone patch"},
    bonesystem_provider_invalid = {"补丁接口不匹配", "Incompatible patch provider interface"},
    conflict = {"所有权冲突，未覆盖其他模块", "Ownership conflict; other module not overwritten"},
    waiting_sks_normal = {"SKS 未加载或未配套，保留原路径", "SKS absent or unpatched; original path retained"},
    optimization_disabled_policy_active = {"优化已停用，NPC 距离策略保留", "Optimization disabled; NPC distance policy retained"},
    companion_loaded = {"配套模块已加载", "Companion loaded"},
    loaded_without_companion = {"SKS 已加载，但 WMP 配套优化未接入", "SKS loaded; WMP companion not connected"},
    sks_companion_missing = {"SKS 已加载，缺少 WMP 配套修改", "SKS loaded; WMP companion missing"},
    absent_or_unpatched_normal = {"未加载或未配套，保留原路径", "Absent or unpatched; original path retained"},
    restart_required_if_DLL_loaded = {"若原生 DLL 已加载，需重启才能卸载", "Restart required to unload an already loaded native DLL"},
}

local messages = {
    guard_probe_unavailable = {"无法读取保护器状态，请检查 WMP 文件是否齐全", "LifetimeGuard status reader missing. Check the WMP installation."},
    guard_probe_failed = {"读取保护器状态失败，可刷新重试", "Could not read LifetimeGuard status. Refresh to retry."},
    guard_provider_not_detected = {"未检测到 LifetimeGuard", "LifetimeGuard not detected"},
    guard_reply_invalid = {"保护器状态格式不明", "Unrecognized LifetimeGuard status"},
    native_not_observed = {"尚未取得原生回执", "Native receipt not observed"},
    provider_not_initialized = {"原生适配器尚未初始化", "Native provider not initialized"},
    provider_ready_no_hooks = {"适配器已加载，尚未安装保护", "Provider loaded; protection not installed"},
    ref_api_or_consumed_capability_unavailable = {"REF 接口或所需能力不可用", "Required REF API or capability unavailable"},
    independent_or_other_provider_present_no_hooks = {"检测到其他保护器，未安装重复保护", "Other provider detected; no duplicate protection installed"},
    another_wmp_owner_present_no_hooks = {"已有 WMP 实例接管，未重复安装", "Another WMP owner present; no duplicate installation"},
    native_initialization_attempted = {"原生初始化已执行，详见各层状态", "Native initialization attempted; see individual layer states"},
    native_callbacks_retained_until_process_restart = {"原生回调保留至游戏重启", "Native callbacks retained until game restart"},
    provider_inventory_unknown_no_hooks = {"无法确认保护器清单，未安装保护", "Provider inventory unknown; no protection installed"},
    another_instance_owns_fork = {"隔离单元由其他实例持有", "Isolated cell owned by another instance"},
    owned_fork = {"WMP 持有隔离环境单元", "WMP owns isolated environment cell"},
    restored_original_cell = {"原始共享环境单元已接回", "Original shared environment cell restored"},
    not_owned_no_write = {"未持有所有权，未写入", "Not owned; no write performed"},
    restored = {"已恢复原始路径", "Original path restored"}, already_restored = {"原始路径已恢复", "Original path already restored"},
    restore_conflict_no_write = {"恢复时所有权冲突，未写入", "Restore ownership conflict; no write performed"},
    retired_handle_not_owner_no_write = {"旧句柄不再持有所有权，未写入", "Retired handle no longer owns cell; no write performed"},
    private_bridge_required = {"需要骨骼私有状态桥接", "Private skeleton-state bridge required"},
    required_lua54_debug_unavailable = {"Lua 5.4 调试能力不可用", "Required Lua 5.4 debug capabilities unavailable"},
    stripped_dump_mismatch = {"原始函数字节码不匹配", "Stock function bytecode mismatch"},
    unknown_function_metadata = {"原始函数元数据不匹配", "Stock function metadata mismatch"},
    active_install_conflict = {"已有安装的所有权不匹配", "Existing installation ownership mismatch"},
    env_identity_mismatch = {"私有环境身份不匹配", "Private environment identity mismatch"},
    unknown_environment_structure = {"私有环境结构不匹配", "Private environment layout mismatch"},
    enabled_boolean_required = {"启用值必须是布尔值", "Enabled value must be boolean"},
    provider_receipt_invalid = {"原生回执校验失败", "Native receipt validation failed"},
    provider_runtime_invalid = {"原生运行状态数据无效", "Native runtime status data invalid"},
    provider_desired_mismatch = {"原生请求状态不匹配", "Native requested state mismatch"},
    provider_export_missing = {"原生适配器缺少导出接口", "Native provider export missing"},
    request_write_failed = {"原生请求写入失败", "Native request write failed"},
    lifetimeguard_busy = {"保护器命令正在执行", "Guard command in progress"},
    lifetimeguard_closed = {"保护器控制器已关闭", "Guard controller closed"},
    sks_closed = {"SKS 控制器已关闭", "SKS controller closed"},
    sks_already_owned = {"SKS 已由其他实例接管", "SKS already owned by another instance"},
    bridge_owned_by_another_module = {"桥接由其他模块持有", "Bridge owned by another module"},
    bonesystem_closed = {"骨骼优化控制器已关闭", "Bone optimization controller closed"},
    embedded_expected_dump_invalid = {"内置原始字节码证据无效", "Embedded stock bytecode evidence invalid"},
    load_data_not_function = {"原始加载入口不是函数", "Stock loading entry is not a function"},
    extra_upvalue = {"原始函数含额外共享单元", "Stock function has extra shared cells"},
    unknown_upvalue_type = {"原始共享单元类型不匹配", "Stock shared-cell type mismatch"},
    api_and_env_must_be_tables = {"接口与私有环境必须是表", "API and private environment must be tables"},
    install_readback_failed_rolled_back = {"安装读回失败，已回滚", "Installation readback failed; rolled back"},
    restore_readback_failed = {"恢复读回失败", "Restore readback failed"},
    bonesystem_private_snapshot_missing = {"缺少骨骼私有状态回执", "Private bone-state receipt missing"},
    private_bridge_response_missing = {"缺少私有桥接回执", "Private bridge receipt missing"},
    validation_failed = {"校验失败", "Validation failed"},
    collect_only_verified = {"已确认仅包含强制完整回收，实际引用清理保持原样", "Collect-only function verified; actual reference cleanup unchanged"},
    held_collect_verified = {"已接入原生引用释放状态，跳过同步完整回收", "Native release state retained; synchronous full collection skipped"},
    cleanup_module_unavailable = {"清理优化模块不可用，保留原路径", "Cleanup optimization module unavailable; original path retained"},
    not_checked = {"尚未检查清理入口", "Cleanup entry not yet checked"},
    original_before_invoke_only = {"仅在调用前回退原路径", "Original-path fallback before invocation only"},
}

local layers = {
    [0] = {"尚未安装", "Not installed"}, [1] = {"已安装", "Installed"}, [2] = {"安装中", "Installing"},
    [3] = {"失败：目标结构不匹配", "Failed: target layout mismatch"},
    [4] = {"失败：Hook 库初始化失败", "Failed: hook library initialization"},
    [5] = {"失败：Hook 创建失败或备用入口验证未通过", "Failed: hook creation or fallback validation"},
    [6] = {"失败：Hook 启用失败", "Failed: hook enable"},
    [7] = {"停用：加载生命周期不可用", "Disabled: loading lifecycle missing"},
}

local function scalar(value, index)
    if value == nil then return words.missing[index] end
    if type(value) == "boolean" then return (value and words.yes or words.no)[index] end
    if type(value) == "string" or type(value) == "number" then return tostring(value) end
    return words.invalid[index]
end

local function localized(value, index, dictionary)
    local found = dictionary[value] or states[value] or messages[value]
    return found and found[index] or words.unknown[index] .. " (" .. scalar(value, index) .. ")"
end

function M.can_toggle(record)
    return type(record) == "table" and record.control == "switch"
end

function M.summary(record, language)
    local index = (language == "en" or language == "en-US" or language == "English") and 2 or 1
    record = type(record) == "table" and record or {}
    local detail = record.message
    return localized(record.status or "not_started", index, states),
        detail and detail ~= "" and detail ~= record.status and localized(detail, index, messages) or nil
end

local function describe(name, record, language, write)
    local index = (language == "en" or language == "en-US" or language == "English") and 2 or 1
    record = type(record) == "table" and record or {}
    local function line(key, value) write((words[key] or words.unknown)[index] .. ": " .. value) end
    local function field(key, object, label)
        if object[key] ~= nil then line(label or key, scalar(object[key], index)) end
    end
    local function flag(key, value, on, off)
        if type(value) == "boolean" then line(key, (value and words[on] or words[off])[index]) end
    end
    local function layer(key, value, retry)
        if retry then value = value == 1 and 2 or value == 2 and 1 or value end
        if value ~= nil then line(key, localized(value, index, layers)) end
    end
    line("status", localized(record.status or "not_started", index, states))
    if record.runtime_source then line("source", localized(record.runtime_source, index, words)) end
    if record.control == "read_only" then write(words.read_only[index]) end
    if record.message and record.message ~= "" and record.message ~= record.status then
        line("message", localized(record.message, index, messages))
    end
    if record.observation then line("observation", localized(record.observation, index, words)) end

    if name == "lifetimeguard" then
        local full = type(record.runtime) == "table"
        local r = full and record.runtime or record
        field("requested_enabled", record, "requested")
        if M.can_toggle(record) then field("active", record, "wmp_active") end
        field("restart_required", record, "restart")
        if record.activity_unknown then field("activity_unknown", record, "uncertain") end
        field("source_version", record)
        if full then field("available", r, "runtime_available") end
        field("stats_abi", r)
        if record.external_present then field("external_loaded", record) end
        local file = r.file_state or r.install_state
        local resource = r.resource_state or r.resource_install_state
        local retry = r.retry_state or r.retry_install_state
        local mode
        if r.lifecycle_available == false then mode = "not_ready"
        elseif r.lifecycle_available == true and (file == 1 or resource == 1) then
            if r.loading == true then mode = "loading_mode"
            elseif r.loading == false then
                if r.gameplay_retry == nil then mode = "normal_mode"
                elseif r.gameplay_retry == true and retry == 2 then mode = "gameplay_mode"
                elseif r.gameplay_retry == false or retry ~= nil and retry ~= 2 then mode = "idle_mode" end
            end
        end
        if mode then line("mode", words[mode][index]) end
        layer("file", file)
        layer("resource", resource)
        layer("retry", retry, true)
        flag("lifecycle", r.lifecycle_available, "available", "unavailable")
        local entry = ({[0]="not_ready", [1]="native_hook", [2]="fallback_hook"})[r.resource_mode]
        if r.resource_mode ~= nil then
            line("entry", entry and words[entry][index] or localized(r.resource_mode, index, {}))
        end
        flag("cleanup", r.loose_cleanup_ready, "cleanup_ready", "cleanup_unavailable")
        for _, key in ipairs({"loose_cleanup_pairs", "active_leases", "retry_inflight", "gameplay_queued", "retry_backoffs",
            "retry_events_dropped", "retry_queued", "retry_recovered", "retry_failed", "deferred_closes", "texture_recoveries",
            "guarded_requests", "completed_requests", "replayed_closes", "unpaired_requests", "registry_collisions"}) do field(key, r) end
        for _, key in ipairs({"resource_create_status", "resource_enable_status", "retry_create_status", "retry_enable_status"}) do
            if r[key] ~= nil then line(key, r[key] == 2147483647 and words.not_attempted[index] or scalar(r[key], index)) end
        end
        for _, key in ipairs({"initialize_state", "iat_state", "lifecycle_state", "loading_generation", "cleanup_profile_failure"}) do field(key, r) end
        if record.external_loaded or M.can_toggle(record) then
            line("failure_log", "data/" .. (M.can_toggle(record) and "WMPLifetimeGuard" or "DStorageFileLifetimeGuard") .. "/failures.log")
        end
    elseif name == "sks" then
        field("enabled", record)
        field("installed", record)
        line("companion", localized(record.sks or "absent_or_unpatched_normal", index, states))
        for _, key in ipairs({"policy_bound", "policy_active"}) do field(key, record) end
        local companion = type(record.companion) == "table" and record.companion or {}
        for _, key in ipairs({"lazy_playback", "bone_signals", "facehold_pairs", "scalar_setter", "outfit_name_plan", "streaming_cleanup"}) do
            local detail = companion[key]
            if record[key] == false then line(key, states.disabled[index])
            elseif type(detail) == "table" and type(detail.bound) == "boolean" then flag(key, detail.bound, "bound", "original_path")
            elseif record[key] == true and record.companion then line(key, words.requested_feature[index]) end
        end
        if type(companion.streaming_cleanup) == "table" then
            for _, key in ipairs({"skipped_full_gc", "already_released", "original_calls"}) do field(key, companion.streaming_cleanup) end
            if companion.streaming_cleanup.reason then
                line("cleanup_reason", localized(companion.streaming_cleanup.reason, index, messages))
            end
        end
        for _, key in ipairs({"policy_calls", "denied", "policy_errors", "denial_epoch_errors"}) do field(key, record) end
        field("unknown", record, "unknown_count")
        for _, key in ipairs({"parked_main", "parked_additional", "parked_epoch_skips", "name_plan_hits", "name_plan_builds", "name_plan_fallbacks", "name_plans"}) do field(key, companion) end
        if record.last_error then field("last_error", record) end
        if record.native_unload then line("native_unload", localized(record.native_unload, index, states)) end
    elseif name == "bonesystem" then
        if M.can_toggle(record) then field("enabled", record); field("active", record) end
        for _, key in ipairs({"skipped_calls", "other_cells_unchanged", "original_cell_connected", "restored"}) do field(key, record) end
        if record.activity_unknown then field("activity_unknown", record, "uncertain") end
    end
end

function M.draw(imgui, name, record, language)
    describe(name, record, language, function(value) wrap(imgui, value) end)
end

function M.details(name, record, language)
    local lines = {}
    describe(name, record, language, function(value) lines[#lines + 1] = value end)
    return table.concat(lines, "\n")
end

function M.tooltip(imgui, detail)
    local font
    if imgui.get_display_size and imgui.push_font_size and imgui.pop_font_size then
        local display, text = imgui.get_display_size(),imgui.calc_text_size(detail)
        local scale = math.min((display.x-28)/math.max(1,text.x), (display.y-28)/math.max(1,text.y))
        -- Tooltips cannot scroll, so fit the existing multiline receipt to the viewport.
        if scale < 1 then font = math.max(1,math.floor(imgui.calc_text_size("Ag").y*scale)) end
    end
    imgui.begin_tooltip()
    if font then imgui.push_font_size(font) end
    imgui.text(detail)
    if font then imgui.pop_font_size() end
    imgui.end_tooltip()
end

return M
