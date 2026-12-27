-- In the synchronous buffered pass only, keep the same protected reader,
-- channel order, measured-value cache and target buffers. No rig is retained.
do
    local function rules(get, plan)
        local key = names.signals
        local d = get(key)
        assert(not d.occurrences.__wmp_rule_limits, "already applied")
        local ev = assert(d:func("function B.evaluate("))
        local one = assert(d:func("local function evaluate_rule("))
        local function match(fn, src)
            local x = find(d, src, {}, fn)
            assert(x.first == fn.first and x.last == fn.last)
        end
        find(d, 'local function finite(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end', {})
        find(d, "local function evaluate_rule(rule, calibration, sample, source, values, fallback, measured)", {})
        match(one, [=[
local value
if rule.joint then
    local name = rule.joint
    if measured[name] == nil then
        local ok, v = pcall(measure_joint, calibration.joints[name], sample, name)
        measured[name] = ok and finite(v) and v or false
    end
    value = measured[name]
elseif source then
    value = source(rule)
end
if finite(value) then
    local v = math.max(0, math.min(1, (value - rule.lo) / (rule.hi - rule.lo))) * (rule.gain or 1)
    local target = rule.fallback and fallback or values
    target[rule.key] = math.max(0, math.min(1, (target[rule.key] or 0) + v))
end
]=])
        find(d, "function B.evaluate(calibration, sample, source, lazy_fallback, buffers)", {})
        local loop = find(d, [=[
for _, rule in ipairs(calibration.rules) do
    if not lazy_fallback or not rule.fallback then
        evaluate_rule(rule, calibration, sample, source, values, fallback, measured)
    end
end
]=], {}, ev)
        local init = find(d, [=[
if buffers then
    values, fallback, measured = clear(buffers[1]), clear(buffers[2]), clear(buffers[3])
else
    values, fallback, measured = {}, {}, {}
end
]=], {}, ev)
        local rem = find(d, [=[
if lazy_fallback then
    for _, rule in ipairs(calibration.rules) do
        if rule.fallback and values[rule.key] == nil then
            evaluate_rule(rule, calibration, sample, source, values, fallback, measured)
        end
    end
end
for key, value in pairs(fallback) do if values[key] == nil then values[key] = value end end
return values, measured
]=], {}, ev)
        assert(one.finish < ev.first and init.last+1 == loop.first and loop.last+1 == rem.first and rem.last == ev.last)
        add(plan, key, d, "before", ev.header, [=[
local __wmp_rule_limits, __wmp_min, __wmp_max, __wmp_abs = math.huge, math.min, math.max, math.abs
]=], {})
        add(plan, key, d, "before", loop, [=[
if buffers and not source and not lazy_fallback and math.min == __wmp_min and math.max == __wmp_max
    and math.abs == __wmp_abs and math.huge == __wmp_rule_limits then
    local inf = __wmp_rule_limits
    for _, rule in ipairs(calibration.rules) do
        local name = rule.joint
        if name then
            if measured[name] == nil then
                local ok, v = pcall(measure_joint, calibration.joints[name], sample, name)
                measured[name] = ok and type(v) == "number" and v > -inf and v < inf and v or false
            end
            local value = measured[name]
            if type(value) == "number" and value > -inf and value < inf then
                -- The original uses max(0,min(1,v)). Preserve first-argument
                -- ties (including -0), and min(1, NaN) == 1.
                local v = (value - rule.lo) / (rule.hi - rule.lo)
                if not (v < 1) then v = 1 elseif v <= 0 then v = 0 end
                v = v * (rule.gain or 1)
                local target = rule.fallback and fallback or values
                v = (target[rule.key] or 0) + v
                if not (v < 1) then v = 1 elseif v <= 0 then v = 0 end
                target[rule.key] = v
            end
        end
    end
else
]=], {})
        add(plan, key, d, "after", loop, "end", {})
    end
    M.features[#M.features+1] = {id="buffered_signal_rules", modules={names.signals},
        after_patches=true, requires={"deferred_watched_pose"}, patch=rules}
end
