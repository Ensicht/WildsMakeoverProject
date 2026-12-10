local Settings = type((...)) == "table" and ... or require("WildsMakeoverProject.Config.SkeletonSettings")
local SkeletonHost = {
    SETTINGS_PATH = Settings.PATH,
    CONFIG_PATH = "WildsMakeoverProject/Skeleton/Config.json",
    LEGACY_PATH = Settings.LEGACY_PATH,
    REPORT_PATH = "WildsMakeoverProject/Skeleton/fornpc_report.json",
    SCHEMA = Settings.SCHEMA,
    normalize = Settings.normalize,
    migrate_legacy = Settings.migrate_legacy,
    small_wyverian_enabled = Settings.small_wyverian_enabled,
    small_foot_pose = Settings.small_foot_pose,
}
local copy, document, report_object = Settings.copy, Settings.document, Settings.report_object

local reload_identity = { "npc_id", "root", "input", "outfit", "revision", "variant_only" }
local reload_status = { queued=true, bone_pending=true, restore_pending=true, variant_pending=true,
    ready=true, native_restored=true, native_unmodified=true, failed=true, superseded=true }

function SkeletonHost.npc_reload_request(value)
    if type(value) ~= "table" or type(value.npc_id) ~= "string"
        or not value.npc_id:match("^NPC%d%d%d_%d%d_%d%d%d$")
        or type(value.root) ~= "string" or value.root == ""
        or type(value.input) ~= "string" or value.input == ""
        or type(value.revision) ~= "number" or value.revision < 0 or value.revision % 1 ~= 0
        or value.variant_only ~= nil and (value.variant_only ~= true or not value.outfit)
        or value.outfit ~= nil and (type(value.outfit) ~= "string" or value.outfit == "") then
        return nil, "npc_reload_request_invalid"
    end
    local request = {}
    for _, key in ipairs(reload_identity) do request[key] = value[key] end
    return request
end

local function reload_receipt(request, value)
    if type(value) ~= "table" then return nil, "npc_reload_receipt_missing" end
    for _, key in ipairs(reload_identity) do
        if value[key] ~= request[key] then return nil, "npc_reload_receipt_mismatch" end
    end
    if not reload_status[value.status] or value.reason ~= nil and type(value.reason) ~= "string"
        or value.path ~= nil and type(value.path) ~= "string" then return nil, "npc_reload_receipt_invalid" end
    local receipt = {}
    for _, key in ipairs(reload_identity) do receipt[key] = value[key] end
    receipt.status, receipt.reason, receipt.path = value.status, value.reason, value.path
    return receipt
end

local function startup_foot_pose(private, value)
    local load_native = private.package and private.package.loadlib
    if type(load_native) == "function" then
        local ok, result = pcall(function()
            local select_pose = load_native("reframework/plugins/WMPAdultSupport.dll", "wmp_small_foot_pose_for_process")
            if select_pose then return select_pose(0x42534638, value == "toe" and 2 or 1, 0, 0, 0, 0, 0) end
        end)
        if ok and (result == 1 or result == 2) then return result == 2 and "toe" or "ankle" end
    end
    return "ankle", "process_foot_pose_unavailable"
end

local function error_text(value)
    local ok, text = pcall(tostring, value)
    return ok and text or ("unprintable_" .. type(value))
end

-- Nil alone is not evidence that a file is absent; match Config.open's precedence.
local function read(storage, path)
    local ok, value = pcall(storage.load, path)
    if not ok then return nil, "config_read_failed" end
    if value ~= nil then return value end
    local present, exists = pcall(storage.exists, path)
    if not present or type(exists) ~= "boolean" then return nil, "config_presence_failed" end
    if exists then return nil, "config_unreadable" end
    return nil
end

function SkeletonHost.new(private, storage, rebuild_protocol, disabled_npcs)
    assert(type(private) == "table" and rawget(private, "_G") == private, "original private _G required")
    assert(type(private.json) == "table" and type(private.json.load_file) == "function"
        and type(private.json.dump_file) == "function", "private json API required")
    assert(type(private.re) == "table", "private re API required")
    assert(type(storage) == "table" and type(storage.load) == "function"
        and type(storage.exists) == "function", "load/exists storage adapter required")
    local state = {
        started = false, busy = false, revision = 0, reloads = 0, reports = 0,
        captured_saves = 0, capture_errors = 0, menus_suppressed = 0, source = "not_started",
    }
    local requested, snapshot, initial, menu_callback, report_capture
    local host = {}
    local function ready()
        if not state.started then error("skeleton_host_not_started", 0) end
    end
    local function capture(settings)
        ready()
        local next_value, err = SkeletonHost.normalize(settings)
        if not next_value then
            state.capture_errors = state.capture_errors + 1
            state.last_error = err
            error(err, 0)
        end
        -- Defaults captured from BSFN never outrank an explicit unified/user value.
        for key, value in next, requested do next_value[key] = copy(value) end
        snapshot = next_value
        state.captured_saves = state.captured_saves + 1
        return true
    end
    local function publish_report(...)
        local _, value = ...
        local current = report_capture
        current.calls = current.calls + 1
        local ok, payload = pcall(report_object, value)
        if not ok then
            current.failed, current.error = true, error_text(payload)
            error(payload, 0)
        end
        local result = table.pack(pcall(private.json.dump_file, ...))
        if not result[1] then
            current.failed, current.error = true, error_text(result[2])
            error(result[2], 0)
        end
        if result[2] == false then
            current.failed, current.error = true, error_text(result[3] or "report_publication_returned_false")
        else
            current.payload = payload
        end
        return table.unpack(result, 2, result.n)
    end
    local json = setmetatable({}, {
        __index = function(_, key)
            if key == "load_file" then
                return function(...)
                    local path = ...
                    if path == SkeletonHost.CONFIG_PATH then ready(); return copy(snapshot) end
                    return private.json.load_file(...)
                end
            end
            if key == "dump_file" then
                return function(...)
                    local path, value = ...
                    if path == SkeletonHost.CONFIG_PATH then return capture(value) end
                    if path == SkeletonHost.REPORT_PATH and report_capture then return publish_report(...) end
                    return private.json.dump_file(...)
                end
            end
            return private.json[key]
        end,
        __newindex = function() error("private_json_proxy_is_read_only", 0) end,
        __metatable = "WildsMakeoverProject.SkeletonHost.json",
    })
    local re = setmetatable({}, {
        __index = function(_, key)
            if key == "on_draw_ui" then
                return function(callback)
                    assert(type(callback) == "function", "UI callback required")
                    menu_callback = callback
                    state.menus_suppressed = state.menus_suppressed + 1
                end
            end
            return private.re[key]
        end,
        __newindex = function() error("private_re_proxy_is_read_only", 0) end,
        __metatable = "WildsMakeoverProject.SkeletonHost.re",
    })
    local env = setmetatable({}, {
        __index = function(_, key)
            if key == "_G" then return private end
            if key == "json" then return json end
            if key == "re" then return re end
            return private[key]
        end,
        __newindex = function(_, key, value)
            if key == "_G" or key == "json" or key == "re" then error("protected_private_binding", 0) end
            private[key] = value
        end,
        __metatable = "WildsMakeoverProject.SkeletonHost.env",
    })

    function host.startup()
        if state.started then return false, "already_started" end
        if state.busy then return false, "busy" end
        state.busy = true
        local value, err = read(storage, SkeletonHost.SETTINGS_PATH)
        if err then state.busy = false; return false, err end
        local source = "unified"
        if value == nil then
            local legacy
            legacy, err = read(storage, SkeletonHost.LEGACY_PATH)
            if err then state.busy = false; return false, err end
            value = {}
            if legacy ~= nil then
                local settings
                settings, err = SkeletonHost.migrate_legacy(legacy)
                if not settings then state.busy = false; return false, err end
                value.skeleton, source = settings, "legacy"
            else
                source = "defaults"
            end
        end
        local ok, next_document = pcall(document, value)
        if not ok then state.busy = false; return false, next_document end
        initial = next_document
        local general, npc = initial.general or {}, initial.npc or {}
        if initial.schema == SkeletonHost.SCHEMA and not disabled_npcs then
            state.busy = false
            return false, "replacement_admission_unavailable"
        end
        state.small_foot_pose, state.small_foot_pose_error = startup_foot_pose(private, npc.small_foot_pose)
        private.WMPNpcAdmission = {
            enabled = general.enabled ~= false,
            wyverian_enabled = npc.wyverian_enabled ~= false,
            small_wyverian_enabled = SkeletonHost.small_wyverian_enabled(npc),
            small_foot_pose = state.small_foot_pose,
            disabled_ids = initial.schema == SkeletonHost.SCHEMA and disabled_npcs(initial) or copy(npc.disabled_ids or {}),
        }
        private.WMPNpcPerformance = copy(initial.performance or {})
        private.WMPNpcPerformance.enabled = general.enabled ~= false
        private.WMPCompatibilitySettings = copy(initial.compatibility or {})
        private.WMPCompatibilitySettings.enabled = general.enabled ~= false
        requested = copy(initial.skeleton or {})
        snapshot = copy(requested)
        state.started, state.busy, state.source = true, false, source
        return true, source
    end

    function host.environment()
        if not state.started then return nil, "not_started" end
        return env
    end

    function host.snapshot()
        if not state.started then return nil, "not_started" end
        return copy(snapshot)
    end

    -- Pass a fresh authoritative document after startup to preserve other owners' new keys.
    function host.document(base)
        if not state.started then return nil, "not_started" end
        local ok, result = pcall(document, base == nil and initial or base)
        if not ok then return nil, result end
        if base ~= nil and result.skeleton ~= nil and state.source ~= "unified" and state.revision == 0 then
            return result, "unified_precedence"
        end
        result.skeleton = copy(snapshot)
        return result
    end

    function host.apply(settings)
        if not state.started then return false, "not_started" end
        if state.busy then return false, "busy" end
        local value, err = SkeletonHost.normalize(settings)
        if not value then return false, err end
        local function same(a, b)
            if type(a) ~= "table" then return a == b end
            if type(b) ~= "table" then return false end
            for key, field in pairs(a) do if not same(field, b[key]) then return false end end
            for key in pairs(b) do if a[key] == nil then return false end end
            return true
        end
        local next_other, current_other = copy(value), copy(requested)
        next_other.enabled, current_other.enabled = nil, nil
        if type(value.enabled) ~= "boolean" or not same(next_other, current_other) then
            return false, "settings_saved_for_script_reload"
        end
        local api = rawget(private, "WMPSkeleton")
        if type(api) ~= "table" or type(api.set_enabled) ~= "function" then return false, "toggle_api_unavailable" end
        state.busy = true
        local ok, accepted = pcall(api.set_enabled, value.enabled)
        state.busy = false
        if not ok or accepted ~= true then
            state.last_error = error_text(accepted)
            return false, "toggle_failed"
        end
        requested, snapshot = value, copy(value)
        state.revision, state.last_error = state.revision + 1, nil
        return true, "applied_without_reload"
    end

    function host.install_identity(values)
        local api = rawget(private, "WMPSkeleton")
        if type(api) ~= "table" or type(api.install_identity) ~= "function" then
            return false, "npc_identity_api_unavailable"
        end
        return api.install_identity(values)
    end

    function host.admission(settings)
        local api = rawget(private, "WMPSkeleton")
        if type(api) ~= "table" or type(api.configure_admission) ~= "function" then return false, "admission_api_unavailable" end
        return api.configure_admission(settings)
    end

    function host.performance(settings)
        local api = rawget(private, "WMPSkeleton")
        if type(api) ~= "table" or type(api.configure_performance) ~= "function" then
            return false, "performance_api_unavailable"
        end
        local accepted, reason = api.configure_performance(settings)
        if reason == nil then reason = accepted == true and "applied_without_reload" or "performance_apply_failed" end
        return accepted, reason
    end

    local function npc_reload(operation, value)
        if not state.started then return false, "not_started" end
        if state.busy then return false, "busy" end
        local request, reason = SkeletonHost.npc_reload_request(value)
        if not request then return false, reason end
        local api = rawget(private, "WMPSkeleton")
        if type(api) ~= "table" or type(api[operation]) ~= "function" then
            return false, "npc_reload_api_unavailable"
        end
        local accepted, detail, result = api[operation](copy(request))
        if type(accepted) ~= "boolean" or type(detail) ~= "string" then
            return false, "npc_reload_response_invalid"
        end
        local receipt, failure = reload_receipt(request, result)
        if not receipt then return false, failure end
        return accepted, detail, receipt
    end

    function host.npc_reload(request) return npc_reload("npc_reload", request) end
    function host.npc_reload_status(request) return npc_reload("npc_reload_status", request) end
    function host.npc_reload_cancel(request) return npc_reload("npc_reload_cancel", request) end

    function host.compatibility(settings)
        local apply = rawget(private, "WMPConfigureCompatibility")
        if type(apply) ~= "function" then return false, "compatibility_api_unavailable" end
        local accepted, reason, record = apply(settings)
        if type(accepted) ~= "boolean" or type(reason) ~= "string" or type(record) ~= "table" then
            return false, "compatibility_record_unavailable"
        end
        state.compatibility = copy(record)
        return accepted, reason, copy(record)
    end

    function host.report()
        if not state.started then return false, "not_started" end
        if state.busy then return false, "busy" end
        local api = rawget(private, "WMPSkeleton")
        if type(api) ~= "table" or type(api.export_report) ~= "function" then return false, "report_export_unavailable" end
        state.busy = true
        local current = { calls = 0, failed = false }
        report_capture = current
        local ok, result, reason = pcall(api.export_report)
        report_capture = nil
        state.busy, state.reports = false, state.reports + 1
        if not ok or result == false then
            state.last_report_error = error_text(ok and reason or result)
            return false, "report_failed"
        end
        if current.failed then
            state.last_report_error = current.error
            return false, "report_publish_failed"
        end
        if current.calls == 0 or current.payload == nil then
            state.last_report_error = "export_did_not_publish_report"
            return false, "report_not_published"
        end
        state.last_report_error = nil
        -- Already detached at publication; this request owns the snapshot.
        return true, "report_requested", current.payload
    end

    function host.status()
        local expressions = rawget(private, "WMPNpcExpressions")
        return {
            started = state.started, busy = state.busy, source = state.source,
            migrated = state.source == "legacy", revision = state.revision,
            reloads = state.reloads, reports = state.reports,
            captured_saves = state.captured_saves, capture_errors = state.capture_errors,
            menus_suppressed = state.menus_suppressed, menu_captured = menu_callback ~= nil,
            last_error = state.last_error, last_report_error = state.last_report_error,
            last_rebuild_error = state.last_rebuild_error,
            small_foot_pose = state.small_foot_pose, small_foot_pose_error = state.small_foot_pose_error,
            expressions = expressions and expressions:snapshot() or nil,
            compatibility = state.compatibility and copy(state.compatibility) or nil,
        }
    end
    return host
end

return SkeletonHost
