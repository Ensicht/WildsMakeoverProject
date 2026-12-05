local Timing = {}
Timing.__index = Timing
local max_phases = 48

-- Native timestamps are monotonic wall time. Keep only bounded, relative
-- values in diagnostics so Lua reload can recover the same process receipt.
function Timing.new(api, json, entry, settings_start, config)
    local self = setmetatable({api=api, json=json, origin=entry, began=entry, stage="lua_entry_to_settings",
        clock=api.startup_clock_us, data={schema="wmp.startup-timing.v1", clock="native_steady_clock",
            unit="microseconds", scope="first_static_lua_startup", phases={}}}, Timing)
    self:advance("settings_read_normalize_and_migrate", settings_start)
    if config.path_scan_end_us then
        self:advance(config.path_scan_source == "scoped" and "scoped_startup_path_scan" or "combined_startup_path_scan", config.rules_start_us)
        self:advance("external_rules_read", config.path_scan_end_us)
    else self:advance("external_rules_scan_and_read", config.rules_start_us) end
    self:advance("external_rules_compile", config.rules_compile_us)
    self:advance("open_static_session", config.config_end_us)
    return self
end

function Timing:advance(next_stage, timestamp, outcome)
    if self.stage == next_stage then return end
    local current = timestamp or self.clock()
    if type(current) ~= "number" or current < self.began then return end
    local data = self.data
    if self.stage and #data.phases < max_phases then
        data.phases[#data.phases + 1] = {stage=self.stage, start_us=self.began - self.origin,
            elapsed_us=current - self.began, outcome=outcome}
    end
    self.stage, self.began = next_stage, current
    data.open_phase, data.completed_through_us = next_stage, current - self.origin
end

function Timing:save()
    local ok, bytes = pcall(self.json.dump_string, self.data)
    if ok and type(bytes) == "string" then pcall(self.api.store_startup_timing, bytes) end
end

return Timing
