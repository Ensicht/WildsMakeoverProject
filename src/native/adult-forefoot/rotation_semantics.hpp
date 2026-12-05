#pragma once
#include "wmp_aim_semantics.hpp"
namespace wmp_rotation_semantics {
using namespace wmp_aim_semantics;
enum class Reason {
    None, GeneralSpan, Count, RecordSpan, MapSpan, HashSpan, IndexSpan,
    TargetIndex, SourceIndex, Schedule, UnknownDispatch, UnknownFamily,
    MissingBinding, BindingMismatch, MissingSymmetry, DeclaredFoot, ResolvedFoot,
    OrdinaryFoot, Material
};
struct Result {
    int status{Compatible};
    Reason reason{Reason::None};
    unsigned record{};
    int32_t target_index{-1}, source_index{-1};
    uint32_t target_hash{}, source_hash{}, resolved_hash{}, symmetry_hash{};
    uint32_t flags{};
    uint8_t stage{};
    bool addressing_proved{};
    bool numeric_payload_unchecked{};
};

inline Result fail(int status, Reason why, Result result = {}) {
    result.status = status;
    result.reason = why;
    return result;
}

template<class Memory, class Bindings>
Result rotations(const Memory& m, uintptr_t g, const Bindings& bindings) {
    if (!span(m, g, 1, 160)) return fail(Invalid, Reason::GeneralSpan);
    const auto expressions = forefoot::value<uint16_t>(g, 140);
    const auto maps = forefoot::value<uint16_t>(g, 142);
    // a627280 visits min(expressions,maps), and visits nothing if either is 0.
    const auto count = std::min(expressions, maps);
    if (!count) { Result r{}; r.addressing_proved = true; return r; }
    if (count > 2048) return fail(Invalid, Reason::Count);
    const auto records = forefoot::value<uintptr_t>(g, 24);
    const auto stages = forefoot::value<uintptr_t>(g, 32);
    const auto sources = forefoot::value<uintptr_t>(g, 40);
    const auto targets = forefoot::value<uintptr_t>(g, 48);
    const auto hashes = forefoot::value<uintptr_t>(g, 112);
    const auto hash_count = forefoot::value<uint32_t>(g, 128);
    if (!span(m, records, count, 56)) return fail(Invalid, Reason::RecordSpan);
    if (!span(m, stages, count, 1)) return fail(Invalid, Reason::MapSpan);
    if (!span(m, sources, count, 4) || !span(m, targets, count, 4)) return fail(Invalid, Reason::IndexSpan);
    if (!hash_count || hash_count > 2048 || !span(m, hashes, hash_count, 4)) return fail(Invalid, Reason::HashSpan);
    Result deferred{};
    for (unsigned i = 0; i < count; ++i) {
        Result r{};
        r.record = i;
        r.target_index = forefoot::value<int32_t>(targets + i * 4ULL);
        r.source_index = forefoot::value<int32_t>(sources + i * 4ULL);
        if (r.target_index < 0 || uint32_t(r.target_index) >= hash_count) return fail(Invalid, Reason::TargetIndex, r);
        if (r.source_index < 0 || uint32_t(r.source_index) >= hash_count) return fail(Invalid, Reason::SourceIndex, r);
        r.target_hash = forefoot::value<uint32_t>(hashes + uint32_t(r.target_index) * 4ULL);
        r.source_hash = forefoot::value<uint32_t>(hashes + uint32_t(r.source_index) * 4ULL);
        r.stage = forefoot::value<uint8_t>(stages + i);
        const auto p = records + i * 56ULL;
        r.flags = forefoot::value<uint32_t>(p, 40);
        // Current native writes RCX (General+48), reading RDX (General+40).
        // Embedded words +32/+36 are NOT used for target selection here.
        if (foot(r.target_hash)) return fail(FootWriter, Reason::DeclaredFoot, r);
        // Full current evaluator/kernel proof: flags only use bits 0,1,12,13.
        // Bit1 adds a destination; bits0/12/13 affect values, not addressing.
        // Other bits are ignored. No float payload is used to choose a Joint.
        // This is foot-writer analysis, not a quaternion/visual-validity validator.
        r.numeric_payload_unchecked = true;
        // Stage bytes only gate execution. Inspect every possible stage.
        const auto b = bindings(r.target_index, r.target_hash, (r.flags & 2) != 0);
        if (b.invalid) return fail(Invalid, Reason::BindingMismatch, r);
        if (b.absent) continue;
        if (!b.verified) {
            const int status = b.pending ? Pending : UnknownSections;
            if (deferred.status == Compatible || (status == UnknownSections && deferred.status == Pending))
                deferred = fail(status, Reason::MissingBinding, r);
            continue;
        }
        if (b.index != r.target_index || b.expected_hash != r.target_hash || !b.effective_hash)
            return fail(Invalid, Reason::BindingMismatch, r);
        r.resolved_hash = b.effective_hash;
        r.symmetry_hash = b.symmetry_hash;
        if (foot(b.effective_hash)) return fail(FootWriter, Reason::ResolvedFoot, r);
        if (r.flags & 2) {
            if (!b.symmetry_verified) {
                if (deferred.status == Compatible || deferred.status == Pending) deferred = fail(UnknownSections, Reason::MissingSymmetry, r);
                continue;
            }
            if (b.symmetry_present && !b.symmetry_hash) return fail(Invalid, Reason::BindingMismatch, r);
            if (b.symmetry_present && foot(b.symmetry_hash)) return fail(FootWriter, Reason::ResolvedFoot, r);
        }
    }
    if (deferred.status != Compatible) return deferred;
    Result r{};
    r.addressing_proved = true;
    r.numeric_payload_unchecked = true;
    return r;
}


}
