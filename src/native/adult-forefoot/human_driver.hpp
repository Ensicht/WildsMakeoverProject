#pragma once
#include <string_view>
#include "arm_driver.hpp"
#include "human_candidate_records.hpp"

namespace wmp_human_aux {
using wmp_arm::Address;
using wmp_arm::Selection;
inline constexpr std::array<uint32_t, 3> targets{3359309680U, 3503351743U, 1630202548U};
struct Policy { bool female{}; };
inline unsigned missing(const Selection& s) { return s.known ? 7U & ~s.existing : 0; }
inline std::string path(const Policy& p, const Selection& s) {
    const auto mask = missing(s);
    if (!mask) return {};
    char suffix[8]{};
    std::snprintf(suffix, sizeof(suffix), "%02x", mask);
    return std::string("WildsMakeoverProject/Constraints/HumanAux_")
        + (p.female ? "Female_" : "Male_") + suffix + ".jcns";
}

// Any ordinary writer owns the whole target, even a partial XYZ group.
template<class Memory> Selection general(const Memory& m, Address g) {
    using forefoot::value;
    using wmp_arm::span;
    if (!span(m, g, 1, 160)) return {};
    for (unsigned off : {132U, 138U, 140U, 142U, 144U, 146U, 148U, 150U, 152U})
        if (value<uint16_t>(g, off)) return {};
    if (value<Address>(g, 88)) return {};
    const auto n = value<uint8_t>(g, 154);
    const auto schedule = value<Address>(g, 96);
    if (!n || n > 64 || !span(m, schedule, n, 4)) return {};
    for (unsigned i = 0; i < n; ++i) if (value<uint32_t>(schedule + i * 4ULL)) return {};
    const auto count = value<uint16_t>(g, 134);
    const auto records = value<Address>(g, 8), hashes = value<Address>(g, 112);
    const auto hash_count = value<uint32_t>(g, 128);
    if (count > 2048 || hash_count > 2048 || !span(m, records, count, 80)
        || !span(m, hashes, hash_count, 4)) return {};
    Selection result{true, 0, false, false};
    for (unsigned i = 0; i < count; ++i) {
        const auto r = records + i * 80ULL;
        const auto index = value<int32_t>(r, 32);
        const auto target = value<uint32_t>(r, 36);
        if (index < 0 || unsigned(index) >= hash_count || value<uint32_t>(hashes + index * 4ULL) != target) return {};
        bool matched = false;
        for (unsigned bit = 0; bit < targets.size(); ++bit) if (target == targets[bit]) {
            result.existing |= 1U << bit;
            matched = true;
        }
        result.extra_output |= !matched;
    }
    return result;
}
template<class Memory> bool loaded(const Memory& m, Address r) {
    using forefoot::value;
    using wmp_arm::span;
    // +0x39 caches a native query; detached resources can have complete data with it still zero.
    if (!span(m, r, 1, 0x68)) return false;
    const auto d = value<Address>(r, 0x60);
    if (!span(m, d, 1, 48) || value<uint32_t>(d) != 102
        || value<uint32_t>(d, 4) != 0x736e636a || value<uint32_t>(d, 40) != 1) return false;
    const auto kinds = value<Address>(d, 16), sections = value<Address>(d, 32);
    return span(m, kinds, 1, 1) && span(m, sections, 1, 8) && value<uint8_t>(kinds) == 15
        && span(m, value<Address>(sections), 1, 160);
}
template<class Memory> Selection resource(const Memory& m, Address r) {
    using forefoot::value;
    using wmp_arm::span;
    if (!r) return {true, 0, false, false};
    if (!loaded(m, r)) return {};
    const auto d = value<Address>(r, 0x60);
    if (!span(m, d, 1, 48) || value<uint32_t>(d) != 102
        || value<uint32_t>(d, 4) != 0x736e636a || value<uint32_t>(d, 40) != 1) return {};
    const auto kinds = value<Address>(d, 16), sections = value<Address>(d, 32);
    if (!span(m, kinds, 1, 1) || !span(m, sections, 1, 8) || value<uint8_t>(kinds) != 15) return {};
    return general(m, value<Address>(sections));
}

template<class Memory> bool candidate_name(const Memory& m, Address p, std::string_view expected) {
    if (!wmp_arm::span(m, p, expected.size() + 1, 2)) return false;
    for (size_t i = 0; i <= expected.size(); ++i)
        if (forefoot::value<uint16_t>(p + i * 2) != (i < expected.size() ? expected[i] : 0)) return false;
    return true;
}

// Only our prepared private payload needs complete nested readiness; original writers stay permissive.
template<class Memory> Selection candidate(const Memory& m, Address r, bool female) {
    using forefoot::value;
    using wmp_arm::span;
    const auto result = resource(m, r);
    if (!result.known || !result.existing || result.extra_output) return {};
    const auto d = value<Address>(r, 0x60);
    const auto g = value<Address>(value<Address>(d, 32));
    const auto records = value<Address>(g, 8), hashes = value<Address>(g, 112);
    const auto deps = value<Address>(g, 104);
    unsigned groups = 0, rows = 0;
    for (unsigned bit = 0; bit < 3; ++bit) if (result.existing & (1U << bit)) {
        ++groups; rows += bit < 2 ? 4 : 1;
    }
    if (value<uint16_t>(g, 134) != rows || value<uint16_t>(g, 136) != groups
        || value<uint32_t>(g, 128) != groups * 2 || !span(m, deps, groups, 16)
        || value<Address>(g) != records || value<Address>(g, 120)
        || value<uint32_t>(g, 154) != 0x01000101U || value<uint16_t>(g, 158)) return {};
    for (unsigned off = 24; off <= 88; off += 8) if (value<Address>(g, off)) return {};
    for (unsigned off : {16U, 96U}) {
        const auto empty = value<Address>(g, off);
        if (!span(m, empty, 1, 16) || value<uint64_t>(empty) || value<uint64_t>(empty, 8)) return {};
    }
    constexpr const char* names[]{"L_Deltoid_HJ_00", "R_Deltoid_HJ_00", "R_Shoulder_HJ_00"};
    constexpr const char* sources[]{"L_UpperArm", "R_UpperArm", "R_Shoulder"};
    constexpr uint32_t source_hashes[]{1345121450U, 2725057162U, 767461792U};
    unsigned row = 0, group = 0;
    for (unsigned bit = 0; bit < 3; ++bit) if (result.existing & (1U << bit)) {
        const auto index = group * 2;
        if (value<uint32_t>(hashes + index * 4ULL) != targets[bit]
            || value<uint32_t>(hashes + (index + 1) * 4ULL) != source_hashes[bit]) return {};
        const auto dep = deps + group * 16ULL;
        const auto values = value<Address>(dep);
        if (value<uint32_t>(dep, 8) != 1 || value<uint32_t>(dep, 12)
            || !span(m, values, 2, 4) || value<uint32_t>(values) != targets[bit]
            || value<uint32_t>(values, 4) != source_hashes[bit]) return {};
        for (unsigned j = 0; j < (bit < 2 ? 4U : 1U); ++j, ++row) {
            const auto c = records + row * 80ULL;
            const auto s = value<Address>(c, 8);
            if (value<Address>(c) || value<Address>(c, 24) || value<uint8_t>(c, 45) != 1
                || !span(m, s, 1, 72) || value<Address>(s)
                || value<int32_t>(c, 32) != int32_t(index) || value<uint32_t>(c, 36) != targets[bit]
                || value<int32_t>(s, 16) != int32_t(index + 1)
                || !candidate_name(m, value<Address>(c, 16), names[bit])
                || !candidate_name(m, value<Address>(s, 8), sources[bit])) return {};
            // These published curves are inline, not pointers. Compare every donor nonreference byte.
            const auto& native = candidate_records[female ? 1 : 0][(bit < 2 ? bit * 4 : 8) + j];
            for (unsigned k = 0; k < native.scalar.size(); ++k)
                if (value<uint32_t>(c, 40 + k * 4) != native.scalar[k]) return {};
            for (unsigned k = 0; k < native.source.size(); ++k)
                if (value<uint32_t>(s, 20 + k * 4) != native.source[k]) return {};
        }
        ++group;
    }
    return result;
}
} // namespace wmp_human_aux
