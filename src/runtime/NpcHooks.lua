local Hooks = {}
Hooks.__index = Hooks
local storage_key = "WildsMakeoverProject.NpcTransaction"
local definitions = {
    { type = "app.cContextInstanceController_Npc", method = "onSetupContext(app.cContextCreateArg)",
        count = 1, result = "System.Void", event = "context", phase = "post" },
    { type = "app.cContextInstanceController_Npc", method = "<updateInstantiate>b__23_0(via.GameObject)",
        count = 1, result = "System.Void", event = "package", phase = "early" },
    { type = "app.NpcParamHolder",
        method = "setExternalParam(app.NpcPackageHolder, app.user_data.NpcResidentPackage, app.user_data.NpcPartnerData)",
        count = 3, result = "System.Void", event = "external", phase = "post" },
    { type = "app.NpcParamHolder", method = "recreateVisual()", count = 0, result = "System.Void",
        event = "reselect", phase = "post" },
    { type = "app.mcNpcVisualController",
        method = "setup(app.user_data.NpcVisualSetting, app.NpcAccessor, System.Boolean)",
        count = 3, result = "System.Void", event = "setup", phase = "input" },
    { type = "app.mcNpcVisualController",
        method = "requestVisualRecreate(app.user_data.NpcVisualSetting, System.Boolean, System.Boolean)",
        count = 3, result = "System.Boolean", event = "recreate", phase = "input" },
    { type = "app.cContextInstanceController_Npc", method = "doOnDestroy()", count = 0,
        result = "System.Void", event = "context_destroy", phase = "destroy" },
    { type = "app.mcNpcVisualController", method = "onDestroy()", count = 0,
        result = "System.Void", event = "visual_destroy", phase = "destroy" },
}

function Hooks.new(sdk, thread, driver)
    return setmetatable({ sdk = sdk, thread = thread, driver = driver, active = false, attempted = false }, Hooks)
end

function Hooks:install_visibility(visibility)
    local key = "WildsMakeoverProject.NpcVisibilityEvent"
    local generation_key = key .. ".generation"
    -- Reuse the protected bodies across native hook calls.
    local function capture_visibility(spec, args)
        local storage = assert(self.thread.get_hook_storage(), "visibility hook storage unavailable")
        storage[key], storage[generation_key] = visibility:capture(spec.event, args[2], args[3])
    end
    local function finish_visibility(spec, retval)
        local storage = self.thread.get_hook_storage()
        local token = storage and storage[key]
        local generation = storage and storage[generation_key]
        if storage then storage[key], storage[generation_key] = nil, nil end
        -- A new waiting cycle retires only its old ready notification.
        -- The later false return still needs get_IsReady() proof.
        if token then
            local terminal
            if spec.event == "creator_step" then terminal = self.sdk.to_int64(retval) == 0
            elseif spec.event == "hair_root_registered" then terminal = self.sdk.to_int64(retval) ~= 0
            else terminal = true end
            visibility:complete(token, generation, terminal)
        end
    end
    local function install(spec)
        local result = self.sdk.hook(spec.method, function(args)
            if not self.active or visibility.closed or visibility.count == 0 then return end
            local ok, err = pcall(capture_visibility, spec, args)
            if not ok then pcall(self.driver.error, self.driver, "visibility_capture", err) end
        end, function(retval)
            if not self.active or visibility.closed or visibility.count == 0 then return retval end
            local ok, err = pcall(finish_visibility, spec, retval)
            if not ok then pcall(self.driver.error, self.driver, "visibility_post", err) end
            return retval
        end)
        assert(result ~= false, "visibility hook registration failed")
    end
    for _, spec in ipairs(visibility.methods) do
        if spec.optional then
            local ok, err = pcall(install, spec)
            visibility.hair_registration_hook = ok
            if not ok then self.driver:error(spec.event, err) end
        else
            install(spec)
        end
    end
    visibility.installed = true
end

function Hooks:install()
    assert(not self.attempted, "NPC hooks already attempted")
    self.attempted = true
    local methods = {}
    -- Static gear has already reached the engine. Observe only the two actual
    -- controller inputs and their destruction. Package discovery has no input
    -- to build and must not inspect each new actor while travelling.
    local static = self.driver.assembly and self.driver.assembly.mode == "static"
    for _, spec in ipairs(definitions) do
        if not static or spec.phase == "input" or spec.phase == "destroy" then
            local td = assert(self.sdk.find_type_definition(spec.type), "missing " .. spec.type)
            local method = assert(td:get_method(spec.method), "missing " .. spec.method)
            assert(method:get_num_params() == spec.count, "NPC parameter count changed")
            assert(method:get_return_type():get_full_name() == spec.result, "NPC return type changed")
            methods[#methods + 1] = { spec = spec, method = method }
        end
    end
    local function finish_transaction(spec, retval)
        local storage = self.thread.get_hook_storage()
        local transaction = storage and storage[storage_key]
        if storage then storage[storage_key] = nil end
        if not transaction then return end
        if spec.phase == "destroy" then
            if transaction.ending and self.driver.model_lifetime then self.driver.model_lifetime:complete(transaction.ending) end
        elseif spec.phase == "post" then
            self.driver:selected(spec.event, transaction.owner, transaction.argument)
        else
            local accepted = spec.result == "System.Void" or self.sdk.to_int64(retval) ~= 0
            self.driver:finish(transaction, accepted)
        end
    end
    for _, item in ipairs(methods) do
        local spec = item.spec
        local result = self.sdk.hook(item.method, function(args)
            if not self.active then return end
            if self.driver.needs_inputs and not self.driver:needs_inputs() then return end
            local storage, transaction, owner
            local previous, argument_changed = args[3], false
            local ok, err = pcall(function()
                storage = assert(self.thread.get_hook_storage(), "NPC hook storage unavailable")
                storage[storage_key] = nil
                owner = self.sdk.to_managed_object(args[2])
                if spec.phase == "destroy" then
                    if spec.event == "visual_destroy" and self.driver.model_lifetime then
                        local token = self.driver.model_lifetime:capture(self.driver.native:key(owner), owner)
                        if token then
                            storage[storage_key] = { ending = token }
                            if self.driver.wake then self.driver.wake() end
                        end
                    end
                    self.driver:destroy(spec.event, owner); return
                end
                if spec.phase == "early" then
                    self.driver:selected(spec.event, owner, self.sdk.to_managed_object(args[3])); return
                end
                if spec.phase == "post" then
                    storage[storage_key] = { owner = owner }
                    if spec.event == "external" then storage[storage_key].argument = self.sdk.to_managed_object(args[3]) end
                    return
                end
                local source = self.sdk.to_managed_object(args[3])
                local accessor = spec.event == "setup" and self.sdk.to_managed_object(args[4]) or nil
                transaction = self.driver:prepare(spec.event, owner, source, accessor)
                if not transaction then return end
                storage[storage_key] = transaction
                if not transaction.passthrough then
                    self.driver:attach(transaction)
                    local replacement = assert(self.sdk.to_ptr(transaction.replacement), "missing NPC replacement")
                    args[3] = replacement
                    argument_changed = true
                    local stats = self.driver.stats
                    if stats then stats.dynamic_input_rewrites = stats.dynamic_input_rewrites + 1 end
                end
            end)
            if not ok then
                if argument_changed then args[3] = previous end
                if storage and spec.phase ~= "destroy" then storage[storage_key] = nil end
                if transaction then pcall(self.driver.finish, self.driver, transaction, false) end
                pcall(self.driver.error, self.driver, spec.event, err)
            end
        end, function(retval)
            if not self.active then return retval end
            local ok, err = pcall(finish_transaction, spec, retval)
            if not ok then pcall(self.driver.error, self.driver, spec.event .. "_post", err) end
            return retval
        end)
        assert(result ~= false, "NPC hook registration failed: " .. spec.event)
    end
    if self.driver.visibility then
        local ok, err = pcall(self.install_visibility, self, self.driver.visibility)
        if not ok then
            self.driver.visibility:close()
            pcall(self.driver.error, self.driver, "visibility_hooks", err)
        end
    end
    self.active = true
end

return Hooks
