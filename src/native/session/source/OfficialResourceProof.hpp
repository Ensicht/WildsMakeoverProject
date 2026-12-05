#pragma once

#include "ProcessResourcePublisher.hpp"

namespace wmp::static_npc::publication {
struct StoredProof {
    std::string_view archive;
    std::uint64_t offset, bytes;
    Digest digest;
};

inline bool ordinary_path(const fs::path& root, const fs::path& relative) {
    auto current = root;
    for (const auto& part : relative) {
        current /= part;
        const auto attributes = GetFileAttributesW(current.c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES || attributes & FILE_ATTRIBUTE_REPARSE_POINT) return false;
    }
    return true;
}

inline bool digest_at(const fs::path& path, std::uint64_t offset, std::uint64_t count, const Digest& expected) {
    if (count == 0 || count > 16 * 1024 * 1024) return false;
    std::ifstream file(path, std::ios::ate | std::ios::binary);
    const auto size = file.tellg();
    if (size < 0 || offset > static_cast<uint64_t>(size) || count > static_cast<uint64_t>(size) - offset)
        return false;
    file.seekg(static_cast<std::streamoff>(offset));
    Bytes raw(static_cast<std::size_t>(count));
    return file.read(reinterpret_cast<char*>(raw.data()), static_cast<std::streamsize>(count))
        && sha256(raw) == expected;
}

// 每次发布复用同一套原生资源凭据和只读文件句柄。游戏更新移动目录条目时，
// 按资源路径在当前 PAK 中重定位，再校验原装配实际依赖的内容。
class StoredRangeCache {
    using Handle = detail::Handle;
    using Range = std::tuple<std::uint64_t, std::uint64_t, Digest>;
    struct Archive {
        Handle file;
        std::uint64_t bytes = 0;
        std::set<Range> checked;
        std::optional<pak::Entries> index;
        bool indexed = false;
    };
    fs::path root_;
    std::span<const pak::OfficialPak> official_;
    detail::Open open_;
    Handle root_handle_;
    FILE_ID_INFO root_id_{};
    std::map<std::string, Archive, std::less<>> archives_;
    std::uint64_t index_budget_ = 2'000'000;
    pak::VerifiedStock verified_;
    void pin(Archive& entry, const fs::path& relative) const {
        using namespace publication::detail;
        NTSTATUS status{};
        auto file = open(open_, root_handle_.value, relative.native(), GENERIC_READ, FILE_SHARE_READ,
                         open_existing, non_directory, status);
        FILE_ATTRIBUTE_TAG_INFO attributes{};
        LARGE_INTEGER size{};
        if (!file || !GetFileInformationByHandleEx(file.value, FileAttributeTagInfo, &attributes, sizeof(attributes)) ||
            attributes.FileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) ||
            !GetFileSizeEx(file.value, &size) || size.QuadPart < 0) return;
        entry.bytes = static_cast<std::uint64_t>(size.QuadPart);
        entry.file = std::move(file);
    }


    static bool matches(Archive& archive, const StoredProof& proof, std::uint64_t offset) {
        if (proof.bytes == 0 || proof.bytes > 16 * 1024 * 1024 ||
            offset > archive.bytes || proof.bytes > archive.bytes - offset) return false;
        const Range range{offset, proof.bytes, proof.digest};
        if (archive.checked.contains(range)) return true;
        LARGE_INTEGER at{};
        at.QuadPart = static_cast<LONGLONG>(offset);
        if (!SetFilePointerEx(archive.file.value, at, nullptr, FILE_BEGIN)) return false;
        Bytes raw(static_cast<std::size_t>(proof.bytes));
        DWORD read{};
        if (!ReadFile(archive.file.value, raw.data(), static_cast<DWORD>(raw.size()), &read, nullptr) ||
            static_cast<std::size_t>(read) != raw.size() || sha256(raw) != proof.digest) return false;
        archive.checked.insert(range);
        return true;
    }

    bool load_index(Archive& archive, const fs::path& relative) {
        if (!archive.indexed) {
            archive.indexed = true;
            std::unordered_set<std::uint64_t> unused;
            pak::Entries entries;
            if (pak::index(root_ / relative, {}, unused, index_budget_, &entries)) {
                archive.index.emplace(std::move(entries));
                ++indices_read;
            }
        }
        return archive.index.has_value();
    }

    bool check_path(Archive& archive, const std::wstring& name, const StoredProof& proof, std::string_view path) {
        const auto key = pak::key(path);
        const auto [first, last] = archive.index->equal_range(key);
        if (first == last) return false;
        const auto& entry = first->second;
        if (entry.bytes != proof.bytes || (entry.flags & 0x1000000) ||
            std::any_of(std::next(first), last, [&](const auto& other) {
                return other.second.offset != entry.offset || other.second.bytes != entry.bytes ||
                       other.second.flags != entry.flags;
            }) || !matches(archive, proof, entry.offset)) return false;
        if (verified_[name].insert(key).second && entry.offset != proof.offset) ++relocated;
        return true;
    }

public:
    std::size_t indices_read{}, relocated{};

    StoredRangeCache(const fs::path& root, std::span<const pak::OfficialPak> official)
        : root_(root), official_(official), open_(publication::detail::opener()) {
        root_handle_ = Handle(CreateFileW(root_.c_str(), publication::detail::read_directory,
            FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
        if (root_handle_ && (!publication::detail::ordinary(root_handle_.value) ||
            !GetFileInformationByHandleEx(root_handle_.value, FileIdInfo, &root_id_, sizeof(root_id_))))
            root_handle_ = Handle{};
    }

    bool root_is_current() const {
        if (!root_handle_) return true;
        const Handle current(CreateFileW(root_.c_str(), FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
        FILE_ID_INFO identity{};
        return current && publication::detail::ordinary(current.value) &&
            GetFileInformationByHandleEx(current.value, FileIdInfo, &identity, sizeof(identity)) &&
            identity.VolumeSerialNumber == root_id_.VolumeSerialNumber &&
            std::equal(std::begin(identity.FileId.Identifier), std::end(identity.FileId.Identifier),
                       std::begin(root_id_.FileId.Identifier));
    }


    const pak::VerifiedStock& verified() const { return verified_; }

    bool verify_any(const StoredProof& proof, std::span<const std::string_view> paths, bool exact = false) {
        const fs::path relative(proof.archive);
        if (relative.empty() || relative.has_root_path() || relative.has_parent_path() ||
            relative == "." || relative == "..") return false;
        if (!root_handle_ || !open_)
            return ordinary_path(root_, relative) && digest_at(root_ / relative, proof.offset, proof.bytes, proof.digest);
        const auto [pos, fresh] = archives_.try_emplace(std::string(proof.archive));
        auto& archive = pos->second;
        if (fresh) pin(archive, relative);
        if (!archive.file)
            return ordinary_path(root_, relative) && digest_at(root_ / relative, proof.offset, proof.bytes, proof.digest);

        auto name = relative.native();
        for (auto& ch : name) if (ch >= L'A' && ch <= L'Z') ch = wchar_t(ch + L'a' - L'A');
        const auto known_size = pak::manifest_size(name, official_);
        if (known_size == archive.bytes && matches(archive, proof, proof.offset)) return true;
        if (paths.empty() || !load_index(archive, relative)) return false;
        bool matched = false;
        for (const auto path : paths)
            if (!path.empty() && check_path(archive, name, proof, path)) matched = true;
        // 旧的组合凭据没有给每个字节段记路径。若该段仍位于原位置，
        // 保留原有校验；只给按实际目录验证过的路径登记冲突放行。
        return matched || (!exact && matches(archive, proof, proof.offset));
    }

    bool verify(std::string_view path, const StoredProof& proof) {
        return verify_any(proof, std::span{&path, 1}, true);
    }

    bool verify(std::span<const StoredProof> proofs, std::span<const std::string_view> paths) {
        return std::all_of(proofs.begin(), proofs.end(), [&](const auto& proof) {
            return verify_any(proof, paths);
        });
    }
};
}
