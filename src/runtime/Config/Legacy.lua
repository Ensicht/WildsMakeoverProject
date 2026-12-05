local SkeletonSettings = require("WildsMakeoverProject.Config.SkeletonSettings")
local Legacy = {}

Legacy.RANDOM_FIELDS = { "random_mode", "pool_exclusions_enabled", "rare_pool_enabled", "common_pool_enabled",
    "rare_probability", "common_probability", "pool_probability_error", "outfit_rules" }
Legacy.HUNTER_FIELDS = { "enabled", "random_enabled", "male_to_female", "assignments", "names",
    "auto_error_report" }

-- 只有没有 WMP 配置时才读取旧版骨架配置。
function Legacy.read(storage)
    local ok, raw = pcall(storage.load, SkeletonSettings.PATH)
    if not ok then return nil, "config_read_failed" end
    local migrated, create = false, raw == nil
    if raw == nil then
        local exists_ok, exists = pcall(storage.exists, SkeletonSettings.PATH)
        if not exists_ok then return nil, "config_presence_failed" end
        if exists then return nil, "config_unreadable" end
        local skeleton_ok, skeleton = pcall(storage.load, SkeletonSettings.LEGACY_PATH)
        if not skeleton_ok then return nil, "legacy_skeleton_read_failed" end
        if skeleton ~= nil then
            local migrated_skeleton, failure = SkeletonSettings.migrate_legacy(skeleton)
            if not migrated_skeleton then return nil, failure end
            skeleton = migrated_skeleton
        end
        raw, migrated = { skeleton = skeleton }, type(skeleton) == "table"
    end
    return raw, nil, create, migrated
end

return Legacy
