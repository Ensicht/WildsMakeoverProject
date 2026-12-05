#pragma once

#include "Equipment.hpp"
#include <filesystem>
#include <string>

namespace wmp::static_npc {
struct PrivateNativeResource { std::string path; Bytes bytes; Digest digest; };

inline std::optional<Digest> parse_digest(std::string_view value) {
    if (value.size() != 64) return {};
    const auto nibble = [](char ch) {
        if (ch >= '0' && ch <= '9') return ch - '0';
        if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
        return -1;
    };
    Digest output;
    for (size_t i = 0; i < output.size(); ++i) {
        const auto high = nibble(value[i * 2]), low = nibble(value[i * 2 + 1]);
        if (high < 0 || low < 0) return {};
        output[i] = static_cast<uint8_t>((high << 4) | low);
    }
    return output;
}

inline std::optional<std::filesystem::path> extended_resource_path(std::filesystem::path path) {
    path.make_preferred();
    const std::wstring_view name(path.native());
    constexpr std::wstring_view extended = LR"(\\?\)";
    const auto fold = [](wchar_t value) {
        return value >= L'A' && value <= L'Z' ? static_cast<wchar_t>(value - L'A' + L'a') : value;
    };
    const auto drive = [&](std::wstring_view value) {
        if (value.size() < 3) return false;
        return fold(value[0]) >= L'a' && fold(value[0]) <= L'z' && value[1] == L':' && value[2] == L'\\';
    };
    const auto components = [](std::wstring_view value, size_t minimum) {
        size_t count = 0;
        while (!value.empty()) {
            const auto end = value.find(L'\\');
            const auto part = value.substr(0,end);
            if (part.empty() || part == L"." || part == L".." || part.back() == L'.' || part.back() == L' ' ||
                part.find_first_of(L"<>:\"|?*") != part.npos || part.find(L'\0') != part.npos) return false;
            ++count;
            if (end == value.npos) break;
            value.remove_prefix(end+1);
        }
        return count >= minimum;
    };
    if (name.starts_with(extended)) {
        const auto suffix = name.substr(extended.size());
        if (drive(suffix) && components(suffix.substr(3),0)) return path;
        if (suffix.size() >= 4 && fold(suffix[0]) == L'u' && fold(suffix[1]) == L'n' &&
            fold(suffix[2]) == L'c' && suffix[3] == L'\\' && components(suffix.substr(4),2)) return path;
        return {};
    }
    if (drive(name) && components(name.substr(3),0))
        return std::filesystem::path(std::wstring(extended) + std::wstring(name));
    if (name.starts_with(LR"(\\)") && components(name.substr(2),2))
        return std::filesystem::path(LR"(\\?\UNC\)" + std::wstring(name.substr(2)));
    return {};
}

inline bool no_redirected_ancestors(const std::filesystem::path& root, const std::filesystem::path& relative) {
    if (relative.empty() || relative.has_root_path()) return false;
    const auto root_path = extended_resource_path(root);
    if (!root_path) return false;
    const auto root_flags = GetFileAttributesW(root_path->c_str());
    if (root_flags == INVALID_FILE_ATTRIBUTES || !(root_flags & FILE_ATTRIBUTE_DIRECTORY) ||
        (root_flags & FILE_ATTRIBUTE_REPARSE_POINT)) return false;
    auto path = root;
    for (const auto& part : relative) {
        if (part.empty() || part == L"." || part == L"..") return false;
        path /= part;
        const auto full = extended_resource_path(path);
        if (!full) return false;
        const auto flags = GetFileAttributesW(full->c_str());
        if (flags == INVALID_FILE_ATTRIBUTES || flags & FILE_ATTRIBUTE_REPARSE_POINT) return false;
    }
    return true;
}
} // namespace wmp::static_npc
