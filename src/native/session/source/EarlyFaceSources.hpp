#pragma once

#include "NativeFaceMaterial.hpp"
#include "EarlyArmorCatalog.hpp"


namespace wmp::static_npc::early_face {
struct Donor {
    std::string_view id, graph;
    std::int32_t gender_identity;
};
}
#include "EarlyFaceSources.generated.hpp"

namespace wmp::static_npc::early_face {
using publication::StoredRangeCache;

inline const Donor* find(std::string_view id) {
    const auto match = std::find_if(donors.begin(), donors.end(), [&](const auto& donor) { return donor.id == id; });
    return match == donors.end() ? nullptr : &*match;
}

inline const char* stored_failure(StoredRangeCache& cache, std::string_view path,
                                  std::span<const face_material::StoredSource> sources) {
    std::unordered_set<std::string_view> archives;
    for (const auto& saved : sources) {
        if (saved.path != path) continue;
        if (!archives.insert(saved.archive).second) return "face_dependency_stock_record_duplicate";
        if (!cache.verify(saved.path, {saved.archive, saved.offset, saved.stored_bytes, saved.stored_digest}))
            return "face_recipient_inputs_changed";
    }
    return archives.empty() ? "face_dependency_stock_proof_missing" : nullptr;
}

inline bool verified_stored(StoredRangeCache& cache, std::string_view path,
                            std::span<const face_material::StoredSource> sources) {
    return !stored_failure(cache, path, sources);
}

inline const char* recipient_dependencies(StoredRangeCache& cache, const face_material::Template& recipient,
                                          std::span<const face_material::StoredSource> stock_rows,
                                          std::vector<std::string_view>& dependency_paths,
                                          std::string_view verified_source_visual = {}) {
    using namespace publication::detail;
    const auto source_visual = verified_source_visual.empty() ? recipient.asset : verified_source_visual;
    const auto original = stock_dependency(source_visual);
    if (original.empty() || recipient.inputs.empty()) return "face_dependency_whitelist_invalid";
    if (const auto* failure = stored_failure(cache, source_visual, stock_rows)) return failure;
    std::unordered_set<std::uint64_t> seen{publication::pak::key(joined(original))};
    dependency_paths.reserve(recipient.inputs.size());
    for (const auto& input : recipient.inputs) {
        const auto path = stock_dependency(input.path);
        if (path.empty()) return "face_dependency_whitelist_invalid";
        if (!seen.insert(publication::pak::key(joined(path))).second) return "duplicate_native_face_dependency";
        // 原生语音由游戏继续解析。WMP 不读取或发布这些表，配音更新不阻断外观装配。
        if (path[2] == "sound" && (recipient.native_voice_route == "preserve_native_voice_routes" ||
                                   recipient.native_voice_route == "native_no_voice")) continue;
        if (const auto* failure = stored_failure(cache, input.path, stock_rows)) return failure;
        if (!input.official_reference_only) dependency_paths.push_back(input.path);
    }
    return nullptr;
}

}
