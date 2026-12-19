local Values = require("WildsMakeoverProject.Config.Values")
local Armor = require("WildsMakeoverProject.ArmorProfile")
local parts = Armor.parts
local Source = {}
Source.__index = Source

function Source.new(main)
    return setmetatable({main=main, status="ready", first=true}, Source)
end

function Source:requested()
    return self.job and self.job.source or self.main.store.outfit_source
end

function Source:refresh()
    self.job = {source=self:requested(), due=0}
    self.status, self.reason = "preparing", nil
    self.main.hunters:wake()
    return true, "source_preparing"
end

function Source:request(source)
    if source ~= "avm" and source ~= "saved" then return false, "invalid_outfit_source" end
    if self.job and self.job.source == source then return true, "source_preparing" end
    if source == self.main.store.outfit_source then
        self.job, self.status, self.reason = nil, "ready", nil
        self.last_requested = source
        return true, "unchanged"
    end
    self.job = {source=source, due=0}
    self.status, self.reason = "preparing", nil
    self.main.hunters:wake()
    return true, "source_preparing"
end

local function frozen_changed(main, source, catalog)
    local assembly = main.assembly
    local frozen = assembly and assembly.frozen_settings
    if frozen and frozen.outfit_source and frozen.outfit_source ~= source then return true end
    if not assembly or source ~= "saved" then return false end
    if assembly.saved_outfits_deferred then return true end
    for _, row in ipairs(assembly.plan and assembly.plan.states or {}) do
        if row.outfit and row.outfit:match("^saved_") then
            local profile = Armor.resolve(catalog.by_id[row.outfit],row.gender == 1 and "female" or "male")
            if not profile or Armor.gender(profile.gender) ~= row.gender then return true end
            for i, part in ipairs(parts) do
                local pair, old = profile.parts[part], row.slots[i]
                if pair.id ~= old[1] or pair.sub_id ~= old[2] then return true end
            end
        end
    end
    return false
end

local function registration(api)
    if not api.catalog_registration then return end
    local row = api:catalog_registration()
    if row and row.usable then
        return table.concat({row.female_id,row.male_id,row.female_count,row.male_count}, ":")
    end
end

function Source:step(job, runtime, now)
    if now < job.due then return end
    if runtime.event_loading or runtime.wait_fade or runtime.api:loading() then
        job.due = now + 0.25
        return
    end
    local generation = runtime.selection.generation
    if job.generation and job.generation ~= generation then job.index,job.resolution=nil,nil end
    job.generation = generation
    if not job.index then
        if job.source == "saved" then
            local saved = self.main.saved_outfits
            local ready = saved:refresh()
            if self.job ~= job then return end
            if not ready or saved.write_failed then
                self.reason = saved.write_failed and "saved_outfit_cache_write_failed" or saved.status
                job.due = now + 0.5
                return
            end
            job.index = saved:index(runtime.native_only.prefixes)
        else
            local reason
            job.index, reason = runtime:read_avm_index()
            if self.job ~= job then return end
            if not job.index then return false, reason or "config_scan_failed" end
        end
    end
    if next(job.index.valid) and not runtime.api:catalog_available() then
        job.due = now + 0.25
        return
    end
    if self.job ~= job then return end
    local registered = registration(runtime.api)
    if self.job ~= job then return end
    if next(job.index.valid) and runtime.api.catalog_registration and not registered then
        job.resolution,job.due = nil,now+0.25
        self.reason = "catalog_pending"
        return
    end
    if job.resolution and registered ~= job.registration then job.resolution = nil end
    if not job.resolution then
        job.registration = registered
        job.resolution = runtime.modules.Catalog.begin_resolution(job.index)
    end
    local function resolve(id, saved)
        return runtime.api:resolve_outfit(id,saved,function() job.pending=true end)
    end
    for _=1,4 do
        local finished = runtime.modules.Catalog.resolve_next(job.resolution,resolve)
        if self.job ~= job then return end
        if job.pending then
            job.resolution,job.pending,job.due = nil,nil,now+0.25
            self.reason = "resources_pending"
            return
        end
        if finished then
            if runtime.selection.generation ~= generation or runtime.api:loading()
                or registration(runtime.api) ~= registered then
                job.index,job.resolution,job.due = nil,nil,now+0.25
                return
            end
            if self.job ~= job then return end
            return self:activate(job,runtime)
        end
        if runtime.now()-now >= 0.001 then break end
    end
end

function Source:activate(job, runtime)
    local main, catalog = self.main, job.resolution.result
    if next(job.index.valid) and not next(catalog.by_id) then return false, "no_valid_outfits" end
    local before, old_index = main.store.value, main.store.index
    local changed = main.store.outfit_source ~= job.source or not Values.same(runtime.index,job.index)
        or self.first and frozen_changed(main,job.source,catalog)
    local ok, reason = main.store:switch_outfit_source(job.source,main.replacement.options.admission)
    if not ok then return false, reason end
    runtime:activate_source(job.index,catalog,job.source == "saved" and main.saved_outfits or nil)
    -- Both rule consumers must see the new directory before choosing or rebuilding.
    ok, reason = main.replacement.options.changed(before,old_index,main.store.value,main.store.index,changed)
    if not ok then return false, reason end
    self.overridden = self.overridden or changed
    -- 只在新清单已正式交给两个规则入口后更新诊断。这里不把清单可用算作逐人装配成功。
    if main.assembly and main.assembly.saved_outfits_deferred then
        main.assembly.reason = next(catalog.by_id) and "live_catalog_ready" or "live_catalog_empty"
    end
    self.first, self.applied = false, true
    return true
end

function Source:work()
    local job = self.job
    if not job or self.main.closed then return false end
    local runtime = self.main.hunters.runtime
    local called, done, reason = pcall(self.step,self,job,runtime,runtime.now())
    if self.job ~= job then return self.job ~= nil end
    if not called or done == false then
        self.last_requested = job.source
        self.job, self.status, self.reason = nil, "failed", called and reason or tostring(done)
    elseif done then
        self.last_requested = job.source
        self.job, self.status, self.reason = nil, "ready", nil
    end
    return self.job ~= nil
end

function Source:report()
    return {status=self.status, reason=self.reason, requested=self.job and self.job.source or self.last_requested or self:requested(),
        active=self.main.store.outfit_source, pending=self.job~=nil, live_override=self.overridden==true}
end

return Source
