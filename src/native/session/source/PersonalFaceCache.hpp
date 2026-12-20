#pragma once

#include "FaceStore.hpp"
#include "ProcessResourcePublisher.hpp"
#include "FileIdentity.hpp"

namespace wmp::static_npc::personal_face {
namespace fs = std::filesystem;
using namespace publication::detail;
using face_origin::Json;

inline constexpr wchar_t name[] = L"PersonalFaceCache.json", pending[] = L"PersonalFaceCache.json.tmp";
// The Lua cache wire format has the same byte budget. This is independent of
// the per-actor store and does not restrict how long a known capture remains usable.
inline constexpr std::size_t max_bytes = 2 * 1024 * 1024;
inline constexpr DWORD all_share = FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE;
inline constexpr DWORD directory_share = FILE_SHARE_READ | FILE_SHARE_WRITE;

inline std::optional<fs::path> current_game_root() {
    wchar_t image[MAX_PATH];
    const DWORD count = GetModuleFileNameW(nullptr, image, MAX_PATH);
    if (!count || count >= MAX_PATH) return {};
    const fs::path path(std::wstring_view(image, count));
    if (_wcsicmp(path.filename().c_str(), L"MonsterHunterWilds.exe") != 0 || !path.is_absolute()) return {};
    return path.parent_path();
}

inline bool valid_packet(std::string_view raw) {
    if (raw.empty() || raw.size() > max_bytes || raw.find('\0') != raw.npos) return false;
    try {
        std::vector<std::unordered_set<std::string>> object_keys;
        const auto valid_structure = [&](int depth, Json::parse_event_t event, Json& token) {
            if (depth > 12) throw std::length_error("personal cache nesting");
            if (event == Json::parse_event_t::object_start) object_keys.emplace_back();
            if (event == Json::parse_event_t::key && !object_keys.back().insert(token.get<std::string>()).second)
                throw std::invalid_argument("duplicate personal cache key");
            if (event == Json::parse_event_t::object_end) object_keys.pop_back();
            return true;
        };
        const auto packet = Json::parse(raw, valid_structure);
        if (!packet.is_object() || packet.size() != 2 || !packet.contains("schema") || packet["schema"] != "wmp.personal-face-cache.v1") return false;
        const auto saved = packet.find("sources");
        if (saved == packet.end() || !saved->is_object() || saved->empty()) return false;
        for (const auto& [source, record] : saved->items()) {
            if (!face_origin::personal_source(source) || !record.is_object() || !record.contains("state") ||
                !record.contains("observed_at") || !face_origin::timestamp(record["observed_at"])) return false;
            const auto role = record.find("role_slot"), graph = record.find("graph");
            const auto identity = record.find("gender_identity");
            const auto whole = record.find("full_appearance");
            if (role != record.end() && !face_origin::role_slot(*role)) return false;
            const auto& state = record["state"];
            if (record.size() != 2u + (role != record.end()) + (graph != record.end()) +
                (identity != record.end()) + (whole != record.end())) return false;
            // A malformed optional graph does not invalidate the legacy face. Its
            // strict typed validation, projection binding and byte SHA occur in Lua.
            if (state == "female") {
                if (graph == record.end() || !face_origin::female_graph(*graph) ||
                    (identity != record.end() && !face_origin::gender_identity(*identity))) return false;
            } else if ((state != "male" && (state != "empty" || source == "local")) ||
                       graph != record.end() || identity != record.end() || whole != record.end()) return false;
        }
        return true;
    } catch (const std::exception&) {
        return false;
    }
}

struct Directory {
    Open call = nullptr;
    Handle root;
    Walk path;
    HANDLE owner() const { return path.parent(root.value); }
};

inline const char* directory_for(const fs::path& root, Directory& result, bool create_owner = false) {
    if (!root.is_absolute() || root.root_name().native().size() != 2) return "personal_cache_directory_unverified";
    result.call = opener();
    result.root = Handle(CreateFileW(root.root_path().c_str(), read_directory, directory_share, nullptr, OPEN_EXISTING,
                                     FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    if (!result.call || !result.root || !ordinary(result.root.value)) return "personal_cache_directory_unverified";
    Segments parts;
    for (const auto& part : root.relative_path()) {
        if (part == L"." || part == L".." || part.empty()) return "personal_cache_directory_unverified";
        parts.push_back(part.native());
    }
    parts.insert(parts.end(), {L"reframework", L"data", L"WildsMakeoverProject"});
    result.path = inspect(result.call, result.root.value, parts, parts.size(), directory_share);
    if (result.path.absent && create_owner && result.path.depth + 1 == parts.size()) {
        NTSTATUS status{};
        auto owner = open(result.call, result.owner(), parts.back(), read_directory, directory_share, create, directory, status);
        if (owner) {
            if (!ordinary(owner.value)) return "personal_cache_directory_unverified";
            result.path.handles.push_back(std::move(owner));
            result.path.absent = false;
        } else if (static_cast<ULONG>(status) == 0xc0000035u) {
            result.path = inspect(result.call, result.root.value, parts, parts.size(), directory_share);
        } else return "personal_cache_directory_unavailable";
    }
    if (result.path.absent) return "personal_cache_absent";
    return result.path.blocked ? "personal_cache_directory_unverified" : nullptr;
}

inline bool private_file(HANDLE file) {
    FILE_STANDARD_INFO size{};
    FILE_ATTRIBUTE_TAG_INFO kind{};
    if (GetFileInformationByHandleEx(file, FileStandardInfo, &size, sizeof(size))) {
        if (size.NumberOfLinks != 1) return false;
        if (GetFileInformationByHandleEx(file, FileAttributeTagInfo, &kind, sizeof(kind)))
            return !(kind.FileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT));
    }
    if (!file_identity::unsupported(GetLastError())) return false;
    BY_HANDLE_FILE_INFORMATION info{};
    return GetFileInformationByHandle(file, &info) && info.nNumberOfLinks == 1 &&
        !(info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT));
}

inline const char* known_bytes(HANDLE file, std::string& result) {
    LARGE_INTEGER bytes{};
    if (!private_file(file) || !GetFileSizeEx(file, &bytes) || bytes.QuadPart <= 0 ||
        static_cast<std::uint64_t>(bytes.QuadPart) > max_bytes) return "personal_cache_file_unverified";
    std::string raw(static_cast<std::size_t>(bytes.QuadPart), '\0');
    DWORD read{};
    LARGE_INTEGER final_size{};
    if (!ReadFile(file, raw.data(), static_cast<DWORD>(raw.size()), &read, nullptr) || read != raw.size() ||
        !GetFileSizeEx(file, &final_size) || final_size.QuadPart != bytes.QuadPart) return "personal_cache_read_failed";
    if (!valid_packet(raw)) return "personal_cache_schema_unverified";
    result = std::move(raw);
    return nullptr;
}

inline std::optional<Digest> digest(std::string_view bytes) {
    return sha256({reinterpret_cast<const uint8_t*>(bytes.data()), bytes.size()});
}

inline const char* read_canonical(const Directory& folder, std::string& result, Digest& hash) {
    NTSTATUS status{};
    const auto file = open(folder.call, folder.owner(), name, GENERIC_READ, all_share, open_existing, 0, status);
    if (!file) return missing(status) ? "personal_cache_absent" : "personal_cache_unavailable";
    if (const auto* error = known_bytes(file.value, result)) return error;
    const auto value = digest(result);
    if (!value) return "personal_cache_hash_failed";
    hash = *value;
    return nullptr;
}

inline const char* read(const fs::path& root, std::string& result, Digest& hash) {
    Directory folder;
    if (const auto* error = directory_for(root, folder)) return error;
    return read_canonical(folder, result, hash);
}

inline Json frozen_full_sources(std::string_view inputs, std::string_view private_bytes, std::string_view digest_hex) {
    auto kept = Json::object();
    try {
        const auto startup = Json::parse(inputs);
        const auto trusted = Json::parse(private_bytes);
        const auto* matches = "previous_personal_faces";
        if (startup.at("personal_face_initial").at("initial_sha256").get_ref<const std::string&>() != digest_hex) return kept;
        const auto& sources = trusted.at("sources");
        for (const auto& selected : startup.at(matches).items()) {
            const auto& source = selected.key();
            const auto saved = sources.find(source);
            // The initial cache digest binds these exact bytes. The Lua
            // snapshot selects source IDs, and can omit JSON null fields.
            if (saved != sources.end() && face_origin::personal_source(source) &&
                saved->value("state", "") == "female" && saved->contains("full_appearance"))
                kept[source] = *saved;
        }
    } catch (const std::exception&) { return Json::object(); }
    return kept;
}

inline const char* full_source_receipt(const Json& saved, const Json& accepted, std::string_view actor,
        std::string_view source, std::uint32_t seed, std::string_view& subtype, std::string_view& hash) {
    try {
        if (!face_origin::personal_source(source) || !face_origin::valid_resolution(accepted, source) ||
            accepted.at("schema") != "wmp.static-face.v1" || accepted.at("actor").get_ref<const std::string&>() != actor ||
            accepted.at("seed") != seed || accepted.at("source").get_ref<const std::string&>() != source ||
            accepted.at("resolution") != "previous_session_cache")
            return "face_donor_receipt_changed";
        if (!saved.is_object() || saved.value("state", "") != "female" ||
            saved.at("graph") != accepted.at("graph") ||
            saved.at("observed_at") != accepted.at("source_observed_at") ||
            saved.value("role_slot", Json{}) != accepted.value("source_role_slot", Json{}) ||
            !face_origin::gender_identity(saved.at("gender_identity")) ||
            saved.at("gender_identity") != accepted.at("gender_identity"))
            return "native_whole_personal_source_changed";
        const auto& full = saved.at("full_appearance");
        if (!full.is_object() || full.size() != 4 || full.at("schema") != "wmp.full-personal-appearance.v1")
            return "native_whole_personal_complete_source_unavailable";
        const auto& kind = full.at("subtype");
        if (kind == "app.characteredit.protagonist.cXXAppearance") subtype = "app.characteredit.protagonist.cXXAppearance";
        else if (kind == "app.characteredit.tribes.cXXAppearance") subtype = "app.characteredit.tribes.cXXAppearance";
        else return "native_whole_personal_subtype_unverified";
        const auto& graph = full.at("graph");
        if (!graph.is_array() || graph.size() < 3 || graph.size() > 512 ||
            graph[graph.size()-2].at("type") != kind ||
            graph.back().at("type") != "app.user_data.CharacterEditAppearance" ||
            graph.back().at("fields").at("_Appearance") != graph.size()-1)
            return "native_whole_personal_subtype_unverified";
        const auto& body_index = graph[graph.size()-2].at("fields").at("_BodyDetails");
        if (!body_index.is_number_unsigned() || body_index.get<std::uint64_t>() == 0 ||
            body_index.get<std::uint64_t>() >= graph.size()-1)
            return "native_whole_personal_body_unavailable";
        const auto& body = graph[body_index.get<std::size_t>()-1];
        if (body.at("type") != "app.characteredit.cEditValues") return "native_whole_personal_body_unavailable";
        const auto& values = body.at("fields").at("_Values");
        if (!values.is_array() || values.empty() || values.size() > 128 ||
            std::any_of(values.begin(), values.end(), [&](const auto& ref) {
                return !ref.is_number_unsigned() || ref.template get<std::uint64_t>() == 0 ||
                    ref.template get<std::uint64_t>() >= body_index.template get<std::uint64_t>();
            })) return "native_whole_personal_body_unavailable";
        hash = full.at("user_sha256").get_ref<const std::string&>();
        if (hash.size() != 64 || hash.find_first_not_of("0123456789abcdef") != hash.npos)
            return "native_whole_personal_hash_unverified";
        return nullptr;
    } catch (const std::exception&) { return "native_whole_personal_complete_source_unavailable"; }
}

inline const char* check_expected(const Directory& folder, const std::optional<Digest>& expected) {
    std::string raw;
    Digest digest{};
    if (const auto* error = read_canonical(folder, raw, digest)) {
        if (std::string_view(error) != "personal_cache_absent") return error;
        return expected ? "personal_cache_changed" : nullptr;
    }
    return expected == digest ? nullptr : "personal_cache_changed";
}

inline bool discard(HANDLE file) {
    FILE_DISPOSITION_INFO remove{TRUE};
    return SetFileInformationByHandle(file, FileDispositionInfo, &remove, sizeof(remove)) != FALSE;
}

inline bool promote(const fs::path& root, HANDLE source, bool replace) {
    return rename_handle(source, root / L"reframework/data/WildsMakeoverProject" / name, replace);
}

inline const char* write(const fs::path& root, std::string_view bytes, const std::optional<Digest>& expected) {
    if (!valid_packet(bytes)) return "personal_cache_invalid_packet";
    Directory folder;
    if (const auto* error = directory_for(root, folder, !expected)) return error;
    if (const auto* error = check_expected(folder, expected)) return error;
    NTSTATUS status{};
    auto stage = open(folder.call, folder.owner(), pending, GENERIC_WRITE | DELETE, all_share, create, non_directory, status);
    if (!stage && static_cast<ULONG>(status) == 0xc0000035u) { // Existing temp, possibly an interrupted WMP write.
        {
            auto stale = open(folder.call, folder.owner(), pending, GENERIC_READ | DELETE, 0, open_existing, 0, status);
            std::string raw;
            if (!stale) return "personal_cache_pending_unavailable";
            if (known_bytes(stale.value, raw)) return "personal_cache_pending_unverified";
            if (const auto* error = check_expected(folder, expected)) return error;
            if (!discard(stale.value)) return "personal_cache_pending_cleanup_failed";
        }
        stage = open(folder.call, folder.owner(), pending, GENERIC_WRITE | DELETE, all_share, create, non_directory, status);
    }
    if (!stage) return "personal_cache_pending_unavailable";
    const auto abort = [&](const char* reason) {
        return discard(stage.value) ? reason : "personal_cache_pending_cleanup_failed";
    };
    DWORD written{};
    if (!WriteFile(stage.value, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr) || written != bytes.size() ||
        !FlushFileBuffers(stage.value)) return abort("personal_cache_write_failed");
    if (const auto* error = check_expected(folder, expected)) return abort(error);
    if (!promote(root, stage.value, expected.has_value())) {
        const auto error = GetLastError();
        const auto* failure = abort("personal_cache_replace_failed");
        SetLastError(error);
        return failure;
    }
    return nullptr;
}
}
