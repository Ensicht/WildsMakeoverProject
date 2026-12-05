#pragma once
#include "EarlyFaceSources.hpp"
#include "GlobalTemplates.hpp"

namespace wmp::static_npc::small_wyverian {
struct Material {
    std::string_view asset, actor, equipment, face, appearance;
    int32_t native_gender, armor_gender, core, fixed_id;
    float body, size;
    bool size_override;
    Digest original_digest, visual_digest;
    std::span<const uint8_t> visual;
    std::span<const std::string_view> dependencies;
    bool same_sex;
};
}
#include "SmallWyverian.generated.hpp"

namespace wmp::static_npc::small_wyverian {
inline const Material* find(const GlobalStateTemplate& state, int32_t gender, bool require_hunter_head) {
    if ((gender != 0 && gender != 1) || !state.source_visual.empty() || !state.parents.empty()) return nullptr;
    const auto found = std::find_if(materials.begin(), materials.end(), [&](const auto& proof) {
        if (proof.armor_gender != gender || proof.asset != state.asset || proof.actor != state.npc || proof.original_digest != state.original_visual_digest)
            return false;
        if (proof.same_sex && !require_hunter_head) return false;
        return (state.status == "structural" && proof.native_gender == state.gender && proof.core == state.core
                && proof.equipment == state.private_equipment) ||
                (state.reason == "native_gender_unset_requires_family_specific_binding" && proof.native_gender == -1);
    });
    return found == materials.end() ? nullptr : &*found;
}

inline bool verify(publication::StoredRangeCache& cache, const Material& proof) {
    return early_face::verified_stored(cache, proof.asset, stock) &&
        std::all_of(proof.dependencies.begin(), proof.dependencies.end(), [&](const auto dependency) {
            return early_face::verified_stored(cache, dependency, stock);
        });
}
}
