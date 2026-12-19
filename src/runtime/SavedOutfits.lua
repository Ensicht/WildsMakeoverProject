local Values = require("WildsMakeoverProject.Config.Values")
local parts = require("WildsMakeoverProject.ArmorProfile").parts
local Source = {}
Source.__index = Source

local PATH = "WildsMakeoverProject/SavedOutfits.json"
local SCHEMA = "wmp.saved-outfits.v1"

local function whole(value, upper, lower)
    return type(value) == "number" and math.tointeger(value)
        and value >= (lower or 0) and value <= upper
end

local function pairs_only(input)
    if type(input) ~= "table" then return end
    local result = {}
    for _, name in ipairs(parts) do
        local pair = input[name]
        if type(pair) ~= "table" or not whole(pair.id, 999) or not whole(pair.sub_id, 999) then return end
        result[name] = {id=pair.id, sub_id=pair.sub_id}
    end
    return result
end

local function display_name(value, slot)
    if type(value) == "string" and #value <= 512 and value:find("%S") and utf8.len(value) then
        return value:gsub("[%c]", " ")
    end
    return string.format("#%03d", slot)
end

local function cache_value(value)
    if type(value) ~= "table" or value.schema ~= SCHEMA or not whole(value.role, 2) then return end
    if value.rows ~= nil and type(value.rows) ~= "table" then return end
    local result = {schema=SCHEMA, role=value.role, rows={}}
    local slots, rows = {}, value.rows or {}
    local count, length = 0, #rows
    for index, row in pairs(rows) do
        if math.type(index) ~= "integer" or index < 1 or index > length then return end
        if type(row) ~= "table" or not whole(row.slot, 999, 1) or slots[row.slot] then return end
        slots[row.slot] = true
        local armor = pairs_only(row.parts)
        if not armor and row.reason ~= "incomplete_layered_slots" and row.reason ~= "unknown_armor_series" then return end
        result.rows[index] = {slot=row.slot, name=display_name(row.name,row.slot), parts=armor,
            reason=not armor and row.reason or nil}
        count = count + 1
    end
    if count ~= length then return end
    return result
end

function Source.new(sdk, storage)
    local ok, raw = pcall(storage.load_cache or storage.load, PATH)
    local cache = ok and cache_value(raw)
    return setmetatable({sdk=sdk, storage=storage, snapshot=cache or nil,
        status=cache and "cached" or "awaiting_save", cached_at_start=cache ~= nil and cache ~= false}, Source)
end

function Source:read()
    local sdk = self.sdk
    local manager = sdk.get_managed_singleton("app.SaveDataManager")
    if not manager or manager:call("get_IsSaveLoadFlowRunning") ~= false then return nil, "awaiting_save" end
    local role = manager:get_field("CurrentUserDataIndex")
    if not whole(role, 2) then return nil, "awaiting_save" end
    -- getUserSaveData returns the parameter itself, not the serialized wrapper.
    local data = manager:call("getUserSaveData(System.Int32)", role)
    if not data or data:get_field("Active") ~= 1 then return nil, "awaiting_save" end
    local equip = data:call("get_Equip")
    local entries = equip and equip:call("get_AppearanceMySet")
    local size = entries and entries:get_size()
    if not whole(size, 999, 1) then return nil, "awaiting_appearance_slots" end

    if not self.set_id then
        local util = sdk.find_type_definition("app.ArmorUtil")
        self.set_id = util and util:get_method("getArmorSetID(app.ArmorDef.SERIES, app.CharacterDef.GENDER)")
    end
    if not self.set_id then return nil, "armor_set_lookup_unavailable" end

    local result = {schema=SCHEMA, role=role, rows={}}
    local ids = {{}, {}}
    local resolved, unresolved = 0, 0
    for i=0,size-1 do
        local entry = entries:get_element(i)
        local meta = entry and entry:call("get_MysetParam")
        local empty = meta and meta:get_field("IsEmpty")
        if empty == 0 or empty == false then
            local outer = entry:call("get_OuterArmor")
            local armor = outer and outer:call("get_Armor")
            local row = {slot=i+1, name=display_name(meta:get_field("MysetName"), i+1)}
            local saved = {}
            if armor and armor:get_size() >= #parts then
                for position, name in ipairs(parts) do
                    local record = armor:get_element(position-1)
                    local series = record and record:get_field("Series")
                    local style = record and record:get_field("Gender")
                    if not whole(series, 2147483647, 1) or not whole(style, 1) then break end
                    local cache = ids[style+1]
                    local pair = cache[series]
                    if not pair then
                        local native = self.set_id:call(nil, series, style)
                        local id, sub = native and native:get_field("_ID"), native and native:get_field("_SubID")
                        if not whole(id, 999) or not whole(sub, 999) then
                            row.reason = "unknown_armor_series"
                            unresolved = unresolved + 1
                            break
                        end
                        pair = {id=id, sub_id=sub}
                        cache[series] = pair
                    end
                    saved[name] = pair
                end
            end
            -- 空栏是游戏中的未设置件，搭配未提供可复制的装备。保留该行便于补齐。
            row.parts = pairs_only(saved)
            if row.parts then resolved = resolved + 1
            elseif not row.reason then row.reason = "incomplete_layered_slots" end
            result.rows[#result.rows+1] = row
        end
    end
    if unresolved > 0 and resolved == 0 then return nil, "armor_set_lookup_not_ready" end
    return result
end

function Source:refresh()
    local ok, fresh, reason = pcall(self.read,self)
    if not ok or not fresh then
        self.status = self.snapshot and "cached" or (ok and reason or "native_read_failed")
        return false
    end
    self.status, self.live_role = "ready", fresh.role
    local changed = not Values.same(self.snapshot, fresh)
    if changed or self.write_failed then
        self.snapshot = fresh
        local written, accepted = pcall(self.storage.save,PATH,fresh)
        self.write_failed = not written or accepted == false
    end
    return true, changed
end

function Source:index(native_only)
    local snapshot = self.snapshot
    local result = {valid={}, labels={}, rejected={}, saved={}, ignored=0, source="saved", pending=not snapshot}
    if not snapshot then return result end
    for _, row in ipairs(snapshot.rows) do
        local id = string.format("saved_%d_%03d",snapshot.role,row.slot)
        result.labels[id] = row.name
        local reason = row.reason
        if row.parts and native_only then
            for _, pair in pairs(row.parts) do
                if native_only[string.format("ch03_%03d",pair.id)] then
                    reason = "full_body_armor_native_only"
                    break
                end
            end
        end
        if reason then result.rejected[id] = reason
        else result.valid[id], result.saved[id] = true, row end
    end
    return result
end

function Source:watch(wake)
    if self.watching then return end
    self.watching = true
    local function observe(class, name, changed)
        pcall(function()
            local td = self.sdk.find_type_definition(class)
            local method = td and td:get_method(name)
            if not method then return end
            self.sdk.hook(method, nil, function(retval)
                if changed or self.live_role == nil then wake()
                else
                    local manager = self.sdk.get_managed_singleton("app.SaveDataManager")
                    if manager and manager:get_field("CurrentUserDataIndex") ~= self.live_role then wake() end
                end
                return retval
            end)
        end)
    end
    -- 用存档完成与外观方案保存事件唤醒现有工作队列，不增加常驻轮询。
    observe("app.SaveDataManager", "endSaveFlow(ace.SaveDataManagerBase.EXECUTE_RESULT)", false)
    observe("app.savedata.cAppearanceMySet", "save()", true)
end

return Source

