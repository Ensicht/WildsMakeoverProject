#pragma once
#include "rotation_bindings.hpp"
#include "rotation_semantics.hpp"

namespace wmp_rotation {
using Plan = wmp_lookup::Plan;

// Only the inherited31, zero-Aim General rotation subset enters this branch.
// Mixed Aim/rotation stays on the existing path; pure Aim behavior is untouched.
template<class Memory> bool prepare(const Memory& m, uintptr_t layer, Plan& p) {
    using namespace wmp_aim_semantics;
    if (!span(m, layer, 1, 0x78)) return false;
    p.layer = layer; p.owner = forefoot::value<uintptr_t>(layer, 0x10);
    p.resource = forefoot::value<uintptr_t>(layer, 0x20);
    if (!span(m, p.resource, 1, 0x68)) return false;
    p.data = forefoot::value<uintptr_t>(p.resource, 0x60);
    if (!span(m, p.data, 1, 48) || forefoot::value<uint32_t>(p.data) != 102
        || forefoot::value<uint32_t>(p.data, 4) != 0x736e636a || forefoot::value<uint32_t>(p.data, 40) != 1) return false;
    p.kinds = forefoot::value<uintptr_t>(p.data, 16); p.sections = forefoot::value<uintptr_t>(p.data, 32);
    if (!span(m, p.kinds, 1, 1) || !span(m, p.sections, 1, 8) || forefoot::value<uint8_t>(p.kinds) != 15) return false;
    p.general = forefoot::value<uintptr_t>(p.sections);
    if (!span(m, p.general, 1, 160) || forefoot::value<uint16_t>(p.general, 150)
        || (!forefoot::value<uint16_t>(p.general, 140) && !forefoot::value<uint16_t>(p.general, 142))) return false;
    p.cache = forefoot::value<uintptr_t>(layer, 0x38); p.cache_count = forefoot::value<uint64_t>(layer, 0x40);
    p.hashes = forefoot::value<uintptr_t>(layer, 0x68); p.hash_count = forefoot::value<uint64_t>(layer, 0x70);
    return true;
}

template<class Memory> int apply(const Memory& m, const Plan& p, uintptr_t part, uintptr_t component) {
    using namespace wmp_aim_semantics;
    Bindings<Memory> bindings(m, p.layer, forefoot::value<uint32_t>(p.general, 128), part, component);
    // Host availability is a deferred outcome, not an early return that hides
    // a later declared foot destination or an unknown writer family.
    const bool host = bindings.base.domains.host();
    const auto rotation = wmp_rotation_semantics::rotations(m, p.general, bindings);
    const int owner = host ? Compatible : bindings.base.domains.host_state == wmp_lookup::Domains<Memory>::Pending ? Pending : Invalid;
    const auto n = forefoot::value<uint16_t>(p.general, 134);
    const auto records = forefoot::value<uintptr_t>(p.general, 8);
    int ordinary = Compatible;
    if (n > 2048 || !span(m, records, n, 80)) ordinary = Invalid;
    else for (unsigned i = 0; i < n; ++i)
        if (foot(forefoot::value<uint32_t>(records + i * 80ULL, 36))) ordinary = FootWriter;
    int family = Compatible;
    for (unsigned off : {132U, 138U, 150U})
        if (forefoot::value<uint16_t>(p.general, off)) family = UnknownSections;
    const std::array<int, 6> outcomes{ordinary, rotation.status, owner, family, dispatch(m, p.general), materials(m, p.general)};
    if (!p.stable(m)) return Invalid;
    for (int refusal : {FootWriter, Invalid, UnknownSections, Pending})
        if (std::find(outcomes.begin(), outcomes.end(), refusal) != outcomes.end()) return refusal;
    if (!bindings.base.domains.stable()) return Invalid;
    return forefoot::value<uint16_t>(p.general, 144) || forefoot::value<uint16_t>(p.general, 146)
        || forefoot::value<uint16_t>(p.general, 148) ? UncheckedSkin : Compatible;
}

template<class Memory> int layer(const Memory& m, uintptr_t p, uintptr_t part=0, uintptr_t component=0) {
    using namespace wmp_aim_semantics;
    if (bool(part) != bool(component)) return Invalid;
    const auto inherited = wmp_aim_reader::layer(m, p);
    if (inherited != UnknownSections || !part) return inherited;
    Plan rotation;
    if (wmp_rotation::prepare(m, p, rotation)) return wmp_rotation::apply(m, rotation, part, component);
    wmp_lookup::Plan aim;
    return wmp_lookup::prepare(m, p, aim) ? wmp_lookup::apply(m, aim, part, component) : inherited;
}
}
