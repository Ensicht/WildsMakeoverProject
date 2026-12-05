local Discovery = {}
Discovery.__index = Discovery

function Discovery.new(environment)
    return setmetatable({ environment = environment }, Discovery)
end

-- AVM owns its scanner. WMP reports only the provider's current scalar receipt.
function Discovery:snapshot()
    local provider = rawget(self.environment,"__WMP_AVMOptimization_v1")
    if type(provider) ~= "table" or provider.schema ~= "wmp.avm.optimization.v1"
        or type(provider.snapshot) ~= "function" then
        return { status = "waiting_avm", owned = false }
    end
    local receipt = provider.snapshot()
    if type(receipt) ~= "table" or type(receipt.status) ~= "string" then
        return { status = "unavailable", owned = false, message = "avm_provider_receipt_invalid" }
    end
    receipt.runtime_source = "avm"
    return receipt
end

return Discovery
