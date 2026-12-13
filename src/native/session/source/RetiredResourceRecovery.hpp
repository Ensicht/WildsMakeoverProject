#pragma once
#include <stdexcept>
// Included by ProcessResourcePublisher.hpp. Recovery is shared by early startup
// and the session cleanup worker. It must run before legacy payloads are archived.
namespace wmp::static_npc::publication {
struct RecoveryResult {
    std::size_t junctions{}, files{}, directories{}, blocked{};
};

namespace recovery {
using namespace detail;
constexpr ULONG share = FILE_SHARE_READ | FILE_SHARE_WRITE;
constexpr ULONG list = read_directory | FILE_LIST_DIRECTORY;

inline bool group_name(std::wstring_view name) {
    if (!name.starts_with(L"Group-")) return false;
    name.remove_prefix(6);
    return !name.empty() && name.size() <= 10 && (name.size() == 1 || name.front() != L'0')
        && name.find_first_not_of(L"0123456789") == name.npos;
}

// Read the substitute name on the junction itself. Never canonicalize it,
// resolve it or open its target. A manager may have moved the payload already.
// 仅卸载时传入已停用、已解除所有文件句柄的本次代次。其余进程始终按存活状态核验。
inline bool released(std::wstring_view generation, std::wstring_view detached) {
    return (!detached.empty() && generation==detached) || retired_generation(generation);
}
inline bool retired_mount(HANDLE link, const fs::path& root, std::wstring_view baseline = {},
                          std::wstring_view detached = {}) {
    alignas(DWORD) std::array<unsigned char, MAXIMUM_REPARSE_DATA_BUFFER_SIZE> data{};
    DWORD size{};
    if (!DeviceIoControl(link, FSCTL_GET_REPARSE_POINT, nullptr, 0, data.data(),
                         static_cast<DWORD>(data.size()), &size, nullptr) || size < 16) return false;
    DWORD tag{};
    WORD length{}, offset{}, bytes{};
    std::memcpy(&tag, data.data(), sizeof(tag));
    std::memcpy(&length, data.data() + 4, sizeof(length));
    std::memcpy(&offset, data.data() + 8, sizeof(offset));
    std::memcpy(&bytes, data.data() + 10, sizeof(bytes));
    if (tag != IO_REPARSE_TAG_MOUNT_POINT || size != 8u + length || (offset | bytes) % 2 ||
        16u + offset + bytes > size) return false;
    const std::wstring_view dest(reinterpret_cast<const wchar_t*>(data.data() + 16 + offset), bytes / 2);
    if (!baseline.empty()) {
        const auto path = root / suffix(legacy_staging, 0) / L"Baseline" / baseline;
        const std::wstring expected = L"\\??\\" + path.native();
        const auto count = static_cast<int>(expected.size());
        return dest.size() == expected.size() &&
               CompareStringOrdinal(dest.data(), count, expected.data(), count, TRUE) == CSTR_EQUAL;
    }
    for (const auto& store : {root / legacy_staging.front() / payload_store_name,
                              root / suffix(legacy_staging, 0)}) {
        const std::wstring prefix = L"\\??\\" + store.native() + L"\\";
        const auto count = static_cast<int>(prefix.size());
        if (dest.size() <= prefix.size() ||
            CompareStringOrdinal(dest.data(), count, prefix.data(), count, TRUE) != CSTR_EQUAL) continue;
        const auto tail = dest.substr(prefix.size());
        const auto slash = tail.find(L'\\');
        return slash != tail.npos && group_name(tail.substr(slash + 1)) && released(tail.substr(0, slash), detached);
    }
    return false;
}

// Every child name comes from a pinned ordinary directory handle. Retain the
// same no-reparse and one-component open rules as the publisher itself.
struct Entry {
    std::wstring name;
    DWORD attr;
    bool dir() const { return (attr & FILE_ATTRIBUTE_DIRECTORY) != 0; }
    bool link() const { return (attr & FILE_ATTRIBUTE_REPARSE_POINT) != 0; }
};
inline std::vector<Entry> children(HANDLE parent) {
    std::vector<Entry> result;
    alignas(FILE_ID_BOTH_DIR_INFO) unsigned char buffer[16384];
    auto mode = FileIdBothDirectoryRestartInfo;
    while (GetFileInformationByHandleEx(parent, mode, buffer, sizeof(buffer))) {
        mode = FileIdBothDirectoryInfo;
        DWORD at = 0;
        while (true) {
            const auto* entry = reinterpret_cast<const FILE_ID_BOTH_DIR_INFO*>(buffer + at);
            std::wstring name(entry->FileName, entry->FileNameLength / sizeof(wchar_t));
            if (!name.empty() && name != L"." && name != L".." && name.find_first_of(L"\\/:") == name.npos)
                result.push_back({std::move(name), entry->FileAttributes});
            if (!entry->NextEntryOffset) break;
            at += entry->NextEntryOffset;
        }
    }
    if (GetLastError() != ERROR_NO_MORE_FILES) throw std::runtime_error("incomplete directory scan");
    return result;
}

inline std::string lower_name(std::wstring_view wide_name) {
    std::string name;
    for (const auto ch : wide_name) {
        if (!ch || ch >= 128) return {};
        name += pak::lower(static_cast<char>(ch));
    }
    return name;
}

using Path = std::vector<std::string>;
// Only locations where plan_target can create a directory lease. Paths are
// relative to natives/STM/GameDesign, whose ancestors must all be ordinary.
inline bool allowed_directory(const Path& path) {
    const auto size = path.size();
    if (path[0] == "catalog") {
        if (size == 1) return true;
        const auto& zone = path[1];
        return (zone == "00_00" || zone == "first" || zone == "01_00" || zone == "01_10" ||
                zone == "02_00" || zone == "03_00" || zone == "04_00") &&
               (size == 2 || (size == 3 && path[2] == "data"));
    }
    if (path[0] == "accessory")
        return size == 1 || (path[1] == "_prefab" && (size == 2 || (size == 3 && path[2] == "player")));
    if (path[0] != "npc") return false;
    if (size == 1) return true;
    if (path[1] == "partner")
        return size == 2 || (path[2] == "character" && (size == 3 || (size == 4 && npc(path[3]))));
    if (path[1] != "character") return false;
    if (size == 2) return true;
    if (path[2] == "wmpbaseline") return size == 3;
    if (path[2] == "wmpstatic")
        return size == 3 || (path[3] == "private" && (size == 4 || (size == 5 && npc(path[4]))));
    return category(path[2]) && (size == 3 || (npc(path[3]) && (size == 4 ||
           (size == 5 && (path[4] == "data" || path[4] == "package")))));
}

inline bool private_member(std::string_view name) {
    if (name.size() < 17 || name[16] != '_' ||
        name.substr(0, 16).find_first_not_of("0123456789abcdef") != name.npos) return false;
    name.remove_prefix(17);
    if (name.size() > 33 && name[32] == '_' && valid_generation(name.substr(0, 32))) name.remove_prefix(33);
    if (name == "equip.user.3" || name == "input.user.3" || name == "face.user.3" ||
        name == "visualsetting.user.3" || name == "selector.user.3") return true;
    if (name.starts_with("author")) name.remove_prefix(6);
    else if (name.starts_with("aux")) name.remove_prefix(3);
    else return false;
    return name.size() > 2 && name.substr(0,2).find_first_not_of("0123456789") == name.npos &&
           name[2] == '.' && authored_path_type(name.substr(2));
}

inline bool allowed_file(const Path& path) {
    const std::string& file = path.back();
    if (path.size() == 4) {
        if (path[0] == "catalog") return file.starts_with("npccustomvarilist_") && file.ends_with(".user.3");
        return path[0] == "accessory" &&
            settlement_prefab_path({"natives","stm","gamedesign",path[0],path[1],path[2],file});
    }
    if (path.size() == 5 && path[1] == "partner") return file == path[3] + "_partnerequipparam.user.3";
    if (path.size() != 6) return false;
    if (path[2] == "wmpstatic") return private_member(file);
    if (path[4] == "package") return file == path[3] + "_resident.user.3";
    return file == path[3] + "_visualselector.user.3" ||
           (file.starts_with(path[3] + "_") && file.find("_visualsetting") != file.npos && file.ends_with(".user.3"));
}

inline bool discard(HANDLE item) {
    FILE_DISPOSITION_INFO remove{TRUE};
    return SetFileInformationByHandle(item, FileDispositionInfo, &remove, sizeof(remove)) != FALSE;
}

enum class Reference { absent, canonical, variant };

// Case and path separators can change without changing the private target.
// Such a reference protects that target, but never authorizes deletion. Check
// every occurrence: one USER may store both a canonical and an edited URI.
inline Reference private_reference(const Bytes& bytes) {
    constexpr std::wstring_view marker = L"GameDesign/NPC/Character/WMPStatic/Private/";
    const auto* first = reinterpret_cast<const std::uint8_t*>(marker.data());
    const auto* last = first + marker.size() * sizeof(wchar_t);
    const auto matches = [](std::uint8_t byte, std::uint8_t expected) {
        return byte == expected || (byte == '\\' && expected == '/') ||
            pak::lower(static_cast<char>(byte)) == pak::lower(static_cast<char>(expected));
    };
    auto result = Reference::absent;
    auto cursor = bytes.begin();
    while ((cursor = std::search(cursor, bytes.end(), first, last, matches)) != bytes.end()) {
        if (!std::equal(first, last, cursor)) return Reference::variant;
        result = Reference::canonical;
        cursor += last - first;
    }
    return result;
}

inline std::optional<Digest> fingerprint(HANDLE file, const Path& path, bool* variant = nullptr) {
    BY_HANDLE_FILE_INFORMATION info{};
    if (!GetFileInformationByHandle(file, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) ||
        info.nFileSizeHigh || info.nFileSizeLow < 48 || info.nFileSizeLow > 64 * 1024 * 1024) return {};
    Bytes bytes(info.nFileSizeLow);
    DWORD count{};
    if (!ReadFile(file, bytes.data(), info.nFileSizeLow, &count, nullptr) || count != info.nFileSizeLow ||
        !authored_type(path.back(), bytes)) return {};
    if (path[2] != "wmpstatic") {
        const auto reference = private_reference(bytes);
        if (variant) *variant = reference == Reference::variant;
        if (reference != Reference::canonical) return {};
    }
    return sha256(bytes);
}

class Recovery {
    struct Copy {
        Path path;
        Digest digest;
        bool verified{};
    };
    Open call;
    RecoveryResult& result;
    std::wstring_view detached;
    std::string* notes;
    std::multimap<std::string, Copy> candidates;
    std::size_t remaining = 0;
    std::vector<Handle> private_links;
    bool retain_private = false;

    void blocked(bool is_private, const Path& path) {
        if (notes) {
            *notes += "[保留，检查引用 / protected] natives/STM/GameDesign";
            for (const auto& part : path) *notes += "/" + part;
            *notes += "\r\n";
        }
        ++result.blocked;
        if (!is_private) retain_private = true;
    }

    Handle existing(HANDLE parent, std::wstring_view name, ACCESS_MASK access, ULONG flags, ULONG sharing = share) const {
        NTSTATUS status{};
        return open(call, parent, name, access, sharing, open_existing, flags, status);
    }

    void collect(HANDLE parent, Path& path, const fs::path& root) {
        for (const auto& entry : children(parent)) {
            path.push_back(lower_name(entry.name));
            const bool is_private = path.size() >= 3 && path[2] == "wmpstatic";
            if (path.size() == 4 && path[2] == "wmpbaseline") {
                // BaselineResources has one exact lease per PID and birth.
                // Never descend into or delete a physical baseline directory.
                if (entry.dir() && entry.link() && released(std::wstring(payload_prefix) + entry.name, detached)) {
                    const auto link = existing(parent, entry.name, read_directory | DELETE, directory, FILE_SHARE_READ);
                    if (!link) blocked(true, path);
                    else if (retired_mount(link.value, root, entry.name)) {
                        if (discard(link.value)) ++result.junctions;
                        else blocked(true, path);
                    }
                }
            } else if (entry.dir() && allowed_directory(path)) {
                if (entry.link()) {
                    if (path[0] != "npc" || (path.size() >= 3 && path[2] != "wmpbaseline" &&
                                              (path[1] != "partner" || path.size() == 4))) {
                        auto link = existing(parent, entry.name, read_directory | DELETE, directory, FILE_SHARE_READ);
                        if (!link) blocked(is_private, path);
                        else if (retired_mount(link.value, root, {}, detached)) {
                            if (is_private) private_links.push_back(std::move(link));
                            else if (discard(link.value)) ++result.junctions;
                            else blocked(false, path);
                        }
                    }
                } else {
                    const auto child = existing(parent, entry.name, list, directory);
                    if (child && ordinary(child.value)) collect(child.value, path, root);
                    else blocked(is_private, path);
                }
            } else if (!entry.dir() && !entry.link() && allowed_file(path)) {
                const auto file = existing(parent, entry.name, GENERIC_READ, non_directory, FILE_SHARE_READ);
                bool variant = false;
                if (!file) blocked(is_private, path);
                else if (const auto digest = fingerprint(file.value, path, &variant)) {
                    candidates.emplace(path.back(), Copy{path, *digest});
                    ++remaining;
                } else if (variant) blocked(false, path);
            }
            path.pop_back();
        }
    }

    // A group is rooted at the first absent ancestor. Match only an exact
    // relative suffix at a legal lease boundary, plus the digest of the copy.
    void compare_group(HANDLE parent, Path& tail) {
        for (const auto& entry : children(parent)) {
            if (!remaining) return;
            if (entry.link()) continue;
            tail.push_back(lower_name(entry.name));
            if (entry.dir()) {
                if (tail.size() < 3) {
                    const auto child = existing(parent, entry.name, list, directory);
                    if (child && ordinary(child.value)) compare_group(child.value, tail);
                }
            } else {
                const auto range = candidates.equal_range(tail.back());
                for (auto it = range.first; it != range.second; ++it) {
                    auto& copy = it->second;
                    if (copy.verified || !std::equal(tail.rbegin(), tail.rend(), copy.path.rbegin())) continue;
                    const auto file = existing(parent, entry.name, GENERIC_READ, non_directory, FILE_SHARE_READ);
                    if (file && fingerprint(file.value, copy.path) == copy.digest) {
                        copy.verified = true;
                        --remaining;
                    }
                }
            }
            tail.pop_back();
        }
    }

    void compare_store(HANDLE base, const Segments& store) {
        if (!remaining) return;
        const auto ancestors = inspect(call, base, store, store.size() - 1, share);
        if (ancestors.depth != store.size() - 1) return;
        const auto folder = existing(ancestors.parent(base), store.back(), list, directory);
        if (!folder || !ordinary(folder.value)) return;
        auto entries = children(folder.value);
        // Search newer generations first. The normal case (no physical
        // copies) never opens or enumerates any payload folder.
        std::sort(entries.begin(), entries.end(), [](const Entry& a, const Entry& b) {
            const auto birth = [](const std::wstring& text) {
                return std::wstring_view(text).substr(text.rfind(L'-') + 1);
            };
            return birth(a.name) > birth(b.name);
        });
        for (const auto& entry : entries) {
            if (!remaining) return;
            if (!entry.dir() || entry.link() || !released(entry.name, detached)) continue;
            const auto generation = existing(folder.value, entry.name, list, directory);
            if (!generation || !ordinary(generation.value)) continue;
            for (const auto& child : children(generation.value)) {
                if (!remaining) return;
                if (!child.dir() || child.link() || !group_name(child.name)) continue;
                const auto group = existing(generation.value, child.name, list, directory);
                Path tail;
                if (group && ordinary(group.value)) compare_group(group.value, tail);
            }
        }
    }

    void remove_copies(HANDLE design, bool is_private) {
        std::set<Segments> touched;
        for (const auto& [_, copy] : candidates) {
            if ((copy.path[2] == "wmpstatic") != is_private) continue;
            if (!copy.verified) {
                blocked(is_private, copy.path);
                continue;
            }
            auto path = wide(copy.path);
            const auto parents = inspect(call, design, path, path.size() - 1, share);
            if (parents.depth != path.size() - 1) { blocked(is_private, copy.path); continue; }
            const auto file = existing(parents.parent(design), path.back(), GENERIC_READ | DELETE,
                                       non_directory, FILE_SHARE_READ);
            // Recheck on the exact handle used for deletion. No pathname
            // deletion or recursive removal is safe in a manager-owned tree.
            if (!file || fingerprint(file.value, copy.path) != copy.digest || !discard(file.value)) {
                blocked(is_private, copy.path);
                continue;
            }
            ++result.files;
            path.pop_back();
            touched.insert(std::move(path));
        }
        for (const auto& path : touched) {
            const auto parents = inspect(call, design, path, path.size() - 1, share);
            if (parents.depth != path.size() - 1) continue;
            const auto leaf = existing(parents.parent(design), path.back(), list | DELETE, directory, FILE_SHARE_READ);
            // Release only the immediate directory of a proven copy. Windows
            // refuses disposition on nonempty ordinary directories.
            if (leaf && ordinary(leaf.value) && discard(leaf.value)) ++result.directories;
        }
    }

public:
    Recovery(Open api, RecoveryResult& counters, std::wstring_view owner = {}, std::string* failures = nullptr)
        : call(api), result(counters), detached(owner), notes(failures) {}
    void run(const fs::path& root) {
        const Handle base(CreateFileW(root.c_str(), read_directory, share, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
        if (!base || !ordinary(base.value)) { ++result.blocked; return; }
        const Segments scope{L"natives", L"stm", L"gamedesign"};
        const auto parents = inspect(call, base.value, scope, 2, share);
        if (parents.absent) return;
        if (parents.blocked) { ++result.blocked; return; }
        NTSTATUS status{};
        const auto design = open(call, parents.parent(base.value), scope.back(), list, share, open_existing, directory, status);
        if (!design || !ordinary(design.value)) {
            if (design || !missing(status)) ++result.blocked;
            return;
        }
        Path path;
        collect(design.value, path, root);
        compare_store(base.value, {legacy_staging.front(), payload_store_name});
        compare_store(base.value, legacy_staging);
        // Never leave an old public USER/PFB pointing at a private target
        // that we just removed. A modified or locked entrance needs review.
        remove_copies(design.value, false);
        if (retain_private) return;
        for (const auto& link : private_links) {
            if (discard(link.value)) ++result.junctions;
            else ++result.blocked;
        }
        remove_copies(design.value, true);
    }
};
} // namespace recovery

inline RecoveryResult recover_retired_resources(const fs::path& game_root,
                                                std::wstring_view detached = {}, std::string* notes = nullptr) noexcept {
    RecoveryResult result;
    try {
        const auto call = detail::opener();
        auto root = game_root;
        root.make_preferred();
        const auto volume = root.root_name().native();
        if (!call || !root.is_absolute() || volume.size() != 2 || volume[1] != L':' ||
            root.native().size() >= MAX_PATH || root == root.root_path() || root.lexically_normal() != root) {
            ++result.blocked;
            return result;
        }
        recovery::Recovery(call, result, detached, notes).run(root);
    } catch (const std::exception&) {
        ++result.blocked;
    }
    return result;
}
} // namespace wmp::static_npc::publication
