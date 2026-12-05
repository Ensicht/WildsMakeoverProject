#pragma once
#include <windows.h>
#include <filesystem>
#include <fstream>
#include <string_view>
#include <unordered_set>
#include "OfficialResourceProof.hpp"

namespace wmp::static_npc::early_armor {
struct DirectoryProof {
    std::string_view archive;
    std::uint64_t archive_bytes, prefix_bytes;
    Digest prefix_digest;
};
struct CatalogProof {
    std::string_view disk_path, uri;
    std::uint64_t bytes;
    Digest digest;
};
using publication::StoredProof;
}
#include "EarlyArmorCatalog.generated.hpp"

namespace wmp::static_npc::early_armor {
namespace fs = std::filesystem;
namespace pak = publication::pak;

using publication::ordinary_path;
using publication::digest_at;

// 只有与套装注册相关的资源覆盖才携带风险。目录快照用于跳过相同的 PAK；更新后的目录继续解析。
inline const char* verify(const fs::path& root) {
    if (catalogs.empty()) return "early_catalog_build_proof_unavailable";
    std::vector<pak::OfficialPak> trusted;
    for (const auto& proof : directories) {
        const auto path = root / proof.archive;
        if (ordinary_path(root, proof.archive) && fs::file_size(path) == proof.archive_bytes &&
            digest_at(path, 0, proof.prefix_bytes, proof.prefix_digest)) {
            trusted.push_back({proof.archive,proof.archive_bytes});
        }
    }
    std::unordered_set<uint64_t> keys;
    std::vector<std::string_view> paths;
    for (const auto& proof : catalogs) {
        const auto path = root / proof.disk_path;
        const auto attributes = GetFileAttributesW(path.c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES) {
            const auto failure = GetLastError();
            if (failure != ERROR_FILE_NOT_FOUND && failure != ERROR_PATH_NOT_FOUND)
                return "early_catalog_loose_path_unverified";
        } else if (attributes & FILE_ATTRIBUTE_DIRECTORY || !ordinary_path(root, proof.disk_path) ||
                   fs::file_size(path) != proof.bytes || !digest_at(path, 0, proof.bytes, proof.digest)) {
            return "early_catalog_loose_override";
        }
        keys.insert(pak::key(proof.disk_path));
        paths.push_back(proof.disk_path);
    }
    publication::StoredRangeCache stored(root, trusted);
    if (!stored.verify(stored_catalogs, paths)) return "early_catalog_official_user_changed";
    if (!stored.root_is_current()) return "early_catalog_official_directory_changed";
    pak::Conflicts collisions;
    if (const auto* result = pak::scan(root, keys, trusted, collisions, stored.verified(), official_sizes)) return result;
    if (!collisions.custom.empty() || !collisions.changed.empty()) return "early_catalog_mod_package_override";
    return nullptr;
}
}

