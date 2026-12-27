-- Bind only the six verified low-frequency player-model lifecycle methods.
local Installer = {}
Installer.__index = Installer
local definitions = {
    { name = "requestStartReload", count = 2, kind = "request" },
    { name = "startCreateInstance", count = 0, kind = "create" },
    { name = "startReload", count = 1, kind = "reload" },
    { name = "unBindGameObject", count = 0, lifecycle = "unbind" },
    { name = "clear", count = 0, lifecycle = "clear" },
    { name = "onDestroy", count = 0, lifecycle = "destroy" },
}
local storage_key = "RemoteHunterOutfits.Frame"

function Installer.new(sdk, thread, driver)
    assert(type(thread.get_id) == "function" and type(thread.get_hook_storage) == "function", "thread-local Hook storage unavailable")
    return setmetatable({ sdk = sdk, thread = thread, driver = driver, active = false, installed = 0, attempted = false }, Installer)
end

function Installer:install()
    assert(not self.attempted, "Hook setup may only run once per script lifetime")
    self.attempted = true
    local td = assert(self.sdk.find_type_definition("app.cPlayerManageControl"), "player control type missing")
    local methods = {}
    -- Preflight all contracts before any Hook is registered. Partial setup stays inactive.
    for _, spec in ipairs(definitions) do
        local method = assert(td:get_method(spec.name), "missing method " .. spec.name)
        assert(method:get_num_params() == spec.count, "parameter contract changed: " .. spec.name)
        assert(method:get_return_type():get_full_name() == "System.Void", "return contract changed: " .. spec.name)
        methods[#methods + 1] = { spec = spec, method = method }
    end
    -- 参数来自当前钩子的栈，不能让跨线程、重入调用共用一个装备副本。
    local function retire(event, args)
        self.driver:lifecycle(event, self.sdk.to_managed_object(args[2]))
    end
    local function finish()
        local storage = self.thread.get_hook_storage()
        local frame = storage and storage[storage_key]
        if storage then storage[storage_key] = nil end
        self.driver:after(frame)
    end
    for _, item in ipairs(methods) do
        local spec = item.spec
        local result = self.sdk.hook(item.method, function(args)
            if not self.active then return end
            if spec.lifecycle then
                local ok, err = pcall(retire, spec.lifecycle, args)
                if not ok then self.driver:failed(spec.name .. "_binding", err) end
                return
            end
            local storage, frame
            local previous = args[3]
            local ok, err = pcall(function()
                storage = assert(self.thread.get_hook_storage(), "missing Hook storage")
                storage[storage_key] = nil
                local control = self.sdk.to_managed_object(args[2])
                local incoming
                if spec.kind ~= "create" then incoming = self.sdk.to_managed_object(args[3]) end
                frame = self.driver:before(spec.kind, control, incoming, self.thread.get_id())
                if not frame then return end
                storage[storage_key] = frame
                if spec.kind ~= "create" then
                    local pointer = assert(self.sdk.to_ptr(frame.replacement), "cannot pass local clone")
                    args[3] = pointer
                end
            end)
            if not ok then
                if spec.kind ~= "create" then args[3] = previous end
                if storage then storage[storage_key] = nil end
                self.driver:after(frame, true)
                self.driver:failed(spec.name .. "_binding", err)
            end
            -- Never skip the original game method or alter unrelated parameters.
        end, function(retval)
            if not spec.lifecycle then
                local ok, err = pcall(finish)
                if not ok then self.driver:failed(spec.name .. "_post_binding", err) end
            end
            return retval
        end)
        assert(result ~= false, "Hook registration failed: " .. spec.name)
        self.installed = self.installed + 1
    end
    self.active = true
end

return Installer
