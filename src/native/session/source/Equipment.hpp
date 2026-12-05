#pragma once
#include <windows.h>
#include <bcrypt.h>
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <optional>
#include <span>
#include <string_view>
#include <vector>

namespace wmp::static_npc {
using Bytes = std::vector<std::uint8_t>;
using Digest = std::array<std::uint8_t, 32>;
using Outfit = std::array<std::array<std::int32_t, 2>, 5>;

// Layouts are prepared from the installed neutral template, with RSZ field
// type/size checks. They never carry the outfit selected for this process.
struct SlotFields { std::uint32_t enabled, armor, sub; };
struct AuthorArmamentLayout {
    SlotFields sixth_slot;
    std::uint32_t weapon_enabled, weapon_id, weapon_type, conditions, conditions_end;
};
enum class EquipmentBody { empty_direct_body, retained_helper };
struct EquipmentLayout {
    std::uint32_t bytes, unique;
    Digest digest;
    std::array<SlotFields, 5> parts;
    EquipmentBody body = EquipmentBody::empty_direct_body;
};
struct StateTemplate {
    std::string_view source_visual, neutral_equipment, private_equipment;
    EquipmentLayout layout;
};

inline std::optional<Digest> sha256(std::span<const std::uint8_t> raw) {
    if (raw.size() > UINT32_MAX) return {};
    Digest digest{};
    // Windows CNG pseudo-handles require Windows 10+ (the game already does).
    if (BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, const_cast<PUCHAR>(raw.data()),
                   static_cast<ULONG>(raw.size()), digest.data(), static_cast<ULONG>(digest.size())) < 0) return {};
    return digest;
}

inline bool matches_template(std::span<const std::uint8_t> raw, const EquipmentLayout& layout) {
    return raw.size() == layout.bytes && raw.size() >= 48 &&
           std::memcmp(raw.data(), "USR\0", 4) == 0 && sha256(raw) == layout.digest;
}

// A failed check produces no equipment output. No RSZ pointers escape this
// call. Only the certified offsets of five slots and _IsUnique are writable.
// The template compiler certifies a retained helper from its VisualSetting
// and material graph. An outfit selection cannot override that body route.
inline std::optional<Bytes> assemble_equipment(std::span<const std::uint8_t> neutral,
                                               const EquipmentLayout& layout, const Outfit& selected) {
    for (const auto& pair : selected) {
        if (pair[0] < 0 || pair[0] > 999 || pair[1] < 0 || pair[1] > 999) return {};
    }
    if (!matches_template(neutral, layout)) return {};
    std::array<std::pair<std::size_t, std::size_t>, 16> ranges{};
    std::size_t count = 0;
    auto field = [&](std::size_t offset, std::size_t width) {
        if (offset < 48 || offset > neutral.size() || width > neutral.size() - offset ||
            (width == 4 && offset % 4 != 0)) return false;
        ranges[count++] = {offset, offset + width};
        return true;
    };
    if (!field(layout.unique, 1)) return {};
    if (neutral[layout.unique] > 1 ||
        (layout.body == EquipmentBody::retained_helper && neutral[layout.unique] != 1)) return {};
    for (const auto& part : layout.parts) {
        if (!field(part.enabled, 1) || !field(part.armor, 4) || !field(part.sub, 4)) return {};
    }
    std::sort(ranges.begin(), ranges.end());
    for (std::size_t i = 1; i < count; ++i) if (ranges[i-1].second > ranges[i].first) return {};
    Bytes raw(neutral.begin(), neutral.end());
    auto write_id = [&](std::size_t offset, std::int32_t value) {
        for (int b = 0; b < 4; ++b) raw[offset + b] = static_cast<std::uint8_t>(value >> (8 * b));
    };
    if (layout.body == EquipmentBody::empty_direct_body) raw[layout.unique] = 0;
    for (std::size_t i = 0; i < selected.size(); ++i) {
        const auto& part = layout.parts[i];
        raw[part.enabled] = 1;
        write_id(part.armor, selected[i][0]);
        write_id(part.sub, selected[i][1]);
    }
    return raw;
}
}  // namespace wmp::static_npc
