#pragma once
#include <nlohmann/json.hpp>
#include "GlobalTemplates.hpp"
#include "PublicationStartup.hpp"
#include "NativeResourceIntegrity.hpp"

namespace wmp::static_npc {
namespace legacy_native { struct Route; }
struct LegacyDependency { std::string path; Digest digest; };
struct LegacyStage {
    Bytes equipment, visual;
    Digest equipment_digest, visual_digest;
    std::array<LegacyDependency, 5> dependencies;
    std::vector<PrivateNativeResource> auxiliary;
    nlohmann::json extra_slot, weapon, weapon_value;
    const legacy_native::Route* native_route{};
};
struct LegacyStockProof {
    std::string_view path, archive;
    Digest digest, stored_digest;
    uint64_t archive_bytes, offset, stored_bytes;
};

struct LegacyWeaponProof {
    Digest equipment;
    bool instantiated;
    int32_t id, type_index, type_value;
    uint32_t condition_count;
};

inline bool exact_legacy_dependency(std::string_view path) {
    if (!path.starts_with("natives/stm/gamedesign/equip/_prefab/armor/") || !path.ends_with(".pfb.18") ||
        path.find("..") != path.npos || path.find("/./") != path.npos || path.find("//") != path.npos) return false;
    return std::all_of(path.begin(), path.end(), [](char ch) {
        return (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '/' || ch == '_' || ch == '-' || ch == '.';
    });
}

inline bool paired_visual_reference(std::span<const uint8_t> bytes, std::string_view route) {
    constexpr std::string_view prefix = "natives/STM/";
    if (!route.starts_with(prefix) || !route.ends_with(".user.3")) return false;
    route.remove_prefix(prefix.size());
    route.remove_suffix(2);
    size_t matches = 0;
    for (size_t i = 0; i + 2 * (route.size() + 1) <= bytes.size(); i += 2) {
        bool match = true;
        for (size_t j = 0; j < route.size(); ++j) {
            constexpr auto lower = [](uint8_t c) { return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c; };
            if (lower(bytes[i + j * 2]) != lower(static_cast<uint8_t>(route[j])) || bytes[i + j * 2 + 1]) {
                match = false;
                break;
            }
        }
        if (match && bytes[i + route.size() * 2] == 0 && bytes[i + route.size() * 2 + 1] == 0) ++matches;
    }
    return matches == 2;
}

} // namespace wmp::static_npc

#include "LegacyStockProof.generated.hpp"
#include "LegacyWeaponProof.generated.hpp"

namespace wmp::static_npc {
inline const LegacyWeaponProof* legacy_weapon_proof(const Digest& digest) {
    for (const auto& row : legacy_weapon_proofs)
        if (row.equipment == digest) return &row;
    return nullptr;
}
}
