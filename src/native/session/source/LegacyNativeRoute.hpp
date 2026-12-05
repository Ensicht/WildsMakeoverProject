#pragma once
#include "EarlyArmorCatalog.hpp"
#include "LegacyStage.hpp"

namespace wmp::static_npc::legacy_native {
struct Route {
    std::string_view asset, archive, face;
    int32_t core, fixed_id;
    std::string_view exact_metadata;
};
}

#include "LegacyNativeRoutes.generated.hpp"

namespace wmp::static_npc::legacy_native {
inline const Route* find(std::string_view key, std::string_view archive) {
    for (const auto& route : routes)
        if (route.asset == key && route.archive == archive) return &route;
    return nullptr;
}

inline bool matches(const Route& route, const nlohmann::json& record) {
    const auto expected = nlohmann::json::parse(route.exact_metadata);
    for (const auto& [key, value] : expected.items()) {
        if (key == "dependencies") {
            const auto& actual = record.at(key);
            if (!actual.is_array() || actual.size() != value.size()) return false;
            for (size_t i = 0; i < actual.size(); ++i)
                if (actual[i].at("path") != value[i].at("path") || actual[i].at("sha256") != value[i].at("sha256"))
                    return false;
        } else if (record.at(key) != value) return false;
    }
    return !record.contains("auxiliary");
}

// 校对本路线消费的内容和冲突，目录或程序元数据变化与本路线无关。
inline bool effective_inputs(const std::filesystem::path& root, publication::StoredRangeCache& cache) try {
    using namespace early_armor;
    namespace fs = std::filesystem;
    if (protected_inputs.empty()) return false;
    std::unordered_set<uint64_t> keys;
    for (const auto& proof : protected_inputs) {
        const auto loose = root / proof.path;
        const auto attributes = GetFileAttributesW(loose.c_str());
        if (attributes != INVALID_FILE_ATTRIBUTES) {
            if (attributes & FILE_ATTRIBUTE_DIRECTORY || !ordinary_path(root, proof.path) ||
                !digest_at(loose, 0, fs::file_size(loose), proof.digest)) return false;
        } else {
            const auto error = GetLastError();
            if ((error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND) ||
                !cache.verify(proof.path, {proof.archive, proof.offset, proof.stored_bytes, proof.stored_digest}))
                return false;
        }
        keys.insert(pak::key(proof.path));
    }
    pak::Conflicts conflicts;
    return cache.root_is_current() && !pak::scan(root, keys, official_sizes, conflicts, cache.verified()) &&
        conflicts.custom.empty() && conflicts.changed.empty();
} catch (const std::exception&) {
    return false;
}
}
