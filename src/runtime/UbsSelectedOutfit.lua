-- 复用 UBS 已匹配的装备配置。只在作者装配回调中收取结果，不重复匹配骨骼签名。
local Module = {}
local CHEST = 3471977595
local SETTINGS = {"BindFace", "BindPart", "HideFace", "HideHair", "HideSlinger", "DispOffOutDoorCookingHelm"}

local function author_source(info)
    local path = info and info.source and info.source:gsub("\\", "/"):lower()
    return path and (path == "@unifiedbonesystem.lua" or path:match("/unifiedbonesystem%.lua$"))
end

local function address(object)
    return object and object:get_address()
end

-- 没有独立配置名的 LBS 也可能是作者已选中的骨架。
local function ordinary_lbs(actor, source)
    local name = rawget(actor, "name")
    return type(source.cfg) ~= "string" and source.kind == "lbs" and type(source.skel) == "string"
        and type(name) == "string" and name:match("^NPC%d%d%d_%d%d_%d%d%d") ~= nil
end

local function same_skeleton_path(left, right)
    local function normalized(path)
        return path:gsub("\\", "/"):gsub("^@", ""):lower():gsub("%.fbxskel%.7$", ".fbxskel")
    end
    return type(left) == "string" and type(right) == "string" and normalized(left) == normalized(right)
end

local function data_for(source, alias, lbs)
    local data = {ubs_selected = true, Enable = source.kind ~= "off"}
    local settings = not lbs and source.t
    if type(settings) == "table" then
        for _, key in ipairs(SETTINGS) do data[key] = settings[key] end
    end
    if type(source.skel) == "string" then
        local path = source.skel:gsub("\\", "/"):gsub("^@", ""):gsub("%.fbxskel%.7$", ".fbxskel")
        if alias and path == alias.mounted then path = alias.original end
        data.FbxPath = path:match("^BoneSystem/(.+)%.fbxskel$")
        if not data.FbxPath and path:lower():match("^unibonesystem/.+%.fbxskel$") then data.FbxPath = path end
        if not data.FbxPath then return nil end
    end
    return data
end

local function same_data(a, b)
    if a == b then return true end
    if not a or not b or a.FbxPath ~= b.FbxPath or a.Enable ~= b.Enable then return false end
    for _, key in ipairs(SETTINGS) do if a[key] ~= b[key] then return false end end
    return true
end

local function upvalue(debug, callback, name)
    if type(callback) ~= "function" then return end
    local index = 1
    while true do
        local key, value = debug.getupvalue(callback, index)
        if not key then return end
        if key == name then return value, index end
        index = index + 1
    end
end

-- UBS 已经读过作者的网格与 CBS 骨架。实时骨点可能受 NPC 原生脸和重定向影响。
-- 仅在源资源确实匹配时沿用其文件检查，由作者自己的流程完成挂骨。
local function install_cbs_fit(env, native, debug, update)
    if type(native.cbs_part_info) ~= "function" or not env.sdk then return end
    local fit, slot = upvalue(debug, update, "cbs_fits")
    local read_config = upvalue(debug, update, "load_part_json")
    local installed = upvalue(debug, read_config, "cbs_installed")
    local parts = upvalue(debug, installed, "part_info")
    if type(fit) ~= "function" or type(parts) ~= "table" then return end
    local mesh_type
    local function fits_source(actor, body, fbx)
        local known = parts[body]
        if not known or known.part ~= body or known.fbx ~= fbx or known.fit ~= true
            or known.fbx_found ~= true or known.mesh_found ~= true then return false end
        local owns = env.WildsMakeoverProject and env.WildsMakeoverProject.owns_npc_outfit
        if not owns or not actor.go or not actor.root or not owns(actor.go, body) then return false end
        local family, set, variant = body:match("^(ch0[23])_(%d%d%d)_(%d%d%d)2$")
        if not family then return false end
        local part = actor.root:call("getPartsObject", CHEST)
        if not part or part:call("get_Name") ~= body then return false end
        mesh_type = mesh_type or env.sdk.typeof("via.render.Mesh")
        local mesh = mesh_type and part:call("getComponent(System.Type)", mesh_type)
        local resource = mesh and mesh:call("getMesh()")
        local path = resource and resource:call("get_ResourcePath")
        if type(path) ~= "string" then return false end
        path = path:gsub("\\", "/"):lower():gsub("^@", ""):gsub("^natives/stm/", ""):gsub("%.mesh%.%d+$", ".mesh")
        local expected = table.concat({"art/model/character",family,set,variant,"2",body .. ".mesh"},"/")
        return path == expected
    end
    -- 旧补偿只改变匹配结论和说明。原生其余返回值沿用作者的判定。
    local function prefer_proven_source(actor, body, fbx, result, reason, ...)
        if result == false and type(reason) == "string" and reason:match("^body %d+/%d+ bones$") then
            local ok, confirmed = pcall(fits_source, actor, body, fbx)
            if ok and confirmed then return true, reason .. "; worn source mesh matches", ... end
        end
        return result, reason, ...
    end
    local function check(actor, body, fbx)
        return prefer_proven_source(actor, body, fbx, fit(actor, body, fbx))
    end
    if debug.setupvalue(update, slot, check) ~= "cbs_fits" then return end
    return function()
        local _, current = debug.getupvalue(update, slot)
        if current == check then debug.setupvalue(update, slot, fit) end
    end
end

function Module.new(env, changed, keep_stock_skeleton)
    local debug = env.debug
    local roots = {}
    local profiles = setmetatable({}, {__mode = "k"})
    local cached = setmetatable({}, {__mode = "k"})
    local aliases = setmetatable({}, {__mode = "k"})
    local actors = setmetatable({}, {__mode = "k"})
    local retired_outfits = setmetatable({}, {__mode = "k"})
    local restore_helpers, worn_key
    local owner, slot, original, wrapped, close_cbs_fit, policy
    local hide_slot, hide_original, hide_wrapped
    local setter_slot, setter_original, setter_wrapped
    local updating, kept_stock
    local observer = {}

    local function forget_replaced_face(actor)
        local face = actor.root and actor.root:call("getPartsObject", 935285574)
        if face and address(face) ~= actor.face_addr then actor.face_addr = nil end
    end

    local function publish(actor, source, lbs)
        local root, region = rawget(actor, "go"), rawget(actor, "root")
        local row = roots[address(root)]
        if not row or row.id ~= actor.nid or row.generation ~= actor.ngen or not region then return end
        local before = profiles[row]
        local previous = before and before.data
        local data
        if lbs then
            -- 普通 LBS 只以同一实例已挂上的原生骨架为准，别把同槽未使用的 CBS 脸配置带过来。
            local holder = actor.cs and actor.cs:call("get_SkeletonResourceHandle")
            if holder and same_skeleton_path(holder:call("get_ResourcePath"), source.skel) then
                data = data_for(source, aliases[actor], true)
                if data then data.BindFace = false end
            end
        else
            -- 面部资源晚到会让 UBS 继续重试。骨架已经挂好时仍可公布本轮选中的来源。
            if not actor.applied then
                local holder = actor.cs and actor.cs:call("get_SkeletonResourceHandle")
                if not source.skel or not holder or holder:call("get_ResourcePath") ~= source.skel then return end
            end
            if type(source.cfg) == "string" then data = data_for(source, aliases[actor]) end
        end
        local part = region:call("getPartsObject", CHEST)
        local chest = address(part)
        if not chest then
            if lbs and before then
                profiles[row] = nil
                changed(root, before.part, previous, nil)
            end
            return
        end
        -- 新来源没有显隐配置时，作者不会登记新脸。只在本次 WMP 换装时撤销已换掉的旧脸，
        -- 否则监听器会把同一角色反复判为刚刚重建，写回服装骨架。
        if actor.face_addr and not source.t then
            local api = env.WildsMakeoverProject
            if api and api.owns_npc_outfit and api.owns_npc_outfit(root, part:call("get_Name")) then
                forget_replaced_face(actor)
            end
        end
        -- 已结算的作者来源只探测一次。来源、骨架重挂、角色代际变化会重新认证。
        if not lbs or data or actor.applied then
            cached[actor] = {source = source, id = row.id, generation = row.generation, applied = actor.applied, lbs = lbs}
        end
        if before and before.chest == chest and before.lbs == lbs and same_data(previous, data) then
            before.source, before.region, before.skeleton = source, region, actor.cs
            return
        end
        profiles[row] = data and {chest = chest, part = part, name = part:call("get_Name"),
            actor = actor, data = data, lbs = lbs, source = source, region = region, skeleton = actor.cs} or nil
        if data or previous then changed(root, part, previous, data) end
    end

    local function current_chest(actor)
        return actor.root and actor.root:call("getPartsObject", CHEST)
    end

    local function keep_native_outfit(actor, retired)
        if actor.applied == retired.key and actor.worn == retired.worn and not actor.dirty then
            return true
        end
        local ok, stale = pcall(function()
            local chest = current_chest(actor)
            return chest and retired.is_current() and chest:call("get_Name") == retired.chest_name
                and worn_key(actor) == retired.worn
        end)
        if not ok or not stale then
            retired_outfits[actor] = nil
            if actor.applied == retired.key then actor.applied, actor.worn = nil, nil end
            return false
        end
        actor.applied, actor.worn, actor.dirty = retired.key, retired.worn, false
        return true
    end

    local function connect(native, can_observe)
        if not debug or not debug.getinfo or not debug.getupvalue then return end
        local depth = 2
        while true do
            local info = debug.getinfo(depth, "Sf")
            if not info then return end
            if author_source(info) then
                local index = 1
                while true do
                    local key, update = debug.getupvalue(info.func, index)
                    if not key then break end
                    if key == "update_actor" and type(update) == "function"
                        and author_source(debug.getinfo(update, "S")) then
                        -- 使用已确认的作者更新函数所持设置表。开关由作者维护，不另读文件。
                        local settings = upvalue(debug, info.func, "settings") or upvalue(debug, update, "settings")
                        if type(settings) == "table" then policy = settings end
                        if not can_observe or not debug.setupvalue then return end
                        local helpers = {}
                        for i = 1, 255 do
                            local name, helper = debug.getupvalue(update, i)
                            if not name then break end
                            if (name == "set_feet" or name == "clear_bind") and type(helper) == "function"
                                and author_source(debug.getinfo(helper, "S")) then helpers[name] = helper end
                        end
                        local function observe(actor)
                            local row = roots[address(rawget(actor, "go"))]
                            if row and row.id == actor.nid and row.generation == actor.ngen then
                                actors[row] = actor
                                local retired = retired_outfits[actor]
                                if retired and keep_native_outfit(actor, retired) then return end
                            end
                            local result
                            if setter_wrapped and row and actors[row] == actor then
                                local previous, kept, face_address = updating, kept_stock, actor.face_addr
                                updating, kept_stock = actor, false
                                local ok
                                ok, result = pcall(update, actor)
                                local preserved = kept_stock
                                updating, kept_stock = previous, kept
                                if not ok then error(result, 0) end
                                if preserved and face_address and actor.face_addr == face_address then
                                    pcall(forget_replaced_face, actor)
                                end
                            else
                                result = update(actor)
                            end
                            local source, prior = rawget(actor, "src"), cached[actor]
                            if type(source) == "table" and
                                (not prior or prior.source ~= source or prior.id ~= actor.nid
                                    or prior.generation ~= actor.ngen or prior.lbs and prior.applied ~= actor.applied) then
                                local lbs = ordinary_lbs(actor, source)
                                if prior or type(source.cfg) == "string" or lbs then
                                    pcall(publish, actor, source, lbs)
                                end
                            end
                            return result
                        end
                        if debug.setupvalue(info.func, index, observe) == key then
                            owner, slot, original, wrapped = info.func, index, update, observe
                            restore_helpers = helpers.set_feet and helpers.clear_bind and helpers or nil
                            local read_worn = upvalue(debug, update, "worn_key")
                            if type(read_worn) == "function" and author_source(debug.getinfo(read_worn, "S")) then
                                worn_key = read_worn
                            end
                            close_cbs_fit = install_cbs_fit(env, native, debug, update)
                            if keep_stock_skeleton then
                                local setter, setter_index = upvalue(debug, update, "set_if_needed")
                                if type(setter) == "function" and author_source(debug.getinfo(setter, "S")) then
                                    local function keep(kind, component, path, ...)
                                        if updating and kind == "skel" and same_skeleton_path(path, updating.own_skel) then
                                            local ok, owned = pcall(keep_stock_skeleton, updating, component)
                                            if ok and owned then kept_stock = true; return true end
                                        end
                                        return setter(kind, component, path, ...)
                                    end
                                    if debug.setupvalue(update, setter_index, keep) == "set_if_needed" then
                                        setter_original, setter_wrapped, setter_slot = setter, keep, setter_index
                                    end
                                end
                            end
                            local hide, hide_index = upvalue(debug, owner, "enforce_hide")
                            if type(hide) == "function" and author_source(debug.getinfo(hide, "S")) then
                                local function observe_hide(actor)
                                    local row = roots[address(actor.go)]
                                    if row and actors[row] == actor and actor.face_addr
                                        and tostring(actor.name):match("^NPC%d%d%d_%d%d_%d%d%d") then
                                        local face = actor.root and actor.root:call("getPartsObject", 935285574)
                                        -- UBS discards its journal on a replaced Face after
                                        -- enforcing the old spec. Do not hide that new Face.
                                        if face and address(face) ~= actor.face_addr then return 0 end
                                    end
                                    return hide(actor)
                                end
                                if debug.setupvalue(owner, hide_index, observe_hide) == "enforce_hide" then
                                    hide_slot, hide_original, hide_wrapped = hide_index, hide, observe_hide
                                end
                            end
                        end
                        return
                    end
                    index = index + 1
                end
            end
            depth = depth + 1
        end
    end

    function observer.scan(current, native)
        roots = current
        -- 这些入口用于 UBS 的独立配置功能。早期后端继续使用原有装配兼容。
        if not owner then
            local can_observe = type(native.config_names) == "function" and type(native.part_bones) == "function"
            if can_observe or policy == nil then
                policy = policy or false
                connect(native, can_observe)
            end
        end
    end

    function observer.get(root, chest)
        if not next(profiles) then return end
        local row = roots[address(root)]
        local record = profiles[row]
        if not record or record.actor.nid ~= row.id or record.actor.ngen ~= row.generation then return end
        if record.lbs and (record.source ~= record.actor.src or record.region ~= record.actor.root
            or record.skeleton ~= record.actor.cs or record.actor.go ~= root) then return end
        if record.chest == address(chest) then return record.data, record.part, record.name end
        -- 独立模型与龙人的 NPC Core 可能返回旧槽对象。以同一根节点实际消费的胸甲核对。
        local ok, actual = pcall(function() return record.actor.root:call("getPartsObject", CHEST) end)
        if ok and address(actual) == record.chest then return record.data, actual, record.name end
    end

    function observer.preserve(actor, original_path, mounted)
        aliases[actor] = {original = original_path, mounted = mounted}
    end

    local function current_actor(root)
        local row = roots[address(root)]
        local actor = row and actors[row]
        if actor and actor.nid == row.id and actor.ngen == row.generation
            and address(actor.go) == address(root) then return actor, row end
    end

    function observer.refresh(root, chest)
        if not restore_helpers or not worn_key then return "unavailable" end
        local actor, row = current_actor(root)
        if not actor or not actor.root then return "pending" end
        if not actor.applied or type(actor.worn) ~= "string" then return "already_pending" end
        local loaded = actor.root:call("getPartsObject", CHEST)
        if address(loaded) ~= address(chest) then return "pending" end
        local current = worn_key(actor)
        if not current then return "pending" end
        if current == actor.worn and not retired_outfits[actor] then return "unchanged" end
        retired_outfits[actor] = nil

        -- 普通 NPC 原地换装不会触发 UBS 的猎人和播片重建回调。
        -- 用作者自己的装备签名确认变化，仅让当前演员进入下一轮装配。
        restore_helpers.clear_bind(actor)
        actor.applied, actor.tasks, actor.doStart_pending, actor.dirty = nil, nil, nil, true
        actor.feet_j, actor.feet_vec = nil, nil
        local previous = profiles[row]
        profiles[row], cached[actor], aliases[actor] = nil, nil, nil
        if previous then changed(root, previous.part, previous.data, nil) end
        return "queued"
    end

    function observer.refresh_ready(root, chest)
        local actor = current_actor(root)
        if not actor or not actor.applied or not actor.root then return false end
        return address(actor.root:call("getPartsObject", CHEST)) == address(chest)
    end

    function observer.native_outfit_source(root, chest, skeleton)
        local actor = current_actor(root)
        if not actor or not worn_key or not actor.applied or actor.dirty
            or retired_outfits[actor] or address(actor.cs) ~= address(skeleton)
            or address(current_chest(actor)) ~= address(chest) then return end
        local source = actor.src
        if not source or not (source.kind == "cbs" or source.kind == "lbs" or source.kind == "ubs")
            or type(source.skel) ~= "string" or source.skel == "" then return end
        local current = worn_key(actor)
        if current and current == actor.worn then return source.skel end
    end

    function observer.original(root)
        if not restore_helpers then return nil, "ubs_restore_contract_unavailable" end
        return current_actor(root)
    end

    local function restore_materials(actor)
        local journal = actor.hidden
        if not journal or not next(journal) then return end
        local mesh_type = env.sdk.typeof("via.render.Mesh")
        local function visit(object)
            if object:call("get_Valid") ~= true then return end
            local mesh = object:call("getComponent(System.Type)", mesh_type)
            if mesh and mesh:call("get_Valid") == true then
                for i = 0, mesh:call("get_MaterialNum") - 1 do
                    local item = journal[address(mesh) .. ":" .. i]
                    if item and address(item[1]) == address(mesh) and item[2] == i then
                        if mesh:call("getMaterialsEnable", i) == false then
                            mesh:call("setMaterialsEnable", i, true)
                        end
                        assert(mesh:call("getMaterialsEnable", i) == true, "native material restore readback failed")
                    end
                end
            end
            local transform = object:call("get_Transform")
            local child = transform and transform:call("get_Child")
            while child do
                visit(child:call("get_GameObject"))
                child = child:call("get_Next")
            end
        end
        -- Discover live meshes from this root. Never invoke a retained journal's
        -- mesh: it can belong to a part already destroyed by native recreation.
        visit(actor.go)
    end

    function observer.restored(root, source, stock_body, original_input_current)
        local actor, row = current_actor(root)
        if not actor then return true end
        if not restore_helpers then return false, "ubs_restore_contract_unavailable" end
        local retired
        if not stock_body and original_input_current and worn_key then
            -- 原装输入已经没有装备胸甲时，Region 仍可能留着上一套装备。
            -- 保留作者的旧装备签名，避免其重建回调把已退出的外观重新挂回来。
            local ok, chest_name, worn = pcall(function()
                local chest = current_chest(actor)
                return chest and chest:call("get_Name"), worn_key(actor)
            end)
            if ok and type(chest_name) == "string" and chest_name ~= "" and type(worn) == "string" then
                retired = {key="wmp-native", chest_name=chest_name, worn=worn, is_current=original_input_current}
            end
        end
        restore_helpers.set_feet(actor, nil)
        restore_helpers.clear_bind(actor)
        -- The old watchdog can hide the new native head before this completion.
        -- Stop it first and undo only its writes on parts still under this root.
        actor.hide_spec, actor.tasks, actor.face_addr, actor.cook = nil, nil, nil, nil
        restore_materials(actor)
        actor.hidden, actor.hide_spec, actor.pose = {}, nil, nil
        actor.tasks, actor.doStart_pending = nil, nil
        retired_outfits[actor] = retired
        actor.worn = stock_body or retired and retired.worn
        actor.applied = stock_body and ("wmp-stock|" .. stock_body) or retired and retired.key
        actor.dirty = not stock_body and not retired
        actor.own_skel, actor.own_rig = source.path, source.rig and source.rig.path
        actor.src = {kind="own"}
        cached[actor], aliases[actor] = nil, nil
        local previous = profiles[row]
        profiles[row] = nil
        if previous and not stock_body then changed(root, previous.part, previous.data, nil) end
        return true
    end

    function observer.restore_pending(root)
        local actor = current_actor(root)
        return actor and (actor.feet ~= nil or actor.feet_zero ~= nil or actor.pose ~= nil or actor.bind ~= nil) or false
    end

    -- 无法读取开关时保持既有行为，不能从某次扫描碰巧没有 NPC 推断功能被关闭。
    function observer.npc_bones_enabled()
        return not policy or (rawget(policy, "NPC") ~= false and rawget(policy, "Enabled") ~= false)
    end
    function observer.available() return owner ~= nil end

    function observer.close()
        if close_cbs_fit then close_cbs_fit(); close_cbs_fit = nil end
        if owner then
            if setter_slot then
                local _, current = debug.getupvalue(original, setter_slot)
                if current == setter_wrapped then debug.setupvalue(original, setter_slot, setter_original) end
            end
            if hide_slot then
                local _, current = debug.getupvalue(owner, hide_slot)
                if current == hide_wrapped then debug.setupvalue(owner, hide_slot, hide_original) end
            end
            local _, current = debug.getupvalue(owner, slot)
            if current == wrapped then debug.setupvalue(owner, slot, original) end
        end
        owner, slot, original, wrapped, policy = nil, nil, nil, nil, nil
        hide_slot, hide_original, hide_wrapped = nil, nil, nil
        setter_slot, setter_original, setter_wrapped, updating, kept_stock = nil, nil, nil, nil, nil
        roots = {}
        restore_helpers, worn_key = nil, nil
        for _, cache in ipairs({profiles, cached, aliases, actors, retired_outfits}) do
            for key in pairs(cache) do cache[key] = nil end
        end
    end

    return observer
end

return Module
