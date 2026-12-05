#pragma once
#include <cstdint>
#include <limits>
#include "forefoot_core.hpp"
// Mechanically extracted frozen read-only semantics; see extract_semantics.py.
namespace wmp_aim_semantics {
enum Status { Compatible = 0, Pending = 2, FootWriter = 30, UnknownSections = 31,
              Invalid = 32, UncheckedSkin = 33, EmptyLayer = 34 };

struct Binding {
    bool invalid{};
    bool verified{};
    int32_t index{-1};
    uint32_t expected_hash{}, effective_hash{}, symmetry_hash{};
    bool symmetry_verified{};
    bool symmetry_present{};
    uintptr_t cached_joint{}, cached_owner{}, effective_joint{}, effective_owner{};
    int32_t cached_joint_index{-1}, effective_joint_index{-1};
    int16_t map_index{-1}, symmetry_index{-1};
    uint32_t cached_hash{};
};
struct NoBindings {
    Binding operator()(int32_t, uint32_t, bool) const { return {}; }
};

inline bool foot(uint32_t hash) {
    for (uint32_t h : {0x4d0e10c5U, 0x6ded958aU, 0x87f13496U,
                       0x20bd0d5cU, 0x17b78c57U, 0x31754433U})
        if (h == hash) return true;
    return false;
}
template<class Memory> bool span(const Memory& m, uintptr_t p, uint64_t count, uint64_t stride) {
    if (!count) return true;
    if (!p || !stride || count > std::numeric_limits<uintptr_t>::max() / stride) return false;
    const auto bytes = count * stride;
    return p <= std::numeric_limits<uintptr_t>::max() - bytes && m.range(p, bytes, false);
}

template<class Memory> struct CachedBindings {
    const Memory& m;
    // Current native caller closure proves state == managed Layer base, delta 0.
    // Layer+0x28 is a DIFFERENT embedded ordinary-data container, not this state.
    uintptr_t state;
    uint32_t hash_count;
    static CachedBindings from_layer(const Memory& memory, uintptr_t layer, uint32_t count) {
        return {memory, layer, count};
    }
    struct Joint { uintptr_t p{}, owner{}, info{}, list{}; uint32_t count{}, hash{}; int32_t index{}; };
    bool joint(uintptr_t p, Joint& j) const {
        if (!span(m, p, 1, 0x20)) return false;
        j.p = p;
        j.owner = forefoot::value<uintptr_t>(p, 0x10);
        j.index = forefoot::value<int32_t>(p, 0x18);
        if (!span(m, j.owner, 1, 0x70)) return false;
        j.count = forefoot::value<uint32_t>(j.owner, 0x20);
        j.info = forefoot::value<uintptr_t>(j.owner, 0x58);
        j.list = forefoot::value<uintptr_t>(j.owner, 0x68);
        if (!j.count || j.count > 2048 || j.index < 0 || uint32_t(j.index) >= j.count
            || !span(m, j.info, j.count, 64) || !span(m, j.list, 1, 0x20)
            || forefoot::value<uint32_t>(j.list, 0x1c) != j.count
            || !span(m, j.list + 0x20, j.count, 8)
            || forefoot::value<uintptr_t>(j.list + 0x20 + uint32_t(j.index) * 8ULL) != p) return false;
        j.hash = forefoot::value<uint32_t>(j.info + uint32_t(j.index) * 64ULL, 8);
        return j.hash != 0;
    }
    Binding operator()(int32_t index, uint32_t expected, bool symmetric) const {
        Binding b{};
        b.index = index;
        b.expected_hash = expected;
        if (!hash_count || hash_count > 2048 || !span(m, state, 1, 0x78)
            || index < 0 || uint32_t(index) >= hash_count) { b.invalid = true; return b; }
        const auto cache = forefoot::value<uintptr_t>(state, 0x38);
        const auto hashes = forefoot::value<uintptr_t>(state, 0x68);
        const auto cache_count = forefoot::value<uint64_t>(state, 0x40);
        const auto runtime_hash_count = forefoot::value<uint64_t>(state, 0x70);
        if ((!cache && !cache_count) || (!hashes && !runtime_hash_count)) return b;
        if (cache_count != hash_count || runtime_hash_count != hash_count
            || !span(m, cache, hash_count, 8) || !span(m, hashes, hash_count, 4)) { b.invalid = true; return b; }
        if (forefoot::value<uint32_t>(hashes + uint32_t(index) * 4ULL) != expected) { b.invalid = true; return b; }
        const auto cached = forefoot::value<uintptr_t>(cache + uint32_t(index) * 8ULL);
        if (!cached) return b;
        Joint j{};
        if (!joint(cached, j) || j.hash != expected) { b.invalid = true; return b; }
        b.cached_joint = cached;
        b.cached_owner = j.owner;
        b.cached_joint_index = j.index;
        b.cached_hash = j.hash;
        const auto map_count = forefoot::value<uint64_t>(j.owner, 0x50);
        if (map_count) {
            const auto map = forefoot::value<uintptr_t>(j.owner, 0x48);
            if (map_count != j.count || !span(m, map, map_count, 2)) { b.invalid = true; return b; }
            const auto mapped = forefoot::value<int16_t>(map + uint32_t(j.index) * 2ULL);
            b.map_index = mapped;
            if (mapped >= 0) {
                const auto transform = forefoot::value<uintptr_t>(j.owner, 0x10);
                if (!span(m, transform, 1, 0x68)) { b.invalid = true; return b; }
                const auto parent = forefoot::value<uintptr_t>(transform, 0x60);
                if ((parent & 1) || !span(m, parent, 1, 0xd0)) { b.invalid = true; return b; }
                const auto skeleton = forefoot::value<uintptr_t>(parent, 0xc8);
                if (!span(m, skeleton, 1, 0x70)) { b.invalid = true; return b; }
                const auto list = forefoot::value<uintptr_t>(skeleton, 0x68);
                if (!span(m, list, 1, 0x20)) { b.invalid = true; return b; }
                const auto count = forefoot::value<uint32_t>(list, 0x1c);
                if (!count || count > 2048 || uint32_t(mapped) >= count || !span(m, list + 0x20, count, 8)) { b.invalid = true; return b; }
                Joint target{};
                if (!joint(forefoot::value<uintptr_t>(list + 0x20 + uint32_t(mapped) * 8ULL), target)
                    || target.owner != skeleton || target.index != mapped) { b.invalid = true; return b; }
                j = target;
            }
        }
        b.verified = true;
        b.effective_hash = j.hash;
        b.effective_joint = j.p;
        b.effective_owner = j.owner;
        b.effective_joint_index = j.index;
        if (symmetric) {
            const auto mirror = forefoot::value<int16_t>(j.info + uint32_t(j.index) * 64ULL, 14);
            b.symmetry_index = mirror;
            b.symmetry_verified = true;
            if (mirror >= 0) {
                Joint target{};
                if (uint32_t(mirror) >= j.count || !joint(forefoot::value<uintptr_t>(j.list + 0x20 + uint32_t(mirror) * 8ULL), target)
                    || target.owner != j.owner || target.index != mirror) { b.invalid = true; return b; }
                b.symmetry_hash = target.hash;
                b.symmetry_present = true;
            }
        }
        return b;
    }
};


enum class Reason { None, GeneralSpan, Count, Records, Hashes, TargetIndex,
                    Sources, SourceIndex, ReferenceIndex, MissingBinding,
                    BindingMismatch, DeclaredFoot, EffectiveFoot, OrdinaryFoot,
                    Rotation, UnknownFamily, Dispatch, UnknownDispatch, Material };
struct Result {
    int status{Compatible};
    Reason reason{Reason::None};
    unsigned record{};
    int32_t target_index{-1};
    uint32_t declared_hash{}, effective_hash{};
    uint8_t mode{}, source_count{}, stage{};
    bool addressing_proved{}, numeric_payload_unchecked{};
};
inline Result fail(int status, Reason reason, Result r = {}) {
    r.status = status; r.reason = reason; return r;
}

// Current a628230: G+72 -> 80-byte records, G+150 uint16 count.
// Record+8 is the only destination index; source/reference/parent are READS.
// All mode-byte cases, including native default, keep that same destination.
template<class Memory, class Bindings>
Result aims(const Memory& m, uintptr_t g, const Bindings& bindings) {
    if (!span(m, g, 1, 160)) return fail(Invalid, Reason::GeneralSpan);
    const auto n = forefoot::value<uint16_t>(g, 150);
    if (!n) { Result r{}; r.addressing_proved = true; return r; }
    if (n > 2048) return fail(Invalid, Reason::Count);
    const auto records = forefoot::value<uintptr_t>(g, 72);
    const auto hashes = forefoot::value<uintptr_t>(g, 112);
    const auto hn = forefoot::value<uint32_t>(g, 128);
    if (!span(m, records, n, 80)) return fail(Invalid, Reason::Records);
    if (!hn || hn > 2048 || !span(m, hashes, hn, 4)) return fail(Invalid, Reason::Hashes);
    Result deferred{};
    for (unsigned i = 0; i < n; ++i) {
        Result r{};
        r.record = i;
        const auto p = records + i * 80ULL;
        r.target_index = forefoot::value<int32_t>(p, 8);
        if (r.target_index < 0 || uint32_t(r.target_index) >= hn) return fail(Invalid, Reason::TargetIndex, r);
        r.declared_hash = forefoot::value<uint32_t>(hashes + uint32_t(r.target_index) * 4ULL);
        r.mode = forefoot::value<uint8_t>(p, 64);
        r.source_count = forefoot::value<uint8_t>(p, 65);
        r.stage = forefoot::value<uint8_t>(p, 67);
        // Native resolves/reads target, then skips ALL writes when sources==0.
        if (!r.source_count) continue;
        if (foot(r.declared_hash)) return fail(FootWriter, Reason::DeclaredFoot, r);
        const auto sources = forefoot::value<uintptr_t>(p);
        if (!span(m, sources, r.source_count, 8)) return fail(Invalid, Reason::Sources, r);
        for (unsigned j = 0; j < r.source_count; ++j) {
            const auto source = forefoot::value<int32_t>(sources + j * 8ULL);
            if (source < 0 || uint32_t(source) >= hn) return fail(Invalid, Reason::SourceIndex, r);
            // +4 is a float weight. Its value does not select a destination.
        }
        // Only modes1/2 may resolve +12. Every negative value takes native fallback.
        if (r.mode == 1 || r.mode == 2) {
            const auto reference = forefoot::value<int32_t>(p, 12);
            if (reference >= 0 && uint32_t(reference) >= hn) return fail(Invalid, Reason::ReferenceIndex, r);
        }
        // No symmetry +0x0e lookup exists in Aim. Mode4/5's +0x0c parent is read
        // for orientation only; world setter 37410 writes this same resolved Joint.
        const auto b = bindings(r.target_index, r.declared_hash, false);
        if (b.invalid) return fail(Invalid, Reason::BindingMismatch, r);
        if (!b.verified) {
            if (deferred.reason == Reason::None) deferred = fail(UnknownSections, Reason::MissingBinding, r);
            continue;
        }
        if (b.index != r.target_index || b.expected_hash != r.declared_hash || !b.effective_hash)
            return fail(Invalid, Reason::BindingMismatch, r);
        r.effective_hash = b.effective_hash;
        if (foot(r.effective_hash)) return fail(FootWriter, Reason::EffectiveFoot, r);
    }
    if (deferred.status != Compatible) return deferred;
    Result r{};
    r.addressing_proved = true;
    r.numeric_payload_unchecked = true;
    return r;
}


template<class Memory> int dispatch(const Memory& m, uintptr_t g) {
    if (forefoot::value<uintptr_t>(g, 88)) return UnknownSections;
    const auto n = forefoot::value<uint8_t>(g, 154);
    const auto p = forefoot::value<uintptr_t>(g, 96);
    if (!n || n > 64 || !span(m, p, n, 4)) return Invalid;
    bool material = false;
    for (unsigned i = 0; i < n; ++i) {
        const auto id = forefoot::value<uint32_t>(p + i * 4ULL);
        if (id == 4) material = true;
        else if (id > 3) return UnknownSections;
    }
    if (forefoot::value<uint16_t>(g, 152) && !material) return Invalid;
    return Compatible;
}


template<class Memory> int materials(const Memory& m, uintptr_t g) {
    const auto n = forefoot::value<uint16_t>(g, 152);
    if (!n) return Compatible;
    const auto p = forefoot::value<uintptr_t>(g, 80);
    const auto hashes = forefoot::value<uintptr_t>(g, 112);
    const auto hn = forefoot::value<uint32_t>(g, 128);
    if (n > 2048 || !span(m, p, n, 16) || !hn || hn > 2048 || !span(m, hashes, hn, 4)) return Invalid;
    for (unsigned i = 0; i < n; ++i) {
        const auto r = p + i * 16ULL;
        const auto source = forefoot::value<int32_t>(r);
        if (source < 0 || uint32_t(source) >= hn) return Invalid;
        if (forefoot::value<uint8_t>(r, 12) || forefoot::value<uint8_t>(r, 13)
            || forefoot::value<uint8_t>(r, 14) > 1 || forefoot::value<uint8_t>(r, 15)) return UnknownSections;
    }
    return Compatible;
}


}
