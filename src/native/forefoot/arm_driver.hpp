#pragma once
#include <array>
#include <cstdio>
#include <limits>
#include <string>
#include "forefoot_core.hpp"
#include "arm_constants.hpp"

namespace wmp_arm {
using Address = uintptr_t;
inline constexpr std::array<uint32_t, 8> targets{
    2310257860U, 1630202548U, 1261735208U, 989870218U,
    2679308541U, 3989021202U, 1919485832U, 233364624U};
inline constexpr std::array<uint32_t, 18> extra_targets{
    606572796U, 192156031U, 1027962765U, 1294025266U,
    628631028U, 3055407276U, 3477805880U, 2587662668U,
    3450939617U, 188166438U, 344059126U, 2709017424U,
    406713889U, 4243516957U, 3511182404U, 2312620624U,
    3359309680U, 3503351743U};
inline constexpr const char* full_path = "WildsMakeoverProject/Constraints/WyverianPinkyArmsFull.jcns";
struct Selection {
    bool known{};
    unsigned existing{};
    bool pinky_output{};
    bool extra_output{};
    unsigned missing() const { return known ? 255U & ~existing : 0; }
    bool full_missing() const { return known && !existing && !extra_output; }
};
template<class Memory> bool span(const Memory& m, Address p, size_t n, size_t size) {
    return !n || (p && size && n <= std::numeric_limits<size_t>::max() / size
        && p <= UINTPTR_MAX - n * size && m.range(p, n * size, false));
}
inline std::string path(unsigned mask) {
    if (!mask) return "WildsMakeoverProject/Constraints/WyverianPinky_DSG.jcns";
    char suffix[8]{};
    std::snprintf(suffix, sizeof(suffix), "%02x", mask);
    return std::string("WildsMakeoverProject/Constraints/WyverianPinkyArm_") + suffix + ".jcns";
}
inline std::string path(const Selection& selection) {
    return selection.full_missing() ? full_path : path(selection.missing());
}
template<class Memory> Selection general(const Memory& m, Address g) {
    using forefoot::value;
    if (!span(m, g, 1, 160)) return {};
    bool known = true;
    for (unsigned off : {132U, 138U, 140U, 142U, 144U, 146U, 148U, 150U, 152U})
        if (value<uint16_t>(g, off)) known = false;
    if (value<Address>(g, 88)) known = false;
    const auto scheduled = value<uint8_t>(g, 154);
    const auto schedule = value<Address>(g, 96);
    if (!scheduled || scheduled > 64 || !span(m, schedule, scheduled, 4)) known = false;
    else for (unsigned i = 0; i < scheduled; ++i)
        if (value<uint32_t>(schedule + i * 4ULL)) known = false;
    const auto count = value<uint16_t>(g, 134);
    const auto records = value<Address>(g, 8), hashes = value<Address>(g, 112);
    const auto hash_count = value<uint32_t>(g, 128);
    if (count > 2048 || hash_count > 2048 || !span(m, records, count, 80)
        || !span(m, hashes, hash_count, 4)) return {};
    Selection out{known, 0, false};
    for (unsigned i = 0; i < count; ++i) {
        const auto r = records + i * 80ULL;
        const auto index = value<int32_t>(r, 32);
        const auto target = value<uint32_t>(r, 36);
        if (index < 0 || unsigned(index) >= hash_count || value<uint32_t>(hashes + index * 4ULL) != target)
            return {};
        // Any declared pinky scalar prevents adding another finger writer.
        for (auto pinky : pinky_targets) if (target == pinky) out.pinky_output = true;
        // A partial existing arm graph must never receive the full graph.
        for (auto extra : extra_targets) if (target == extra) out.extra_output = true;
        for (unsigned bit = 0; bit < targets.size(); ++bit) if (target == targets[bit]) {
            if (value<uint8_t>(r, 47) != 4 || value<uint8_t>(r, 46) != 49 || value<uint8_t>(r, 77)
                || value<Address>(r) || value<uint8_t>(r, 44) || value<Address>(r, 24)
                || value<uint32_t>(r, 40)) { out.known = false; continue; }
            const auto sources = value<uint8_t>(r, 45);
            const auto source = value<Address>(r, 8);
            if (sources != 1 || !span(m, source, sources, 72) || value<Address>(source)
                || value<uint8_t>(source, 24) != 3 || value<uint8_t>(source, 25) != 3) {
                out.known = false; continue;
            }
            const auto source_index = value<int32_t>(source, 16);
            if (source_index < 0 || unsigned(source_index) >= hash_count) { out.known = false; continue; }
            out.existing |= 1U << bit;
        }
    }
    return out;
}
template<class Memory> Selection resource(const Memory& m, Address r) {
    using forefoot::value;
    if (!r) return {true, 0, false};
    if (!span(m, r, 1, 0x68) || value<uint8_t>(r, 0x39) != 1) return {};
    const auto d = value<Address>(r, 0x60);
    if (!span(m, d, 1, 48) || value<uint32_t>(d) != 102
        || value<uint32_t>(d, 4) != 0x736e636a || value<uint32_t>(d, 40) != 1) return {};
    const auto kinds = value<Address>(d, 16), sections = value<Address>(d, 32);
    if (!span(m, kinds, 1, 1) || !span(m, sections, 1, 8) || value<uint8_t>(kinds) != 15) return {};
    return general(m, value<Address>(sections));
}
} // namespace wmp_arm
