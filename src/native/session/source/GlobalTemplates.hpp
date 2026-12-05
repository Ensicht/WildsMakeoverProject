#pragma once
#include "Equipment.hpp"

namespace wmp::static_npc {
struct SharedParentTemplate {
    std::string_view source, destination;
    Digest original_digest, redirected_digest;
    std::span<const std::uint8_t> bytes;
    bool private_owned;
};
struct GlobalStateTemplate {
    std::string_view asset, npc, canonical, status;
    Digest original_visual_digest;
    std::string_view reason{}, private_equipment{}, equipment_route{}, opposite_reason{};
    int32_t gender = -1, core = -1;
    bool requires_runtime_size = false;
    Digest visual_digest{};
    std::span<const std::uint8_t> neutral{}, visual{};
    EquipmentLayout layout{};
    std::string_view source_visual{};
    std::span<const SharedParentTemplate> parents{};
    AuthorArmamentLayout author_armament{};
};
} // namespace wmp::static_npc

#include "GlobalTemplateIndex.generated.hpp"
