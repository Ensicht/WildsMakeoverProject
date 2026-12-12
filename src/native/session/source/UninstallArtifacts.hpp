#pragma once
#include "Equipment.hpp"

namespace wmp::static_npc::uninstall {
namespace artifacts {
using View = std::span<const std::uint8_t>;

inline std::optional<std::uint64_t> hex(std::string_view text, std::size_t width) {
    if (text.size() != width) return {};
    std::uint64_t value = 0;
    for (const char c : text) {
        unsigned digit;
        if (c >= '0' && c <= '9') digit = static_cast<unsigned>(c - '0');
        else if (c >= 'a' && c <= 'f') digit = static_cast<unsigned>(c - 'a' + 10);
        else return {};
        value = (value << 4) | digit;
    }
    return value;
}

// NpcNeckResource.key hashes the complete output, including the v7 header.
inline std::uint64_t key(View data) {
    std::uint64_t hash = 0xcbf29ce484222325ULL;
    for (const auto byte : data) hash = (hash ^ byte) * 0x100000001b3ULL;
    return hash;
}

enum class Kind { neck, leg, sole };
struct Skeleton { Kind kind; std::uint64_t output; };

inline std::optional<Skeleton> skeleton(std::string_view name) {
    constexpr std::string_view suffix = ".fbxskel.7";
    if (!name.ends_with(suffix)) return {};
    name.remove_suffix(suffix.size());
    const auto split = name.find('_', 4);
    if (!name.starts_with("wmp_") || split == name.npos) return {};
    const auto family = name.substr(4, split - 4);
    name.remove_prefix(split + 1);
    Kind kind = Kind::leg;
    if (family == "neck" || family == "adultleg1" || family == "humanreach1") {
        if (family == "neck") {
            if (!name.starts_with("r114_")) return {};
            name.remove_prefix(5);
            kind = Kind::neck;
        }
        // Only NpcNeckCache has two additional collision slots.
        if (name.ends_with("_1") || name.ends_with("_2")) name.remove_suffix(2);
    } else {
        // NpcSmallHeelResource.current_name plus retired AdultSole6 and SmallHeel10.
        constexpr std::string_view versions[] = {
            "adultsole1","adultsole2","adultsole3","adultsole4","adultsole5",
            "adultsole6","adultsole7","adultsole8","adultsole9",
            "smallheel2","smallheel3","smallheel4","smallheel5","smallheel8",
            "smallheel9","smallheel10","smallheel11","smallheel12"
        };
        if (!std::ranges::any_of(versions, [family](auto v) { return family == v; })) return {};
        if (name.size() != 33 || name[16] != '_' || !hex(name.substr(0, 16), 16)) return {};
        name.remove_prefix(17);
        kind = Kind::sole;
    }
    const auto output = hex(name, 16);
    if (!output) return {};
    return Skeleton{kind, *output};
}

// Input is little-endian. Bound each header, record and string before reading.
template<class T> inline T field(View bytes, std::size_t offset) {
    T result;
    std::memcpy(&result, bytes.data() + offset, sizeof(T));
    return result;
}

inline bool layout(View bytes, Kind kind) {
    if (bytes.size() < 64 || bytes.size() > 2U * 1024 * 1024 ||
        field<std::uint32_t>(bytes, 0) != 7 || field<std::uint32_t>(bytes, 4) != 1852599155) return false;
    const auto first = field<std::uint64_t>(bytes, 16);
    const auto count = field<std::uint64_t>(bytes, 32);
    if (!count || count > 4096 || first < 40 || first > bytes.size() ||
        count * 64 > bytes.size() - first) return false;
    const auto end = first + count * 64;
    auto cursor = end + count * 8;
    // Neck variants retain the source's string layout. Leg and heel producers
    // require a packed name block immediately following the sorted joint index.
    const bool packed = kind != Kind::neck;
    if (packed && (first != 48 || field<std::uint64_t>(bytes, 8) != 0 ||
        field<std::uint64_t>(bytes, 24) != end || field<std::uint64_t>(bytes, 40) != 0 ||
        cursor >= bytes.size())) return false;
    constexpr std::u16string_view neck[] = {u"Spine_2",u"Neck_0",u"Neck_1",u"Head"};
    constexpr std::u16string_view leg[] = {
        u"L_Thigh",u"L_Knee",u"L_Shin",u"L_Foot",u"R_Thigh",u"R_Knee",u"R_Shin",u"R_Foot"
    };
    constexpr std::u16string_view sole[] = {
        u"WMP_L_SoleHeel",u"WMP_L_SoleFront",u"WMP_L_SoleToe",
        u"WMP_R_SoleHeel",u"WMP_R_SoleFront",u"WMP_R_SoleToe"
    };
    using Names = std::span<const std::u16string_view>;
    const auto required = kind == Kind::neck ? Names(neck) : kind == Kind::leg ? Names(leg) : Names(sole);
    std::array<int, 8> parents{}, indices{};
    indices.fill(-1);
    for (std::size_t i = 0; i < count; ++i) {
        const auto at = first + i * 64;
        const auto offset = field<std::uint64_t>(bytes, at);
        const auto parent = field<std::int16_t>(bytes, at + 12);
        if (offset < end || offset >= bytes.size() || offset % 2 || (packed && offset != cursor) ||
            parent < -1 || parent >= static_cast<int>(packed ? i : count)) return false;
        cursor = offset;
        for (;;) {
            if (cursor + 2 > bytes.size() || cursor - offset > 512) return false;
            if (!field<std::uint16_t>(bytes, cursor)) break;
            cursor += 2;
        }
        for (std::size_t k = 0; k < required.size(); ++k) {
            const auto size = required[k].size() * sizeof(char16_t);
            if (size == cursor - offset && !std::memcmp(bytes.data() + offset, required[k].data(), size)) {
                if (indices[k] >= 0) return false;
                indices[k] = static_cast<int>(i);
                parents[k] = parent;
            }
        }
        cursor += 2;
    }
    for (std::size_t i = 0; i < required.size(); ++i) {
        if (indices[i] < 0 || (kind != Kind::sole && i % 4 && parents[i] != indices[i-1])) return false;
    }
    return !packed || cursor == bytes.size();
}

inline std::optional<std::uint32_t> geometry(std::string_view name) {
    constexpr std::string_view prefix = "wmpadultsupportgeometry", suffix = ".jcns.102";
    if (!name.starts_with(prefix) || !name.ends_with(suffix) ||
        name.size() != prefix.size() + 8 + suffix.size()) return {};
    const auto bits = hex(name.substr(prefix.size(), 8), 8);
    if (!bits || (*bits & 0x7f800000U) == 0x7f800000U) return {};
    return static_cast<std::uint32_t>(*bits);
}
} // namespace artifacts

inline bool skeleton_name(std::string_view name) {
    return artifacts::skeleton(name).has_value();
}

inline bool skeleton_owned(std::string_view name, std::span<const std::uint8_t> data) {
    const auto parsed = artifacts::skeleton(name);
    // Never classify either packaged stock rig as derived, even under a new name.
    return parsed && parsed->output != 0x75030eb74cd77384ULL && parsed->output != 0x442922494b75ba03ULL &&
        artifacts::layout(data, parsed->kind) && artifacts::key(data) == parsed->output;
}

inline bool geometry_name(std::string_view name) {
    return artifacts::geometry(name).has_value();
}

inline bool geometry_owned(std::string_view name, std::span<const std::uint8_t> data,
                           std::span<const std::uint8_t> reference) {
    // NpcAdultSolePlacement emits exactly three copies of the finite float
    // represented by the filename. The unmodified Place and Reset palettes
    // never have generated names. A missing or altered template fails closed.
    const auto token = artifacts::geometry(name);
    if (!token || data.size() != 816 || reference.size() != data.size() ||
        artifacts::key(reference) != 0xcd99e1bbc4f8bc6eULL) return false;
    constexpr std::size_t start = 0x254, end = 0x260;
    if (std::memcmp(data.data(), reference.data(), start) ||
        std::memcmp(data.data() + end, reference.data() + end, data.size() - end)) return false;
    for (auto i = start; i < end; i += 4)
        if (artifacts::field<std::uint32_t>(data, i) != *token) return false;
    return true;
}
} // namespace wmp::static_npc::uninstall
