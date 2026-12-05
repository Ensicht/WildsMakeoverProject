#pragma once
#include "resource_helper.hpp"

namespace bsfn_resource {
template<class Memory, class Lock> int execute_human_aux(const REFrameworkSDKData* sdk, Memory& memory,
        uintptr_t root, uintptr_t component, unsigned count, unsigned gender, wmp_arm::Capabilities capability,
        Lock acquire, Diagnostic* output = nullptr, wmp_arm::Selection* receipt = nullptr) noexcept {
    if (!root || !component || root == component || count < 1 || count > 15 || gender > 1) return BadArguments;
    if (!available(sdk)) return MissingApi;
    if (capability.uncertain) return Unexpected;
    if (!capability.holder || !capability.resident) return BadSignature;
    References refs{sdk};
    Diagnostic local;
    int result = Unexpected;
    try {
        if (helper_preflight(sdk) != HelperPreflight::Ready) return BadSignature;
        const wmp_human_aux::Policy policy{gender == 1};
        HelperOperation<Memory> operation(sdk, memory, refs, output ? *output : local, root, component, &policy);
        result = operation.metadata() ? operation.run(count, true, acquire, receipt) : BadSignature;
    } catch (...) { result = Unexpected; }
    return refs.cleanup_failed ? CleanupFailed : result;
}
} // namespace bsfn_resource
