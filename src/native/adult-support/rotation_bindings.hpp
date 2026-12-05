#pragma once
#include "lookup_reader.hpp"

namespace wmp_rotation {
struct Destination : wmp_aim_semantics::Binding {
    bool absent{}, pending{};
};

template<class Memory> struct Bindings {
    wmp_lookup::Bindings<Memory> base;
    Bindings(const Memory& m, uintptr_t layer, uint32_t count, uintptr_t part, uintptr_t component)
        : base(m, layer, count, part, component) {}
    Destination resolved(int32_t index, uint32_t expected, bool symmetric, uintptr_t joint) const {
        Destination b{};
        static_cast<wmp_aim_semantics::Binding&>(b) = base.resolved(index, expected, false, joint);
        if (b.invalid) return b;
        if (!b.verified) { b.pending = base.cold; return b; }
        if (!symmetric) return b;
        typename wmp_aim_semantics::CachedBindings<Memory>::Joint j{};
        if (!base.cached.joint(b.effective_joint, j) || j.owner != b.effective_owner
            || j.index != b.effective_joint_index || j.hash != b.effective_hash) {
            b.invalid = true; return b;
        }
        // Mirror belongs to the EFFECTIVE owner's list after the real parent map.
        b.symmetry_index = forefoot::value<int16_t>(j.info + uint32_t(j.index) * 64ULL, 14);
        b.symmetry_verified = true;
        if (b.symmetry_index >= 0) {
            typename wmp_aim_semantics::CachedBindings<Memory>::Joint target{};
            if (uint32_t(b.symmetry_index) >= j.count
                || !base.cached.joint(forefoot::value<uintptr_t>(j.list + 0x20 + uint32_t(b.symmetry_index) * 8ULL), target)
                || target.owner != j.owner || target.index != b.symmetry_index) {
                b.invalid = true; return b;
            }
            b.symmetry_hash = target.hash; b.symmetry_present = true;
        }
        return b;
    }
    Destination operator()(int32_t index, uint32_t expected, bool symmetric) const {
        using namespace wmp_aim_semantics;
        Destination b{}; b.index = index; b.expected_hash = expected;
        const auto& m = base.cached.m;
        const auto p = base.cached.state;
        const auto n = base.cached.hash_count;
        if (!n || n > 2048 || index < 0 || uint32_t(index) >= n || !span(m, p, 1, 0x78)) {
            b.invalid = true; return b;
        }
        const auto c = forefoot::value<uintptr_t>(p, 0x38), h = forefoot::value<uintptr_t>(p, 0x68);
        const auto cn = forefoot::value<uint64_t>(p, 0x40), hn = forefoot::value<uint64_t>(p, 0x70);
        if (!c && !cn && !h && !hn) { b.pending = true; return b; }
        if (cn != n || hn != n || !span(m, c, n, 8) || !span(m, h, n, 4)
            || forefoot::value<uint32_t>(h + uint32_t(index) * 4ULL) != expected) {
            b.invalid = true; return b;
        }
        const auto cached = forefoot::value<uintptr_t>(c + uint32_t(index) * 8ULL);
        if (cached) return resolved(index, expected, symmetric, cached);
        const auto found = base.domains.find(expected);
        if (found.state == wmp_lookup::Domains<Memory>::Invalid) { b.invalid = true; return b; }
        if (found.absent) { b.absent = true; return b; }
        if (found.joint) return resolved(index, expected, symmetric, found.joint);
        b.pending = found.state == wmp_lookup::Domains<Memory>::Pending;
        return b;
    }
};
}
