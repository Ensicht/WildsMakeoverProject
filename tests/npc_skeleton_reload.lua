-- Run from the repository root: lua54 tests/npc_skeleton_reload.lua
local native_loadfile = loadfile
local function fixture(options)
    options = options or {}
    local next_address, now, depth = 0x1000, 0, 0
    local calls = { stages = 0, resources = 0, restore = 0, joints = 0, unsafe_paths = 0, backend_paths = 0,
        reference_reads = 0, reference_uses = 0, wrappers = 0, managed_checks = 0 }
    local native_reference = {{demand = -0.5}, {demand = -0.5}}
    local hooks, callbacks, actors, native_actors = {}, {}, {}, {}
    local function object(fields, methods)
        next_address = next_address + 0x10
        local value = { fields = fields or {}, methods = methods or {}, address = next_address, refs = 0 }
        function value:get_address() return self.address end
        if not options.no_reference_count then
            function value:get_reference_count() return options.reference_count or 2 end
        end
        function value:get_field(name) return self.fields[name] end
        function value:add_ref() self.refs = self.refs + 1 end
        function value:call(name, ...)
            if name == "get_address" then return self.address end
            local method = self.methods[name]
            if method then return method(self, ...) end
            error("method unavailable: " .. name)
        end
        function value:get_type_definition()
            return { get_full_name = function() return self.type_name or "via.GameObject" end }
        end
        return value
    end
    local function holder(path)
        return object({ path = path }, { get_ResourcePath = function(self)
            if options.backend_resource_path and self.fields.path:match("^BoneSystem/") then
                calls.unsafe_paths = calls.unsafe_paths + 1
                error("private holder path is not stable after assignment")
            end
            return self.fields.path
        end })
    end
    local function actor(id, fixed)
        local original = holder((options.adult_reference and "Art/Model/Character/" or "Art/Native/") .. id .. ".fbxskel")
        local motion = object({ ready = true, epoch = 1, count = 236 }, {
            get_JointsConstructed = function(self) return self.fields.ready end,
            get_SkeletonConstructCount = function(self) return self.fields.epoch end,
            get_JointCount = function(self) return self.fields.count end,
        })
        local skeleton = object({ holder = original }, {
            get_SkeletonResourceHandle = function(self) return self.fields.holder end,
            set_SkeletonResourceHandle = function(self, value)
                assert(depth > 0, "restore escaped native global frame")
                calls.restore = calls.restore + 1
                self.fields.holder = value
            end,
            applyCustomJoint = function()
                assert(depth > 0, "applyCustomJoint escaped native global frame")
                calls.joints = calls.joints + 1
                if not options.restore_pending then
                    motion.fields.epoch, motion.fields.count = motion.fields.epoch + 1, 236
                end
            end,
        })
        local chest = object({ name = "native_chest" }, {
            get_Name = function(self) return self.fields.name end, get_Valid = function() return true end })
        local root = object({ name = id }, { get_Name = function(self) return self.fields.name end })
        local ik
        if options.ik then
            ik = object({ready=true}, {
                get_GameObject=function() return root end,
                get_IkLeg2Asset=function(self) return self.fields.holder end,
                get_Setuped=function(self) return self.fields.ready end,
                ["set_IkLeg2Asset(via.motion.IkLeg2ResourceHolder)"]=function(self,value)
                    assert(depth>0,"IK write escaped the native global frame")
                    calls.ik_restore=(calls.ik_restore or 0)+1
                    self.fields.holder=value
                    self.fields.ready=false
                end,
            })
        end
        local legacy_chest = options.stale_chest and object({name='ch03_035_0012'},
            {get_Name=function(self) return self.fields.name end})
        local character = object({ _NpcID = id }, {
            get_GameObject = function() return root end,
            getParts = not options.chest_via_creator and function() return legacy_chest or chest end or nil,
        })
        -- Alma's real root carries HunterCharacter, not NpcCharacter. The NPC
        -- identity still comes from NpcManager -> NpcAccessor.
        character.type_name = fixed == 1 and "app.HunterCharacter" or "app.NpcCharacter"
        local rig
        if options.adult_reference then
            local context = object({Species = 0, SkeletonType = 1})
            character.methods.get_NpcContext = function() return context end
            local transform = object()
            root.methods.get_Transform = function() return transform end
            rig = object({}, {get_IkCalcType = function() return 3 end})
        end
        if options.chest_tree then
            local child=object({}, {get_GameObject=function() return chest end,
                get_Child=function() end,get_Next=function() end})
            local transform=object({}, {get_Child=function() return child end})
            root.methods.get_Transform=function() return transform end
            chest.methods.get_Transform=function() return child end
        end
        root.methods["getComponent(System.Type)"] = function(_, name)
            return ({ ["via.motion.Motion"] = motion, ["via.motion.CustomSkeleton"] = skeleton,
                ["via.motion.RetargetRig"] = rig, ["via.motion.IkLeg2"] = ik,
                [character.type_name] = character })[name]
        end
        local input = object()
        local controller = object({ _Owner = root, _VisualSetting = input, _IsDestroy = false })
        local mesh, old_mesh
        if options.avm then
            local names = {"black", "white", "ribbon"}
            mesh = object({enabled=true, ready=true, materials={black=true,white=false,ribbon=true}}, {
                ["get_MeshReady()"]=function(self) return self.fields.ready end,
                ["get_MaterialReady()"]=function(self) return self.fields.ready end,
                get_MaterialNum=function() return #names end,
                getMaterialName=function(_,index) return names[index+1] end,
                getMaterialsEnable=function(self,index) return self.fields.materials[names[index+1]] end,
                setMaterialsEnable=function(self,index,value)
                    if not self.fields.blocked then self.fields.materials[names[index+1]]=value end
                end,
                get_Enabled=function(self) return self.fields.enabled end,
                set_Enabled=function(self,value) self.fields.enabled=value end,
            })
            chest.methods["getComponent(System.Type)"]=function(_,kind) if kind=="via.render.Mesh" then return mesh end end
            if legacy_chest then
                old_mesh = object({enabled=true,ready=true,materials={black=true,white=false,ribbon=true}},mesh.methods)
                legacy_chest.methods["getComponent(System.Type)"]=function(_,kind)
                    if kind=="via.render.Mesh" then return old_mesh end
                end
            end
            controller.methods["isBodyReady()"]=function() return true end
            controller.methods["get_IsEnd()"]=function() return true end
        end
        local chest_creator = object({_Object=chest,_VisualSetting=input},
            {["get_IsReady()"] = function() return true end})
        local creators = {get_size=function() return 6 end,
            get_element=function(_,slot) if slot==1 then return chest_creator end end}
        local hunter_creator = object({_ArmorCreator=creators})
        if options.stock then controller.fields._HunterEquipCreator = hunter_creator end
        local entity = object({}, { get_VisualController = function() return controller end })
        local accessor = object({ character = character }, {
            get_NpcEntity = function() return entity end,
            get_Character = function(self) return self.fields.character end,
        })
        local info = object({}, {
            get_CharacterValid = function() return true end, get_NpcAccessor = function() return accessor end,
        })
        local result = { root = root, character = character, chest = chest, motion = motion,
            skeleton = skeleton, original = original, original_path = original.fields.path,
            controller = controller, input = input, info = info, accessor = accessor, id = id,
            chest_creator = chest_creator, hunter_creator = hunter_creator, mesh = mesh, old_mesh = old_mesh, ik=ik }
        actors[fixed] = result
        return result
    end
    local alma, nata = actor("NPC102_00_001", 1), actor("NPC101_00_003", 2)
    local manager = object({}, { ["findNpcInfo_NpcId(app.NpcDef.ID_Fixed)"] = function(_, id)
        return actors[id] and actors[id].info
    end })
    local env = setmetatable({}, { __index = _G })
    env._G = env
    env.os = { clock = function() return now end, date = os.date }
    env.Vector3f = { new = function(x,y,z) return {x=x,y=y,z=z} end }
    env.package = { loadlib = function() return nil end }
    env.WMPStaticSession = { with_global_frame = function(callback)
        if options.reject_scope then return nil, "test_scope_rejected" end
        depth = depth + 1
        local result = table.pack(pcall(callback))
        depth = depth - 1
        if not result[1] then error(result[2], 0) end
        return table.unpack(result, 2, result.n)
    end }
    if options.no_scope then env.WMPStaticSession = nil end
    env.sdk = {
        find_type_definition = function(name)
            if name == "app.NpcCharacter" then return { get_method = function(_, method) return method end } end
            if options.adult_reference and (name == "app.NpcDef.SPECIES" or name == "app.NpcDef.SKELETON_TYPE") then
                return {get_field = function(_, field)
                    local value = ({HUMAN = 0, HUMAN_ADL = 1, HUMAN_CLD = 2, HUMAN_OLD = 3,
                        RYUJIN_NML = 4, RYUJIN_SML = 5})[field]
                    return value and {get_data = function() return value end}
                end}
            end
        end,
        typeof = function(name) return name end,
        get_native_singleton = function() end,
        get_managed_singleton = function(name)
            if name == "app.NpcManager" and not options.manager_missing then return manager end
        end,
        hook = function(method, pre) hooks[method] = pre end,
        to_int64 = function(value) if type(value) == "number" then return value end end,
        to_managed_object = function(value)
            calls.wrappers = calls.wrappers + 1
            if type(value) == "number" then return native_actors[value] end
            return value
        end,
        is_managed_object = function(value)
            calls.managed_checks = calls.managed_checks + 1
            return value ~= nil and value.valid ~= false
        end,
        create_resource = function(kind, path)
            assert(depth > 0, "snapshot allocation escaped native global frame")
            assert(kind == "via.motion.SkeletonResource" or (options.ik and kind=="via.motion.IkLeg2Resource"))
            calls.resources = calls.resources + 1
            return { create_holder_global = function(_, holder_type)
                assert(holder_type == kind .. "Holder")
                return holder(path)
            end }
        end,
    }
    env.json = { load_file = function(path)
        if path:find("Skeleton/Config.json", 1, true) then
            return { auto_sync_armor_variant = options.avm ~= nil, inspect_interval = options.inspect_interval or 0.1 }
        end
        if path:find("BoneSystemIndex.json", 1, true) then
            return { body_ids = { "ch03_034_0012", "ch03_035_0012" } }
        end
        if path:match("BoneSystem/ch03_%d+_%d+.json$") then return { FbxPath = "Test", Enable = true } end
    end, dump_file = function() return true end, load_string=function(path)
        if path=="WildsMakeoverProject/Settings.json" then return options.avm.settings end
        return options.avm.config
    end }
    env.fs = { glob = function() return {} end, create_directory = function() end, read=function(path)
        if options.avm and (path=="WildsMakeoverProject/Settings.json" or path:match("^ArmorVariantManager/")) then return path end
    end }
    env.log = { info = function() end, error = function() end, warn = function() end }
    env.re = setmetatable({}, { __index = function(_, name)
        return function(...)
            local key = name == "on_application_entry" and select(1, ...) or name
            local callback = select(select("#", ...), ...)
            callbacks[key] = callback
        end
    end })
    env.loadfile = function(path, mode, child)
        path = path:gsub("^reframework/autorun/WildsMakeoverProject/", "src/runtime/")
        if options.adult_reference and path == "src/runtime/NpcAdultLegResource.lua" then
            return function()
                local module = assert(native_loadfile(path, mode, child or env))()
                module.reference = function(transform)
                    assert(transform)
                    calls.reference_reads = calls.reference_reads + 1
                    return native_reference
                end
                module.new = function()
                    return function(data, _, eligible, reference)
                        assert(eligible() and reference() == native_reference,
                            "reload lost the original adult leg reference")
                        calls.reference_uses = calls.reference_uses + 1
                        return data
                    end
                end
                return module
            end
        end
        return native_loadfile(path, mode, child or env)
    end
    local backend = { initialize_skeleton = function() end, fix_bone = function() end, load_data = function() end }
    if options.avm then backend.new_variant_pass=assert(native_loadfile("src/runtime/VariantPass.lua"))().new end
    if options.refresh_outfit then
        function backend.refresh_outfit(root,chest)
            assert(depth>0 and root==nata.root and chest==nata.chest)
            calls.refreshes=(calls.refreshes or 0)+1
            return "queued"
        end
        function backend.outfit_refresh_ready(root,chest)
            assert(depth>0 and root==nata.root and chest==nata.chest)
            return options.author_ready==true
        end
    end
    if options.policy then backend.npc_bones_enabled=function() return options.policy.enabled end end
    function backend.apply_skeleton(candidate, _, skeleton, _, data)
        assert(depth > 0, "requested bone stage escaped native global frame")
        calls.stages = calls.stages + 1
        -- Stock BoneSystem may mutate the current holder in place.
        if not options.no_write then
            skeleton.fields.holder.fields.path = options.stock and backend.resource_path(data) or "BoneSystem/Test.fbxskel"
        end
        if options.rebuild_pending then
            for _, value in pairs(actors) do
                if value.root == candidate.obj then value.motion.fields.ready = false end
            end
        elseif not options.epoch_pending then
            for _, value in pairs(actors) do
                if value.root == candidate.obj then
                    value.motion.fields.epoch, value.motion.fields.count = value.motion.fields.epoch + 1, 228
                end
            end
        end
        return true, "test_stage_ok"
    end
    if options.stock then
        backend.resource_path = function(data)
            return (data.FbxPath:match('^WMP_') and 'WMPSkeleton/' or 'BoneSystem/') .. data.FbxPath .. '.fbxskel'
        end
    end
    if options.ubs then
        backend.outfit_profile = function(root, chest)
            if options.ubs_chest and root == nata.root and chest == nata.chest then
                local current = options.ubs_chest == "current"
                local path = options.ubs_chest ~= "visibility_only" and "UBSAuthor" or nil
                return {FbxPath=path, Enable=true, ubs_selected=true, HideHair=path==nil},
                    (current or not path) and chest or alma.chest, "custom_author_breastplate"
            end
        end
    end
    if options.stock_motion then
        backend.prepare_stock = function()
            return options.stock_motion, 'waiting_for_native_pose_cleanup'
        end
    end
    if options.ubs_restore then
        backend.capture_original = function(root)
            assert(depth > 0, "UBS baseline capture escaped native global frame")
            calls.captures = (calls.captures or 0) + 1
            for _, value in pairs(actors) do
                if value.root == root then return {path=value.original_path} end
            end
        end
        backend.restore_original = function(root, motion, skeleton, source, task)
            assert(depth > 0, "UBS restore escaped native global frame")
            assert(source.path:match("^Art/Native/"), "female author skeleton became the original")
            if not task.backend_restoring then
                task.backend_restoring = true
                skeleton.fields.holder = holder(source.path)
                motion.fields.epoch, motion.fields.count = motion.fields.epoch + 1, 236
                return "pending", "waiting_for_native_joint_construction"
            end
            return "ready", "native_restored", source.path
        end
    end
    if options.backend_resource_path then
        backend.skeleton_path = function(skeleton)
            calls.backend_paths = calls.backend_paths + 1
            return skeleton.fields.holder.fields.path
        end
    end
    assert(native_loadfile("src/runtime/Skeleton.lua", "t", env))(backend)
    local service = env.WMPSkeleton
    assert(service.install_identity({ fixed = { ["1"] = alma.id, ["2"] = nata.id },
        runtime = { ["1"] = alma.id, ["2"] = nata.id } }))
    local function tick(natural_update, elapsed)
        now = now + (elapsed or 0.2)
        if natural_update ~= false then
            for _, value in pairs(actors) do
                local argument = value.character
                if options.native_updates then
                    argument = value.character.address + (options.pointer_offset or 0)
                    native_actors[argument] = value.character
                end
                hooks.update({ [2] = argument })
            end
        end
        callbacks.UpdateMotion()
    end
    local function declare_chest(input, outfit, instantiate)
        local family, id, sub = outfit:match("^(ch0[23])_(%d%d%d)_(%d%d%d)2$")
        if input.fields._Gender == nil then input.fields._Gender = family == "ch03" and 1 or 0 end
        local data = object({_IsInstantiate = instantiate, _ArmorID = tonumber(id), _ArmorSubID = tonumber(sub)})
        local parts = {get_size=function() return 6 end,
            get_element=function(_, slot) if slot == 1 then return data end end}
        input.fields._HunterEquipData=object({_ArmorData=object({_ArmorParts=parts})})
    end
    local function request(value, outfit, revision, npc_id)
        local input = value.controller.fields._VisualSetting
        if outfit or options.stock then
            value.controller.fields._HunterEquipCreator = value.hunter_creator
            value.chest_creator.fields._VisualSetting=input
            if outfit and not input.fields._HunterEquipData then declare_chest(input, outfit, true) end
        else
            value.controller.fields._HunterEquipCreator = nil
        end
        return { npc_id = npc_id or value.id, root = string.format("%x", value.root.address),
            input = string.format("%x", value.controller.fields._VisualSetting.address),
            outfit = outfit, revision = revision }
    end
    local function status(req)
        local ok, _, value = service.npc_reload_status(req)
        assert(ok)
        return value
    end
    return { alma = alma, nata = nata, service = service, backend = backend, calls = calls,
        tick = tick, request = request, status = status, object = object, declare_chest = declare_chest,
        -- 模拟游戏原生更新的独立作用域。只在没有显式重建请求时使用。
        natural_tick = function() return env.WMPStaticSession.with_global_frame(tick) end }
end

-- Cancelling a retired frontend ticket must not affect the replacement.
-- A missing frontend also cannot leave the private host doing work forever.
for _, options in ipairs({{stock=true}, {stock=true,ubs=true,ubs_restore=true}}) do
    local f=fixture(options)
    f.nata.chest.fields.name='ch03_008_0012'
    f.nata.controller.fields._VisualSetting=f.object({_Gender=1})
    local old=f.request(f.nata,'ch03_008_0012',1)
    local current=f.request(f.nata,'ch03_008_0012',2)
    assert(f.service.npc_reload(old))
    assert(f.service.npc_reload(current))
    local ok,why=f.service.npc_reload_cancel(old)
    assert(ok and why=='request_superseded' and f.status(current).status=='queued')
    ok,why=f.service.npc_reload_cancel(current)
    assert(ok and why=='request_cancelled')
    f.tick(false)
    assert(f.calls.stages==0 and f.status(current).status=='superseded')
    assert(f.service.npc_reload(current))
    f.tick(false)
    assert(f.calls.stages==0 and f.status(current).status=='superseded',
        "repeating an expired receipt queued it again")
    local expiring=f.request(f.nata,'ch03_008_0012',3)
    options.manager_missing=true
    assert(f.service.npc_reload(expiring))
    f.tick(false)
    assert(f.status(expiring).status=='bone_pending')
    for _=1,80 do f.tick(false) end
    assert(f.calls.stages==0 and f.status(expiring).reason=='npc_reload_expired')
end

-- An equipped vanilla set has no BS index row. It must replace the last mod
-- skeleton with the requested physique, then preserve the true native inverse.
for _, options in ipairs({{stock=true}, {stock=true, ubs=true, ubs_restore=true}}) do
    local f = fixture(options)
    local function apply(outfit, gender, revision)
        f.nata.chest.fields.name = outfit
        f.nata.controller.fields._VisualSetting = f.object({_Gender=gender})
        local req = f.request(f.nata, outfit, revision)
        assert(f.service.npc_reload(req)); f.tick()
        assert(f.status(req).status == 'ready', f.status(req).reason)
        return f.status(req).path
    end
    assert(apply('ch03_034_0012', 1, 1) == 'BoneSystem/Test.fbxskel')
    assert(apply('ch03_008_0012', 1, 2) == 'WMPSkeleton/WMP_StockHumanFemale.fbxskel',
        'ordinary female equipment retained the prior mod skeleton')
    assert(apply('ch02_008_0012', 0, 3) == 'WMPSkeleton/WMP_StockHumanMale.fbxskel')
    assert(apply('ch03_035_0012', 1, 4) == 'BoneSystem/Test.fbxskel')
    assert(apply('ch03_008_0012', 1, 5) == 'WMPSkeleton/WMP_StockHumanFemale.fbxskel')
    f.nata.chest.fields.name = 'native_chest'
    local cancel = f.request(f.nata, nil, 6)
    assert(f.service.npc_reload(cancel)); f.tick(); f.tick()
    assert(f.status(cancel).status == 'native_restored', f.status(cancel).reason)
    assert(f.nata.skeleton.fields.holder.fields.path == f.nata.original_path)
end
-- Static first adoption has real HunterEquip creators while the legacy
-- NpcCharacter.getParts(1) accessor can still have no chest at all.
for _, options in ipairs({{stock=true,chest_via_creator=true},
    {stock=true,chest_via_creator=true,ubs=true,ubs_restore=true},
    {stock=true,stale_chest=true}, {stock=true,stale_chest=true,ubs=true,ubs_restore=true}}) do
    local f=fixture(options)
    f.nata.chest.fields.name='ch03_008_0012'
    f.nata.controller.fields._VisualSetting=f.object({_Gender=1})
    local req=f.request(f.nata,'ch03_008_0012',1)
    assert(f.service.npc_reload(req)); f.tick()
    assert(f.status(req).status=='ready', f.status(req).reason)
    assert(f.status(req).path=='WMPSkeleton/WMP_StockHumanFemale.fbxskel')
end
-- The numeric slot is authoritative even if an author changed the prefab root.
-- A stale creator or an input which has a different slot, sex or enable flag is rejected.
for _, use_ubs in ipairs({false, true}) do
    for _, test in ipairs({
        {name="mh03_054_0002", outfit="ch03_054_0002"},
        {name="ch03_069_00x2", outfit="ch03_069_0012"},
        {name="ch03_RRBunny_0002", outfit="ch03_001_0012"},
        {name="ch03_RRClerk_0002", outfit="ch03_002_0012"},
        {name="male_outfit_root", outfit="ch02_054_0002"},
        {name="ch03_054_0002", outfit="ch03_054_0002", declared="ch03_055_0002", rejected=true},
        {name="ch03_054_0002", outfit="ch03_054_0002", declared="ch03_054_0012", rejected=true},
        {name="ch03_054_0002", outfit="ch03_054_0002", gender=0, rejected=true},
        {name="ch03_054_0002", outfit="ch03_054_0002", disabled=true, rejected=true},
        {name="ch03_054_0002", outfit="ch03_054_0002", stale=true, rejected=true},
    }) do
        local f=fixture({stock=true,chest_via_creator=true,ubs=use_ubs,ubs_restore=use_ubs})
        f.nata.chest.fields.name=test.name
        local input = f.object({_Gender=test.gender})
        f.nata.controller.fields._VisualSetting=input
        f.declare_chest(input, test.declared or test.outfit, not test.disabled)
        local request=f.request(f.nata,test.outfit,1)
        if test.stale then f.nata.chest_creator.fields._VisualSetting=f.object({_Gender=1}) end
        assert(f.service.npc_reload(request)); f.tick()
        local result=f.status(request)
        if test.rejected then
            assert(result.status~='ready' and f.calls.stages==0, test.name)
        else
            local prefix = test.outfit:sub(1, 4) == "ch03" and "Female" or "Male"
            assert(result.status=='ready' and result.path=='WMPSkeleton/WMP_StockHuman'..prefix..'.fbxskel',
                test.name..": "..tostring(result.reason))
        end
    end
end

-- UBS can select a standalone profile for a renamed Chest which has no CBS index row.
-- A profile returned for a different part must not authorize that skeleton.
for _, selection in ipairs({"current", "stale", "visibility_only"}) do
    local f = fixture({stock=true, chest_via_creator=true, ubs=true, ubs_chest=selection})
    f.nata.chest.fields.name = "custom_author_breastplate"
    local request = f.request(f.nata, "ch03_054_0002", 1)
    assert(f.service.npc_reload(request)); f.tick()
    local status = f.status(request)
    local expected = selection == "current" and "BoneSystem/UBSAuthor.fbxskel"
        or "WMPSkeleton/WMP_StockHumanFemale.fbxskel"
    assert(status.status == "ready" and status.path == expected, status.reason)
end

-- Author re-selection must get a turn before the stock stage tries to
-- settle the missing UBS profile. Each exact ticket wakes the actor once.
do
    local options={stock=true,chest_via_creator=true,refresh_outfit=true}
    local f=fixture(options)
    f.nata.chest.fields.name='ch03_008_0012'
    f.nata.controller.fields._VisualSetting=f.object({_Gender=1})
    f.tick()
    assert(not f.calls.refreshes and f.calls.stages==0)
    local request=f.request(f.nata,'ch03_008_0012',1)
    assert(f.service.npc_reload(request)); f.tick(); f.tick()
    assert(f.status(request).reason=='waiting_for_ubs_outfit_selection')
    assert(f.calls.refreshes==1 and f.calls.stages==0)
    options.author_ready=true
    f.tick()
    assert(f.status(request).status=='ready' and f.calls.refreshes==1 and f.calls.stages==1)
end

-- An active author profile needs no legacy getParts or transform scan
-- after the exact current HunterEquipCreator has proved the outfit.
do
    local author=fixture({stock=true,chest_via_creator=true})
    for _=1,20 do author.tick() end
    assert(author.service.performance.session_unmatched_cached>0)
    author.nata.chest.fields.name='custom_author_breastplate'
    author.nata.controller.fields._VisualSetting=author.object({_Gender=1})
    local request=author.request(author.nata,'ch03_035_0012',1)
    assert(author.service.npc_reload(request)); author.tick()
    local receipt=author.status(request)
    assert(receipt.status=='ready' and receipt.path=='BoneSystem/Test.fbxskel', receipt.reason)
    assert(author.service.performance.auto_hits>0 and author.service.performance.auto_fallback_hits==0)
end
do
    local author=fixture({stock=true,chest_via_creator=true,chest_tree=true})
    author.nata.chest.fields.name='ch03_035_0012'
    local resolved=author.service.resolve_target(author.nata.character,author.nata.root,{})
    assert(resolved and resolved.body_id=='ch03_035_0012' and author.service.performance.auto_fallback_hits>0,
        'natural discovery lost its existing transform fallback')
end
for _, stale in ipairs({'input','ready','object'}) do
    local f=fixture({stock=true,chest_via_creator=true})
    f.nata.chest.fields.name='ch03_008_0012'
    f.nata.controller.fields._VisualSetting=f.object({_Gender=1})
    local req=f.request(f.nata,'ch03_008_0012',1)
    if stale=='input' then f.nata.chest_creator.fields._VisualSetting=f.object({_Gender=1})
    elseif stale=='ready' then f.nata.chest_creator.methods['get_IsReady()']=function() return false end
    else f.nata.chest_creator.fields._Object=f.object() end
    assert(f.service.npc_reload(req)); f.tick()
    assert(f.status(req).status~='ready' and f.calls.stages==0,
        'stock fallback accepted an old or unfinished live creator: '..stale)
end
for _, options in ipairs({{stock=true,no_write=true}, {stock=true,epoch_pending=true}}) do
    local f=fixture(options)
    f.nata.chest.fields.name='ch03_008_0012'
    f.nata.controller.fields._VisualSetting=f.object({_Gender=1})
    local req=f.request(f.nata,'ch03_008_0012',1)
    assert(f.service.npc_reload(req)); f.tick()
    assert(f.status(req).status~='ready', 'ordinary stock target bypassed skeleton readback/construction')
end
local unrequested=fixture({stock=true})
unrequested.nata.chest.fields.name='ch03_008_0012'
unrequested.nata.controller.fields._VisualSetting=unrequested.object({_Gender=1})
unrequested.tick(); unrequested.tick()
assert(unrequested.calls.stages==0, 'stock fallback expanded ordinary scene discovery')
local mismatched=fixture({stock=true})
mismatched.nata.chest.fields.name='ch03_008_0012'
mismatched.nata.controller.fields._VisualSetting=mismatched.object({_Gender=0})
local bad=mismatched.request(mismatched.nata,'ch03_008_0012',1)
assert(mismatched.service.npc_reload(bad)); mismatched.tick()
assert(mismatched.status(bad).status~='ready' and mismatched.calls.stages==0,
    'stock fallback ignored the actual visual physique')
for _, options in ipairs({{stock=true,ubs=true,stock_motion='ready'},
    {stock=true,ubs=true,ubs_restore=true,stock_motion='pending'}}) do
    local f=fixture(options)
    f.nata.chest.fields.name='ch03_008_0012'
    f.nata.controller.fields._VisualSetting=f.object({_Gender=1})
    local req=f.request(f.nata,'ch03_008_0012',1)
    assert(f.service.npc_reload(req)); f.tick()
    local status=f.status(req)
    if options.ubs_restore then
        assert(status.status=='bone_pending' and status.reason=='waiting_for_native_pose_cleanup')
    else
        assert(status.status=='failed' and status.reason=='restore_baseline_unavailable')
    end
    assert(f.calls.stages==0, 'stock skeleton was committed before native motion restoration')
end

-- Explicit entry replacement must recover the native reference after the root
-- already carries a replacement. Neither backend may sample the modified joints.
for _, options in ipairs({{adult_reference = true}, {adult_reference = true, ubs = true, ubs_restore = true}}) do
    local reference = fixture(options)
    for revision, outfit in ipairs({'ch03_034_0012', 'ch03_035_0012', 'ch03_034_0012'}) do
        reference.alma.chest.fields.name = outfit
        reference.alma.controller.fields._VisualSetting = reference.object()
        local req = reference.request(reference.alma, outfit, revision)
        assert(reference.service.npc_reload(req)); reference.tick()
        assert(reference.status(req).status == 'ready', reference.status(req).reason)
    end
    assert(reference.calls.reference_reads == 1 and reference.calls.reference_uses == 3,
        'adult reference was resampled from a modified skeleton')
end

local f = fixture()
f.tick(); f.tick(); f.tick(); f.tick()
assert(f.calls.stages == 0)
assert(f.service.performance.session_unmatched_cache_hits > 0, "fixture did not reach the old unmatched-cache shortcut")
f.alma.chest.fields.name = "ch03_034_0012"
local first = f.request(f.alma, "ch03_034_0012", 1)
assert(f.service.npc_reload(first))
assert(f.status(first).status == "queued" and f.calls.stages == 0)
f.tick()
assert(f.status(first).status == "ready", f.status(first).reason)
assert(f.calls.stages == 1 and f.calls.resources == 1)
f.tick()
assert(f.calls.stages == 1, "completed target bypassed apply_once on later frames")
assert(f.alma.original.fields.path == "BoneSystem/Test.fbxskel", "fixture must reproduce in-place holder mutation")
assert(f.nata.skeleton.fields.holder.fields.path == f.nata.original_path, "unrelated actor changed")

-- Face-only reload of the same outfit reapplies against the new input and keeps the first baseline.
f.alma.controller.fields._VisualSetting = f.object()
local face = f.request(f.alma, "ch03_034_0012", 2)
assert(f.service.npc_reload(face)); f.tick()
assert(f.status(face).status == "ready" and f.calls.stages == 2 and f.calls.resources == 1)
assert(f.status(first).status == "superseded")

-- Another outfit on the same root must not overwrite the native baseline.
f.alma.chest.fields.name = "ch03_035_0012"
f.alma.controller.fields._VisualSetting = f.object()
local second = f.request(f.alma, "ch03_035_0012", 3)
assert(f.service.npc_reload(second)); f.tick()
assert(f.status(second).status == "ready" and f.calls.resources == 1)
f.service.set_enabled(false)
f.alma.chest.fields.name = "native_chest"
local cancel = f.request(f.alma, nil, 4)
assert(f.service.npc_reload(cancel)); f.tick()
assert(f.status(cancel).status == "native_restored", f.status(cancel).reason)
assert(f.alma.skeleton.fields.holder ~= f.alma.original, "inverse reused mutated original holder")
assert(f.alma.skeleton.fields.holder.fields.path == f.alma.original_path)
assert(f.calls.restore == 1 and f.calls.joints == 1)
local unmodified = f.request(f.nata, nil, 5, "NPC101_00_004")
assert(f.service.npc_reload(unmodified)); f.tick()
assert(f.status(unmodified).status == "native_unmodified", "Nata canonical alias did not resolve")

-- A reset may restart revision numbering. The latest request still replaces the previous batch.
f.service.set_enabled(true)
f.alma.chest.fields.name = "ch03_034_0012"
f.alma.controller.fields._VisualSetting = f.object()
local reset = f.request(f.alma, "ch03_034_0012", 1)
assert(f.service.npc_reload(reset)); f.tick()
assert(f.status(reset).status == "ready")
local stale = f.request(f.alma, "ch03_034_0012", 2)
assert(f.service.npc_reload(stale))
f.alma.controller.fields._VisualSetting = f.object()
local count = f.calls.stages
f.tick()
assert(f.status(stale).status == "superseded" and f.calls.stages == count)

local pending = fixture({ rebuild_pending = true })
pending.alma.chest.fields.name = "ch03_034_0012"
local rebuild = pending.request(pending.alma, "ch03_034_0012", 1)
assert(pending.service.npc_reload(rebuild)); pending.tick()
assert(pending.calls.stages == 1 and pending.status(rebuild).status == "bone_pending")
pending.alma.motion.fields.ready = true
pending.alma.motion.fields.epoch = pending.alma.motion.fields.epoch + 1
pending.tick()
assert(pending.status(rebuild).status == "ready" and pending.calls.stages == 1,
    "ready must wait for real joint construction without replaying a successful stage")

local epoch = fixture({ epoch_pending = true })
epoch.alma.chest.fields.name = "ch03_034_0012"
local epoch_request = epoch.request(epoch.alma, "ch03_034_0012", 1)
assert(epoch.service.npc_reload(epoch_request)); epoch.tick()
assert(epoch.status(epoch_request).status == "bone_pending", "old constructed=true was accepted before new joint epoch")
epoch.alma.motion.fields.epoch = epoch.alma.motion.fields.epoch + 1
epoch.tick()
assert(epoch.status(epoch_request).status == "ready")

local inverse = fixture({ restore_pending = true })
inverse.alma.chest.fields.name = "ch03_034_0012"
local inverse_outfit = inverse.request(inverse.alma, "ch03_034_0012", 1)
assert(inverse.service.npc_reload(inverse_outfit)); inverse.tick()
inverse.alma.chest.fields.name = "native_chest"
local inverse_request = inverse.request(inverse.alma, nil, 2)
assert(inverse.service.npc_reload(inverse_request)); inverse.tick()
assert(inverse.status(inverse_request).status == "restore_pending" and inverse.calls.restore == 1)
inverse.alma.motion.fields.epoch = inverse.alma.motion.fields.epoch + 1
inverse.tick()
assert(inverse.status(inverse_request).status == "restore_pending", "wrong joint count accepted as native")
inverse.alma.motion.fields.count = 236
inverse.tick()
assert(inverse.status(inverse_request).status == "native_restored" and inverse.calls.restore == 1)

local ignored = fixture({ no_write = true })
ignored.alma.chest.fields.name = "ch03_034_0012"
local ignored_request = ignored.request(ignored.alma, "ch03_034_0012", 1)
assert(ignored.service.npc_reload(ignored_request)); ignored.tick()
assert(ignored.calls.stages == 1 and ignored.status(ignored_request).status == "bone_pending",
    "a successful stock call without a matching skeleton readback was reported ready")

local foreign = fixture()
foreign.alma.chest.fields.name = "ch03_034_0012"
local dressed = foreign.request(foreign.alma, "ch03_034_0012", 1)
assert(foreign.service.npc_reload(dressed)); foreign.tick()
foreign.alma.skeleton.fields.holder.fields.path = "OtherMod/External.fbxskel"
local foreign_cancel = foreign.request(foreign.alma, nil, 2)
assert(foreign.service.npc_reload(foreign_cancel)); foreign.tick()
assert(foreign.status(foreign_cancel).status == "failed"
    and foreign.status(foreign_cancel).reason == "bone_resource_changed" and foreign.calls.restore == 0)

local component = fixture()
component.alma.chest.fields.name = "ch03_034_0012"
local owned = component.request(component.alma, "ch03_034_0012", 1)
assert(component.service.npc_reload(owned)); component.tick()
component.alma.motion.address = component.alma.motion.address + 1
local changed = component.request(component.alma, nil, 2)
assert(component.service.npc_reload(changed)); component.tick()
assert(component.status(changed).status == "failed"
    and component.status(changed).reason == "bone_components_changed" and component.calls.restore == 0)

-- The game can retain a root and publish new native bone components for its new visual input.
-- Both the old WMP holder and the original holder can be observed at that point.
for _, options in ipairs({{}, {ubs=true, ubs_restore=true}}) do
    for _, returns_native in ipairs({false, true}) do
        local rebuilt = fixture(options)
        local actor = rebuilt.alma
        actor.chest.fields.name = "ch03_034_0012"
        local equip = rebuilt.request(actor, actor.chest.fields.name, 1)
        assert(rebuilt.service.npc_reload(equip)); rebuilt.tick()
        assert(rebuilt.status(equip).status == "ready")
        actor.motion.address = actor.motion.address + 1
        actor.skeleton.address = actor.skeleton.address + 1
        actor.controller.fields._VisualSetting = rebuilt.object()
        if returns_native then
            actor.skeleton.fields.holder = rebuilt.object({path=actor.original_path}, {
                get_ResourcePath=function(self) return self.fields.path end,
            })
            actor.motion.fields.count = 236
        end
        actor.chest.fields.name = "native_chest"
        local restore = rebuilt.request(actor, nil, 2)
        assert(rebuilt.service.npc_reload(restore)); rebuilt.tick(); rebuilt.tick()
        local receipt = rebuilt.status(restore)
        assert(receipt.status == "native_restored", receipt.reason)
        assert(actor.skeleton.fields.holder.fields.path == actor.original_path)
        if options.ubs_restore then
            assert(rebuilt.calls.captures == 2, "UBS must re-capture the current components")
        elseif returns_native then
            assert(rebuilt.calls.restore == 0, "the renderer already restored the current skeleton")
        else
            assert(rebuilt.calls.restore == 1, "the retained WMP holder was not restored")
        end
    end
end

-- The native outfit rebuild can replace Motion while retaining our old IkLeg2 component.
-- Capture that exact owned write, never infer its owner from NpcIkLeg_Default alone.
for _, ubs in ipairs({false,true}) do
    for _, case in ipairs({"owned","native","foreign","new_component","unrecorded"}) do
        local f = fixture({ik=true,ubs=ubs,ubs_restore=ubs})
        local actor = f.alma
        local path = "@Motion/NPC/Decorate/IkLeg/NpcIkLeg_Ryujin.ikleg2"
        local applied = "Motion/NPC/Decorate/IkLeg/NpcIkLeg_Default.ikleg2"
        local function ik_holder(value)
            return f.object({path=value},{get_ResourcePath=function(self) return self.fields.path end})
        end
        actor.chest.fields.name = "ch03_034_0012"
        local equip = f.request(actor,actor.chest.fields.name,1)
        assert(f.service.npc_reload(equip)); f.tick()
        assert(f.status(equip).status=="ready")
        actor.ik.fields.holder=ik_holder(applied)
        if case~="unrecorded" then f.backend.record_npc_ik(actor.root,actor.ik,path,applied,true) end
        actor.motion.address=actor.motion.address+1
        actor.controller.fields._VisualSetting=f.object()
        assert(not not f.backend.owns_npc_ik(actor.root,actor.ik,applied)==(case~="unrecorded"))
        assert(not f.backend.owns_npc_ik(f.nata.root,actor.ik,applied),"foreign actor inherited an IK receipt")
        if case=="native" then actor.ik.fields.holder=ik_holder(path) end
        if case=="foreign" then actor.ik.fields.holder=ik_holder("OtherMod/External.ikleg2") end
        if case=="new_component" then actor.ik.address=actor.ik.address+1 end
        actor.chest.fields.name="native_chest"
        local restore=f.request(actor,nil,2)
        assert(f.service.npc_reload(restore)); f.tick(); f.tick()
        if case=="owned" then
            assert(f.status(restore).status=="restore_pending" and f.calls.ik_restore==1)
            f.tick(); f.tick()
            assert(f.status(restore).reason=="waiting_for_native_ik_setup" and f.calls.ik_restore==1)
            actor.ik.fields.ready=true
            f.tick()
            assert(f.status(restore).status=="native_restored" and f.calls.ik_restore==1)
            assert(actor.ik.fields.holder.fields.path==path)
            assert(not f.backend.owns_npc_ik(actor.root,actor.ik,applied))
        elseif case=="foreign" then
            assert(f.status(restore).status=="failed" and f.status(restore).reason=="native_ik_resource_changed")
            assert(not f.calls.ik_restore)
        else
            assert(f.status(restore).status=="native_restored" and not f.calls.ik_restore)
        end
    end
end

local different_character = fixture()
different_character.alma.chest.fields.name = "ch03_034_0012"
local wrong_root = different_character.object()
different_character.alma.accessor.fields.character = different_character.object({}, {
    get_GameObject = function() return wrong_root end,
})
local wrong_character_request = different_character.request(different_character.alma, "ch03_034_0012", 1)
assert(different_character.service.npc_reload(wrong_character_request)); different_character.tick(false)
assert(different_character.status(wrong_character_request).status == "superseded"
    and different_character.calls.stages == 0, "accessor character/root mismatch was accepted")

local rejected = fixture()
rejected.alma.root.fields.name = "MasterPlayer"
rejected.tick()
assert(rejected.service.performance.player_character_rejections > 0)
rejected.alma.root.fields.name = rejected.alma.id
rejected.alma.chest.fields.name = "ch03_034_0012"
local validated_npc = rejected.request(rejected.alma, "ch03_034_0012", 1)
assert(rejected.service.npc_reload(validated_npc)); rejected.tick()
assert(rejected.status(validated_npc).status == "ready", "validated NPC retained an old player-rejection cache")

for _, protected_type in ipairs({ "MasterPlayer", "app.PorterCharacter", "app.OtomoCharacter" }) do
    local protected = fixture()
    protected.alma.chest.fields.name = "ch03_034_0012"
    if protected_type == "MasterPlayer" then protected.alma.root.fields.name = protected_type
    else protected.alma.character.type_name = protected_type end
    local protected_request = protected.request(protected.alma, "ch03_034_0012", 1)
    assert(protected.service.npc_reload(protected_request)); protected.tick(false)
    assert(protected.status(protected_request).status ~= "ready" and protected.calls.stages == 0,
        "NPC refresh expanded eligibility to " .. protected_type)
end

for _, options in ipairs({ { no_scope = true }, { reject_scope = true } }) do
    local blocked = fixture(options)
    blocked.alma.chest.fields.name = "ch03_034_0012"
    local req = blocked.request(blocked.alma, "ch03_034_0012", 1)
    assert(blocked.service.npc_reload(req)); blocked.tick()
    assert(blocked.status(req).status == "failed")
    assert(blocked.calls.stages == 0 and blocked.calls.resources == 0)
end

-- UBS verifies private resources by identity; reload must consume that
-- witness both immediately after assignment and when checking completion.
local private = fixture({ ubs = true, backend_resource_path = true })
for revision = 1, 2 do
    private.alma.chest.fields.name = "ch03_034_0012"
    private.alma.controller.fields._VisualSetting = private.object()
    local req = private.request(private.alma, "ch03_034_0012", revision)
    assert(private.service.npc_reload(req)); private.tick()
    assert(private.status(req).status == "ready", "UBS reload bypassed the backend resource witness")
end
assert(private.calls.stages == 2 and private.calls.backend_paths > 0 and private.calls.unsafe_paths == 0)

local ubs = fixture({ ubs = true })
local restore = ubs.request(ubs.alma, nil, 1)
assert(ubs.service.npc_reload(restore)); ubs.tick()
assert(ubs.status(restore).status == "failed" and ubs.status(restore).reason == "restore_baseline_unavailable")

for _, id in ipairs({"alma","nata"}) do
    local native = fixture({ubs=true,ubs_restore=true})
    local actor = native[id]
    actor.chest.fields.name = "ch03_034_0012"
    local equip = native.request(actor,"ch03_034_0012",1)
    assert(native.service.npc_reload(equip)); native.tick()
    assert(native.status(equip).status == "ready")
    actor.chest.fields.name = "native_chest"
    local cancel = native.request(actor,nil,2)
    assert(native.service.npc_reload(cancel)); native.tick()
    assert(native.status(cancel).status == "restore_pending", "UBS original source was never requested")
    native.tick()
    assert(native.status(cancel).status == "native_restored")
    assert(actor.skeleton.fields.holder.fields.path == actor.original_path and actor.motion.fields.count == 236)
    assert(native.calls.captures == 1 and native.calls.stages == 1)
end
print("PASS private skeleton targeted reload, native baseline inverse, alias/identity/revision and global-frame boundaries")

for _, use_ubs in ipairs({false,true}) do
    local body, alma, nata = "ch03_035_0012", "NPC102_00_001", "NPC101_00_004"
    local function chest(materials, enabled) return {["1"]={materials=materials,mesh_enabled=enabled}} end
    local config = {default_preset="Default",presets={Default=chest({black=true,white=false}),
        Alternate=chest({black=true,white=false,ribbon=false},false)},groups={
        Color={is_global=true,default_preset="Black",presets={Black=chest({black=true,white=false}),
            White=chest({black=false,white=true})}},
    }}
    local choices = {[alma]={[body]={Color="White",[""]="Alternate"}},[nata]={[body]={Color="Black"}}}
    local settings = {outfit_source="avm",replacement={avm_presets=choices}}
    local f = fixture({stock=true,ubs=use_ubs,stale_chest=true,avm={config=config,settings=settings}})
    f.alma.chest.fields.name, f.nata.chest.fields.name = "custom_author_breastplate", body
    local function refresh(actor, revision, id)
        local req = f.request(actor,body,revision,id)
        req.variant_only = true
        assert(f.service.npc_reload(req))
        return req
    end
    f.alma.mesh.fields.ready = false
    local a, n = refresh(f.alma,1), refresh(f.nata,1,nata)
    f.tick(false)
    assert(f.status(a).status=="variant_pending",f.status(a).reason)
    assert(f.status(n).status=="ready",f.status(n).reason)
    assert(f.service.performance.auto_hits==1 and f.service.performance.auto_fallback_hits==0,
        "variant editor lost the numerically verified author profile")
    assert(f.nata.mesh.fields.materials.black and not f.nata.mesh.fields.materials.white)
    assert(f.alma.mesh.fields.materials.ribbon and f.calls.stages==0)
    f.alma.mesh.fields.ready, f.alma.mesh.fields.blocked = true, true
    f.tick(false)
    assert(f.status(a).status=="variant_pending" and f.status(a).reason=="npc_avm_native_setter_incomplete")
    f.alma.mesh.fields.blocked = nil
    f.tick(false)
    assert(f.status(a).status=="ready",f.status(a).reason)
    assert(f.alma.mesh.fields.materials.white and not f.alma.mesh.fields.materials.black
        and not f.alma.mesh.fields.materials.ribbon and not f.alma.mesh.fields.enabled)
    assert(not f.alma.old_mesh.fields.materials.white and f.alma.old_mesh.fields.materials.ribbon,
        "an old getParts mesh was changed instead of the current armor creator's mesh")

    -- A saved-source switch deactivates the selections. Sparse AVM presets
    -- also release the live flag that only the alternate preset touched.
    settings.outfit_source = "saved"
    local reset = refresh(f.alma,2)
    f.tick(false)
    assert(f.status(reset).status=="ready",f.status(reset).reason)
    assert(not f.alma.mesh.fields.materials.white and f.alma.mesh.fields.materials.black
        and f.alma.mesh.fields.materials.ribbon and f.alma.mesh.fields.enabled and f.calls.stages==0)

    settings.outfit_source = "avm"
    local stale = refresh(f.alma,3)
    f.alma.controller.fields._VisualSetting = f.object({_Gender=1})
    f.tick(false)
    assert(f.status(stale).status=="superseded" and not f.alma.mesh.fields.materials.white)

    local equip = f.request(f.alma,body,4)
    assert(f.service.npc_reload(equip)); f.tick(); f.tick()
    assert(f.status(equip).status=="ready",f.status(equip).reason)
    assert(f.alma.mesh.fields.materials.white and not f.alma.mesh.fields.materials.ribbon)
    assert(not f.alma.old_mesh.fields.materials.white and f.alma.old_mesh.fields.materials.ribbon)
    local stages = f.calls.stages
    local targeted = refresh(f.alma,5)
    f.tick(false)
    assert(f.status(targeted).status=="ready" and f.status(equip).status=="ready" and f.calls.stages==stages)
    assert(f.nata.mesh.fields.materials.black and not f.nata.mesh.fields.materials.white)
end
print("PASS AVM material refresh and default restoration on two current NPCs through both private backends")

-- Retire only the old WMP retarget before asking either backend to restore stock.
for _, ubs in ipairs({false,true}) do
    local f=fixture({ubs=ubs,ubs_restore=ubs})
    local actor=f.alma
    actor.chest.fields.name="ch03_034_0012"
    local equip=f.request(actor,actor.chest.fields.name,1)
    assert(f.service.npc_reload(equip)); f.tick()
    assert(f.status(equip).status=="ready")
    f.backend.record_npc_retarget(actor.root,19,1)
    local calls=0
    f.backend.release_npc_retarget=function(root,component,sex)
        assert(root==actor.root and component==19 and sex==1)
        calls=calls+1
        if calls==1 then return "pending","native_rig_release_pending" end
        return "ready"
    end
    local restore_original=f.backend.restore_original
    if restore_original then
        f.backend.restore_original=function(...)
            assert(calls==2,"UBS tried restoring the native rig before WMP retired its own")
            return restore_original(...)
        end
    end
    actor.chest.fields.name="native_chest"
    actor.controller.fields._VisualSetting=f.object()
    local restore=f.request(actor,nil,2)
    assert(f.service.npc_reload(restore)); f.tick()
    assert(f.status(restore).reason=="native_rig_release_pending" and f.calls.restore==0)
    f.tick(); f.tick()
    assert(f.status(restore).status=="native_restored" and calls==2,"completed retarget release was replayed")
end
print("PASS CBS and UBS retire only recorded native-empty retargets before restoring stock")

-- A registered model can outlive a single hot-reload request. The game can
-- update only its root until the actor comes into view. Keep the IK owner alive.
for _,ubs in ipairs({false,true}) do
    local f=fixture({ubs=ubs,epoch_pending=true})
    local actor,entry=f.alma
    actor.chest.fields.name="ch03_034_0012"
    local capture=f.backend.capture_npc_bone
    f.backend.capture_npc_bone=function(root,motion,skeleton,registered)
        entry=registered
        return capture(root,motion,skeleton,registered)
    end
    local req=f.request(actor,actor.chest.fields.name,1)
    assert(f.service.npc_reload(req)); f.tick()
    assert(entry and f.status(req).status=="bone_pending")
    local plan={assigned=true,next_check=math.huge}
    entry.nonhuman_ik_pending=plan
    entry.nonhuman_forefoot_pending={next_check=math.huge}
    plan.root_only=true
    f.tick()
    assert(f.status(req).status=="bone_pending","unfinished skeleton accepted")
    actor.motion.fields.epoch=actor.motion.fields.epoch+1
    actor.motion.fields.ready=true
    plan.root_only=nil
    f.tick()
    assert(f.status(req).status=="bone_pending","pending legs silently discarded")
    plan.root_only=true
    f.tick()
    local result=f.status(req)
    assert(result.status=="motion_deferred" and result.reason=="native_motion_root_only",result.reason)
    assert(entry.nonhuman_ik_pending==plan and plan.handed_off and not plan.root_only and entry.nonhuman_forefoot_pending)
    f.natural_tick()
    assert(f.status(req).status=="motion_deferred" and entry.nonhuman_ik_pending==plan)
end

-- One backend may have the new resource installed before its native path getter
-- and the animation joints agree. Only a current matching reload can wait.
do
    local f=fixture({backend_resource_path=true,epoch_pending=true})
    local actor=f.alma
    actor.chest.fields.name="ch03_034_0012"
    local capture=f.backend.capture_npc_bone
    local entry
    f.backend.capture_npc_bone=function(root,motion,skeleton,registered)
        entry=registered
        return capture(root,motion,skeleton,registered)
    end
    local req=f.request(actor,actor.chest.fields.name,1)
    assert(f.service.npc_reload(req)); f.tick()
    assert(entry and f.status(req).status=="bone_pending")
    local plan={desired="bonesystem/test.fbxskel",body_id=req.outfit,checks=1,
        motion=actor.motion.address,skeleton=actor.skeleton.address}
    local current=actor.original_path
    f.backend.skeleton_path=function() return current end
    local function ready()
        return f.backend.forefoot_root_ready(entry,plan,actor.root,actor.motion,actor.skeleton)
    end
    local status,detail=ready()
    assert(status=="pending" and detail:find(plan.desired,1,true)
        and detail:find(actor.original_path:lower(),1,true))
    plan.checks=20
    assert(ready()=="skipped","mismatching resource cannot enter an indefinite retry")
    plan.checks=1
    current="BoneSystem/Test.fbxskel.7"
    assert(ready()=="pending","the previous construction epoch is not ready")
    actor.motion.fields.epoch=actor.motion.fields.epoch+1
    actor.motion.fields.ready=false
    assert(ready()=="pending","the new epoch must still contain constructed joints")
    actor.motion.fields.ready=true
    assert(ready()=="ready" and f.calls.unsafe_paths==0,"the backend resource witness should be sufficient")
    local address=actor.skeleton.address; actor.skeleton.address=address+1
    assert(ready()=="skipped","another component cannot inherit the old readiness")
    actor.skeleton.address=address
    current="OtherMod/Unknown.fbxskel"
    assert(f.service.npc_reload_cancel(req))
    assert(ready()=="skipped","a cancelled reload can no longer wait for or claim another resource")
end
print("PASS forefoot waits for committed resource and new joints only on a matching active reload")

-- Stable native callbacks refresh an existing owner without rematerializing it.
-- Forced outfit refresh and actual retirement still acquire a fresh owner.
do
    local f = fixture({ native_updates = true, inspect_interval = 1 })
    local actor = f.nata
    local address = actor.character.address
    f.tick()
    local first = assert(f.backend.npc_update_entries[address])
    local wrappers, checks = f.calls.wrappers, f.calls.managed_checks
    for _ = 1, 40 do f.tick(true, 0.01) end
    assert(f.backend.npc_update_entries[address] == first and first.last_seen > 0.59)
    assert(f.calls.wrappers == wrappers, "stable update recreated its managed wrapper")
    assert(f.calls.managed_checks == checks, "idle frames repeated the SDK object check")

    actor.chest.fields.name = "ch03_034_0012"
    local request = f.request(actor, actor.chest.fields.name, 1)
    assert(f.service.npc_reload(request))
    f.tick()
    assert(f.status(request).status == "ready", f.status(request).reason)
    assert(not f.backend.npc_update_entries[address], "old heartbeat survived explicit outfit re-registration")
    f.tick()
    local replacement = assert(f.backend.npc_update_entries[address])
    assert(replacement ~= first and replacement.applied)

    actor.character.valid = false
    f.tick(false, 1.0)
    assert(not f.backend.npc_update_entries[address], "invalid object retained a native heartbeat")
    local new_wrapper = f.object(actor.character.fields, actor.character.methods)
    new_wrapper.address, new_wrapper.type_name = address, actor.character.type_name
    actor.character = new_wrapper
    actor.chest.fields.name = "native_chest"
    f.tick()
    local reused = assert(f.backend.npc_update_entries[address])
    assert(reused ~= replacement and reused.character == new_wrapper, "a reused address inherited the prior owner")
    f.tick(false, 3.1)
    assert(not f.backend.npc_update_entries[address], "a genuinely absent NPC retained its owner")
end

do
    local f = fixture({ native_updates = true, inspect_interval = 1, pointer_offset = 1 })
    f.tick()
    assert(next(f.backend.npc_update_entries) == nil, "unverified native address entered the heartbeat cache")
    local wrappers = f.calls.wrappers
    f.tick()
    assert(f.calls.wrappers == wrappers + 2, "address mismatch did not retain the original registration path")
end
for _, setting in ipairs({ {reference_count = 0}, {reference_count = -1},
    {reference_count = 0xffffffff}, {no_reference_count = true} }) do
    setting.native_updates, setting.inspect_interval = true, 1
    local f = fixture(setting)
    f.tick()
    assert(next(f.backend.npc_update_entries) == nil, "a wrapper without proven holding entered the heartbeat cache")
    local wrappers = f.calls.wrappers
    f.tick()
    assert(f.calls.wrappers == wrappers + 2, "unknown or local wrapper did not retain the original registration path")
end
print("PASS NPC heartbeat avoids repeated wrapping and idle SDK validation while preserving re-registration and retirement")

do
    local policy={enabled=false}
    local f=fixture({ubs=true,policy=policy})
    f.alma.chest.fields.name="ch03_034_0012"
    local first=f.request(f.alma,"ch03_034_0012",1)
    assert(f.service.npc_reload(first))
    for i=1,100 do f.tick() end
    assert(f.calls.stages==0,"disabled provider must not be retried")
    assert(f.status(first).status=="native_unmodified" and f.status(first).reason=="provider_npc_disabled")
    policy.enabled=true
    for i=1,10 do f.natural_tick() end
    local applied=f.calls.stages
    assert(applied>0,"present actors resume without a new menu edit")
    for i=1,15 do f.natural_tick() end
    assert(f.calls.stages==applied,"resumed actors should not be rebuilt every tick")
    policy.enabled=false
    for i=1,15 do f.natural_tick() end
    assert(f.calls.stages==applied)
    policy.enabled=true
    for i=1,10 do f.natural_tick() end
    assert(f.calls.stages>applied)
end
print("PASS ordinary NPC backend suspension, live update completion and resume")

-- 固定登记只可提交签名匹配的候选。验证真实候选迭代和正式检查函数，不以次数代替结果。
do
local function read_file(file)
    local f=assert(io.open(file,"rb"))
    local v=f:read("a")
    f:close()
    return (v:gsub("\r\n","\n"))
end
local source=read_file("src/runtime/Skeleton.lua")
local function extract(name)
    local begin=assert(source:find("local function "..name.."(",1,true))
    local finish=assert(source:find("\nend\n",begin,true))
    return source:sub(begin,finish+3).."\n"
end
local src=extract("build_candidates")..extract("inspect_character")
local function trial(signature,root_ready,child_ready,trace,defer,first,children,plain,player)
    local root={name="root",address="root:1"}
    local child={name="ch03_001_0002",address="child:2"}
    local extra={name="additional",address="other:3"}
    local stages,calls,variants,walks,probes,ended={},0,0,0,0,0
    local diagnostics={inspections={}}
    local performance={}
    local function empty()end
    local t={
        config={enabled=true,auto_apply_bone=true,edit_region_trace=trace},
        stats={matched=0,inspected=0,stage_attempts=0,stage_ok=0},
        performance=performance,diagnostics=diagnostics,
        lower_contains=function(n,token)return n:find(token,1,true)end,
        get_game_object_name=function(v)return v.name end,
        collect_scan_roots=function(r)return {r}end,
        collect_child_game_objects=function(r)
            assert(r==root)
            walks=walks+1
            return children and {root,child,child,extra}or{}
        end,
        is_any_player_character=function()return player,"player"end,
        reject_normal_player_character=function()ended=ended+1 end,
        build_edit_region_trace=empty,
        API={resolve_bone_data=function()return {},'source'end,expression_scope=empty},
        resource_path_from_bone_data=empty,
        probe_candidate_bone_state=function(obj)
            probes=probes+1
            if (obj==root and not root_ready) or (obj==child and not child_ready) then return nil,"pending" end
            return {signature=obj.address,motion=obj,custom_skeleton=obj,joints_constructed=true}
        end,
        inspect_candidate=function(obj,label,state)
            calls=calls+1
            return {},obj,obj
        end,
        perform_stage=function(c)
            stages[#stages+1]=c.obj.address
            return first or c.obj~=root,first and "ok" or "waiting_for_ubs_outfit_skeleton"
        end,
        apply_armor_variant_with_api=function()variants=variants+1;return true,"OK"end,
        use_private_face_mode=function()return false end,
        record_event=empty,write_report=empty,bs_log=empty,trim_text=function(v)return v end
    }
    setmetatable(t,{__index=_G})
    local inspect=assert(load(src.."return inspect_character","@root_only_test","t",t))()
    local opt={root_obj=root,expected_readiness_signature=signature,defer_candidate_children=defer}
    local res={target={display_name='same',body_id='ch03_001_0002'},body_id='ch03_001_0002'}
    if plain then opt.event_setupper=root end
    local ok,detail=inspect('npc','entry',res,nil,opt)
    local report=diagnostics.inspections[1]
    if player then
        assert(not ok and ended==1 and #stages==0 and calls==0 and not report)
        return
    end
    local expect
    if not signature then expect=first or children
    elseif signature==root.address then expect=root_ready and first
    elseif signature==child.address then expect=children and child_ready
    else expect=false end
    assert(ok==expect and report.ok==expect and variants==(expect and 1 or 0))
    if signature then
        assert(#stages<=1)
        for _,v in ipairs(stages)do assert(v==signature) end
    end
    local stop=not first and root_ready and signature==root.address and not trace and defer
    assert((report.candidate_inspection_scope=="confirmed_root_only")==stop)
    assert((performance.confirmed_root_stops or 0)==(stop and 1 or 0))
    if stop then
        assert(walks==0 and calls==1 and probes==1 and not ok and report.status=="waiting_for_ubs_outfit_skeleton")
        if not plain then
            t.registered={}
            t.API.waiting_on_outfit=function(e,state)
                assert(state.signature==signature)
                return e.outfit_wait.reason
            end
            local memory={outfit_wait={reason="waiting_for_ubs_outfit_skeleton"}}
            local was=#stages
            local waiting=inspect("npc","entry",res,memory,opt)
            assert(not waiting and #stages==was and performance.outfit_retry_reused==1)
            assert(walks==0 and variants==0)
            memory.outfit_wait=nil
        end
        first=true
        local retried=inspect("npc","entry",res,nil,opt)
        assert(retried and variants==1 and #stages==2 and walks==0)
    elseif trace or not defer or not signature or not root_ready or signature~=root.address then
        assert(walks==1)
    end
end
local count=0
for _,sig in ipairs({false,"root:1","child:2","stale:9"})do
    for mask=0,255 do
        local function on(x)return mask&x~=0 end
        trial(sig or nil,on(1),on(2),on(4),on(8),on(16),on(32),on(64),on(128))
        count=count+1
    end
end
assert(count==1024)
print("PASS confirmed-root selection, guarded fallthrough and normal retry",count)
end
