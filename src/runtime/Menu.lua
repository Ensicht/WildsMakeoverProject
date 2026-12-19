local App = require("WildsMakeoverProject.App")
local default_language = require("WildsMakeoverProject.Config.DefaultLanguage")
local Text = require("WildsMakeoverProject.UI.Text")
local Display = require("WildsMakeoverProject.OutfitDisplay")
local PoolPanel = require("WildsMakeoverProject.PoolPanel")
local Identity = require("WildsMakeoverProject.NpcIdentity")
local BatchSelection = require("WildsMakeoverProject.BatchSelection")
local SelectionTable = require("WildsMakeoverProject.SelectionTable")
local StatusView = require("WildsMakeoverProject.Compatibility.StatusView")
local ReplacementMenu = require("WildsMakeoverProject.ReplacementMenu")
local FaceSourcePanel = require("WildsMakeoverProject.FaceSourcePanel")
local Menu = {}
Menu.__index = Menu

local labels = {
    zh = {title = "少女荒野", version = "版本号：%s", author = "作者：Laz, MK", basic = "基本设置", enabled = "开关", master = "总开关",
        hunters = "联机猎人", npc = "NPC", random = "启用随机", chest = "优先匹配胸甲",
        female = "联机男猎人使用女性外观", face_sources = "捏脸数据来源",
        female_face_pool = "女性联机猎人与女性 NPC 也使用自选捏脸",
        female_face_pool_hint = "仅用于 WMP 接管的外观。当前场景 NPC 即时应用；联机猎人重载后生效。",
        wyverian = "龙人替换", experimental = "使用测试性的龙人替换，使龙人类 NPC 也能使用玩家外观",
        small = "小体型龙人替换", random_settings = "随机设置", mode = "随机模式",
        session = "本次启动固定", encounter = "每次相遇随机", fixed = "固定替换设置",
        nearby = "按位置查找", search_hunters = "搜索附近联机猎人", search_npc = "搜索附近 NPC",
        by_id = "按猎人 ID 查找", hunter_id = "联机猎人 ID", common = "常见 NPC 查找",
        hunter_location = "联机猎人位置", hunter_lookup = "联机猎人ID", common_npc = "常见NPC", npc_location = "NPC位置", query = "查询",
        assignments = "替换列表", name = "名称", id = "ID", armor = "胸甲装备", preset = "默认预设名",
        outfit = "套装编号", remove = "移除", save = "保存", automatic = "自动", empty = "暂无结果",
        other = "其他设置", ready = "运行正常", paused = "已关闭", starting = "初始化中",
        small_foot_pose = "小型龙人足部姿态切换", hoof_ankle = "原生蹄尖在脚踝", hoof_toe = "原生蹄尖在脚尖",
        outfit_source = "套装源", source_avm = "差分管理器配置文件", source_saved = "游戏内保存的装备外观",
        source_pending = "正在准备套装来源，完成后刷新列表和 NPC。", source_waiting = "（等待读取当前角色存档）",
        source_failed = "套装来源准备失败，仍保留当前来源与外观，原因见报告。",
        source_hint = "（切换来源无需重启；两种来源各自保留规则和权重。）",
        waiting_for_saved_outfits = "正在读取保存的装备外观。",
        live_catalog_ready = "开场没有套装缓存，本局已载入套装清单。",
        live_catalog_empty = "开场没有套装缓存，当前清单中没有可用套装。",
        saved_outfit_cache_write_failed = "保存的装备外观缓存写入失败。",
        restore_category = "恢复本类别默认设置",
        small_foot_pose_hint = "（下次启动游戏时生效）",
        refresh = "刷新套装列表", report = "写出报告",
        uninstall = "卸载本 Mod", uninstall_cancel = "取消", uninstall_confirm = "确认停用并清理",
        uninstall_warning = "确认后立即停用 WMP，并在游戏内永久删除 WMP 自己生成的配置、缓存、报告和静态文件。删除后无法恢复。",
        uninstall_next = "清理结束后，请完全退出游戏，再用 Mod 管理器卸载 WMP 安装包。",
        uninstall_failed = "未能登记清理请求。WMP 保持原状，请重试。",
        uninstall_stopping = "WMP 已停用。正在停止各组件…",
        uninstall_cleaning = "WMP 已停用。正在清理文件，请暂时不要退出游戏。",
        uninstall_done = "清理完成。WMP 已停用。",
        uninstall_error = "清理失败。WMP 已停用，请重试。",
        uninstall_unavailable = "WMP 已停用。无法读取清理进度，尚不能确认清理结果。",
        uninstall_counts = "文件 %d · 文件夹 %d · 失败 %d",
        uninstall_report = "失败报告（相对于游戏目录）",
        uninstall_retry = "重试清理",
        uninstall_incomplete = "部分组件未能确认停用，尚未开始清理。请重试，若仍失败请重载脚本。",
        uninstall_retry_stop = "重试停用",
        uninstall_reloaded = "脚本已重载，旧脚本已停止。可以继续清理。",
        uninstall_continue = "继续清理",
        force_runtime = "强制运行时装配（重启游戏后生效）",
        static_inactive = "NPC 外观预生成未就绪",
        static_detail = "NPC 外观预生成状态", static_counts = "已准备 %d 个状态，已核对 %d 次原生装配",
        static_rebound_counts = "已用预生成外观替换 %d 次缓存输入",
        mode_pending = "已保存，重启游戏后应用装配设置",
        saved = "已保存", restart_saved = "已保存，下次启动游戏时生效",
        failed = "操作未完成", reported = "报告已写出",
        live_updating = "正在应用外观", live_failed = "部分外观更新失败",
        source_preparing_short = "正在准备套装来源", source_failed_short = "套装来源准备失败",
        live_counts = "%s：排队 %d · 请求已接受 %d · 骨骼/显隐处理 %d · 已完成 %d · 失败 %d · 延后 %d · 未加载 %d",
        live_failure_detail = "%s %s：%s",
        bone = "NPC 的 WMP 骨架修正", unavailable = "套装不可用",
        disable_npc = "禁用所选 NPC 的替换", disabled_npc = "不替换的 NPC", enable_npc = "恢复所选 NPC 的替换",
        clerk = "大集会所无名柜员", songstress = "龙人歌姬",
        performance = "优化设置", performance_group = "性能（若卡顿严重，可调节以下选项缓解卡顿）",
        settings = "替换设置", expressions = "表情与性能", diagnostics = "高级排障",
        language = "语言 (Language)", wyverian_scope = "龙人替换范围", scope_off = "关闭",
        scope_adult = "仅成年", scope_all = "成年与小型", distance_unlimited = "不限距离",
        npc_sks = "NPC 使用 SKS 表情",
        npc_sks_hint = "（场景中使用表情键的 NPC 较多时会降低帧率）",
        npc_expression_priority = "启用优先角色规则",
        npc_expression_priority_hint = "（对少数重要 NPC 保留表情，对性能影响较小）",
        npc_expression_view = "优化可视画面外 NPC 的性能开销",
        ubs_native_unavailable = "UBS 未加载，骨架与套装显隐未接管",
        old_bonesystem_loaded = "旧 BoneSystem 仍在运行，UBS 未接管",
        ubs_provider_check_failed = "UBS 状态读取失败",
        skeleton_backend_conflict = "同时检测到 BS 与 UBS，请只保留一种前置并重启游戏",
        bonesystem_bridge_unavailable = "BoneSystem 桥接未注册，请检查 WMP 插件是否完整",
        skeleton_detection_unavailable = "未识别骨骼前置，请检查 WMPStaticSession.dll 加载记录",
        session_file_missing = "找不到 WMPStaticSession.dll，请检查安装目录",
        session_file_busy = "WMPStaticSession.dll 被占用，请关闭占用文件的程序后重启游戏",
        session_access_denied = "WMPStaticSession.dll 访问被拒绝，请检查文件权限",
        session_present_unloaded = "已找到 WMPStaticSession.dll，REF 未加载，请查看启动日志",
        session_not_registered = "WMPStaticSession.dll 已加载但接口未注册，请查看启动日志",
        bonesystem_bridge_incompatible = "骨架桥接接口不匹配，请用同一安装包更新 WMP 的插件和脚本",
        bonesystem_not_loaded = "BoneSystem.dll 未加载，请检查 REF 启动日志",
        bonesystem_file_unreadable = "无法读取 BoneSystem.dll，请检查占用和权限",
        bonesystem_host_incompatible = "当前 BoneSystem.dll 与桥接接口不兼容",
        bonesystem_entry_mismatch = "BoneSystem 的运行入口和磁盘文件不一致",
        bonesystem_private_start_failed = "BoneSystem 私有脚本启动失败，请查看启动日志",
        skeleton_command_write_failed = "旧桥接命令写入失败，请检查目录权限",
        skeleton_response_missing = "BoneSystem 桥接未返回本次请求的有效结果",
        bonesystem_error = "BoneSystem 桥接异常",
        sync = "NPC 骨骼同步",
        sync_auto = "自动", sync_pending = "等待确认", sync_waiting = "桥接未就绪",
        sync_manual_off = "手动停用", sync_disable = "排障：停用 NPC 骨骼同步",
        optimization_patches = "内置兼容与优化补丁", component = "组件", status = "实际状态", requested = "控制", read_only = "只读",
        compatibility_group = "兼容（对本Mod常用前置的多人下性能优化，建议开启）",
        expression_distance = "只对指定范围内 NPC 启用表情", custom_distance = "当前自定义值：%s m",
        npc_quest_expression = "任务中性能优化",
        expression_distance_hint = "（优先表角色无视距离）", refresh_status = "刷新状态",
        lifetimeguard = "LifetimeGuard", sks = "SKS", bonesystem = "BoneSystem",
        unknown = "未知", distance = "距离", apply_many = "应用到所选角色", remove_many = "移除所选",
        select_all = "全选", clear_selection = "清空选择", selected = "已选", page = "页", outfits = "AVM 套装",
        search_hunter_id = "搜索猎人 ID", outfit_search = "搜索套装", outfit_hidden = "已选套装已隐藏（不可应用）"},
    en = {title = "Wilds Makeover Project", version = "Version: %s", author = "Author: Laz, MK", basic = "Basic Settings", enabled = "Enabled", master = "Master switch",
        hunters = "Remote Hunters", npc = "NPCs", random = "Random outfits", chest = "Prioritize chest armor",
        female = "Use female appearances for male hunters", face_sources = "Face data sources",
        female_face_pool = "Use selected faces for female remote hunters and NPCs",
        female_face_pool_hint = "Current-scene NPCs update immediately. Remote hunters update on reload. Applies to WMP-managed appearances.",
        wyverian = "Wyverian replacements", experimental = "Experimental player appearances for Wyverian NPCs",
        small = "Small Wyverian replacements", random_settings = "Random Settings", mode = "Random mode",
        session = "Fixed for this session", encounter = "Random each encounter", fixed = "Fixed Replacements",
        nearby = "Find by Location", search_hunters = "Find nearby hunters", search_npc = "Find nearby NPCs",
        by_id = "Find by Hunter ID", hunter_id = "Hunter ID", common = "Common NPCs",
        hunter_location = "Hunter Location", hunter_lookup = "Hunter ID", common_npc = "Common NPCs", npc_location = "NPC Location", query = "Find",
        assignments = "Replacement List", name = "Name", id = "ID", armor = "Chest armor", preset = "Default preset",
        outfit = "Outfit ID", remove = "Remove", save = "Save", automatic = "Automatic", empty = "No results",
        other = "Other Settings", ready = "Working normally", paused = "Disabled", starting = "Initializing",
        small_foot_pose = "Small Wyverian foot pose", hoof_ankle = "Native hoof at heel", hoof_toe = "Native hoof at toe",
        outfit_source = "Outfit source", source_avm = "Armor Variant Manager presets", source_saved = "Saved equipment appearances",
        source_pending = "Preparing the outfit source; the list and NPCs will update when ready.", source_waiting = "(Waiting for the current character's save data)",
        source_failed = "Source preparation failed. The current source and appearance are retained; see the report.",
        source_hint = "(Source changes apply without restarting. Each source keeps its own rules and weights.)",
        waiting_for_saved_outfits = "Reading saved equipment appearances.",
        live_catalog_ready = "No outfit cache at startup. The current catalog is loaded.",
        live_catalog_empty = "No outfit cache at startup. The current catalog has no usable outfits.",
        saved_outfit_cache_write_failed = "Could not write the saved equipment appearance cache.",
        restore_category = "Restore section defaults",
        small_foot_pose_hint = "(Applies on next game launch)",
        refresh = "Reload outfits", report = "Write report",
        uninstall = "Uninstall this Mod", uninstall_cancel = "Cancel", uninstall_confirm = "Disable WMP and clean up",
        uninstall_warning = "This disables WMP immediately and permanently deletes WMP-generated settings, caches, reports and static files while the game is running. This cannot be undone.",
        uninstall_next = "After cleanup, exit the game completely. Then uninstall WMP with your mod manager.",
        uninstall_failed = "Could not schedule cleanup. WMP is unchanged. Please try again.",
        uninstall_stopping = "WMP is disabled. Stopping components…",
        uninstall_cleaning = "WMP is disabled. Cleaning up files. Please keep the game running.",
        uninstall_done = "Cleanup complete. WMP is disabled.",
        uninstall_error = "Cleanup failed. WMP is disabled. Please try again.",
        uninstall_unavailable = "WMP is disabled. Cleanup progress is unavailable. The result could not be verified.",
        uninstall_counts = "Files %d · Folders %d · Failed %d",
        uninstall_report = "Failure report (relative to the game folder)",
        uninstall_retry = "Retry cleanup",
        uninstall_incomplete = "Some components could not confirm shutdown. Cleanup has not started. Retry, or reload scripts if this persists.",
        uninstall_retry_stop = "Retry shutdown",
        uninstall_reloaded = "Scripts reloaded. The previous scripts have stopped. You can continue cleanup.",
        uninstall_continue = "Continue cleanup",
        force_runtime = "Force runtime assembly (requires restart)",
        static_inactive = "NPC appearance preparation unavailable",
        static_detail = "NPC appearance preparation", static_counts = "%d states prepared, %d native setups verified",
        static_rebound_counts = "%d cached inputs replaced with prepared appearances",
        mode_pending = "Saved. Assembly setting applies on game restart.",
        saved = "Saved", restart_saved = "Saved for the next game launch",
        failed = "Action incomplete", reported = "Report written",
        live_updating = "Applying appearances", live_failed = "Some appearance updates failed",
        source_preparing_short = "Preparing outfit source", source_failed_short = "Outfit source preparation failed",
        live_counts = "%s: queued %d · accepted %d · finishing %d · complete %d · failed %d · deferred %d · not loaded %d",
        live_failure_detail = "%s %s: %s",
        bone = "WMP skeleton corrections for NPCs", unavailable = "Outfit unavailable",
        disable_npc = "Disable replacement for selected NPCs", disabled_npc = "NPCs excluded from replacement",
        enable_npc = "Restore replacement for selected NPCs",
        clerk = "Unnamed Grand Hub clerk", songstress = "Wyverian songstress",
        performance = "Optimization Settings", performance_group = "Performance (Adjust the options below to ease severe stuttering)",
        settings = "Replacement Settings", expressions = "Expressions and Performance",
        diagnostics = "Advanced Diagnostics", language = "Language (语言)", wyverian_scope = "Wyverian Scope",
        scope_off = "Off", scope_adult = "Adults Only", scope_all = "Adults and Small Wyverians",
        distance_unlimited = "Unlimited", npc_sks = "NPCs use SKS expressions",
        npc_sks_hint = "(Many NPCs using expression keys can lower the frame rate.)",
        npc_expression_priority = "Enable priority NPC rules",
        npc_expression_priority_hint = "(Keeps expressions active for a few important NPCs with a small performance impact.)",
        npc_expression_view = "Reduce expression work for NPCs outside the view",
        ubs_native_unavailable = "UBS is missing. Outfit skeletons and visibility are not managed.",
        old_bonesystem_loaded = "The old BoneSystem is still active. UBS has not taken over.",
        ubs_provider_check_failed = "Could not check UBS status",
        skeleton_backend_conflict = "Both BS and UBS are installed. Keep one prerequisite and restart the game.",
        bonesystem_bridge_unavailable = "BoneSystem bridge not registered. Check the WMP installation.",
        skeleton_detection_unavailable = "Could not detect skeleton support. Check WMPStaticSession.dll in the startup log.",
        session_file_missing = "WMPStaticSession.dll could not be found. Check the installation directory.",
        session_file_busy = "WMPStaticSession.dll is locked. Close the program using it and restart the game.",
        session_access_denied = "Access to WMPStaticSession.dll was denied. Check file permissions.",
        session_present_unloaded = "WMPStaticSession.dll is present but REF did not load it. Check the startup log.",
        session_not_registered = "WMPStaticSession.dll loaded without registering its API. Check the startup log.",
        bonesystem_bridge_incompatible = "Bridge API mismatch. Update the WMP plugins and scripts from the same package.",
        bonesystem_not_loaded = "BoneSystem.dll did not load. Check the REF startup log.",
        bonesystem_file_unreadable = "Cannot read BoneSystem.dll. Check file locks and permissions.",
        bonesystem_host_incompatible = "This BoneSystem.dll is incompatible with the bridge.",
        bonesystem_entry_mismatch = "The active BoneSystem entry points differ from the installed file.",
        bonesystem_private_start_failed = "BoneSystem private script failed to start. Check the startup log.",
        skeleton_command_write_failed = "Could not write a legacy bridge command. Check directory permissions.",
        skeleton_response_missing = "No valid BoneSystem response for this request.",
        bonesystem_error = "BoneSystem bridge error",
        sync = "NPC Skeleton Sync",
        sync_auto = "Automatic", sync_pending = "Awaiting confirmation", sync_waiting = "Bridge not ready",
        sync_manual_off = "Manually disabled", sync_disable = "Troubleshooting: disable NPC skeleton sync",
        optimization_patches = "Built-in compatibility and optimization", component = "Component", status = "Runtime status", requested = "Control", read_only = "Read only",
        compatibility_group = "Compatibility (Multiplayer performance optimizations for common prerequisites; recommended)",
        expression_distance = "Enable expressions only for NPCs within range", custom_distance = "Current custom value: %s m",
        npc_quest_expression = "Quest performance optimization",
        expression_distance_hint = "(Priority NPCs are exempt from the distance limit.)", refresh_status = "Refresh status",
        lifetimeguard = "LifetimeGuard", sks = "SKS", bonesystem = "BoneSystem",
        unknown = "Unknown", distance = "Distance", apply_many = "Apply to selected characters", remove_many = "Remove selected",
        select_all = "Select all", clear_selection = "Clear selection", selected = "Selected", page = "Page", outfits = "AVM Outfits",
        search_hunter_id = "Search Hunter ID", outfit_search = "Search outfits", outfit_hidden = "Selected outfit hidden (apply blocked)"},
}

local common_ids = {"NPC102_00_001", "NPC101_00_004", "NPC102_00_010", "NPC101_00_002",
    "NPC102_00_007", "NPC101_00_006", "NPC102_00_041", "NPC101_00_030", "NPC112_00_021",
    "NPC112_00_014", "NPC111_00_016", "NPC111_00_011", "NPC112_00_024",
    "NPC101_00_009", "NPC112_01_002", "NPC112_00_040", "NPC111_01_003",
    "NPC112_01_040", "NPC201_00_035", "NPC202_01_018", "NPC221_01_008"}

local common_aliases = {NPC112_01_040 = "clerk", NPC202_01_018 = "songstress"}
local bs_compatibility_options = {{"lifetimeguard", "lifetimeguard_enabled"},
    {"sks", "sks_optimization_enabled"}, {"bonesystem", "bonesystem_optimization_enabled"}}
local shared_compatibility_options = {{"lifetimeguard", "lifetimeguard_enabled"}, {"sks", "sks_optimization_enabled"}}
local function compatibility_options(main)
    return main.skeleton and main.skeleton.provider == "bonesystem" and bs_compatibility_options or shared_compatibility_options
end
local expression_distances = {0, 5, 10, 15, 20, 30}

local function npc_name(reader, id, t)
    return t[common_aliases[id]] or reader:name(id) or id
end

function Menu.new(sdk, now)
    return setmetatable({display = Display.new(sdk), now = now or os.clock, hunters = {}, hunter_id = "",
        fixed_mode = "hunter_location", outfit_search = "", selections = {}, pages = {},
        compatibility_open = {}, compatibility_records = {}, compatibility_settings = {}}, Menu)
end

local function can_show_tooltip(imgui)
    return imgui.is_item_hovered and imgui.set_tooltip and imgui.is_item_hovered()
end

local function one_line(value)
    return tostring(value):match("^[^\n\r]+") or ""
end

function Menu:result(ok, reason, message, effect)
    if ok and reason == "unchanged" then return true, reason end
    if type(message) == "table" then effect, message = message, nil end
    if not ok then self.message = "failed"
    elseif reason == "reported" then self.message = "reported"
    elseif reason == "source_preparing" then self.message = "source_pending"
    elseif message == "mode_pending" then self.message = message
    elseif message ~= "mode_current" and (reason == "next_game_start" or effect and effect.restart) then
        self.message = "restart_saved"
    else self.message = "saved" end
    self.error = not ok and reason or nil
    self.message_until = self.now() + 3
    return ok, reason
end

function Menu:feedback(imgui, t, inline)
    if not self.message then return end
    if self.now() >= self.message_until then
        self.message, self.error, self.message_until = nil, nil, nil
        return
    end
    local message = t[self.message] or self.message
    if not inline and self.error then message = message .. " · " .. one_line(self.error) end
    Text.feedback(imgui, message, inline)
    if inline and self.error and can_show_tooltip(imgui) then imgui.set_tooltip(one_line(self.error)) end
end

function Menu:choices(main, language)
    local outfits = App.catalog_view(main)
    local rows = self.display:rows(outfits, language)
    if self.choice_source == rows then return end
    self.choice_source, self.outfits, self.by_id, self.outfit_rows = rows, {false}, {}, {}
    self.outfit_ids = {}
    self.outfit_names = {(labels[language] or labels[default_language]).automatic}
    for _, row in ipairs(rows) do
        self.by_id[row.body_id] = row
        if row.valid and not row.native_only then
            self.outfits[#self.outfits + 1] = row.body_id
            self.outfit_names[#self.outfit_names + 1] = Display.label(row)
            self.outfit_ids[#self.outfit_ids + 1] = row.body_id
            self.outfit_rows[#self.outfit_rows + 1] = {id = row.body_id,
                search = ((row.chest_name or "") .. " " .. (row.name or "") .. " " .. row.body_id):lower(),
                cells = {row.chest_name or row.body_id, row.name or row.body_id, row.body_id}}
        end
    end
    self:selection("FixedOutfits"):reconcile(self.outfit_ids)
end

function Menu:filter_outfits()
    if self.outfit_filter_source == self.outfit_rows and self.outfit_filter == self.outfit_search then return end
    self.outfit_filter_source, self.outfit_filter = self.outfit_rows, self.outfit_search
    self.filtered_outfits, self.visible_outfits = {}, {}
    local needle = self.outfit_search:lower()
    -- Same literal, case-insensitive chest/preset/ID match as PoolPanel; keep catalog order.
    for _, row in ipairs(self.outfit_rows) do
        if row.search:find(needle, 1, true) then
            self.filtered_outfits[#self.filtered_outfits + 1] = row
            self.visible_outfits[row.id] = true
        end
    end
end

function Menu:checkbox(imgui, main, t, section, key, label, description)
    local changed, value = imgui.checkbox(t[label or key] .. "##WMP_" .. section .. "_" .. key,
        App.settings_view(main)[section][key] == true)
    if changed then self:result(main:configure(section, {[key] = value})) end
    if description then
        imgui.same_line()
        Text.wrap(imgui, "(" .. t[description] .. ")")
    end
end

local function compact_combo(imgui, label, id, selected, choices, layout)
    local font = imgui.calc_text_size("Ag").y
    local widest = 0
    for _, choice in ipairs(choices) do
        widest = math.max(widest, imgui.calc_text_size(choice).x)
    end
    -- Leave room for the combo arrow and frame padding after the longest option.
    local width = math.ceil(widest + font + math.max(font, 20))
    local origin = imgui.get_cursor_pos()
    local available = imgui.get_window_size().x - origin.x - 16
    if layout then width = math.min(layout.width, available) end
    local label_width = layout and layout.label_width or imgui.calc_text_size(label).x
    if label_width + width + font <= available then
        imgui.text(label)
        imgui.same_line()
        if layout then
            imgui.set_cursor_pos(Vector2f.new(origin.x + label_width + math.ceil(font / 2), imgui.get_cursor_pos().y))
        end
    else
        Text.wrap(imgui, label)
    end
    imgui.set_next_item_width(width)
    return imgui.combo(id, selected, choices)
end

local function settings_layout(imgui, t)
    local label_width, widest = 0, 0
    for _, label in ipairs({t.outfit_source,t.wyverian_scope,t.small_foot_pose}) do
        label_width = math.max(label_width,imgui.calc_text_size(label).x)
    end
    for _, choice in ipairs({t.source_avm,t.source_saved,
        t.scope_off,t.scope_adult,t.scope_all,t.hoof_ankle,t.hoof_toe}) do
        widest = math.max(widest,imgui.calc_text_size(choice).x)
    end
    local font = imgui.calc_text_size("Ag").y
    return {label_width=label_width,width=math.ceil(widest+font+math.max(font,20))}
end

function Menu:language(imgui, main, t)
    imgui.text(t.language)
    imgui.same_line()
    imgui.set_next_item_width(imgui.calc_text_size("Ag").y * 7)
    local changed, language = imgui.combo("##WMPLanguage", App.settings_view(main).general.language == "en" and 2 or 1,
        {"中文", "English"})
    if changed then self:result(main:configure("general", {language = language == 2 and "en" or "zh"})) end
end

function Menu:set_skeleton_enabled(main, enabled)
    local settings = {}
    for key, field in pairs(App.settings_view(main).skeleton) do settings[key] = field end
    settings.enabled = enabled
    self:result(main:configure_skeleton(settings))
end

function Menu:basic(imgui, main, t)
    if not imgui.tree_node(t.basic .. "##WMPBasic") then return end
    self:checkbox(imgui, main, t, "general", "enabled", "master")
    for _, section in ipairs({"hunters", "npc"}) do
        imgui.separator()
        imgui.text(t[section])
        self:checkbox(imgui, main, t, section, "enabled")
        self:checkbox(imgui, main, t, section, "random_enabled", "random")
        if section == "hunters" then
            self:checkbox(imgui, main, t, section, "male_to_female", "female")
        else
            local changed, enabled = imgui.checkbox(t.bone .. "##WMPSkeletonEnabled", App.settings_view(main).skeleton.enabled ~= false)
            if changed then self:set_skeleton_enabled(main, enabled) end
            self:checkbox(imgui, main, t, section, "wyverian_enabled", "wyverian", "experimental")
            if imgui.begin_disabled then imgui.begin_disabled(not App.settings_view(main).npc.wyverian_enabled) end
            if App.settings_view(main).npc.wyverian_enabled or imgui.begin_disabled then
                self:checkbox(imgui, main, t, section, "small_wyverian_enabled", "small")
            end
            if imgui.end_disabled then imgui.end_disabled() end
        end
    end
    imgui.tree_pop()
end

function Menu:random(imgui, main, t, language)
    if not imgui.tree_node(t.random_settings .. "##WMPRandom") then return end
    App.resolve_catalog(main)
    self:choices(main, language)
    local config, runtime = App.settings_view(main).random, main.hunters.runtime
    imgui.text(t.mode .. ":")
    imgui.same_line()
    local changed, selected = imgui.checkbox(t.session .. "##WMPMode_session", config.random_mode == "session")
    if changed and selected then
        self:result(main:configure("random", {random_mode = "session"}))
        config = App.settings_view(main).random
    end
    imgui.same_line()
    changed, selected = imgui.checkbox(t.encounter .. "##WMPMode_load", config.random_mode == "load")
    if changed and selected then self:result(main:configure("random", {random_mode = "load"})) end
    PoolPanel.draw_shared(imgui, App.settings_view(main).random, {
        outfits = self.choice_source, catalog_ready = not runtime.catalog_dirty,
        female = #runtime.selection.pools.female,
        male = #runtime.selection.pools.male, detected = runtime.selection.detected,
        rule_counts = runtime.rule_counts, budgets = main.pool.source and main.pool.source.budgets,
        probabilities = runtime.selection.probabilities, effective_tiers = runtime.selection.effective_tiers,
    }, {
        configure = function(change) return self:result(main:configure("random", change)) end,
        configure_rules = function(ids, change)
            if type(main.configure_rules) ~= "function" then return self:result(false, "configure_rules_unavailable") end
            return self:result(main:configure_rules(ids, change))
        end,
        validate_probability = function(change) return runtime:validate_probability(change) end,
    }, language)
    imgui.tree_pop()
end

function Menu:performance(imgui, main, t, language)
    if not imgui.tree_node(t.performance .. "##WMPPerformance") then self.compatibility_open = {}; return end
    local compatibility = App.settings_view(main).compatibility or {}
    Text.wrap(imgui, t.performance_group)
    self:expression_settings(imgui, main, t)
    imgui.separator()
    Text.wrap(imgui, t.compatibility_group)
    for _, spec in ipairs(compatibility_options(main)) do
        local name, key = spec[1], spec[2]
        local open = imgui.tree_node(t[name] .. "##WMPCompatibility_" .. name)
        if open then
            local refresh = imgui.button(t.refresh_status .. "##WMPCompatibilityRefresh_" .. name)
            local settings = tostring(App.settings_view(main).general.enabled) .. ":"
                .. tostring((App.settings_view(main).compatibility or {})[key] ~= false)
            if refresh or changed or not self.compatibility_open[name] or self.compatibility_settings[name] ~= settings then
                local record = {status = "unavailable"}
                if main.compatibility and type(main.compatibility.snapshot) == "function" then
                    local ok, result = pcall(main.compatibility.snapshot, main.compatibility, true, name)
                    if ok and type(result) == "table" and type(result[name]) == "table" then record = result[name]
                    elseif not ok then record.message = tostring(result) end
                end
                self.compatibility_records[name], self.compatibility_settings[name] = record, settings
            end
            local record = self.compatibility_records[name]
            if StatusView.can_toggle(record) then
                local changed, value = imgui.checkbox(t.enabled .. "##WMPCompatibility_" .. key, compatibility[key] ~= false)
                if changed then self:result(main:configure("compatibility", {[key] = value})) end
            else imgui.text(t.read_only) end
            StatusView.draw(imgui, name, record, language)
            imgui.tree_pop()
        end
        self.compatibility_open[name] = open
    end
    imgui.tree_pop()
end

function Menu:selection(key)
    if not self.selections[key] then self.selections[key] = BatchSelection.new() end
    return self.selections[key]
end

function Menu:select_table(imgui, t, key, rows, headers, single, fixed_rows)
    return SelectionTable.draw(imgui, t, key, rows, headers, self:selection(key), self.pages,
        {single = single, fixed_rows = fixed_rows})
end

function Menu:assign_many(main, kind, ids, outfit, names)
    if #ids == 0 then return self:result(false, "no_characters_selected") end
    if kind == "npc" then return self:result(main.service:assign_many(ids, outfit)) end
    if type(main.assign_hunters) ~= "function" then return self:result(false, "assign_hunters_unavailable") end
    return self:result(main:assign_hunters(ids, outfit, names))
end

function Menu:batch_picker(imgui, main, t, kind, source)
    local rows, names, seen = {}, {}, {}
    for _, row in ipairs(source) do
        local id = row.npc_id or row.hunter_id
        local key = kind == "npc" and Identity.rule_id(id) or id
        if type(key) == "string" and key ~= "" and not seen[key] then
            local name = row.name or (kind == "npc" and npc_name(main.reader, id, t)) or id
            rows[#rows + 1] = {id = key, cells = {name, key,
                type(row.distance) == "number" and string.format("%.1f m", row.distance) or t.unknown}}
            names[key], seen[key] = name, true
        end
    end
    local roles = self:select_table(imgui, t, "FixedObjects", rows, {t.name, t.id, t.distance}, false, 10)
    imgui.text(t.outfits)
    imgui.same_line()
    local search_width = math.max(imgui.calc_text_size("Ag").y * 2,
        imgui.get_window_size().x - imgui.get_cursor_pos().x - 32)
    local changed, value = Text.search_input(imgui,"WMPFixedOutfitSearch",self.outfit_search,t.outfit_search,search_width)
    if changed then self.outfit_search, self.pages.FixedOutfits = value:sub(1, 256), 1 end
    self:filter_outfits()
    local outfits = self:selection("FixedOutfits")
    local retained = outfits:ids()[1]
    self:select_table(imgui, t, "FixedOutfits", self.filtered_outfits, {t.armor, t.preset, t.outfit}, true, 10)
    local chosen = outfits:ids()[1]
    -- SelectionTable reconciles its visible rows. Retain a still-valid hidden choice,
    -- unless the user picked a new visible one; only the full catalog can invalidate it.
    outfits:reconcile(self.outfit_ids)
    if retained and not self.visible_outfits[retained] and not chosen then
        outfits.selected[retained], outfits.anchor = true, retained
    end
    local ids, outfit_ids = roles:ids(), outfits:ids()
    local hidden = #outfit_ids == 1 and not self.visible_outfits[outfit_ids[1]]
    local can_apply = #ids > 0 and #outfit_ids == 1 and not hidden
    imgui.begin_disabled(not can_apply)
    if imgui.button(t.apply_many .. "##WMPApplyFixed") and can_apply then
        self:assign_many(main, kind, ids, outfit_ids[1], names)
    end
    imgui.end_disabled()
    if kind == "npc" then
        imgui.same_line()
        imgui.begin_disabled(#ids == 0)
        if imgui.button(t.disable_npc .. "##WMPDisableNPC") and #ids > 0 then
            self:result(main.service:set_disabled(ids, true))
        end
        imgui.end_disabled()
    end
    if hidden or #self.filtered_outfits == 0 then
        imgui.same_line()
        Text.wrap(imgui, hidden and (t.outfit_hidden .. ": " .. outfit_ids[1]) or t.empty)
    end
end

function Menu:assignment_table(imgui, main, t, kind, reader)
    imgui.text(t[kind] .. " - " .. t.assignments)
    local assignments = App.settings_view(main)[kind].assignments
    if kind == "npc" then assignments = Identity.assignments(assignments) end
    local ids = {}; for id in pairs(assignments) do ids[#ids + 1] = id end
    table.sort(ids)
    local rows = {}
    for _, id in ipairs(ids) do
        local outfit = assignments[id]
        local row = self.by_id[outfit] or {}
        local name = kind == "npc" and npc_name(reader, id, t) or App.settings_view(main).hunters.names[id] or id
        rows[#rows + 1] = {id = id, cells = {name, id, row.chest_name or outfit, row.name or outfit, outfit}}
    end
    return self:select_table(imgui, t, "Assignments" .. kind, rows, {t.name, t.id, t.armor, t.preset, t.outfit},
        false, math.max(1, math.min(#rows, 10)))
end

function Menu:disabled_npc_table(imgui, main, t)
    local rows = {}
    for id in pairs(App.settings_view(main).npc.disabled_ids or {}) do
        rows[#rows + 1] = {id = id, cells = {npc_name(main.reader, id, t), id}}
    end
    if #rows == 0 then return end
    table.sort(rows, function(a, b) return a.id < b.id end)
    imgui.text(t.disabled_npc)
    local selection = self:select_table(imgui, t, "DisabledNPC", rows, {t.name, t.id}, false, math.min(#rows, 10))
    local ids = selection:ids()
    imgui.begin_disabled(#ids == 0)
    if imgui.button(t.enable_npc .. "##WMPEnableNPC") and #ids > 0 then
        local ok, reason = main.service:set_disabled(ids, false)
        self:result(ok, reason)
        if ok then selection:reconcile({}) end
    end
    imgui.end_disabled()
end

function Menu:fixed_input(imgui, main, t)
    local font = imgui.calc_text_size("Ag").y
    local pad = math.max(2, math.ceil(font * 0.15))
    -- REF exposes no frame-height getter. Own the padding and reserve one frame.
    imgui.push_style_var(2, Vector2f.new(0, 0))
    imgui.push_style_var(11, Vector2f.new(pad * 2, pad))
    imgui.push_style_var(14, Vector2f.new(pad * 2, 0))
    if imgui.begin_child_window("WMPFixedInput", Vector2f.new(0, font + pad * 2), false, 8 | 16) then
        if self.fixed_mode == "hunter_location" then
            if imgui.button(t.search_hunters .. "##WMPSearchhunters") then
                local ok, rows = pcall(function()
                    local origin = main.reader:origin()
                    if not origin then error("search_origin_unavailable", 0) end
                    return main.hunters.runtime.api:nearby_hunters(origin)
                end)
                self.hunters = ok and rows or {}
                if not ok then self:result(false, tostring(rows)) end
            end
        elseif self.fixed_mode == "hunter_lookup" then
            local button_width = imgui.calc_text_size(t.query).x + pad * 4
            local search_width = math.max(font * 2, imgui.get_window_size().x - button_width - pad * 2)
            local changed, value = Text.search_input(imgui,"WMPHunterInput",self.hunter_id,t.search_hunter_id,search_width)
            if changed then
                self.hunter_id = value:sub(1, 128):gsub("%s", ""):upper()
                self.lookup_id = nil
            end
            imgui.same_line()
            imgui.begin_disabled(self.hunter_id == "")
            if imgui.button(t.query .. "##WMPHunterQuery") and self.hunter_id ~= "" then
                self.lookup_id = nil
                if type(main.search_hunter) == "function" then
                    local ok, reason = main:search_hunter(self.hunter_id)
                    if ok then
                        self.lookup_id = self.hunter_id
                        self.message, self.error, self.message_until = nil, nil, nil
                    else self:result(ok, reason) end
                else self:result(false, "search_hunter_unavailable") end
            end
            imgui.end_disabled()
        elseif self.fixed_mode == "npc_location" then
            if imgui.button(t.search_npc .. "##WMPSearchnpc") then
                local ok, reason = main.service:search()
                if not ok then self:result(ok, reason) end
            end
        end
    end
    imgui.end_child_window()
    imgui.pop_style_var(3)
end

function Menu:fixed(imgui, main, t, language)
    if not imgui.tree_node(t.fixed .. "##WMPFixed") then return end
    App.resolve_catalog(main)
    self:choices(main, language)
    for index, mode in ipairs({"hunter_location", "hunter_lookup", "common_npc", "npc_location"}) do
        if index > 1 then imgui.same_line() end
        imgui.begin_disabled(self.fixed_mode == mode)
        if imgui.button(t[mode] .. "##WMPFixedMode_" .. mode) then
            self.fixed_mode = mode
            self:selection("FixedObjects"):reconcile({})
            self.pages.FixedObjects = 1
        end
        imgui.end_disabled()
    end
    self:fixed_input(imgui, main, t)
    local kind, source = "hunters", self.hunters
    if self.fixed_mode == "hunter_lookup" then
        source = self.lookup_id == self.hunter_id and main.hunter_lookup and main.hunter_lookup.rows or {}
    elseif self.fixed_mode == "common_npc" then
        kind, source = "npc", {}
        for _, id in ipairs(common_ids) do source[#source + 1] = {npc_id = id, name = npc_name(main.reader, id, t)} end
    elseif self.fixed_mode == "npc_location" then kind, source = "npc", main.service.rows end
    self:batch_picker(imgui, main, t, kind, source)
    imgui.separator()
    self:disabled_npc_table(imgui, main, t)
    local npc = self:assignment_table(imgui, main, t, "npc", main.reader)
    local hunters = self:assignment_table(imgui, main, t, "hunters", main.reader)
    local npc_ids, hunter_ids = npc:ids(), hunters:ids()
    imgui.begin_disabled(#npc_ids + #hunter_ids == 0)
    if imgui.button(t.remove_many .. "##WMPRemoveFixed") and #npc_ids + #hunter_ids > 0 then
        local failures = {}
        for _, batch in ipairs({{kind = "npc", ids = npc_ids, selection = npc},
            {kind = "hunters", ids = hunter_ids, selection = hunters}}) do
            if #batch.ids > 0 then
                local ok, reason = self:assign_many(main, batch.kind, batch.ids, nil)
                if ok then batch.selection:reconcile({})
                else failures[#failures + 1] = batch.kind .. ": " .. tostring(reason) end
            end
        end
        if #failures > 0 then self:result(false, table.concat(failures, "; "))
        else self:result(true, nil, "removed") end
    end
    imgui.end_disabled()
    imgui.tree_pop()
end

function Menu:npc_pose_settings(imgui, main, t, layout)
    local settings = App.settings_view(main).npc
    local changed, choice = compact_combo(imgui, t.small_foot_pose, "##WMPFootPose",
        settings.small_foot_pose == "toe" and 2 or 1, {t.hoof_ankle, t.hoof_toe}, layout)
    if changed then self:result(main:configure("npc", {small_foot_pose = choice == 2 and "toe" or "ankle"})) end
    Text.wrap(imgui, t.small_foot_pose_hint, nil, true)
end

local function header_field(imgui, label, color)
    -- Independent items give every divider the same visible padding.
    imgui.same_line()
    imgui.text(" | ")
    imgui.same_line()
    Text.colored(imgui, label, color)
end

local function status_color(status, t)
    return status == t.ready and 0xffffffff or Text.feedback_color
end

local function backend_status(main, t)
    local skeleton = main.skeleton
    local issue = skeleton and skeleton.dependency_issue and skeleton:dependency_issue()
    if not issue then return end
    if t[issue] then return t[issue] end
    if skeleton.provider == "bonesystem" then return t.bonesystem_error .. " (" .. issue .. ")" end
    return t.ubs_provider_check_failed
end

local empty_rows = {}
local deferred_states = {scene_changed=true, not_worn=true}

local function has_failed(rows, revision)
    for _, row in pairs(rows or empty_rows) do
        if (not revision or row.revision == revision) and row.status == "failed" then return true end
    end
    return false
end

local function npc_activity(menu, reload)
    if not reload then return false, false end
    local busy = next(reload.jobs or empty_rows) ~= nil or next(reload.variant_jobs or empty_rows) ~= nil
    if busy then
        menu.npc_was_busy = true
        return true, false
    end
    -- Only retain a failure headline when a batch completes or changes.
    if menu.npc_was_busy or menu.npc_status_source ~= reload or menu.npc_revision ~= reload.revision
        or menu.npc_variant_revision ~= reload.variant_revision then
        menu.npc_status_source, menu.npc_was_busy = reload, false
        menu.npc_revision, menu.npc_variant_revision = reload.revision, reload.variant_revision
        menu.npc_failed = has_failed(reload.rows, reload.revision) or has_failed(reload.variant_rows)
    end
    return false, menu.npc_failed
end

local function add_live_counts(counts, rows, revision, jobs)
    local failure_id, failure_reason
    for id, row in pairs(rows or empty_rows) do
        local pending = jobs and jobs[id]
        if not revision or row.revision == revision or pending and pending.revision == row.revision then
            local status = deferred_states[row.status] and "deferred" or row.status
            if status then counts[status] = (counts[status] or 0) + 1 end
            if not failure_id and status == "failed" and row.reason then
                failure_id, failure_reason = id, row.reason
            end
        end
    end
    return failure_id, failure_reason
end

local function live_summary(lines, t, label, report, jobs)
    local counts = report and report.counts or {}
    local failure_id, failure_reason
    if report then
        if not report.counts then
            failure_id, failure_reason = add_live_counts(counts, report.instances, report.revision, jobs)
            local variant_id, variant_reason = add_live_counts(counts, report.variants)
            if not failure_id then failure_id, failure_reason = variant_id, variant_reason end
        elseif report.failure then
            failure_id, failure_reason = report.failure.id, report.failure.reason
        end
    end
    lines[#lines+1] = t.live_counts:format(label, counts.queued or 0, counts.accepted or 0, counts.finishing or 0,
        counts.applied or 0, counts.failed or 0, counts.deferred or 0, counts.not_loaded or 0)
    if failure_reason then
        lines[#lines+1] = t.live_failure_detail:format(label, one_line(failure_id or ""), one_line(failure_reason))
    end
end

local function source_failed(source)
    return source and (source.status == "failed" or source.reason == "saved_outfit_cache_write_failed")
end

local function header_tooltip(imgui, t, main, assembly, issue, reload, runtime)
    if not can_show_tooltip(imgui) then return end
    local lines = {}
    live_summary(lines, t, t.npc, reload and reload:report(), reload and reload.jobs)
    live_summary(lines, t, t.hunters, runtime and runtime.live_report and runtime:live_report())
    local source = main.outfit_sources
    if source_failed(source) or source and source.status == "preparing" then
        local key = source_failed(source) and "source_failed" or "source_pending"
        lines[#lines+1] = t[source.reason] or t[key]
        if source.reason and not t[source.reason] then lines[#lines+1] = one_line(source.reason) end
    end
    if issue then lines[#lines+1] = issue end
    if main.last_error and main.last_error.message then lines[#lines+1] = one_line(main.last_error.message) end
    if assembly and (assembly.stage == "failed" or assembly.stage == "unavailable") and assembly.reason then
        lines[#lines+1] = one_line(assembly.reason)
    end
    imgui.set_tooltip(table.concat(lines, "\n"))
end

function Menu:header(imgui, main, t)
    local source = main.outfit_sources
    local preparing = source and source.status == "preparing"
    local source_error = source_failed(source)
    if self.message == "source_pending" and source then
        if source_error and not preparing then self.message = nil
        elseif source.status == "ready" then self:result(true, "immediate") end
    end
    self:checkbox(imgui, main, t, "general", "enabled", "master")
    if self.header_version ~= main.VERSION or self.header_version_pattern ~= t.version then
        self.header_version, self.header_version_pattern = main.VERSION, t.version
        self.header_version_label = t.version:format(main.VERSION or "")
    end
    header_field(imgui, self.header_version_label)
    header_field(imgui, t.author)

    local static = self.active_npc_mode == "static" or self.active_npc_mode == nil and self.npc_mode == "static"
    local assembly = static and main.assembly or nil
    self.assembly_status = assembly
    local issue = backend_status(main, t)
    local reload = main.live_reload
    local npc_busy, npc_failed = npc_activity(self, reload)
    local runtime = main.hunters and main.hunters.runtime
    local hunter_busy, hunter_failed
    if runtime and runtime.live_status then hunter_busy, hunter_failed = runtime:live_status() end

    local status = t.ready
    if not App.settings_view(main).general.enabled then status = t.paused
    elseif main.last_error then status = t.failed
    elseif issue then status = issue
    elseif source_error then status = t.source_failed_short
    elseif npc_busy or hunter_busy then status = t.live_updating
    elseif preparing then status = t.source_preparing_short
    elseif npc_failed or hunter_failed then status = t.live_failed
    elseif assembly and (assembly.stage == "failed" or assembly.stage == "unavailable") then status = t.static_inactive end
    header_field(imgui, status, status_color(status, t))
    header_tooltip(imgui, t, main, assembly, issue, reload, runtime)
    if self.message ~= "source_pending" or not preparing then self:feedback(imgui, t, true) end
end

function Menu:report_button(imgui, main, t)
    if imgui.button(t.report .. "##WMPReport") then
        local ok, reason = main:report()
        self:result(ok, ok and "reported" or reason)
    end
end

-- 使用 REF 已有的窗口绘图接口。百分比文本占一行，进度条画在同一行右侧。
local function uninstall_bar(imgui, percent, failed)
    local label = math.floor(percent) .. "%"
    local list = imgui.get_window_draw_list and imgui.get_window_draw_list()
    if list and list.add_line and imgui.get_cursor_screen_pos then
        local origin, size = imgui.get_cursor_screen_pos(), imgui.calc_text_size("100%")
        local x, y = origin.x + size.x + 10, origin.y + size.y / 2
        local width = math.min(size.y * 20, imgui.get_window_size().x - imgui.get_cursor_pos().x - size.x - 42)
        if width > 0 then
            local height = math.max(3, size.y * 0.55)
            list:add_line({x,y}, {x+width,y}, 0xff484441, height)
            if percent > 0 then
                list:add_line({x,y}, {x+width*percent/100,y}, failed and Text.feedback_color or 0xff79c375, height)
            end
        end
    else
        local filled = math.floor(percent / 5)
        label = label .. " [" .. ("#"):rep(filled) .. ("-"):rep(20 - filled) .. "]"
    end
    imgui.text(label)
end

local function uninstall_status(imgui, main, t)
    if main.uninstall_incomplete then
        Text.wrap(imgui, t.uninstall_incomplete, Text.feedback_color)
        if main.last_error then Text.wrap(imgui, one_line(main.last_error.message)) end
        if imgui.button(t.uninstall_retry_stop .. "##WMPRetryShutdown") then main:stop_for_uninstall() end
        return
    end
    local progress, reason, report = main:uninstall_progress()
    if not progress then
        Text.wrap(imgui, t.uninstall_unavailable, Text.feedback_color)
        Text.wrap(imgui, one_line(reason))
        return
    end
    local failed = reason ~= nil or progress.state == "failed"
    -- 仅新的 Lua 状态可以接续上一轮未完成的停用，等待用户确认后再启动清理。
    local resume = main.uninstall_reloaded and progress.state == "stopping"
    local label = failed and t.uninstall_error or resume and t.uninstall_reloaded or t["uninstall_" .. progress.state]
    Text.wrap(imgui, label, failed and Text.feedback_color or nil)
    uninstall_bar(imgui, progress.percent, failed)
    Text.wrap(imgui, t.uninstall_counts:format(progress.files, progress.folders, progress.failed))
    if failed then
        if reason then Text.wrap(imgui, one_line(reason)) end
        if report then
            Text.wrap(imgui, t.uninstall_report)
            Text.wrap(imgui, report)
        end
        if imgui.button(t.uninstall_retry .. "##WMPRetryUninstall") then main:begin_uninstall() end
    elseif resume then
        if imgui.button(t.uninstall_continue .. "##WMPContinueUninstall") then
            main.uninstall_reloaded = nil
            main:begin_uninstall()
        end
    elseif progress.state == "done" then
        Text.wrap(imgui, t.uninstall_next)
    end
end

local function cancel_uninstall(menu)
    menu.confirm_uninstall, menu.uninstall_failure = nil, nil
end

function Menu:uninstall(imgui, main, t)
    imgui.separator()
    if not self.confirm_uninstall then
        if imgui.button(t.uninstall .. "##WMPUninstall") then self.confirm_uninstall = true end
        return
    end
    Text.wrap(imgui, t.uninstall_warning, Text.feedback_color)
    if imgui.button(t.uninstall_cancel .. "##WMPCancelUninstall") then
        cancel_uninstall(self)
        return
    end
    if imgui.button(t.uninstall_confirm .. "##WMPConfirmUninstall") then
        local ok, reason = main:request_uninstall()
        if ok then
            cancel_uninstall(self)
            uninstall_status(imgui, main, t)
            return
        end
        self.uninstall_failure = reason or "unavailable"
    end
    Text.wrap(imgui, t.uninstall_next)
    if self.uninstall_failure then
        Text.wrap(imgui, t.uninstall_failed, Text.feedback_color)
        Text.wrap(imgui, one_line(self.uninstall_failure))
    end
end

local function errors(imgui, main)
    local first = main.startup_failure or main.last_error
    if first then Text.wrap(imgui, first.stage .. ": " .. first.message) end
    local receipt = main.receipt_failure
    if receipt and receipt ~= first then
        Text.wrap(imgui, receipt.stage .. ": " .. receipt.message)
    end
end

function Menu:diagnostics(imgui, main, t, language)
    if not imgui.tree_node(t.diagnostics .. "##WMPDiagnostics") then
        self.diagnostics_open = false
        cancel_uninstall(self)
        return
    end
    local assembly = self.assembly_status
    if assembly then
        local detail = t.static_detail .. " · " .. tostring(assembly.stage)
        if assembly.failure_stage then detail = detail .. " · " .. assembly.failure_stage end
        if assembly.reason then
            local hint = assembly.saved_outfits_deferred and t[assembly.reason]
            detail = detail .. " · " .. (hint or tostring(assembly.reason):match("^[^\n\r]*"))
        end
        Text.wrap(imgui, detail)
        if assembly.stage == "published" then
            Text.wrap(imgui, t.static_counts:format(assembly.count or 0, assembly.verified_instances or 0))
        end
        if (assembly.rebound_instances or 0) > 0 then
            Text.wrap(imgui, t.static_rebound_counts:format(assembly.rebound_instances))
        end
    end
    local value = App.settings_view(main)
    local mode_changed, runtime_only = imgui.checkbox(t.force_runtime .. "##WMPForceRuntimeAssembly",
        value.npc.replacement_mode == "dynamic")
    if mode_changed then
        local requested = runtime_only and "dynamic" or "static"
        local ok, why = main:configure("npc", {replacement_mode = requested})
        if ok then self.npc_mode = requested end
        self:result(ok, why, requested == self.active_npc_mode and "mode_current" or "mode_pending")
    end
    local ready = main.skeleton and main.skeleton.ready == true
    local syncing = value.skeleton.enabled ~= false
    local pending = main.skeleton_configuration and main.skeleton_configuration.pending
    imgui.text(t.sync .. ": " .. (backend_status(main, t) or not ready and t.sync_waiting or pending and t.sync_pending
        or not value.general.enabled and t.paused or syncing and t.sync_auto or t.sync_manual_off))
    local changed, disabled = imgui.checkbox(t.sync_disable .. "##WMPSkeletonOverride", not syncing)
    if changed then self:set_skeleton_enabled(main, not disabled) end

    self:report_button(imgui, main, t)
    imgui.separator()
    imgui.text(t.optimization_patches)
    local refresh = imgui.button(t.refresh_status .. "##WMPDiagnosticsRefresh")
    local compatibility = value.compatibility
    if refresh or not self.diagnostics_open or self.diagnostics_options ~= compatibility
        or self.diagnostics_enabled ~= value.general.enabled then
        local ok, records = pcall(function() return main.compatibility:snapshot(true) end)
        self.diagnostics_records = ok and type(records) == "table" and records or {}
        self.diagnostics_details = {}
        self.diagnostics_options, self.diagnostics_enabled = compatibility, value.general.enabled
    end
    self.diagnostics_open = true
    if imgui.begin_table("WMPExtensionStatus",3,1|64|512) then
        imgui.table_setup_column(t.component,16|32)
        imgui.table_setup_column(t.status,16|32)
        imgui.table_setup_column(t.requested,16|32)
        imgui.table_headers_row()
        for _, spec in ipairs(compatibility_options(main)) do
            local name, key = spec[1], spec[2]
            imgui.table_next_row(0,0)
            imgui.table_set_column_index(0)
            imgui.text(t[name])
            imgui.table_set_column_index(1)
            local record = self.diagnostics_records[name]
            local status = StatusView.summary(record, language)
            Text.wrap(imgui,status)
            if imgui.is_item_hovered() then
                -- Format the cached receipt lazily and reuse it until a status refresh or language change.
                if self.diagnostics_detail_language ~= language then
                    self.diagnostics_details, self.diagnostics_detail_language = {}, language
                end
                local detail = self.diagnostics_details[name]
                if not detail then
                    detail = StatusView.details(name, record, language)
                    self.diagnostics_details[name] = detail
                end
                StatusView.tooltip(imgui,detail)
            end
            imgui.table_set_column_index(2)
            if StatusView.can_toggle(record) then
                local selected, enabled = imgui.checkbox("##WMPCompatibility_" .. key,
                    App.settings_view(main).compatibility[key] ~= false)
                if selected then self:result(main:configure("compatibility",{[key]=enabled})) end
            else imgui.text(t.read_only) end
        end
        imgui.end_table()
    end
    errors(imgui, main)
    self:uninstall(imgui, main, t)
    imgui.tree_pop()
end

function Menu:expression_settings(imgui, main, t)
    local performance = App.settings_view(main).performance or {}
    local distance = performance.npc_expression_distance or 20
    local choices, selected = {}, 0
    for index, meters in ipairs(expression_distances) do
        choices[index] = meters == 0 and t.distance_unlimited or meters .. " m"
        if distance == meters then selected = index end
    end
    if selected == 0 then
        -- REF skips non-string entries. This keeps a legacy distance selected without adding a seventh choice.
        choices[0] = false
    end
    local changed, choice = compact_combo(imgui, t.expression_distance, "##WMPExpressionDistance", selected, choices)
    local note = performance.npc_expression_priority ~= false and t.expression_distance_hint or ""
    if changed and expression_distances[choice] then
        self:result(main:configure("performance", {npc_expression_distance = expression_distances[choice]}))
    elseif selected == 0 then
        note = string.format(t.custom_distance, distance) .. (note ~= "" and "  " .. note or "")
    end
    if note ~= "" then Text.wrap(imgui, note, nil, true) end

    changed, choice = imgui.checkbox(t.npc_sks .. "##WMPNpcSks", performance.disable_npc_sks ~= true)
    if changed then self:result(main:configure("performance", {disable_npc_sks = not choice})) end
    Text.wrap(imgui, t.npc_sks_hint, nil, true)
    changed, choice = imgui.checkbox(t.npc_expression_priority .. "##WMPNpcExpressionPriority",
        performance.npc_expression_priority ~= false)
    if changed then self:result(main:configure("performance", {npc_expression_priority = choice})) end
    if performance.npc_expression_priority ~= false then Text.wrap(imgui, t.npc_expression_priority_hint, nil, true) end
    changed, choice = imgui.checkbox(t.npc_expression_view .. "##WMPNpcExpressionView",
        performance.npc_expression_view_optimization == true)
    if changed then self:result(main:configure("performance", {npc_expression_view_optimization = choice})) end
    changed, choice = imgui.checkbox(t.npc_quest_expression .. "##WMPNpcQuestExpression",
        performance.npc_quest_expression_optimization == true)
    if changed then self:result(main:configure("performance", {npc_quest_expression_optimization = choice})) end
end

local function reset_category(menu, imgui, main, t, category)
    if imgui.button(t.restore_category .. "##WMPReset_" .. category) then
        menu:result(main.replacement:reset_category(category))
    end
end

function Menu:settings(imgui, main, t, language)
    if not imgui.tree_node(t.settings .. "##WMPSettings") then
        cancel_uninstall(self)
        self.diagnostics_open = false
        return
    end
    local layout = settings_layout(imgui,t)
    local chosen = main.outfit_sources and main.outfit_sources:requested() or App.settings_view(main).outfit_source
    if main.store.outfit_source then
        local changed, choice = compact_combo(imgui, t.outfit_source, "##WMPOutfitSource",
            chosen == "saved" and 2 or 1, {t.source_avm, t.source_saved}, layout)
        if changed then self:result(main:set_outfit_source(choice == 2 and "saved" or "avm")) end
        local _, _, index = App.catalog_view(main)
        local source = main.outfit_sources
        Text.wrap(imgui, t.source_hint, nil, true)
        local feedback
        if source_failed(source) then feedback = t[source.reason] or t.source_failed
        elseif source and source.status == "preparing" then feedback = t.source_pending
        elseif chosen == "saved" and index and index.pending
            and not (main.assembly and main.assembly.saved_outfits_deferred) then
            feedback = t.source_waiting
        end
        if feedback then Text.wrap(imgui, feedback, Text.feedback_color, true, nil, true) end
    end
    if self.replacement then
        self.replacement:draw_behavior(imgui,main,language,function(...) return self:result(...) end,
            function(label,id,selected,choices) return compact_combo(imgui,label,id,selected,choices,layout) end)
    end
    local npc = App.settings_view(main).npc
    local mode = not npc.wyverian_enabled and 1 or npc.small_wyverian_enabled and 3 or 2
    local changed, choice = compact_combo(imgui, t.wyverian_scope, "##WMPWyverianScope", mode,
        {t.scope_off, t.scope_adult, t.scope_all}, layout)
    if changed then
        local settings = {wyverian_enabled=choice ~= 1}
        if choice ~= 1 then settings.small_wyverian_enabled = choice == 3 end
        self:result(main:configure("npc", settings))
    end
    npc = App.settings_view(main).npc
    if npc.wyverian_enabled and npc.small_wyverian_enabled then self:npc_pose_settings(imgui,main,t,layout) end

    reset_category(self,imgui,main,t,"behavior")
    self:diagnostics(imgui, main, t, language)
    imgui.tree_pop()
end

function Menu:draw(imgui, main)
    local settings = App.settings_view(main)
    self.active_npc_mode = main.active_npc_mode
    self.npc_mode = settings and settings.npc and settings.npc.replacement_mode
    local language = settings and settings.general.language or self.uninstall_language or default_language
    local t = labels[language] or labels[default_language]
    if not imgui.tree_node(t.title .. "##WildsMakeoverProject") then
        if self.replacement and self.replacement.basic then self.replacement.basic.refresh = true end
        self.compatibility_open, self.diagnostics_open = {}, false
        cancel_uninstall(self)
        if self.face_panel then self.face_panel:close() end
        return
    end
    if main.uninstall_pending then
        uninstall_status(imgui, main, t)
        imgui.tree_pop()
        return
    end
    if main.ready and main.replacement then
        self:header(imgui, main, t)
        self.replacement = self.replacement or ReplacementMenu.new(self.display)
        local function result(...) return self:result(...) end
        local function face_panel()
            if not settings.face_matching then return end
            self.face_panel = self.face_panel or FaceSourcePanel.new()
            return self.face_panel
        end
        local rules_open = self.replacement:draw(imgui,main,language,result,face_panel)
        if not rules_open and self.face_panel then self.face_panel:close() end
        self:settings(imgui, main, t, language)
        if main.uninstall_pending then imgui.tree_pop(); return end
        if imgui.tree_node(t.expressions .. "##WMPExpressions") then
            self:expression_settings(imgui, main, t)
            reset_category(self,imgui,main,t,"expressions")
            imgui.tree_pop()
        end
    elseif main.ready then
        self:basic(imgui, main, t)
        self:random(imgui, main, t, language)
        self:fixed(imgui, main, t, language)
        self:performance(imgui, main, t, language)
        if imgui.tree_node(t.other .. "##WMPOther") then
            local status = not App.settings_view(main).general.enabled and t.paused or main.last_error and t.failed or t.ready
            Text.colored(imgui, status, status_color(status, t))
            self:npc_pose_settings(imgui, main, t)
            if imgui.button(t.refresh .. "##WMPRefresh") then
                local ok = App.refresh_catalog_index(main)
                if ok then self.display:reset(); App.resolve_catalog(main) end
                self:result(ok, ok and "next_load" or "catalog_read_failed")
            end
            self:report_button(imgui, main, t)
            imgui.tree_pop()
        end
    else
        self.compatibility_open = {}
        Text.colored(imgui, main.status == "initialization_failed" and t.failed or t.starting, Text.feedback_color)
    end
    if not (main.ready and main.replacement) then self:feedback(imgui, t, false) end
    if not main.ready or not main.replacement then errors(imgui, main) end
    if main.ready and settings then self:language(imgui, main, t) end
    imgui.tree_pop()
end

return Menu
