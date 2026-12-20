#pragma once
#include "Equipment.hpp"
#include "ProcessPakConflicts.hpp"
#include <winioctl.h>
#include <tlhelp32.h>
#include <winternl.h>
#include <bit>
#include <chrono>
#include <cstdint>
#include <limits>
#include <map>
#include <optional>
#include <set>
#include <string>
#include <tuple>
#include <utility>

namespace wmp::static_npc::publication {
namespace fs = std::filesystem;
using OfficialPak = pak::OfficialPak;

struct Companion {
    std::string_view path;
    std::span<const std::uint8_t> bytes;
    Digest digest;
};
struct ParentResource {
    Companion asset;
    bool private_owned;
    std::string_view original{};
};
struct RelayCohortVariant {
    std::uint8_t mask;
    std::span<const ParentResource> parents;
    std::span<const std::string_view> sources{};
};
struct Resource {
    std::string_view visual_path, equipment_path;
    std::span<const std::uint8_t> visual, equipment;
    Digest visual_sha256, equipment_sha256;
    std::string_view face_path{};
    std::span<const std::uint8_t> face{};
    Digest face_sha256{};
    std::span<const Companion> auxiliary{};
    std::string_view shared_original{};
    std::span<const ParentResource> parents{};
    std::string_view generation{};
    std::span<const std::string_view> face_dependencies{}; // Exact stock paths verified by the session. Never staged.
    std::span<const std::string_view> relay_sources{}; // Exact upstream official keys; never staged.
    std::span<const std::string_view> required_stock{};
    std::string_view author_helper{}, author_appearance{};
    std::span<const std::string_view> author_source_paths{};
    std::span<const std::string_view> author_dependencies{};
    std::string_view relay_cohort{}; // Independently proven parent-graph owner.
    std::span<const std::string_view> relay_cohort_members{}; // Ordered original state paths, on the leader only.
    std::span<const RelayCohortVariant> relay_cohort_variants{}; // Parents and exact inputs for each eligible state subset.
    bool shared_catalog_batch = false; // Actor-owned parent graph, verified by the session.
    std::string_view relay_catalog{}; // Exact typed Catalog USER, never a directory or arbitrary key.
    bool setup_input = false;
    bool setup_only = false;
};
// A secondary entrance is admitted only after the owner's private group
// and regular public entrance have committed. Failure stays local to it.
struct SettlementResource {
    std::size_t owner;
    Companion prefab;
};
struct WrittenArtifact {
    fs::path relative;
    Digest sha256;
    std::size_t bytes;
    bool verified;
};
struct CohortEntrance {
    std::string cohort;
    fs::path resource;
    std::uint64_t mount_entered_filetime = 0, visible_filetime = 0, checked_filetime = 0;
    bool committed = false;
    std::uint8_t mask = 0;
    std::string scope{};
};
struct Result {
    std::vector<const char*> reasons, settlement_reasons;
    std::size_t published = 0;
    std::int64_t elapsed_us = 0;
    std::optional<std::int64_t> validate_materials_us, scan_conflicts_us, verify_destinations_us, write_and_lease_us;
    const char* failure = nullptr;
    fs::path payload;
    std::vector<WrittenArtifact> written;
    std::vector<fs::path> lease_paths;
    std::size_t staged_unique_bytes = 0, staged_aliased_bytes = 0;
    std::vector<CohortEntrance> cohort_entrances, catalog_entrances;
    std::vector<std::uint8_t> relay_cohort_masks;
    std::vector<bool> relay_cohort_leaders;
};

namespace detail {
struct Handle {
    HANDLE value = INVALID_HANDLE_VALUE;
    explicit Handle(HANDLE initial = INVALID_HANDLE_VALUE) : value(initial) {}
    Handle(Handle&& original) noexcept : value(std::exchange(original.value, INVALID_HANDLE_VALUE)) {}
    Handle& operator=(Handle&& original) noexcept {
        if (*this) CloseHandle(value);
        value = std::exchange(original.value, INVALID_HANDLE_VALUE);
        return *this;
    }
    ~Handle() { if (*this) CloseHandle(value); }
    explicit operator bool() const { return value != INVALID_HANDLE_VALUE; }
};

// Create and take the delete-on-close lease in one operation. FILE_CREATE
// refuses an existing name even if a different actor creates it meanwhile.
using Open = NTSTATUS (NTAPI*)(PHANDLE, ACCESS_MASK, POBJECT_ATTRIBUTES, PIO_STATUS_BLOCK,
    PLARGE_INTEGER, ULONG, ULONG, ULONG, ULONG, PVOID, ULONG);
inline Open opener() {
    const auto raw = GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtCreateFile");
    Open open{};
    static_assert(sizeof(open) == sizeof(raw));
    std::memcpy(&open, &raw, sizeof(open));
    return open;
}
inline constexpr ULONG create = 2, open_existing = 1, open_if = 3;
inline constexpr ULONG directory = 0x1, sync = 0x20, non_directory = 0x40,
    delete_on_close = 0x1000, own_reparse = 0x200000;
inline Handle open(Open call, HANDLE parent, std::wstring_view name, ACCESS_MASK access,
                   ULONG share, ULONG disposition, ULONG flags, NTSTATUS& status) {
    if (name.empty() || name.size() >= MAX_PATH) {
        status = static_cast<NTSTATUS>(0xc0000033u);
        return Handle{};
    }
    const auto size = static_cast<USHORT>(name.size() * sizeof(wchar_t));
    UNICODE_STRING key{size, size, const_cast<wchar_t*>(name.data())};
    OBJECT_ATTRIBUTES attrs{sizeof(attrs), parent, &key, OBJ_CASE_INSENSITIVE, nullptr, nullptr};
    IO_STATUS_BLOCK io{};
    HANDLE value{};
    status = call(&value, access | SYNCHRONIZE, &attrs, &io, nullptr, FILE_ATTRIBUTE_NORMAL,
                  share, disposition, flags | own_reparse | sync, nullptr, 0);
    return Handle(status >= 0 && value ? value : INVALID_HANDLE_VALUE);
}
inline bool missing(NTSTATUS status) {
    return static_cast<ULONG>(status) == 0xc0000034u || static_cast<ULONG>(status) == 0xc000000fu;
}
inline bool ordinary(HANDLE handle) {
    FILE_ATTRIBUTE_TAG_INFO info{};
    return GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &info, sizeof(info))
        && (info.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) && !(info.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT);
}
inline constexpr auto read_directory = FILE_READ_ATTRIBUTES | FILE_TRAVERSE;

struct Walk {
    std::vector<Handle> handles;
    std::size_t depth = 0;
    bool absent = false, blocked = false;
    HANDLE parent(HANDLE root) const { return handles.empty() ? root : handles.back().value; }
};
using Segments = std::vector<std::wstring>;

inline Walk inspect(Open call, HANDLE root, const Segments& parts, std::size_t count, ULONG share = FILE_SHARE_READ) {
    Walk path;
    path.handles.reserve(count);
    for (std::size_t at = 0; at < count; ++at) {
        NTSTATUS status{};
        auto handle = open(call, path.parent(root), parts[at], read_directory, share,
                           open_existing, directory, status);
        if (!handle || !ordinary(handle.value)) {
            path.absent = !handle && missing(status);
            path.blocked = !path.absent;
            break;
        }
        path.handles.push_back(std::move(handle));
        ++path.depth;
    }
    return path;
}

// 一轮发布预检中只复用已打开的普通父目录。父句柄一直持有，名称按原文区分。
// 缺失、拒绝访问、重解析点和文件本身都不缓存。写入和挂载仍用独立的逐级检查。
class PlanningDirectories {
    using Key = std::pair<std::uintptr_t, std::wstring>;
    std::map<Key, Handle> held_;
    Open call_;
    HANDLE root_;
public:
    PlanningDirectories(Open call, HANDLE root) : call_(call), root_(root) {}

    enum class Kind { missing_parent, blocked_parent, missing_leaf, occupied };
    struct Probe {
        Kind kind;
        std::size_t depth;
        bool conflict() const { return kind == Kind::blocked_parent || kind == Kind::occupied; }
    };

    Probe check(const Segments& path) {
        auto dir = root_;
        std::size_t i = 0;
        for (; i + 1 < path.size(); ++i) {
            Key key{reinterpret_cast<std::uintptr_t>(dir), path[i]};
            if (const auto hit = held_.find(key); hit != held_.end()) {
                dir = hit->second.value;
                continue;
            }
            NTSTATUS status{};
            auto next = open(call_, dir, path[i], read_directory, FILE_SHARE_READ, open_existing, directory, status);
            if (!next || !ordinary(next.value))
                return {!next && missing(status) ? Kind::missing_parent : Kind::blocked_parent, i};
            dir = next.value;
            held_.emplace(std::move(key), std::move(next));
        }
        NTSTATUS status{};
        const auto leaf = open(call_, dir, path.back(), FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, open_existing, 0, status);
        return {!leaf && missing(status) ? Kind::missing_leaf : Kind::occupied, i};
    }
    void release() { held_.clear(); }
};

inline std::vector<std::string> segments(std::string_view raw) {
    if (raw.empty() || raw.size() >= 180) return {};
    std::vector<std::string> out;
    for (std::size_t start = 0; start < raw.size();) {
        const auto end = raw.find('/', start);
        auto name = std::string(raw.substr(start, end == raw.npos ? end : end - start));
        if (name.empty()) return {};
        for (auto& ch : name) {
            ch = pak::lower(ch);
            if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '.')) return {};
        }
        if (name.front() == '.' || name.back() == '.' || name.find("..") != name.npos) return {};
        out.push_back(std::move(name));
        if (end == raw.npos) return out;
        start = end + 1;
    }
    return {};
}
inline bool npc(std::string_view id) {
    if (!id.starts_with("npc") || id.size() != 13) return false;
    for (std::size_t i = 3; i < id.size(); ++i) {
        if (i == 6 || i == 9) {
            if (id[i] != '_') return false;
        } else if (id[i] < '0' || id[i] > '9') return false;
    }
    return true;
}
inline bool category(std::string_view name) {
    if (name == "main" || name == "alone" || name == "lobby") return true;
    return (name.size() == 5 || (name.size() == 6 && name[5] == 'f')) && name.starts_with("st")
        && std::all_of(name.begin() + 2, name.begin() + 5, [](char ch) { return ch >= '0' && ch <= '9'; });
}
inline std::string joined(const std::vector<std::string>& nodes) {
    std::string path;
    for (const auto& node : nodes) {
        if (!path.empty()) path += '/';
        path += node;
    }
    return path;
}
inline std::vector<std::string> stock_dependency(std::string_view name) {
    auto path = segments(name);
    if (path.size() < 4 || path[0] != "natives" || path[1] != "stm" ||
        !(path.back().ends_with(".user.3") || path.back().ends_with(".pfb.18"))) return {};
    return path;
}
inline Segments wide(const std::vector<std::string>& nodes) {
    Segments result;
    result.reserve(nodes.size());
    for (const auto& node : nodes) result.emplace_back(node.begin(), node.end());
    return result;
}
inline bool valid_generation(std::string_view key) {
    return key.size() == 32 && key.find_first_not_of('0') != key.npos &&
        std::all_of(key.begin(), key.end(), [](char ch) { return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'); });
}
inline bool check_paths(const std::vector<std::string>& visual, const std::vector<std::string>& equipment,
                        const std::string& visual_key, std::string_view generation = {}) {
    if (visual.size() != 9 || equipment.size() != 9 || !category(visual[5]) || !npc(visual[6])
        || visual[7] != "data" || !visual[8].starts_with(visual[6] + "_")
        || !visual[8].ends_with(".user.3") || visual[8].find("_visualsetting") == std::string::npos
        || equipment[5] != "wmpstatic" || equipment[6] != "private" || equipment[7] != visual[6])
        return false;
    constexpr std::array<std::string_view, 5> prefix{"natives","stm","gamedesign","npc","character"};
    if (!std::equal(prefix.begin(), prefix.end(), visual.begin())
        || !std::equal(prefix.begin(), prefix.end(), equipment.begin())) return false;
    const auto digest = sha256({reinterpret_cast<const std::uint8_t*>(visual_key.data()), visual_key.size()});
    if (!digest) return false;
    constexpr std::string_view digits = "0123456789abcdef";
    std::string stem;
    for (std::size_t i = 0; i < 8; ++i) {
        const auto byte = (*digest)[i];
        stem += digits[byte >> 4];
        stem += digits[byte & 15];
    }
    if (!generation.empty()) {
        if (!valid_generation(generation)) return false;
        stem += '_';
        stem += generation;
    }
    return equipment[8] == stem + "_equip.user.3";
}
inline bool valid_bytes(std::span<const std::uint8_t> bytes, const Digest& digest) {
    return bytes.size() >= 48 && bytes.size() <= 1024 * 1024
        && std::memcmp(bytes.data(), "USR\0", 4) == 0 && sha256(bytes) == digest;
}
inline bool check_face(const std::vector<std::string>& equipment, const std::vector<std::string>& face) {
    return face.size() == equipment.size()
        && std::equal(equipment.begin(), equipment.end() - 1, face.begin())
        && equipment.back().ends_with("_equip.user.3")
        && face.back() == equipment.back().substr(0, equipment.back().size() - 13) + "_face.user.3";
}
inline std::string setup_visual_alias(std::string_view equipment) {
    return std::string(equipment.substr(0, equipment.size() - std::string_view("_Equip.user.3").size())) +
        "_input.user.3";
}
inline bool check_auxiliary(const std::vector<std::string>& owner, const std::vector<std::string>& path,
                            const Companion& resource, std::size_t index) {
    if (path.size() != owner.size() || !std::equal(owner.begin(), owner.end() - 1, path.begin()) ||
        resource.bytes.size() < 16 || resource.bytes.size() > 4 * 1024 * 1024) return false;
    const auto stem = owner.back().substr(0, 16) + "_aux0" + std::to_string(index + 1);
    const char* magic = path.back() == stem + ".pfb.18" ? "PFB\0" :
                        path.back() == stem + ".mdf2.45" ? "MDF\0" : nullptr;
    return magic && std::memcmp(resource.bytes.data(), magic, 4) == 0 && sha256(resource.bytes) == resource.digest;
}
inline bool authored_type(std::string_view name, std::span<const std::uint8_t> bytes) {
    if (bytes.size() < 48 || bytes.size() > 64 * 1024 * 1024) return false;
    if (name.ends_with(".user.3")) return std::memcmp(bytes.data(), "USR\0", 4) == 0;
    if (name.ends_with(".pfb.18")) return std::memcmp(bytes.data(), "PFB\0", 4) == 0;
    if (name.ends_with(".mdf2.45")) return std::memcmp(bytes.data(), "MDF\0", 4) == 0;
    if (name.ends_with(".mesh.241111606")) return std::memcmp(bytes.data(), "MESH", 4) == 0;
    if (name.ends_with(".chain2.14")) return std::memcmp(bytes.data() + 4, "chn2", 4) == 0;
    return name.ends_with(".clsp.3") && std::memcmp(bytes.data(), "CLSP", 4) == 0;
}
inline bool settlement_prefab_path(const std::vector<std::string>& path) {
    constexpr std::array<std::string_view, 6> prefix{"natives","stm","gamedesign","accessory","_prefab","player"};
    if (path.size() != prefix.size() + 1 || !std::equal(prefix.begin(), prefix.end(), path.begin()))
        return false;
    const std::string_view leaf = path.back();
    const auto digit = [](char ch) { return ch >= '0' && ch <= '9'; };
    return leaf.size() == 17 && leaf.starts_with("acc") && leaf[6] == '_' && leaf.ends_with(".pfb.18") &&
        std::all_of(leaf.begin()+3, leaf.begin()+6, digit) && std::all_of(leaf.begin()+7, leaf.begin()+10, digit);
}
inline bool authored_path_type(std::string_view name) {
    return name.ends_with(".user.3") || name.ends_with(".pfb.18") || name.ends_with(".mdf2.45") ||
           name.ends_with(".mesh.241111606") || name.ends_with(".chain2.14") || name.ends_with(".clsp.3");
}
inline bool check_author_member(const std::vector<std::string>& owner, const std::vector<std::string>& path,
                                const Companion& resource, std::size_t index) {
    if (path.size() != 9 || owner.size() != 9 || index >= 99 ||
        !std::equal(owner.begin(), owner.end() - 1, path.begin())) return false;
    const auto ordinal = std::to_string(index + 1);
    const auto prefix = owner.back().substr(0, 16) + "_author" + (index < 9 ? "0" : "") + ordinal;
    if (!path.back().starts_with(prefix)) return false;
    const auto extension = std::string_view(path.back()).substr(prefix.size());
    if (extension != ".user.3" && extension != ".pfb.18" && extension != ".mdf2.45" && extension != ".mesh.241111606" &&
        extension != ".chain2.14" && extension != ".clsp.3") return false;
    return authored_type(extension, resource.bytes) &&
           sha256(resource.bytes) == resource.digest;
}

inline bool check_shared_paths(const std::vector<std::string>& source, const std::vector<std::string>& visual,
                               const std::vector<std::string>& equipment, std::string_view generation = {}) {
    if (source.size() != 9 || visual.size() != 9 || equipment.size() != 9 || !npc(equipment[7]) ||
        !check_paths(source, {equipment[0], equipment[1], equipment[2], equipment[3], equipment[4],
            equipment[5], equipment[6], source[6], equipment[8]}, joined(source), generation)) return false;
    // Selectors keep the actor-owned VisualSetting URI. That VisualSetting can point
    // at an Equip/Face pair whose URI also identifies this process generation.
    return std::equal(equipment.begin(), equipment.end() - 1, visual.begin()) &&
           visual.back() == equipment.back().substr(0, 16) + "_visualsetting.user.3";
}

inline bool check_parent_path(const std::vector<std::string>& path, const std::vector<std::string>& equipment, bool owned) {
    if (owned) return path.size() == 9 && std::equal(equipment.begin(), equipment.end() - 1, path.begin()) &&
        path.back().size() == 32 && path.back().ends_with("_selector.user.3") &&
        std::all_of(path.back().begin(), path.back().begin() + 16, [](char ch) {
            return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
        });
    if (path.size() < 7 || path[0] != "natives" || path[1] != "stm" || path[2] != "gamedesign") return false;
    if (path[3] == "catalog") return path.size() == 7 && path[5] == "data" &&
        path.back().starts_with("npccustomvarilist_") && path.back().ends_with(".user.3");
    return path.size() == 9 && path[3] == "npc" && path[4] == "character" && category(path[5]) &&
        path[6] == equipment[7] && ((path[7] == "data" && path[8] == path[6] + "_visualselector.user.3") ||
                                    (path[7] == "package" && path[8] == path[6] + "_resident.user.3"));
}
inline bool shared_catalog_shape(const Resource& row, const std::vector<std::string>& owner) {
    if (owner.size() != 9 || row.parents.size() != 4 || row.relay_sources.empty()) return false;
    unsigned seen = 0;
    std::string lane_key;
    for (const auto& parent : row.parents) {
        const auto path = segments(parent.asset.path);
        const auto original = segments(parent.original);
        if (!check_parent_path(path, owner, parent.private_owned)) return false;
        unsigned kind;
        if (parent.private_owned) {
            if (original.size() != 9 || original[3] != "npc" || original[4] != "character" ||
                original[5] != "main" || original[6] != owner[7] || original[7] != "data" ||
                original[8] != owner[7] + "_visualselector.user.3") return false;
            const auto source = joined(original);
            const auto digest = sha256({reinterpret_cast<const std::uint8_t*>(source.data()), source.size()});
            if (!digest) return false;
            constexpr std::string_view hex = "0123456789abcdef";
            std::string stem;
            for (std::size_t byte = 0; byte < 8; ++byte) {
                stem += hex[(*digest)[byte] >> 4];
                stem += hex[(*digest)[byte] & 15];
            }
            if (path.back() != stem + "_selector.user.3") return false;
            kind = 1u;
        } else {
            if (path != original) return false;
            if (path[3] == "catalog") {
                if (path[4] != "00_00" && path[4] != "first") return false;
                const auto ending = path[4] == "first" ? "_first.user.3" : "_00.user.3";
                constexpr std::string_view prefix = "npccustomvarilist_u";
                const std::string_view leaf = path.back();
                if (!leaf.starts_with(prefix) || !leaf.ends_with(ending) ||
                    leaf.size() != prefix.size() + 5 + std::string_view(ending).size()) return false;
                const auto key = leaf.substr(prefix.size(), 5);
                if (!std::all_of(key.begin(), key.end(), [](char c) { return c >= '0' && c <= '9'; }) ||
                    (!lane_key.empty() && lane_key != key)) return false;
                lane_key = key;
                kind = path[4] == "first" ? 2u : 4u;
            } else {
                if (path[5] != "main" || path[7] != "package") return false;
                kind = 8u;
            }
        }
        if (seen & kind) return false;
        seen |= kind;
    }
    return seen == 15u;
}
inline bool cohort_partner(const std::vector<std::string>& path, std::string_view owner) {
    constexpr std::array<std::string_view, 6> prefix{"natives","stm","gamedesign","npc","partner","character"};
    return path.size() == 8 && std::equal(prefix.begin(), prefix.end(), path.begin()) &&
        path[6] == owner && path[7] == std::string(owner) + "_partnerequipparam.user.3";
}

// Same NTFS mount-point layout used by the qualified Alma carrier. Save the
// handle first so even termination between create and attach leaves no alias.
inline bool mount(HANDLE lease, std::wstring_view target) {
    struct MountPoint {
        DWORD tag = IO_REPARSE_TAG_MOUNT_POINT;
        WORD size{}, reserved{}, substitute_offset{}, substitute_length{}, print_offset{}, print_length{};
        wchar_t text[2 * MAX_PATH + 8]{};
    } mount_point;
    constexpr std::wstring_view prefix = L"\\??\\";
    static_assert(sizeof(wchar_t) == 2 && offsetof(MountPoint, text) == 16);
    if (target.size() >= MAX_PATH) return false;
    const auto substitute = prefix.size() + target.size();
    std::copy(prefix.begin(), prefix.end(), mount_point.text);
    std::copy(target.begin(), target.end(), mount_point.text + prefix.size());
    std::copy(target.begin(), target.end(), mount_point.text + substitute + 1);
    mount_point.substitute_length = static_cast<WORD>(2 * substitute);
    mount_point.print_offset = static_cast<WORD>(2 * (substitute + 1));
    mount_point.print_length = static_cast<WORD>(2 * target.size());
    mount_point.size = static_cast<WORD>(8 + mount_point.print_offset + mount_point.print_length + 2);
    DWORD returned{};
    return DeviceIoControl(lease, FSCTL_SET_REPARSE_POINT, &mount_point, 8u + mount_point.size,
                           nullptr, 0, &returned, nullptr) != FALSE;
}

struct Target {
    Segments path;
    std::span<const std::uint8_t> bytes;
    Digest sha256;
    std::size_t boundary = 0;
    bool share_author_bytes = false;
};
struct Pair {
    Target visual, equipment, face;
    std::uint64_t visual_key{}, equipment_key{}, face_key{};
    std::vector<std::pair<Target, std::uint64_t>> auxiliary;
    std::vector<std::pair<Target, std::uint64_t>> parents;
    bool shared = false;
    bool authored = false;
    bool cohort = false;
    std::vector<std::pair<Segments, std::uint64_t>> shared_sources;
    std::vector<std::pair<Segments, std::uint64_t>> face_dependencies;
    std::vector<std::uint64_t> author_dependencies;
    Target setup_visual;
    std::uint64_t setup_key{};
    bool setup_only = false;
};
inline fs::path suffix(const Segments& path, std::size_t start) {
    fs::path result;
    for (; start < path.size(); ++start) result /= path[start];
    return result;
}
inline fs::path anchor(const Target& target) {
    fs::path result;
    for (std::size_t i = 0; i <= target.boundary; ++i) result /= target.path[i];
    return result;
}
// An actor's different states can use the same bytes at different private
// URIs. Keep ownership and the resource role in the reuse key.
using AuthorContentKey = std::tuple<std::wstring_view, std::wstring_view, Digest, std::size_t>;
inline AuthorContentKey author_content_key(const Target& target) {
    return {target.path[7], std::wstring_view(target.path.back()).substr(16), target.sha256, target.bytes.size()};
}
template<class Visitor>
void visit_materials(const Pair& pair, bool equipment, Visitor visit) {
    if (equipment) {
        visit(pair.equipment);
        if (!pair.face.path.empty()) visit(pair.face);
        if (pair.shared) visit(pair.visual);
        if (!pair.setup_visual.path.empty()) visit(pair.setup_visual);
        for (const auto& asset : pair.auxiliary) visit(asset.first);
    } else if (pair.setup_only) {
        return;
    } else if (pair.shared) {
        for (const auto& parent : pair.parents) visit(parent.first);
    } else visit(pair.visual);
}
inline std::wstring extended_path(fs::path path) {
    path.make_preferred();
    return L"\\\\?\\" + path.native();
}
inline Handle verified_bytes(fs::path path, std::span<const std::uint8_t> bytes) {
    // The private generation name can be longer than its public loose path.
    // Check Windows readback without the CRT's MAX_PATH truncation.
    const auto extended = extended_path(std::move(path));
    Handle file(CreateFileW(extended.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                            OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    LARGE_INTEGER size{};
    FILE_ATTRIBUTE_TAG_INFO tags{};
    if (!file || !GetFileInformationByHandleEx(file.value, FileAttributeTagInfo, &tags, sizeof(tags))
        || tags.FileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)
        || !GetFileSizeEx(file.value, &size)
        || size.QuadPart != static_cast<LONGLONG>(bytes.size())) return Handle{};
    std::array<std::uint8_t, 8192> buffer{};
    while (!bytes.empty()) {
        const auto next = bytes.first((std::min)(bytes.size(), buffer.size()));
        DWORD read{};
        if (!ReadFile(file.value, buffer.data(), static_cast<DWORD>(next.size()), &read, nullptr)
            || read != next.size()
            || !std::equal(next.begin(), next.end(), buffer.begin())) return Handle{};
        bytes = bytes.subspan(next.size());
    }
    return file;
}

inline bool stage_file(Open call, HANDLE root, const Target& target, bool& created,
                       const fs::path& destination, const fs::path* same_content) {
    // These are new, private generation directories. Refuse unexpected node
    // types and use FILE_CREATE for every file, including staged readback data.
    std::vector<Handle> parents;
    HANDLE parent = root;
    const auto sharing = FILE_SHARE_READ | (same_content ? FILE_SHARE_WRITE : 0u);
    for (std::size_t i = target.boundary + 1; i + 1 < target.path.size(); ++i) {
        NTSTATUS status{};
        auto dir = open(call, parent, target.path[i], read_directory, sharing, open_existing, directory, status);
        if (!dir && missing(status))
            dir = open(call, parent, target.path[i], read_directory, sharing, create, directory, status);
        if (!dir || !ordinary(dir.value)) return false;
        parent = dir.value;
        parents.push_back(std::move(dir));
    }
    if (same_content) {
        // Both paths are in one newly owned private group. Directory handles
        // stay open and the source is already verified and pinned read-only.
        created = CreateHardLinkW(extended_path(destination).c_str(), extended_path(*same_content).c_str(), nullptr) != FALSE;
        return created;
    }
    NTSTATUS status{};
    const auto file = open(call, parent, target.path.back(), FILE_WRITE_DATA, 0, create, non_directory, status);
    if (!file) return false;
    created = true;
    DWORD written{};
    return WriteFile(file.value, target.bytes.data(), static_cast<DWORD>(target.bytes.size()), &written, nullptr)
        && written == target.bytes.size();
}

inline bool rename_handle(HANDLE source, fs::path target, bool replace) {
    target.make_preferred();
    const auto& path = target.native();
    const auto length = path.size() * sizeof(wchar_t);
    constexpr auto prefix = offsetof(FILE_RENAME_INFO, FileName);
    std::vector<std::byte> info(prefix + length + sizeof(wchar_t));
    FILE_RENAME_INFO header{};
    header.ReplaceIfExists = replace;
    header.FileNameLength = static_cast<DWORD>(length);
    std::memcpy(info.data(), &header, prefix);
    std::memcpy(info.data() + prefix, path.data(), length);
    return SetFileInformationByHandle(source, FileRenameInfo, info.data(), static_cast<DWORD>(info.size())) != FALSE;
}

inline constexpr std::wstring_view payload_prefix = L"StaticPayload-";
inline constexpr wchar_t payload_store_name[] = L"WMPStaticPayloads";
inline const Segments legacy_staging{L"reframework", L"data", L"WildsMakeoverProject"};

inline std::uint64_t process_birth(HANDLE process) {
    FILETIME created{}, exited{}, kernel{}, user{};
    if (!GetProcessTimes(process, &created, &exited, &kernel, &user)) return 0;
    return (static_cast<std::uint64_t>(created.dwHighDateTime) << 32) | created.dwLowDateTime;
}

inline std::wstring generation_name() {
    const auto birth = process_birth(GetCurrentProcess());
    if (!birth) return {};
    return std::wstring(payload_prefix) + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(birth);
}

inline Handle open_staging_directory(Open call, HANDLE framework, ULONG share = FILE_SHARE_READ) {
    NTSTATUS status{};
    auto handle = open(call, framework, payload_store_name, read_directory, share, open_if, directory, status);
    return handle && ordinary(handle.value) ? std::move(handle) : Handle{};
}

// The publisher admits only MonsterHunterWilds.exe (inspect_startup).
// A denied handle alone says nothing about the owner's lifetime. Keep the
// PID if the snapshot could still describe the game, including short names.
inline bool possible_publisher(const wchar_t (&image)[MAX_PATH]) {
    const auto size = wcsnlen_s(image, MAX_PATH);
    if (size <= 4 || size >= MAX_PATH - 1 ||
        std::wstring_view(image, size).find_first_of(L"\\/:~") != std::wstring_view::npos ||
        _wcsicmp(image + size - 4, L".exe") != 0) return true;
    return _wcsicmp(image, L"MonsterHunterWilds.exe") == 0;
}

inline std::uint64_t wall_filetime();

struct PublisherSnapshot {
    std::vector<DWORD> possible;
    std::uint64_t before{}, tick{};
    bool complete{};

    void refresh() {
        complete = false;
        possible.clear();
        tick = GetTickCount64();
        before = wall_filetime();
        const Handle snapshot(CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0));
        PROCESSENTRY32W entry{};
        entry.dwSize = sizeof(entry);
        if (!snapshot || !Process32FirstW(snapshot.value, &entry)) return;
        bool saw_self = false;
        do {
            if (entry.dwSize != sizeof(entry)) return;
            if (entry.th32ProcessID == GetCurrentProcessId()) saw_self = true;
            if (possible_publisher(entry.szExeFile)) possible.push_back(entry.th32ProcessID);
        } while (Process32NextW(snapshot.value, &entry));
        complete = GetLastError() == ERROR_NO_MORE_FILES && saw_self;
    }

    bool excludes(DWORD pid, std::uint64_t birth) {
        // Reuse one enumeration across groups and generations in a short
        // sweep. Never apply an old absence to a process born since then.
        if (!before || GetTickCount64() - tick >= 1000 || wall_filetime() < before) refresh();
        return complete && birth < before && pid != GetCurrentProcessId() &&
            std::find(possible.begin(), possible.end(), pid) == possible.end();
    }
};

inline bool retired_generation(std::wstring_view name) {
    if (!name.starts_with(payload_prefix)) return false;
    name.remove_prefix(payload_prefix.size());
    const auto separator = name.find(L'-');
    if (separator == name.npos) return false;
    const auto unsigned_decimal = [](std::wstring_view value) -> std::uint64_t {
        if (value.empty() || value.front() == L'0') return 0;
        std::uint64_t result = 0;
        for (const auto ch : value) {
            if (ch < L'0' || ch > L'9') return 0;
            const auto digit = static_cast<std::uint64_t>(ch - L'0');
            if (result > (std::numeric_limits<std::uint64_t>::max() - digit) / 10) return 0;
            result = result * 10 + digit;
        }
        return result;
    };
    const auto pid = unsigned_decimal(name.substr(0, separator));
    const auto birth = unsigned_decimal(name.substr(separator + 1));
    if (!pid || pid > MAXDWORD || !birth) return false;
    const auto found = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, static_cast<DWORD>(pid));
    if (!found) {
        const auto error = GetLastError();
        if (error != ERROR_ACCESS_DENIED) return error == ERROR_INVALID_PARAMETER;
        static thread_local PublisherSnapshot snapshot;
        return snapshot.excludes(static_cast<DWORD>(pid), birth);
    }
    const Handle process(found);
    // A terminated process can still be opened while another program retains
    // a handle. Its creation time stays the same, but its handle is signaled.
    if (WaitForSingleObject(process.value, 0) == WAIT_OBJECT_0) return true;
    const auto live_birth = process_birth(process.value);
    return live_birth && live_birth != birth;
}
inline std::uint64_t wall_filetime() {
    FILETIME when{};
    GetSystemTimePreciseAsFileTime(&when);
    return (static_cast<std::uint64_t>(when.dwHighDateTime) << 32) | when.dwLowDateTime;
}
}

// Old publishers staged in REF's shared data tree. REF's fs.glob walks that
// entire tree for each pattern, even when the caller targets a different mod.
// Only directory entries still owned by a retired WMP process are moved.
inline std::size_t archive_retired_payloads(const fs::path& root) noexcept {
    using namespace detail;
    std::size_t moved = 0;
    try {
        const auto call = opener();
        const auto volume = root.root_name().native();
        if (!call || !root.is_absolute() || volume.size() != 2 || volume[1] != L':' || root.native().size() >= MAX_PATH)
            return moved;
        // Renaming writes both parent directories. Keep their identity pinned
        // while allowing that write, with no sharing for deletion of the parents.
        constexpr auto share = FILE_SHARE_READ | FILE_SHARE_WRITE;
        const Handle base(CreateFileW(root.c_str(), read_directory, share, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
        if (!base || !ordinary(base.value)) return moved;
        const auto parents = inspect(call, base.value, legacy_staging, legacy_staging.size(), share);
        if (parents.depth != legacy_staging.size()) return moved;

        const auto legacy = root / suffix(legacy_staging, 0);
        const auto destination = root / legacy_staging.front() / payload_store_name;
        std::vector<std::wstring> retired;
        std::error_code error;
        for (fs::directory_iterator entry(legacy, error), end; !error && entry != end; entry.increment(error)) {
            const auto name = entry->path().filename();
            if (retired_generation(name.native())) retired.push_back(name.native());
        }
        Handle archive;
        for (const auto& name : retired) {
            NTSTATUS status{};
            const auto generation = open(call, parents.parent(base.value), name, read_directory | DELETE,
                FILE_SHARE_READ | FILE_SHARE_DELETE, open_existing, directory, status);
            if (!generation || !ordinary(generation.value)) continue;
            if (!archive) archive = open_staging_directory(call, parents.handles.front().value, share);
            if (!archive) break;
            if (rename_handle(generation.value, destination / name, false)) ++moved;
        }
    } catch (const std::exception&) {
        // A blocked retired directory must not prevent this launch.
    }
    return moved;
}

class ProcessResourcePublisher {
    using Group = std::map<fs::path, std::vector<std::size_t>>;
    struct PreparedGroup {
        const detail::Target* target = nullptr;
        fs::path destination;
        std::vector<const detail::Target*> materials;
        std::vector<detail::Handle> pins;
    };
    struct Cohort {
        std::vector<std::size_t> members;
        std::size_t leader = std::string_view::npos;
        bool admitted = false;
        std::uint8_t mask = 0;
        std::map<std::uint8_t, detail::Pair> variants;
        std::string actor, catalog;
    };
    struct PendingCohort {
        const Cohort* owner = nullptr;
        std::size_t evidence = 0;
        std::array<PreparedGroup, 2> prepared;
        std::array<detail::Handle, 2> reservations;
        std::size_t entrances = 0;
    };
    std::vector<detail::Handle> payload_pins_;
    std::vector<detail::Handle> leases_;
    bool attempted_ = false;

    static void fail_all(Result& result, const char* reason) {
        result.failure = reason;
        result.published = 0;
        result.lease_paths.clear();
        for (auto& entrance : result.cohort_entrances) entrance.committed = false;
        for (auto& entrance : result.catalog_entrances) entrance.committed = false;
        for (auto& entry : result.reasons) if (!entry) entry = reason;
        for (auto& entry : result.settlement_reasons) if (!entry) entry = reason;
    }

    static void plan_target(detail::PlanningDirectories& dirs, detail::Target& target,
                            const char*& reason, bool equipment, std::size_t minimum_depth = 5) {
        using Kind = detail::PlanningDirectories::Kind;
        const auto probe = dirs.check(target.path);
        if (probe.kind == Kind::blocked_parent) reason = equipment ? "private_parent_conflict" : "visual_parent_conflict";
        else if (probe.kind == Kind::missing_parent && probe.depth >= minimum_depth) target.boundary = probe.depth;
        else if (probe.kind == Kind::missing_parent) reason = "shared_ancestor_missing";
        else if (probe.kind == Kind::occupied) reason = equipment ? "private_path_conflict" : "visual_path_conflict";
        else reason = equipment ? "no_private_lease_directory" : "no_visual_lease_directory";
    }

    static const char* prepare_group(detail::Open call, const fs::path& payload_path, HANDLE payload,
        const detail::Target& target, std::vector<const detail::Target*> materials, Result& result,
        std::size_t sequence, PreparedGroup& prepared) {
        using namespace detail;
        const auto label = L"Group-" + std::to_wstring(sequence);
        prepared.target = &target;
        prepared.destination = payload_path / label;
        prepared.destination.make_preferred();
        prepared.materials = std::move(materials);
        prepared.pins.reserve(1 + prepared.materials.size());
        NTSTATUS status{};
        // CreateHardLinkW opens the destination parent for adding the name.
        // Permit that operation inside the owned staging group, with no delete
        // sharing and with all published files pinned independently.
        const bool reuses_authored_files = std::any_of(prepared.materials.begin(), prepared.materials.end(),
            [](const auto* file) { return file->share_author_bytes; });
        const auto sharing = FILE_SHARE_READ | (reuses_authored_files ? FILE_SHARE_WRITE : 0u);
        auto staged = open(call, payload, label, read_directory, sharing, create, directory, status);
        if (!staged || !ordinary(staged.value)) return "payload_group_unavailable";
        const auto staging_directory = staged.value;
        prepared.pins.push_back(std::move(staged));
        std::map<AuthorContentKey, fs::path> pinned_content;
        for (const auto* selected : prepared.materials) {
            const auto& file = *selected;
            const auto within_group = suffix(file.path, file.boundary + 1);
            const auto staged_path = prepared.destination / within_group;
            auto alias = pinned_content.end();
            if (file.share_author_bytes) alias = pinned_content.find(author_content_key(file));
            const auto* source = alias != pinned_content.end() ? &alias->second : nullptr;
            result.written.push_back({label / within_group, file.sha256, file.bytes.size(), false});
            bool created = false;
            const auto written = stage_file(call, staging_directory, file, created, staged_path, source);
            if (!created) result.written.pop_back();
            if (!written) return source ? "private_author_link_failed" : "payload_write_failed";
            auto& written_bytes = source ? result.staged_aliased_bytes : result.staged_unique_bytes;
            written_bytes += file.bytes.size();
            auto verified = verified_bytes(staged_path, file.bytes);
            if (!verified) return "payload_hash_failed";
            result.written.back().verified = true;
            prepared.pins.push_back(std::move(verified));
            if (file.share_author_bytes && !source) pinned_content.emplace(author_content_key(file), staged_path);
        }
        return nullptr;
    }

    static const char* reserve_group(detail::Open call, HANDLE root, const detail::Target& target,
                                     detail::Handle& lease) {
        using namespace detail;
        const auto parent = inspect(call, root, target.path, target.boundary);
        if (parent.blocked || parent.absent) return "lease_parent_changed";
        NTSTATUS status{};
        lease = open(call, parent.parent(root), target.path[target.boundary], DELETE | GENERIC_READ | GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, create, directory | delete_on_close, status);
        if (!lease || !ordinary(lease.value)) return "lease_destination_changed_or_unavailable";
        return nullptr;
    }

    static const char* expose_group(const fs::path& path, const PreparedGroup& prepared, detail::Handle& lease,
                                    CohortEntrance* entrance = nullptr) {
        using namespace detail;
        if (entrance) entrance->mount_entered_filetime = wall_filetime();
        if (!mount(lease.value, prepared.destination.native())) return "lease_mount_failed";
        if (entrance) entrance->visible_filetime = wall_filetime();
        for (const auto* file : prepared.materials) {
            if (!verified_bytes(path / suffix(file->path, 0), file->bytes)) return "lease_readback_failed";
        }
        if (entrance) entrance->checked_filetime = wall_filetime();
        return nullptr;
    }

    static void remember_group(PreparedGroup& prepared, detail::Handle& lease, std::vector<detail::Handle>& held,
                               std::vector<detail::Handle>& targets) {
        held.push_back(std::move(lease));
        for (auto& pin : prepared.pins) targets.push_back(std::move(pin));
    }

    static const char* publish_group(
        detail::Open call, HANDLE root, const fs::path& path, const fs::path& payload_path, HANDLE payload,
        const std::vector<std::size_t>& group, const std::vector<detail::Pair>& pairs, Result& result,
        bool equipment, std::size_t sequence, std::vector<detail::Handle>& held, std::vector<detail::Handle>& targets) {
        using namespace detail;
        const auto& pair = pairs[group.front()];
        const auto& target = equipment ? pair.equipment : pair.shared ? pair.parents.front().first : pair.visual;
        std::vector<const Target*> materials;
        for (const auto row : group) {
            if (!result.reasons[row]) visit_materials(pairs[row], equipment, [&](const auto& file) { materials.push_back(&file); });
        }
        PreparedGroup prepared;
        if (const auto* failure = prepare_group(call, payload_path, payload, target, std::move(materials), result, sequence, prepared))
            return failure;
        Handle lease;
        if (const auto* failure = reserve_group(call, root, target, lease)) return failure;
        if (const auto* failure = expose_group(path, prepared, lease)) return failure;
        remember_group(prepared, lease, held, targets);
        return nullptr;
    }

    static void refuse_cohort(const Cohort& cohort, Result& result, const char* reason) {
        for (const auto row : cohort.members) if (!result.reasons[row]) result.reasons[row] = reason;
    }

    static bool has_blocked_member(const Cohort& cohort, const Result& result) {
        return std::any_of(cohort.members.begin(), cohort.members.end(),
            [&](const auto index) { return result.reasons[index] != nullptr; });
    }

    static bool overlaps(const fs::path& left, const fs::path& right) {
        const auto [end_left, end_right] = std::mismatch(left.begin(), left.end(), right.begin(), right.end());
        return end_left == left.end() || end_right == right.end();
    }

    static const char* source_conflict(detail::PlanningDirectories& dirs, const pak::Conflicts& conflicts,
                const std::vector<std::pair<detail::Segments, std::uint64_t>>& sources) {
        using namespace detail;
        for (const auto& [path, key] : sources) {
            if (conflicts.custom.contains(key) || conflicts.changed.contains(key)) return "shared_source_pak_conflict";
            if (dirs.check(path).conflict()) return "shared_source_loose_conflict";
        }
        return nullptr;
    }

    static std::optional<detail::Pair> prepare_variant(const RelayCohortVariant& variant,
        const std::vector<std::string>& original, const std::vector<std::string>& equipment, bool single_state, const std::vector<std::string>& catalog) {
        using namespace detail;
        if (variant.sources.size() > 32 ||
            (catalog.empty() ? variant.parents.size() < 2 || variant.parents.size() > 3 : variant.parents.size() != 1)) return {};
        Pair result;
        unsigned found = 0;
        bool exact_public_sources = true;
        std::unordered_set<std::uint64_t> paths;
        for (const auto& parent : variant.parents) {
            const auto path = segments(parent.asset.path);
            const bool partner = !parent.private_owned && cohort_partner(path, equipment[7]);
            if ((!partner && !check_parent_path(path, equipment, parent.private_owned)) ||
                !valid_bytes(parent.asset.bytes, parent.asset.digest)) return {};
            const unsigned role = parent.private_owned ? 1u : partner ? 4u :
                !catalog.empty() && path == catalog ? 8u : path.size() == 9 && path[5] == original[5] && path[7] == "package" ? 2u : 0u;
            if (!role || (found & role)) return {};
            found |= role;
            const auto key = pak::key(joined(path));
            if (!paths.insert(key).second) return {};
            auto& targets = parent.private_owned ? result.auxiliary : result.parents;
            targets.push_back({{wide(path), parent.asset.bytes, parent.asset.digest}, key});
            if (!parent.private_owned) {
                exact_public_sources = exact_public_sources && path == segments(parent.original);
                continue;
            }
            const auto selector = segments(parent.original);
            if (selector.size() != 9 || !std::equal(original.begin(), original.end() - 1, selector.begin()) ||
                (selector[8] != original[6] + "_visualselector.user.3" &&
                 selector[8] != original[6] + "_npcvisualselector.user.3")) return {};
            const auto source = pak::key(joined(selector));
            if (!paths.insert(source).second) return {};
            result.shared_sources.push_back({wide(selector), source});
        }
        // A singleton can be referenced directly by both of its public parents.
        // Both physical parent names must be the original proven entrances.
        if (catalog.empty() ? (found & 3u) != 3u && !(single_state && found == 6u && exact_public_sources) :
            found != 8u || !exact_public_sources) return {};
        for (const auto name : variant.sources) {
            const auto path = stock_dependency(name);
            if (path.empty()) return {};
            const auto source = pak::key(joined(path));
            if (paths.insert(source).second) result.shared_sources.push_back({wide(path), source});
        }
        return result;
    }

    void run(const fs::path& root, std::span<const Resource> rows, std::span<const OfficialPak> official,
             std::span<const SettlementResource> settlement, const pak::VerifiedStock& verified,
             Result& result) {
        using Clock = std::chrono::steady_clock;
        auto phase_start = Clock::now();
        const auto phase = [&] {
            const auto completed = Clock::now();
            const auto elapsed = std::chrono::duration_cast<std::chrono::microseconds>(completed - phase_start).count();
            phase_start = completed;
            return elapsed;
        };
        using namespace detail;
        const auto call = opener();
        const auto volume = root.root_name().native();
        const Handle base(CreateFileW(root.c_str(), read_directory, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
            FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
        if (!call || !root.is_absolute() || volume.size() != 2 || volume[1] != L':'
            || root.native().size() >= MAX_PATH || !base || !ordinary(base.value))
            return fail_all(result, "publisher_root_unavailable");
        std::vector<Pair> pairs(rows.size());
        std::map<std::string, std::size_t> occupied;
        std::map<std::string, Cohort> cohorts;
        std::unordered_set<std::uint64_t> wanted;
        pak::Conflicts conflicts;
        for (std::size_t i = 0; i < rows.size(); ++i) {
            const auto& row = rows[i];
            const auto visual = segments(row.visual_path), equipment = segments(row.equipment_path);
            const bool wants_face = !row.face_path.empty() || !row.face.empty();
            const auto face = wants_face ? segments(row.face_path) : std::vector<std::string>{};
            const auto visual_key = joined(visual);
            const bool shared = !row.shared_original.empty() || !row.parents.empty();
            const bool relay = !row.relay_sources.empty();
            const bool authored = !row.author_helper.empty() || !row.author_appearance.empty() || !row.author_source_paths.empty();
            const bool cohort = !row.relay_cohort.empty();
            const bool selective = !row.relay_cohort_variants.empty();
            const auto cohort_owner = joined(segments(row.relay_cohort));
            const auto original_visual = segments(row.shared_original);
            const bool catalog_face = row.shared_catalog_batch && wants_face && !row.generation.empty();
            const auto catalog_scope = segments(row.relay_catalog);
            if ((!row.relay_catalog.empty() && (!cohort || catalog_scope.size() != 7 ||
                    catalog_scope[3] != "catalog" || !check_parent_path(catalog_scope, equipment, false) || authored || wants_face)) ||
                    (cohort && (row.shared_catalog_batch || !npc(cohort_owner)))) {
                result.reasons[i] = "invalid_relay_cohort_owner";
                continue;
            }
            if (cohort) {
                const auto catalog_key = joined(catalog_scope);
                auto& group = cohorts[cohort_owner + "|" + catalog_key];
                group.actor = cohort_owner;
                group.catalog = catalog_key;
                group.members.push_back(i);
                const bool leader = !row.relay_cohort_members.empty();
                if (!shared || (wants_face && row.generation.empty()) || (!authored && !row.auxiliary.empty()) ||
                    original_visual.size() != 9 || equipment.size() != 9 ||
                    original_visual[6] != cohort_owner || equipment[7] != cohort_owner ||
                    (leader ? (row.relay_cohort_members.size() > 8 || group.leader != std::string_view::npos ||
                               (selective ? relay || !row.parents.empty() || row.relay_cohort_variants.size() > 255 ||
                                            !check_shared_paths(original_visual, visual, equipment, row.generation)
                                          : !relay || row.parents.size() < 2 || row.parents.size() > 3))
                            : (relay || selective || !row.parents.empty()))) {
                    result.reasons[i] = "invalid_author_relay_cohort";
                    continue;
                }
                if (leader) {
                    group.leader = i;
                    std::unordered_set<std::uint8_t> masks;
                    const auto full = (1u << row.relay_cohort_members.size()) - 1u;
                    for (const auto& variant : row.relay_cohort_variants) {
                        if (!variant.mask || variant.mask > full || !masks.insert(variant.mask).second) {
                            result.reasons[i] = "invalid_author_relay_variant_masks";
                            break;
                        }
                        auto prepared = prepare_variant(variant, original_visual, equipment,
                                                        row.relay_cohort_members.size() == 1, catalog_scope);
                        if (!prepared) continue;
                        for (const auto& parent : prepared->parents) wanted.insert(parent.second);
                        for (const auto& private_part : prepared->auxiliary) wanted.insert(private_part.second);
                        for (const auto& source : prepared->shared_sources) wanted.insert(source.second);
                        group.variants.emplace(variant.mask, std::move(*prepared));
                    }
                    if (result.reasons[i]) {
                        group.variants.clear();
                        continue;
                    }
                }
            } else if (row.shared_catalog_batch ?
                       (!shared || !relay || (wants_face && !catalog_face) || authored || !row.auxiliary.empty() ||
                        selective || !row.relay_cohort_members.empty() ||
                        !shared_catalog_shape(row, equipment)) :
                       (selective || !row.relay_cohort_members.empty() ||
                       (relay && (original_visual.size() != 9 || equipment.size() != 9 || original_visual[6] != equipment[7] ||
                    row.parents.size() != 1 || row.parents.front().private_owned)))) {
                result.reasons[i] = "invalid_parent_relay_scope";
                continue;
            }
            // 只挂接该角色自己的一个公共入口。随角色发布的私有选择器
            // 在后面逐个验证路径和来源，无需计为另一个公共入口。
            const auto is_public_parent = [](const ParentResource& parent) { return !parent.private_owned; };
            const auto public_parent = std::find_if(row.parents.begin(), row.parents.end(), is_public_parent);
            const auto resident = public_parent != row.parents.end() ? segments(public_parent->asset.path) :
                std::vector<std::string>{};
            const bool actor_face = shared && wants_face && !cohort && !row.shared_catalog_batch && !authored &&
                row.auxiliary.empty() && !row.generation.empty() && equipment.size() == 9 &&
                resident.size() == 9 && resident == segments(public_parent->original) &&
                std::none_of(std::next(public_parent), row.parents.end(), is_public_parent) &&
                check_parent_path(resident, equipment, false) &&
                ((resident[7] == "package" && resident[8] == equipment[7] + "_resident.user.3") ||
                 (resident[7] == "data" && resident[8] == equipment[7] + "_visualselector.user.3")) &&
                (!relay || (original_visual.size() == 9 && original_visual[6] == equipment[7] &&
                            original_visual[5] == resident[5] && resident[7] == "package"));
            if (shared ? !check_shared_paths(original_visual, visual, equipment, row.generation) :
                         !check_paths(visual, equipment, visual_key, row.generation)) { result.reasons[i] = "invalid_owned_resource_path"; continue; }
            if ((!row.generation.empty() && (!wants_face || (shared && !cohort && !actor_face && !catalog_face) ||
                 !row.auxiliary.empty() || row.face_dependencies.empty())) ||
                (row.generation.empty() && !row.face_dependencies.empty())) {
                result.reasons[i] = "invalid_native_face_source_group"; continue;
            }
            if (authored && (row.author_helper.empty() || row.author_appearance.empty() ||
                    row.author_source_paths.empty() || wants_face || row.auxiliary.size() < 3 || row.auxiliary.size() > 99)) {
                result.reasons[i] = "invalid_author_resource_group";
                continue;
            }
            if (wants_face && !check_face(equipment, face)) { result.reasons[i] = "invalid_private_face_path"; continue; }
            if (!valid_bytes(row.visual, row.visual_sha256) || !valid_bytes(row.equipment, row.equipment_sha256)) {
                result.reasons[i] = "resource_hash_mismatch";
                continue;
            }
            if (wants_face && !valid_bytes(row.face, row.face_sha256)) {
                result.reasons[i] = "private_face_hash_mismatch";
                continue;
            }
            const auto equipment_key = joined(equipment);
            const auto face_key = joined(face);
            std::vector<std::string> destinations{visual_key, equipment_key};
            if (wants_face) destinations.push_back(face_key);
            auto& pair = pairs[i];
            pair = {{wide(visual), row.visual, row.visual_sha256},
                    {wide(equipment), row.equipment, row.equipment_sha256, 0, authored},
                    {wide(face), row.face, row.face_sha256},
                    pak::key(visual_key), pak::key(equipment_key), wants_face ? pak::key(face_key) : 0,
                    {}, {}, shared, authored, cohort, {}, {}, {}};
            pair.setup_only = row.setup_only;
            if (row.setup_input && !shared) {
                const auto alias = setup_visual_alias(equipment_key);
                pair.setup_visual = {wide(segments(alias)), row.visual, row.visual_sha256};
                pair.setup_key = pak::key(alias);
                destinations.push_back(alias);
            }
            std::unordered_set<std::uint64_t> dependencies;
            for (const auto source : row.face_dependencies) {
                const auto path = stock_dependency(source);
                if (path.empty()) {
                    result.reasons[i] = "invalid_native_face_source_path";
                    break;
                }
                const auto key = pak::key(joined(path));
                if (key == pair.visual_key || key == pair.equipment_key || key == pair.face_key ||
                    !dependencies.insert(key).second) {
                    result.reasons[i] = "duplicate_native_face_dependency";
                    break;
                }
                pair.face_dependencies.push_back({wide(path), key});
            }
            if (result.reasons[i]) continue;
            if (shared) {
                const auto key = pak::key(joined(original_visual));
                pair.shared_sources.push_back({wide(original_visual), key});
                std::unordered_set<std::uint64_t> keys{key, pair.visual_key, pair.equipment_key};
                keys.insert(pak::key(joined(segments(row.parents.empty() ? "" : row.parents.front().asset.path))));
                for (const auto dependency : row.relay_sources) {
                    const auto stock = stock_dependency(dependency);
                    if (stock.empty() || !keys.insert(pak::key(joined(stock))).second) {
                        result.reasons[i] = "invalid_parent_relay_stock_dependency";
                        break;
                    }
                    pair.shared_sources.push_back({wide(stock), pak::key(joined(stock))});
                }
            }
            for (const auto dependency : row.required_stock) {
                const auto stock = stock_dependency(dependency);
                const auto key = pak::key(joined(stock));
                if (stock.empty() || key == pair.visual_key || key == pair.equipment_key) {
                    result.reasons[i] = "invalid_preserved_native_source";
                    break;
                }
                auto path = wide(stock);
                const auto existing = std::find_if(pair.shared_sources.begin(), pair.shared_sources.end(),
                    [&](const auto& known) { return known.second == key; });
                if (existing != pair.shared_sources.end()) {
                    // A parent relay and retained head can require the same native file.
                    if (existing->first == path) continue;
                    result.reasons[i] = "invalid_preserved_native_source";
                    break;
                }
                pair.shared_sources.push_back({std::move(path), key});
            }
            for (const auto dependency : row.author_source_paths) {
                const auto stock = segments(dependency);
                if (stock.size() < 5 || stock[0] != "natives" || stock[1] != "stm" ||
                    !authored_path_type(stock.back()) ||
                    std::find(stock.begin(), stock.end(), "wmpstatic") != stock.end()) {
                    result.reasons[i] = "invalid_author_source_path";
                    break;
                }
                const auto key = pak::key(joined(stock));
                if (key != pair.visual_key && key != pair.equipment_key &&
                    std::none_of(pair.shared_sources.begin(), pair.shared_sources.end(),
                                 [&](const auto& known) { return known.second == key; }))
                    pair.shared_sources.push_back({wide(stock), key});
            }
            if (result.reasons[i]) continue;
            for (const auto dependency : row.author_dependencies) {
                const auto nodes = segments(dependency);
                if (!authored || nodes.size() < 4 || nodes[0] != "natives" || nodes[1] != "stm") {
                    result.reasons[i] = "invalid_author_dependency_path";
                    break;
                }
                pair.author_dependencies.push_back(pak::key(joined(nodes)));
            }
            if (result.reasons[i]) continue;
            if (!authored && !row.auxiliary.empty() && (row.auxiliary.size() < 2 || row.auxiliary.size() > 8)) {
                result.reasons[i] = "invalid_private_auxiliary_group";
                continue;
            }
            bool prefab = false, mdf = false, helper = false, appearance = false;
            for (std::size_t n = 0; n < row.auxiliary.size(); ++n) {
                const auto& item = row.auxiliary[n];
                const auto path = segments(item.path);
                if (!(authored ? check_author_member(equipment, path, item, n) : check_auxiliary(equipment, path, item, n))) {
                    result.reasons[i] = "private_auxiliary_identity_or_hash_invalid";
                    break;
                }
                prefab |= path.back().ends_with(".pfb.18");
                mdf |= path.back().ends_with(".mdf2.45");
                if (authored) {
                    helper |= path.back().ends_with(".pfb.18") && joined(path) == joined(segments(row.author_helper));
                    appearance |= path.back().ends_with(".user.3") && joined(path) == joined(segments(row.author_appearance));
                }
                const auto name = joined(path);
                destinations.push_back(name);
                const auto key = pak::key(name);
                pair.auxiliary.push_back({{wide(path), item.bytes, item.digest, 0, authored}, key});
            }
            if (!result.reasons[i] && !row.auxiliary.empty() && !(prefab && mdf))
                result.reasons[i] = "invalid_private_auxiliary_group";
            if (!result.reasons[i] && authored && !(helper && appearance))
                result.reasons[i] = "invalid_author_body_or_face_group";
            if (shared && !cohort && (row.parents.empty() || row.parents.size() > 8 || (wants_face && !actor_face && !catalog_face) ||
                    (!relay && (!row.auxiliary.empty() || authored))))
                result.reasons[i] = "invalid_shared_parent_group";
            unsigned cohort_partner_count = 0, cohort_resident_count = 0, cohort_selector_count = 0;
            for (const auto& parent : row.parents) {
                if (result.reasons[i]) break;
                const auto& item = parent.asset;
                const auto path = segments(item.path);
                const bool partner = cohort && !parent.private_owned && cohort_partner(path, equipment[7]);
                if ((!partner && !check_parent_path(path, equipment, parent.private_owned)) ||
                    !valid_bytes(item.bytes, item.digest)) {
                    result.reasons[i] = "shared_parent_identity_or_hash_invalid";
                    break;
                }
                if (cohort) {
                    if (parent.private_owned) ++cohort_selector_count;
                    else if (partner) ++cohort_partner_count;
                    else if (path.size() == 9 && path[5] == original_visual[5] && path[7] == "package")
                        ++cohort_resident_count;
                    else {
                        result.reasons[i] = "invalid_relay_cohort_entrance";
                        break;
                    }
                } else if (relay && !row.shared_catalog_batch && path[3] != "catalog" && (path[5] != original_visual[5] || path[7] != "package")) {
                    result.reasons[i] = "invalid_parent_relay_destination";
                    break;
                }
                const auto name = joined(path);
                destinations.push_back(name);
                const auto key = pak::key(name);
                (parent.private_owned ? pair.auxiliary : pair.parents).push_back({{wide(path), item.bytes, item.digest}, key});
                if (parent.private_owned) {
                    const auto source = segments(parent.original);
                    if (source.size() != 9 || source[0] != "natives" || source[1] != "stm" || source[2] != "gamedesign" ||
                        source[3] != "npc" || source[4] != "character" || !category(source[5]) || !npc(source[6]) ||
                        source[7] != "data" ||
                        (source[8] != source[6] + "_visualselector.user.3" &&
                         (!cohort || source[8] != source[6] + "_npcvisualselector.user.3")) ||
                        (cohort && (source[6] != cohort_owner || source[5] != original_visual[5]))) {
                        result.reasons[i] = "shared_parent_source_unverified";
                        break;
                    }
                    const auto original_key = pak::key(joined(source));
                    pair.shared_sources.push_back({wide(source), original_key});
                }
            }
            if (cohort && !selective && !row.relay_cohort_members.empty() &&
                (cohort_partner_count > 1 || cohort_resident_count != 1 || cohort_selector_count != 1) && !result.reasons[i])
                result.reasons[i] = "invalid_relay_cohort_entrances";
            if (shared && !cohort && pair.parents.empty() && !result.reasons[i]) result.reasons[i] = "invalid_shared_parent_group";
            if (result.reasons[i]) continue;
            if (row.setup_only) {
                if (!row.setup_input || cohort || authored) {
                    result.reasons[i] = "invalid_private_setup_route";
                    continue;
                }
                // Keep checking overrides on every entrance even when the
                // cached stock input will be replaced at the consumer.
                if (!shared) pair.shared_sources.push_back({pair.visual.path, pair.visual_key});
                for (const auto& [target, key] : pair.parents) pair.shared_sources.push_back({target.path, key});
            }
            for (const auto& path : destinations) {
                const auto [prior, inserted] = occupied.emplace(path, i);
                if (!inserted) result.reasons[prior->second] = result.reasons[i] = "duplicate_resource_path";
                wanted.insert(pak::key(path));
            }
            for (const auto& source : pair.shared_sources) wanted.insert(source.second);
            for (const auto& source : pair.face_dependencies) wanted.insert(source.second);
            for (const auto key : pair.author_dependencies) wanted.insert(key);
        }
        std::vector<std::pair<Target, std::uint64_t>> settlement_targets(settlement.size());
        std::map<std::uint64_t, std::size_t> settlement_keys;
        for (std::size_t i = 0; i < settlement.size(); ++i) {
            const auto& [owner, prefab] = settlement[i];
            const auto path = segments(prefab.path);
            if (owner >= pairs.size() || result.reasons[owner] || !pairs[owner].shared) {
                result.settlement_reasons[i] = "settlement_owner_unpublished";
            } else if (!settlement_prefab_path(path) || !authored_type(path.back(), prefab.bytes)
                       || sha256(prefab.bytes) != prefab.digest) {
                result.settlement_reasons[i] = "settlement_prefab_invalid";
            } else {
                const auto key = pak::key(joined(path));
                auto [other, inserted] = settlement_keys.emplace(key, i);
                if (!inserted) {
                    result.settlement_reasons[other->second] = result.settlement_reasons[i] = "settlement_prefab_duplicate";
                    continue;
                }
                wanted.insert(key);
                settlement_targets[i] = {{wide(path), prefab.bytes, prefab.digest}, key};
            }
        }
        result.validate_materials_us = phase();
        if (wanted.empty()) return fail_all(result, "no_leasable_resources");
        const auto* scan_error = pak::scan(root, wanted, official, conflicts, verified);
        result.scan_conflicts_us = phase();
        if (scan_error) return fail_all(result, scan_error);
        Group public_groups, private_groups;
        std::vector<std::size_t> catalog_candidates;
        const Segments catalog_path{L"natives",L"stm",L"gamedesign",L"catalog"};
        std::optional<Walk> catalog_tree;
        constexpr std::string_view catalog_marker_bytes = "WMP Static NPC Catalog directory anchor v1\n";
        Handle catalog_marker;
        if (std::any_of(rows.begin(), rows.end(), [](const auto& row) {
                return (row.shared_catalog_batch && !row.setup_only) || !row.relay_catalog.empty();
            })) {
            catalog_tree = inspect(call, base.value, catalog_path, catalog_path.size());
            if (!catalog_tree->absent && !catalog_tree->blocked)
                catalog_marker = verified_bytes(root / suffix(catalog_path, 0) / L"WMPStaticCatalogDirectory.marker",
                    {reinterpret_cast<const std::uint8_t*>(catalog_marker_bytes.data()), catalog_marker_bytes.size()});
        }
        using BudgetContentKey = std::pair<fs::path, AuthorContentKey>;
        std::set<BudgetContentKey> admitted_content;
        constexpr std::size_t byte_limit = 64 * 1024 * 1024;
        std::array<std::size_t, 2> staged_budget{};
        const auto admit = [&](std::span<const std::size_t> members) {
            // Charge only after resource and path checks, and only if this
            // entire group fits. A refused group retains no budget entries.
            std::array<std::size_t, 2> cost{};
            std::set<BudgetContentKey> additional;
            for (const auto index : members) {
                const auto& pair = pairs[index];
                const auto private_anchor = anchor(pair.equipment);
                for (const bool equipment : {true, false}) {
                    visit_materials(pair, equipment, [&](const Target& file) {
                        if (file.share_author_bytes) {
                            BudgetContentKey key{private_anchor, author_content_key(file)};
                            if (admitted_content.contains(key) || !additional.insert(std::move(key)).second) return;
                        }
                        cost[pair.authored ? 1 : 0] += file.bytes.size();
                    });
                }
            }
            for (std::size_t i = 0; i < cost.size(); ++i)
                if (cost[i] > byte_limit - staged_budget[i]) return false;
            for (std::size_t i = 0; i < cost.size(); ++i) staged_budget[i] += cost[i];
            admitted_content.merge(additional);
            return true;
        };
        PlanningDirectories dirs(call, base.value);
        for (std::size_t i = 0; i < pairs.size(); ++i) {
            auto& reason = result.reasons[i];
            if (reason) continue;
            auto& pair = pairs[i];
            if (conflicts.custom.contains(pair.visual_key)) reason = "visual_custom_pak_conflict";
            else if (conflicts.custom.contains(pair.equipment_key)) reason = "private_custom_pak_conflict";
            else if (!pair.face.path.empty() && conflicts.custom.contains(pair.face_key)) reason = "private_face_custom_pak_conflict";
            else if (conflicts.changed.contains(pair.visual_key)) reason = "visual_changed_steam_pak_conflict";
            else if (conflicts.changed.contains(pair.equipment_key)) reason = "private_changed_steam_pak_conflict";
            else if (!pair.face.path.empty() && conflicts.changed.contains(pair.face_key)) reason = "private_face_changed_steam_pak_conflict";
            else if (pair.setup_key && (conflicts.custom.contains(pair.setup_key) || conflicts.changed.contains(pair.setup_key)))
                reason = "private_setup_pak_conflict";
            for (const auto& [_, key] : pair.auxiliary) {
                if (reason) break;
                if (conflicts.custom.contains(key) || conflicts.changed.contains(key)) reason = "private_auxiliary_pak_conflict";
            }
            for (const auto& [_, key] : pair.parents) {
                if (reason) break;
                if (conflicts.custom.contains(key) || conflicts.changed.contains(key)) reason = "shared_parent_pak_conflict";
            }
            if (!reason) reason = source_conflict(dirs, conflicts, pair.shared_sources);
            for (const auto& [path, key] : pair.face_dependencies) {
                if (reason) break;
                if (conflicts.custom.contains(key) || conflicts.changed.contains(key)) {
                    reason = "face_source_pak_conflict";
                    break;
                }
                if (dirs.check(path).conflict()) reason = "face_source_loose_conflict";
            }
            if (!reason && std::any_of(pair.author_dependencies.begin(),pair.author_dependencies.end(),[&](const auto key) {
                    return conflicts.custom.contains(key) || conflicts.changed.contains(key);
                })) reason = "author_dependency_pak_conflict";
            if (reason) continue;
            if (!pair.setup_only || pair.shared) plan_target(dirs, pair.visual, reason, pair.shared);
            if (!reason) plan_target(dirs, pair.equipment, reason, true);
            if (!reason && pair.shared && anchor(pair.visual) != anchor(pair.equipment))
                reason = "shared_private_atomic_lease_unavailable";
            if (!reason && !pair.setup_visual.path.empty()) {
                plan_target(dirs, pair.setup_visual, reason, true);
                if (!reason && anchor(pair.setup_visual) != anchor(pair.equipment))
                    reason = "private_setup_lease_unavailable";
            }
            if (!reason && !pair.face.path.empty()) {
                const char* face_failure = nullptr;
                plan_target(dirs, pair.face, face_failure, true);
                if (face_failure || pair.face.boundary != pair.equipment.boundary)
                    reason = "private_face_lease_unavailable";
            }
            for (auto& [asset, _] : pair.auxiliary) {
                if (reason) break;
                plan_target(dirs, asset, reason, true);
                if (reason || anchor(asset) != anchor(pair.equipment)) reason = "private_auxiliary_lease_unavailable";
            }
            for (auto& [asset, _] : pair.parents) {
                if (reason || pair.setup_only) break;
                const bool catalog_relay = !rows[i].relay_sources.empty() && asset.path[3] == L"catalog";
                const auto catalog_batch = rows[i].shared_catalog_batch;
                if (catalog_batch && !catalog_marker) {
                    reason = "shared_catalog_marker_unavailable";
                    break;
                }
                const auto minimum = (pair.cohort || (catalog_batch && !catalog_relay)) ? asset.path.size() - 2 :
                    catalog_relay ? (catalog_batch ? 4u : 3u) : 5u;
                plan_target(dirs, asset, reason, false, minimum);
                if (!reason && !pair.cohort && !catalog_batch && anchor(asset) != anchor(pair.parents.front().first))
                    reason = "shared_parent_atomic_lease_unavailable";
            }
            if (reason || pair.cohort) continue;
            if (rows[i].shared_catalog_batch && !pair.setup_only) {
                catalog_candidates.push_back(i);
                continue;
            }
            if (!admit(std::span{&i, 1})) {
                reason = "publisher_budget_exceeded";
                continue;
            }
            if (!pair.setup_only)
                public_groups[anchor(pair.shared ? pair.parents.front().first : pair.visual)].push_back(i);
            private_groups[anchor(pair.equipment)].push_back(i);
        }
        std::vector<fs::path> cohort_mounts;
        for (auto& [_, cohort] : cohorts) {
            if (!cohort.catalog.empty() && !catalog_marker) {
                refuse_cohort(cohort, result, "shared_catalog_marker_unavailable");
                continue;
            }
            if (cohort.leader == std::string_view::npos || cohort.members.size() > 8) {
                refuse_cohort(cohort, result, "author_relay_cohort_incomplete_or_blocked");
                continue;
            }
            const bool selective = !rows[cohort.leader].relay_cohort_variants.empty();
            const auto& claims = rows[cohort.leader].relay_cohort_members;
            std::map<std::string, std::uint8_t> basis;
            for (std::size_t i = 0; i < claims.size(); ++i) {
                auto key = joined(segments(claims[i]));
                if (!key.empty()) basis.emplace(std::move(key), static_cast<std::uint8_t>(1u << i));
            }
            std::uint8_t seen = 0;
            for (const auto row : cohort.members) {
                const auto matched = basis.find(joined(segments(rows[row].shared_original)));
                if (matched == basis.end() || (seen & matched->second)) break;
                seen |= matched->second;
            }
            const auto unique = [](std::uint8_t mask) { return static_cast<std::size_t>(std::popcount(mask)); };
            if (basis.size() != claims.size() || unique(seen) != cohort.members.size() ||
                (!selective && claims.size() != cohort.members.size())) {
                refuse_cohort(cohort, result, "author_relay_cohort_membership_changed");
                continue;
            }
            if (selective) {
                // Conflicts on one state do not authorize a different graph:
                // the exact surviving mask must have its own stock proof.
                std::erase_if(cohort.members, [&](const auto index) { return result.reasons[index] != nullptr; });
                if (cohort.members.empty()) continue;
                for (const auto row : cohort.members)
                    cohort.mask |= basis.at(joined(segments(rows[row].shared_original)));
                const auto selected = cohort.variants.find(cohort.mask);
                if (selected == cohort.variants.end()) {
                    refuse_cohort(cohort, result, "author_relay_cohort_survivor_variant_unavailable");
                    continue;
                }
                auto& variant = selected->second;
                auto& elected = pairs[cohort.members.front()];
                const char* reason = source_conflict(dirs, conflicts, variant.shared_sources);
                const auto inspect_planned = [&](auto& group, bool equipment) {
                    for (auto& [target, key] : group) {
                        if (reason) break;
                        if (conflicts.custom.contains(key) || conflicts.changed.contains(key))
                            reason = equipment ? "private_auxiliary_pak_conflict" : "shared_parent_pak_conflict";
                        else if (occupied.contains(suffix(target.path, 0).generic_string()))
                            reason = "duplicate_relay_cohort_resource_path";
                        else {
                            const auto minimum = equipment ? 5 : !cohort.catalog.empty() ? 4 : target.path.size() - 2;
                            plan_target(dirs, target, reason, equipment, minimum);
                            if (!reason && equipment && anchor(target) != anchor(elected.equipment))
                                reason = "private_auxiliary_lease_unavailable";
                        }
                    }
                };
                inspect_planned(variant.auxiliary, true);
                inspect_planned(variant.parents, false);
                if (reason) {
                    refuse_cohort(cohort, result, reason);
                    continue;
                }
                cohort.leader = cohort.members.front();
                elected.parents = std::move(variant.parents);
                for (auto& member : variant.auxiliary) elected.auxiliary.push_back(std::move(member));
            } else {
                if (has_blocked_member(cohort, result)) {
                    refuse_cohort(cohort, result, "author_relay_cohort_incomplete_or_blocked");
                    continue;
                }
                cohort.mask = seen;
            }
            const auto& leader = pairs[cohort.leader];
            std::vector<fs::path> entrances;
            const auto occupied_mount = [&](const auto& target) {
                return std::any_of(public_groups.begin(), public_groups.end(),
                           [&](const auto& group) { return overlaps(target, group.first); })
                    || std::any_of(cohort_mounts.begin(), cohort_mounts.end(),
                           [&](const auto& other) { return overlaps(target, other); })
                    || std::any_of(entrances.begin(), entrances.end(),
                           [&](const auto& other) { return overlaps(target, other); });
            };
            for (const auto& [target, key] : leader.parents) {
                const auto mount_path = anchor(target);
                if (occupied_mount(mount_path)) break;
                entrances.push_back(mount_path);
            }
            if (entrances.empty() || entrances.size() != leader.parents.size()) {
                refuse_cohort(cohort, result, "author_relay_cohort_entrance_overlaps");
                continue;
            }
            if (!admit(cohort.members)) {
                refuse_cohort(cohort, result, "publisher_budget_exceeded");
                continue;
            }
            cohort.admitted = true;
            cohort_mounts.insert(cohort_mounts.end(), entrances.begin(), entrances.end());
            result.relay_cohort_leaders[cohort.leader] = true;
            for (const auto row : cohort.members) {
                result.relay_cohort_masks[row] = cohort.mask;
                private_groups[anchor(pairs[row].equipment)].push_back(row);
            }
        }
        // A Catalog mount may contain multiple distinct actor-owned USER leaves.
        // Admit only exact leaf sets with all three entrances free. Refuse overlaps
        // with any existing publisher group before any bytes are staged.
        std::vector<std::size_t> catalog_members;
        std::map<fs::path, std::vector<const Target*>> catalog_groups;
        for (const auto i : catalog_candidates) {
            auto& reason = result.reasons[i];
            for (const auto& [target, key] : pairs[i].parents) {
                (void)key;
                const auto entrance = anchor(target);
                if (std::any_of(public_groups.begin(), public_groups.end(), [&](const auto& group) {
                        return overlaps(entrance, group.first);
                    }) || std::any_of(cohort_mounts.begin(), cohort_mounts.end(), [&](const auto& other) {
                        return overlaps(entrance, other);
                    }) || std::any_of(catalog_groups.begin(), catalog_groups.end(), [&](const auto& group) {
                        return entrance != group.first && overlaps(entrance, group.first);
                    })) {
                    reason = "shared_catalog_entrance_overlaps";
                    break;
                }
            }
            if (reason) continue;
            if (!admit(std::span{&i, 1})) {
                reason = "publisher_budget_exceeded";
                continue;
            }
            catalog_members.push_back(i);
            for (const auto& [target, key] : pairs[i].parents) {
                (void)key;
                catalog_groups[anchor(target)].push_back(&target);
            }
            private_groups[anchor(pairs[i].equipment)].push_back(i);
        }
        Group settlement_groups;
        for (std::size_t i = 0; i < settlement.size(); ++i) {
            auto& reason = result.settlement_reasons[i];
            if (reason) continue;
            auto& [target, key] = settlement_targets[i];
            if (result.reasons[settlement[i].owner]) reason = "settlement_owner_unpublished";
            else if (conflicts.custom.contains(key) || conflicts.changed.contains(key))
                reason = "settlement_prefab_pak_conflict";
            else {
                // The typed player-accessory branch is separate from NPC and
                // Catalog leases. A vacant ancestor can hold several prefabs.
                plan_target(dirs, target, reason, false, 3u);
                if (!reason) settlement_groups[anchor(target)].push_back(i);
            }
        }
        dirs.release();
        result.verify_destinations_us = phase();
        if (private_groups.empty())
            return fail_all(result, "no_leasable_resources");
        const auto name = generation_name();
        if (name.empty()) return fail_all(result, "wmp_payload_parent_unavailable");
        const auto framework = inspect(call, base.value, legacy_staging, 1);
        if (framework.depth != 1) return fail_all(result, "wmp_payload_parent_unavailable");
        const auto staging = open_staging_directory(call, framework.parent(base.value));
        auto payload = root / legacy_staging.front() / payload_store_name / name;
        NTSTATUS status{};
        auto generation = staging ? open(call, staging.value, name, read_directory, FILE_SHARE_READ,
                                         create, directory, status) : Handle{};
        Walk legacy;
        if (!staging) {
            // A parent with restricted permissions can still use the old layout.
            legacy = inspect(call, base.value, legacy_staging, legacy_staging.size());
            if (legacy.depth != legacy_staging.size()) return fail_all(result, "wmp_payload_parent_unavailable");
            payload = root / suffix(legacy_staging, 0) / name;
            generation = open(call, legacy.parent(base.value), name, read_directory, FILE_SHARE_READ,
                              create, directory, status);
        }
        payload.make_preferred();
        if (!generation || !ordinary(generation.value)) return fail_all(result, "wmp_payload_create_failed");
        result.payload = payload;

        std::vector<Handle> targets, held;
        held.reserve(private_groups.size() + public_groups.size() + cohort_mounts.size());
        targets.reserve(private_groups.size() + public_groups.size() + rows.size() * 3 + 1);
        result.written.reserve(rows.size() * 3);
        result.lease_paths.reserve(private_groups.size() + public_groups.size() + cohort_mounts.size());
        std::size_t sequence = 0;
        // Keep the journal's group order aligned with mount order. Composite
        // entrance files are prepared first, but the private group mounts first.
        auto cohort_sequence = private_groups.size() + public_groups.size();
        std::vector<PendingCohort> pending;
        pending.reserve(cohorts.size());
        for (const auto& [_, cohort] : cohorts) {
            if (!cohort.admitted) continue;
            PendingCohort group;
            group.owner = &cohort;
            group.evidence = result.cohort_entrances.size();
            const auto& parents = pairs[cohort.leader].parents;
            group.entrances = parents.size();
            for (const auto& parent : parents)
                result.cohort_entrances.push_back({cohort.actor, suffix(parent.first.path, 0), 0, 0, 0, false, cohort.mask, cohort.catalog});
            const char* failure = nullptr;
            for (std::size_t i = 0; i < parents.size() && !failure; ++i) {
                const auto& target = parents[i].first;
                failure = prepare_group(call, payload, generation.value, target, {&target}, result, cohort_sequence++, group.prepared[i]);
            }
            for (std::size_t i = 0; i < parents.size() && !failure; ++i)
                failure = reserve_group(call, base.value, parents[i].first, group.reservations[i]);
            if (failure) {
                refuse_cohort(cohort, result, failure);
                continue;
            }
            pending.push_back(std::move(group));
        }
        struct CatalogMount {
            PreparedGroup prepared;
            Handle reservation;
            std::size_t evidence = 0;
        };
        std::vector<CatalogMount> catalog_pending;
        const char* catalog_failure = nullptr;
        for (const bool lane : {false, true}) {
            // Actor-owned entrances are attached before the two common lanes.
            for (auto& [entrance, files] : catalog_groups) {
                if (catalog_failure) break;
                if (files.empty()) continue;
                const auto* target = files.front();
                if ((target->path[3] == L"catalog") != lane) continue;
                auto& next = catalog_pending.emplace_back();
                next.evidence = result.catalog_entrances.size();
                result.catalog_entrances.push_back({"shared_catalog_batch", entrance});
                catalog_failure = prepare_group(call, payload, generation.value, *target, std::move(files),
                    result, cohort_sequence++, next.prepared);
            }
        }
        for (auto& mount : catalog_pending) {
            if (catalog_failure) break;
            catalog_failure = reserve_group(call, base.value, *mount.prepared.target, mount.reservation);
        }
        if (catalog_failure) {
            for (const auto i : catalog_members) result.reasons[i] = catalog_failure;
            catalog_pending.clear();
        }
        for (const bool equipment : {true, false}) {
            const auto& groups = equipment ? private_groups : public_groups;
            for (const auto& [mount_path, group] : groups) {
                if (std::none_of(group.begin(), group.end(), [&](std::size_t row) { return !result.reasons[row]; }))
                    continue;
                if (const auto* failure = publish_group(call, base.value, root, payload, generation.value,
                        group, pairs, result, equipment, sequence++, held, targets)) {
                    for (const auto row : group) if (!result.reasons[row]) result.reasons[row] = failure;
                } else {
                    result.lease_paths.push_back(mount_path);
                }
            }
        }
        for (auto& group : pending) {
            const auto& cohort = *group.owner;
            const char* failure = has_blocked_member(cohort, result) ? "author_relay_private_not_ready" : nullptr;
            for (std::size_t i = 0; i < group.entrances && !failure; ++i)
                failure = expose_group(root, group.prepared[i], group.reservations[i], &result.cohort_entrances[group.evidence+i]);
            if (failure) {
                // The public entries belong only to this cohort. Do not
                // unmount other actors' verified or already consumed data.
                for (auto& reservation : group.reservations) reservation = Handle{};
                refuse_cohort(cohort, result, failure);
                continue;
            }
            for (std::size_t i = 0; i < group.entrances; ++i) {
                auto& prepared = group.prepared[i];
                result.lease_paths.push_back(anchor(*prepared.target));
                result.cohort_entrances[group.evidence+i].committed = true;
                remember_group(prepared, group.reservations[i], held, targets);
            }
        }
        if (!catalog_pending.empty()) {
            if (std::any_of(catalog_members.begin(), catalog_members.end(), [&](const auto i) { return result.reasons[i]; }))
                catalog_failure = "shared_catalog_private_not_ready";
            // Result rows commit only after the whole public batch reads back.
            for (auto& mount : catalog_pending) {
                if (catalog_failure) break;
                catalog_failure = expose_group(root, mount.prepared, mount.reservation,
                    &result.catalog_entrances[mount.evidence]);
            }
            if (catalog_failure) {
                for (const auto i : catalog_members) if (!result.reasons[i]) result.reasons[i] = catalog_failure;
                for (auto it = catalog_pending.rbegin(); it != catalog_pending.rend(); ++it)
                    it->reservation = Handle{};
            } else {
                for (auto& mount : catalog_pending) {
                    result.lease_paths.push_back(anchor(*mount.prepared.target));
                    result.catalog_entrances[mount.evidence].committed = true;
                    remember_group(mount.prepared, mount.reservation, held, targets);
                }
            }
        }
        for (const auto& [mount_path, group] : settlement_groups) {
            std::vector<const Target*> materials;
            for (const auto i : group) {
                if (result.reasons[settlement[i].owner]) result.settlement_reasons[i] = "settlement_owner_unpublished";
                else materials.push_back(&settlement_targets[i].first);
            }
            if (materials.empty()) continue;
            PreparedGroup prepared;
            auto failure = prepare_group(call, payload, generation.value, *materials.front(),
                                         materials, result, cohort_sequence++, prepared);
            Handle lease;
            if (!failure) failure = reserve_group(call, base.value, *materials.front(), lease);
            if (!failure) failure = expose_group(root, prepared, lease);
            if (failure) {
                for (const auto i : group) if (!result.settlement_reasons[i]) result.settlement_reasons[i] = failure;
            } else {
                result.lease_paths.push_back(mount_path);
                remember_group(prepared, lease, held, targets);
            }
        }
        result.write_and_lease_us = phase();
        result.published = static_cast<std::size_t>(std::count(result.reasons.begin(), result.reasons.end(), nullptr));
        if (!result.published) return fail_all(result, "no_leasable_resources");
        targets.push_back(std::move(generation));
        payload_pins_ = std::move(targets);
        leases_ = std::move(held);
    }

public:
    Result publish(const fs::path& root, std::span<const Resource> rows, std::span<const OfficialPak> official = {},
                   std::span<const SettlementResource> settlement = {}, const pak::VerifiedStock& verified = {}) {
        const auto start = std::chrono::steady_clock::now();
        Result result;
        result.settlement_reasons.resize(settlement.size());
        if (rows.size() <= 1024) {
            result.reasons.resize(rows.size());
            result.relay_cohort_masks.resize(rows.size());
            result.relay_cohort_leaders.resize(rows.size());
        }
        if (std::exchange(attempted_, true)) fail_all(result, "publisher_already_attempted");
        else if (rows.empty() || rows.size() > 1024) fail_all(result, "invalid_publisher_count");
        else {
            try { run(root, rows, official, settlement, verified, result); }
            catch (const std::exception&) { fail_all(result, "publisher_io_exception"); }
        }
        result.elapsed_us = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - start).count();
        return result;
    }
};
}
#include "RetiredResourceRecovery.hpp"
