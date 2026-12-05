local Values = {}

function Values.object(value)
    return type(value) == "table" and value or {}
end

function Values.copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = Values.copy(item) end
    return result
end

function Values.same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for key, value in pairs(a) do if not Values.same(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end

function Values.matches(wanted, actual, partial)
    if type(wanted) ~= "table" then return wanted == actual end
    -- REF can decode an empty JSON table as nil; defaults may add other keys.
    if next(wanted) == nil and actual == nil then return true end
    if type(actual) ~= "table" then return false end
    for key, value in pairs(wanted) do if not Values.matches(value, actual[key], false) then return false end end
    if not partial then for key in pairs(actual) do if wanted[key] == nil then return false end end end
    return true
end

return Values
