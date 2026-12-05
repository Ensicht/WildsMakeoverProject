local Display = {}
Display.__index = Display

function Display.new(sdk)
    return setmetatable({sdk = sdk, cache = {}}, Display)
end

function Display:reset()
    self.cache = {}
    self.source, self.output = nil, nil
end

-- Resolve game series names and crafting order only when a menu needs them.
-- The cache contains strings/numbers, never resources or character objects.
function Display:index(language)
    if self.cache[language] then return self.cache[language] end
    local result = {}
    local ok, failure = pcall(function()
        local sdk = self.sdk
        local series = assert(sdk.find_type_definition("app.ArmorDef.SERIES"))
        local armor = assert(sdk.find_type_definition("app.ArmorDef"))
        local utility = assert(sdk.find_type_definition("app.ArmorUtil"))
        local name = assert(armor:get_method("Name(app.ArmorDef.SERIES)"))
        local sort = assert(armor:get_method("SortId(app.ArmorDef.SERIES)"))
        local pair = assert(utility:get_method("getArmorSetID(app.ArmorDef.SERIES, app.CharacterDef.GENDER)"))
        local message = assert(sdk.find_type_definition("via.gui.message")):get_method("get(System.Guid, via.Language)")
        local languages = assert(sdk.find_type_definition("via.Language"))
        local lang = assert(languages:get_field(language == "en" and "English" or "SimplelifiedChinese")):get_data(nil)
        for _, field in ipairs(series:get_fields()) do
            if field:get_name() ~= "value__" then
                local read, entry = pcall(function()
                    local value = field:get_data(nil)
                    local text = message:call(nil, name:call(nil, value), lang)
                    if type(text) ~= "string" or text == "" or text:find("#Rejected#", 1, true) then return nil end
                    return {value = value, name = text:gsub("<[^>]*>", ""), order = sort:call(nil, value)}
                end)
                if read and entry then
                    for gender = 0, 1 do
                        local found, value = pcall(pair.call, pair, nil, entry.value, gender)
                        if found and value then
                            local id, sub = value:get_field("_ID"), value:get_field("_SubID")
                            if type(id) == "number" and type(sub) == "number" and id >= 0 and id <= 999 and sub >= 0 and sub <= 999 then
                                local order = tonumber(entry.order) or math.huge
                                local prefix = language == "en" and (gender == 1 and "Female " or "Male ")
                                    or (gender == 1 and "女款" or "男款")
                                -- Armor style is independent of the wearer's model family.
                                for _, family in ipairs({"ch02", "ch03"}) do
                                    local key = string.format("%s_%03d_%03d2", family, id, sub)
                                    local previous = result[key]
                                    if not previous or order < previous.order then
                                        result[key] = {name = prefix .. entry.name, order = order}
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
    self.last_error = not ok and tostring(failure) or nil
    self.cache[language] = result
    return result
end

function Display:rows(source, language)
    if self.source == source and self.language == language and self.output then return self.output end
    local names, rows = self:index(language), {}
    for _, row in ipairs(source or {}) do
        local item = {}
        for key, value in pairs(row) do item[key] = value end
        local native = names[item.chest_id or item.body_id]
        item.chest_name = native and native.name or item.body_id
        item.craft_order = native and native.order or math.huge
        rows[#rows + 1] = item
    end
    table.sort(rows, function(a, b)
        if a.craft_order ~= b.craft_order then return a.craft_order < b.craft_order end
        return a.body_id < b.body_id
    end)
    self.source, self.language, self.output = source, language, rows
    return rows
end

function Display.label(row)
    return (row.chest_name or row.body_id) .. " | " .. (row.name or row.body_id) .. " | " .. row.body_id
end

return Display
