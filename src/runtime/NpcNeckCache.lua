-- Both initial derivation and reload retention share session-local source reads.
local Module = {}

function Module.new(resource, files, prefix, metrics)
    assert(type(prefix) == "string" and prefix:match("^[%w_]+$") and #prefix <= 64)
    local stats, sources = metrics or {}, {}
    stats.created, stats.reused, stats.failed, stats.skipped = 0, 0, 0, 0
    stats.source_reads, stats.derivations, stats.memo_hits = 0, 0, 0
    stats.current_reads, stats.current_reused, stats.current_failed = 0, 0, 0
    stats.recent, stats.generated = {}, {}
    local function recent(path, key, bytes, created)
        local row = { path = path, key = key, bytes = #bytes, created = created }
        stats.recent[#stats.recent + 1] = row
        if #stats.recent > 16 then table.remove(stats.recent, 1) end
        if created then stats.generated[path] = { key = key, bytes = #bytes } end
    end
    local function source_record(source)
        local input = resource.source_path(source)
        if not input then return nil, "source_path_unavailable" end
        local key, cached = input:lower(), sources[input:lower()]
        if not cached then
            stats.source_reads = stats.source_reads + 1
            local ok, data = pcall(files.read, input, resource.maximum_bytes)
            cached = { data = ok and data or nil, results = {}, current = {},
                reason = ok and "source_file_unavailable" or "private_resource_io_unavailable" }
            sources[key] = cached
        end
        return cached
    end
    local function resolve(data, neck, head)
        stats.derivations = stats.derivations + 1
        local output, evidence = resource.derive(data, neck, head)
        if not output then return nil, type(evidence) == "string" and evidence or "unsupported_source" end
        local key = resource.key(output)
        for collision = 0, 2 do
            local name = prefix .. key .. (collision == 0 and "" or "_" .. collision)
            local target = resource.source_path(name)
            local existing = files.read(target, resource.maximum_bytes)
            if existing == output then
                stats.reused = stats.reused + 1
                recent(name, key, output, false)
                return name, "private_resource_reused"
            end
            if existing == nil then
                if files.write_new(target, output) ~= true then return nil, "private_resource_write_failed" end
                if files.read(target, resource.maximum_bytes) ~= output then return nil, "private_resource_verify_failed" end
                stats.created = stats.created + 1
                recent(name, key, output, true)
                return name, "private_resource_created"
            end
        end
        return nil, "private_resource_collision"
    end
    local function get(source, old_neck, old_head)
        local basis_key = resource.basis_key(old_neck, old_head)
        if not basis_key then return nil, "initial_state_unavailable" end
        local cached, why = source_record(source)
        if not cached then return nil, why end
        local prior = cached.results[basis_key]
        if prior then
            stats.memo_hits = stats.memo_hits + 1
            return prior.path, prior.reason
        end
        local ok, path, reason = pcall(function()
            if not cached.data then return nil, cached.reason end
            return resolve(cached.data, old_neck, old_head)
        end)
        if not ok then path, reason = nil, "private_resource_io_unavailable" end
        cached.results[basis_key] = { path = path, reason = reason }
        if not path then
            if reason == "ordinary_basis" or reason == "unsupported_source" or reason == "source_file_unavailable" then
                stats.skipped = stats.skipped + 1
            else stats.failed = stats.failed + 1 end
        end
        return path, reason
    end
    local function retain(source, current)
        local name, key = resource.private_name(current, prefix)
        if not name then return nil, "not_private_resource" end
        local cached, why = source_record(source)
        if not cached then return nil, why end
        local prior = cached.current[name:lower()]
        if prior then
            stats.memo_hits = stats.memo_hits + 1
            return prior.path, prior.reason
        end
        local ok, path, reason = pcall(function()
            if not cached.data then return nil, cached.reason end
            stats.current_reads = stats.current_reads + 1
            local bytes = files.read(resource.source_path(name), resource.maximum_bytes)
            if not bytes or resource.key(bytes) ~= key or not resource.matches_variant(cached.data, bytes) then
                return nil, "current_resource_unconfirmed"
            end
            stats.current_reused = stats.current_reused + 1
            recent(name, key, bytes, false)
            return name, "private_resource_retained"
        end)
        if not ok then path, reason = nil, "private_resource_io_unavailable" end
        cached.current[name:lower()] = { path = path, reason = reason }
        if not path then stats.current_failed = stats.current_failed + 1 end
        return path, reason
    end
    return get, retain
end

function Module.files(io_api)
    return {
        read = function(path, maximum)
            local stream = io_api.open(path, "rb")
            if not stream then return nil end
            local ok, data = pcall(function() return stream:read(maximum + 1) end)
            local closed = stream:close()
            if not ok or not closed or type(data) ~= "string" or #data > maximum then
                error("private_resource_read_failed")
            end
            return data
        end,
        write_new = function(path, data)
            local check = io_api.open(path, "rb")
            if check then check:close(); return false end
            local stream = io_api.open(path, "wb")
            if not stream then return false end
            local ok, written = pcall(function() return stream:write(data) end)
            local closed = stream:close()
            return ok and written ~= nil and closed == true
        end,
    }
end

return Module
