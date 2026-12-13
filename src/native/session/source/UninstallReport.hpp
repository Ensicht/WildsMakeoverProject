#pragma once
#include "ProcessResourcePublisher.hpp"

// One instance per helper. A filename is never proof of report ownership.
namespace wmp::static_npc::uninstall {
class FailureReport {
    using File = publication::detail::Handle;
    std::wstring name_;
    std::string bytes_;
    FILE_ID_INFO id_{}, parent_{};

    static bool valid_number(std::wstring_view digits, std::uint64_t limit) {
        if (digits.empty() || digits.front() == L'0') return false;
        std::uint64_t value = 0;
        for (const auto c : digits) {
            if (c < L'0' || c > L'9') return false;
            const auto digit = static_cast<unsigned>(c - L'0');
            if (value > (limit - digit) / 10) return false;
            value = value * 10 + digit;
        }
        return true;
    }

    struct Folder {
        publication::detail::Open call = publication::detail::opener();
        File base, ref;
        FILE_ID_INFO id{};

        bool locate(const std::filesystem::path& root) {
            using namespace publication::detail;
            constexpr DWORD share = FILE_SHARE_READ | FILE_SHARE_WRITE;
            if (!call || !root.is_absolute() || root.root_name().native().size() != 2 ||
                root == root.root_path() || root.lexically_normal() != root) return false;
            base = File(CreateFileW(root.c_str(), read_directory, share, nullptr, OPEN_EXISTING,
                                    FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
            if (!base || !ordinary(base.value)) return false;
            NTSTATUS status{};
            ref = open(call, base.value, L"reframework", read_directory, share, open_existing, directory, status);
            return ref && ordinary(ref.value) &&
                GetFileInformationByHandleEx(ref.value, FileIdInfo, &id, sizeof(id));
        }
    };

    static bool same(const FILE_ID_INFO& a, const FILE_ID_INFO& b) {
        return a.VolumeSerialNumber == b.VolumeSerialNumber &&
            std::memcmp(&a.FileId, &b.FileId, sizeof(a.FileId)) == 0;
    }
    static bool identify(HANDLE file, FILE_ID_INFO& id) {
        BY_HANDLE_FILE_INFORMATION info{};
        return GetFileInformationByHandle(file, &info) && info.nNumberOfLinks == 1 &&
            !(info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) &&
            GetFileInformationByHandleEx(file, FileIdInfo, &id, sizeof(id));
    }
    static bool matches(HANDLE file, std::string_view data) {
        LARGE_INTEGER size{};
        if (!GetFileSizeEx(file, &size) || size.QuadPart != static_cast<LONGLONG>(data.size()) ||
            !SetFilePointerEx(file, {}, nullptr, FILE_BEGIN)) return false;
        char block[8192];
        while (!data.empty()) {
            const auto n = static_cast<DWORD>((std::min)(data.size(), sizeof(block)));
            DWORD read{};
            if (!ReadFile(file, block, n, &read, nullptr) || read != n ||
                std::memcmp(data.data(), block, n)) return false;
            data.remove_prefix(n);
        }
        return true;
    }

    bool erase_previous(const Folder& folder) {
        using namespace publication::detail;
        if (name_.empty()) return true;
        if (!same(parent_, folder.id)) return false;
        NTSTATUS status{};
        const auto file = open(folder.call, folder.ref.value, name_, GENERIC_READ | DELETE,
                               0, open_existing, non_directory, status);
        if (!file) {
            if (!missing(status)) return false;
        } else {
            FILE_ID_INFO current{};
            if (!identify(file.value, current) || !same(id_, current) || !matches(file.value, bytes_) ||
                !publication::recovery::discard(file.value)) return false;
        }
        name_.clear();
        bytes_.clear();
        return true;
    }

public:
    FailureReport() = default;
    FailureReport(const FailureReport&) = delete;
    FailureReport& operator=(const FailureReport&) = delete;

    bool save(const std::filesystem::path& root, const std::wstring& owner, const std::string& text) noexcept try {
        using namespace publication::detail;
        std::wstring_view generation(owner);
        if (!generation.starts_with(payload_prefix) || text.size() > MAXDWORD - 3U) return false;
        generation.remove_prefix(payload_prefix.size());
        const auto sep = generation.find(L'-');
        if (sep == generation.npos || !valid_number(generation.substr(0, sep), MAXDWORD) ||
            !valid_number(generation.substr(sep + 1), UINT64_MAX)) return false;
        auto name = L"WMP-Uninstall-" + std::wstring(generation) + L".txt";
        if (!name_.empty() && name_ != name) return false;
        std::string data = "\xef\xbb\xbf" + text;
        Folder folder;
        if (!folder.locate(root) || !erase_previous(folder)) return false;
        // FILE_CREATE cannot truncate a file placed here between the two opens.
        NTSTATUS status{};
        const auto file = open(folder.call, folder.ref.value, name, GENERIC_READ | GENERIC_WRITE | DELETE,
                               0, create, non_directory, status);
        if (!file) return false;
        DWORD written{};
        if (!identify(file.value, id_) ||
            !WriteFile(file.value, data.data(), static_cast<DWORD>(data.size()), &written, nullptr) ||
            written != data.size() || !FlushFileBuffers(file.value) || !matches(file.value, data)) {
            publication::recovery::discard(file.value);
            return false;
        }
        parent_ = folder.id;
        name_.swap(name);
        bytes_.swap(data);
        return true;
    } catch (...) { return false; }

    void clear(const std::filesystem::path& root) noexcept try {
        Folder folder;
        if (!name_.empty() && folder.locate(root)) erase_previous(folder);
    } catch (...) {}
};
} // namespace wmp::static_npc::uninstall
