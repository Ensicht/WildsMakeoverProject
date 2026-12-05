#pragma once
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <optional>
#include <unordered_set>
#include "Equipment.hpp"

namespace wmp::static_npc::publication {
struct StartupAccess {
    std::filesystem::path root;
    DWORD pid = 0;
    std::uint64_t birth = 0;
    std::string_view observation = "disabled";
    std::unordered_set<std::string> observed;
};

inline std::uint64_t stamp(const FILETIME& value) {
    return (static_cast<std::uint64_t>(value.dwHighDateTime) << 32) | value.dwLowDateTime;
}

inline std::string normalized_path(std::string_view input) {
    if (input.starts_with("./") || input.starts_with(".\\")) input.remove_prefix(2);
    std::string result(input);
    for (auto& ch : result) {
        if (ch == '\\') ch = '/';
        else if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch + ('a' - 'A'));
    }
    return result;
}

inline std::string access_asset(std::string_view root, std::string_view line) {
    auto input = normalized_path(line);
    if (!input.starts_with("natives/stm/")) {
        auto base = normalized_path(root);
        if (base.empty()) return {};
        if (base.back() != '/') base += '/';
        if (!input.starts_with(base)) return {};
        input.erase(0, base.size());
    }
    if (!input.starts_with("natives/stm/") || input.find("/../") != input.npos || input.find("/./") != input.npos ||
        input.find("//") != input.npos) return {};
    return input;
}

inline std::optional<std::string> read_log_prefix(const std::filesystem::path& path, std::size_t max_bytes) {
    const auto attributes = GetFileAttributesW(path.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)))
        return {};
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    const auto size = file.tellg();
    if (size <= 0 || size > static_cast<std::streamoff>(max_bytes)) return {};
    std::string bytes(static_cast<size_t>(size), '\0');
    file.seekg(0);
    if (!file.read(bytes.data(), static_cast<std::streamsize>(bytes.size()))) return {};
    return bytes;
}

inline bool enabled(const std::string& config, std::string_view name) {
    std::string_view lines(config);
    bool found = false;
    while (!lines.empty()) {
        const auto end = lines.find('\n');
        auto line = lines.substr(0, end);
        lines = end == lines.npos ? std::string_view{} : lines.substr(end + 1);
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        if (!line.starts_with(name) || !line.substr(name.size()).starts_with('=')) continue;
        if (found || line.substr(name.size() + 1) != "true") return false;
        found = true;
    }
    return found;
}

inline bool current_log(const std::string& bytes, const FILETIME& created) {
    constexpr std::string_view header = "] [LooseFileLoader] [info] LooseFileLoader constructed";
    const auto line = std::string_view(bytes).substr(0, bytes.find('\n'));
    if (line.size() < 24 || !line.substr(24).starts_with(header)) return false;
    SYSTEMTIME local{}, utc{}, born{};
    if (sscanf_s(bytes.c_str(), "[%hu-%hu-%hu %hu:%hu:%hu.%hu]", &local.wYear, &local.wMonth, &local.wDay,
                 &local.wHour, &local.wMinute, &local.wSecond, &local.wMilliseconds) != 7 ||
        !FileTimeToSystemTime(&created, &utc) || !SystemTimeToTzSpecificLocalTime(nullptr, &utc, &born)) return false;
    SYSTEMTIME now{};
    GetLocalTime(&now);
    FILETIME log_time{}, birth_time{}, now_time{};
    return SystemTimeToFileTime(&local, &log_time) && SystemTimeToFileTime(&born, &birth_time) &&
           SystemTimeToFileTime(&now, &now_time) && stamp(log_time) >= stamp(birth_time) &&
           stamp(log_time) <= stamp(now_time);
}

// An observed query vetoes publication. These stock REF logs may miss earlier
// queries, so the absence of a path never constitutes first-lookup proof.
inline const char* inspect_startup_files(StartupAccess& startup, const FILETIME& created,
                                         const std::unordered_set<std::string>& wanted) {
    const auto config = read_log_prefix(startup.root / L"re2_fw_config.txt", 4 * 1024 * 1024);
    if (!config || !enabled(*config, "LooseFileLoader_Enabled")) return "loose_file_loader_unverified";
    if (wanted.empty() || !enabled(*config, "LooseFileLoader_LogAccessedFiles")) return nullptr;
    startup.observation = "log_unverified";
    const auto access = read_log_prefix(startup.root / L"reframework_accessed_files.txt", 64 * 1024 * 1024);
    if (!access || !current_log(*access, created)) return nullptr;
    startup.observation = "current_ref_access_log";
    const auto root_bytes = startup.root.generic_u8string();
    const std::string_view library_root(reinterpret_cast<const char*>(root_bytes.data()), root_bytes.size());
    std::string_view lines(*access);
    constexpr std::string_view marker = " [LooseFileLoader] [info] ";
    while (!lines.empty()) {
        const auto end = lines.find('\n');
        if (end == lines.npos) break;
        auto line = lines.substr(0, end);
        lines.remove_prefix(end + 1);
        const auto found = line.find(marker);
        if (found == line.npos) continue;
        line.remove_prefix(found + marker.size());
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        auto path = access_asset(library_root, line);
        if (!path.empty() && wanted.contains(path)) startup.observed.insert(std::move(path));
    }
    return nullptr;
}

inline const char* inspect_startup(StartupAccess& startup, const std::unordered_set<std::string>& wanted) {
    wchar_t image[MAX_PATH];
    const DWORD length = GetModuleFileNameW(nullptr, image, MAX_PATH);
    if (!length || length >= MAX_PATH) return "publisher_unavailable";
    const std::filesystem::path executable{std::wstring_view(image, length)};
    if (_wcsicmp(executable.filename().c_str(), L"MonsterHunterWilds.exe") != 0)
        return "publisher_unavailable";
    startup.root = executable.parent_path();
    FILETIME created{}, exited{}, kernel{}, user{};
    if (!GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user)) return "process_identity_unavailable";
    startup.pid = GetCurrentProcessId();
    startup.birth = stamp(created);
    return inspect_startup_files(startup, created, wanted);
}
} // namespace wmp::static_npc::publication
