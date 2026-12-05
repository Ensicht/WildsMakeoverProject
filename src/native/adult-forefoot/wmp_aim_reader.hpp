#pragma once
#include "constraint_reader.hpp"
#include "wmp_aim_semantics.hpp"

namespace wmp_aim_reader {
template<class Memory>
int general(const Memory& m, uintptr_t g, uintptr_t layer) {
    using namespace wmp_aim_semantics;
    if (!span(m, g, 1, 160)) return Invalid;
    const auto n = forefoot::value<uint16_t>(g, 134);
    const auto p = forefoot::value<uintptr_t>(g, 8);
    if (n > 2048 || !span(m, p, n, 80)) return Invalid;
    for (unsigned i = 0; i < n; ++i)
        if (foot(forefoot::value<uint32_t>(p + i * 80ULL, 36))) return FootWriter;
    const auto bindings = CachedBindings<Memory>::from_layer(m, layer, forefoot::value<uint32_t>(g, 128));
    const auto aim = aims(m, g, bindings);
    if (aim.status == FootWriter || aim.status == Invalid) return aim.status;
    // Do not import rotation-expression support or its fallback-domain machinery.
    for (unsigned offset : {132U, 138U, 140U, 142U})
        if (forefoot::value<uint16_t>(g, offset)) return UnknownSections;
    const auto schedule = dispatch(m, g);
    if (schedule != Compatible) return schedule;
    const auto material = materials(m, g);
    if (material != Compatible) return material;
    if (aim.status != Compatible) return aim.status;
    return forefoot::value<uint16_t>(g, 144) || forefoot::value<uint16_t>(g, 146)
        || forefoot::value<uint16_t>(g, 148) ? UncheckedSkin : Compatible;
}

// The caller keeps BSFN's cached host/layout validation, typed Layer pin and
// SceneLock. JCNS102 identifies the format; live cache/hash/owner/list/map
// relationships establish the actual destinations. No separate executable gate.
template<class Memory>
int layer(const Memory& m, uintptr_t p) {
    const auto inherited = constraint_reader::layer(m, p);
    if (inherited != constraint_reader::UnknownSections) return inherited;
    using namespace wmp_aim_semantics;
    const auto owner = forefoot::value<uintptr_t>(p, 0x10);
    const auto resource = forefoot::value<uintptr_t>(p, 0x20);
    if (!span(m, resource, 1, 0x68)) return Invalid;
    const auto data = forefoot::value<uintptr_t>(resource, 0x60);
    if (!span(m, data, 1, 48) || forefoot::value<uint32_t>(data) != 102
        || forefoot::value<uint32_t>(data, 4) != 0x736e636a
        || forefoot::value<uint32_t>(data, 40) != 1) return inherited;
    const auto kinds = forefoot::value<uintptr_t>(data, 16);
    const auto sections = forefoot::value<uintptr_t>(data, 32);
    if (!span(m, kinds, 1, 1) || !span(m, sections, 1, 8)
        || forefoot::value<uint8_t>(kinds) != 15) return inherited;
    const auto g = forefoot::value<uintptr_t>(sections);
    if (!span(m, g, 1, 160) || !forefoot::value<uint16_t>(g, 150)) return inherited;
    // Only scalar identity fields are retained across this locked, read-only call.
    // A missing cache is unknown, not a request to invoke/fill the native resolver.
    if (!span(m, p, 1, 0x78)) return UnknownSections;
    const auto cache = forefoot::value<uintptr_t>(p, 0x38);
    const auto cache_count = forefoot::value<uint64_t>(p, 0x40);
    const auto runtime_hashes = forefoot::value<uintptr_t>(p, 0x68);
    const auto runtime_count = forefoot::value<uint64_t>(p, 0x70);
    const auto result = general(m, g, p);
    if (forefoot::value<uintptr_t>(p, 0x10) != owner
        || forefoot::value<uintptr_t>(p, 0x20) != resource
        || forefoot::value<uintptr_t>(resource, 0x60) != data
        || !forefoot::value<uint8_t>(resource, 0x39)
        || forefoot::value<uintptr_t>(data, 16) != kinds
        || forefoot::value<uintptr_t>(data, 32) != sections
        || forefoot::value<uintptr_t>(sections) != g
        || forefoot::value<uintptr_t>(p, 0x38) != cache
        || forefoot::value<uint64_t>(p, 0x40) != cache_count
        || forefoot::value<uintptr_t>(p, 0x68) != runtime_hashes
        || forefoot::value<uint64_t>(p, 0x70) != runtime_count) return Invalid;
    return result;
}
}
