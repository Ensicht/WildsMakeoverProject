#pragma once
#include "EarlyFaceSources.hpp"
#include "GlobalTemplates.hpp"

namespace wmp::static_npc::runtime_size {
struct Material {
    std::string_view asset, actor;
    int32_t gender, core, fixed_id, skeleton;
    float body, baseline, adult, height, scale, override_size;
    Digest source_digest, base_digest, visual_digest;
    std::span<const uint8_t> visual;
    std::span<const std::string_view> dependencies;
    struct {
        std::string_view face{}, appearance{}, appearance_type{};
        bool original_size_override = false;
    } retained_head{};
    bool has_projection() const { return baseline > 0; }
};
}
#include "RuntimeSize.generated.hpp"
#include "AgeRetention.generated.hpp"
#include "AgeDonor.generated.hpp"
#include "AgeStockDonors.generated.hpp"

namespace wmp::static_npc::runtime_size {
inline const Material* find(const GlobalStateTemplate& state, int32_t gender, bool age = false) {
    if (!state.source_visual.empty() || !state.parents.empty()) return nullptr;
    if (age ? (state.gender != 0 || gender != 1) : (!state.requires_runtime_size || gender != state.gender))
        return nullptr;
    const auto candidates = age ? std::span<const Material>(age_retained) : std::span<const Material>(materials);
    const auto found = std::find_if(candidates.begin(), candidates.end(), [&](const auto& proof) {
        return proof.asset == state.asset && proof.actor == state.npc && proof.gender == state.gender && proof.core == state.core &&
               proof.source_digest == state.original_visual_digest && proof.base_digest == state.visual_digest;
    });
    return found == candidates.end() ? nullptr : &*found;
}

inline std::span<const face_material::StoredSource> stored_sources(const Material& proof) {
    return proof.retained_head.face.empty() ? std::span<const face_material::StoredSource>(stock) :
        std::span<const face_material::StoredSource>(age_stock);
}

inline bool remaining_relay_sources(const Material& proof, std::span<const std::string_view> relay_paths,
        std::span<const early_armor::StoredProof> relay_proofs, std::vector<std::string_view>& remaining) {
    if (relay_paths.size() != relay_proofs.size()) return false;
    const auto inputs = stored_sources(proof);
    for (const auto dependency : proof.dependencies) {
        const auto key = publication::normalized_path(dependency);
        const auto existing = std::find_if(relay_paths.begin(), relay_paths.end(), [&](const auto path) {
            return publication::normalized_path(path) == key;
        });
        if (existing == relay_paths.end()) {
            remaining.push_back(dependency);
            continue;
        }
        const auto record = std::find_if(inputs.begin(), inputs.end(), [&](const auto& item) {
            return item.path == dependency;
        });
        if (record == inputs.end() || std::any_of(std::next(record), inputs.end(), [&](const auto& item) {
                return item.path == dependency;
            })) return false;
        const auto& resident = relay_proofs[static_cast<std::size_t>(existing - relay_paths.begin())];
        if (record->archive != resident.archive || record->offset != resident.offset ||
            record->stored_bytes != resident.bytes || record->stored_digest != resident.digest) return false;
    }
    return true;
}

inline bool verify(publication::StoredRangeCache& cache, const Material& proof) {
    const auto inputs = stored_sources(proof);
    return early_face::verified_stored(cache, proof.asset, inputs) &&
        std::all_of(proof.dependencies.begin(), proof.dependencies.end(), [&](const auto dependency) {
            return early_face::verified_stored(cache, dependency, inputs);
        });
}
}
