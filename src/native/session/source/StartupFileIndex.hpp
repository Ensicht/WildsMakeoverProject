#pragma once
#include <stdexcept>
#include <filesystem>
#include <string>
#include <vector>

// Match the inputs the existing Lua consumers can actually open. The REF
// glob remains the fallback for installations using a different data root.
namespace wmp::startup_files {
namespace fs = std::filesystem;

inline bool case_equal(const fs::path& filename, const wchar_t* expected) {
    return _wcsicmp(filename.c_str(), expected) == 0;
}

inline bool can_enter(const fs::directory_entry& entry) {
    if (!entry.is_directory()) return false;
    const auto attributes = GetFileAttributesW(entry.path().c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_REPARSE_POINT))
        throw std::runtime_error("startup directory needs REF discovery");
    return true;
}

template<class Entries>
void append_json(const Entries& entries, const fs::path& data, bool insensitive, std::vector<std::string>& paths) {
    for (const auto& entry : entries) {
        const auto extension = entry.path().extension();
        if (!(insensitive ? case_equal(extension, L".json") : extension == L".json")) continue;
        if (entry.is_regular_file() || entry.is_symlink()) paths.push_back(fs::relative(entry.path(), data).string());
    }
}

inline std::vector<std::string> scan(const fs::path& data) {
    std::vector<std::string> paths;
    for (const auto& entry : fs::directory_iterator(data)) {
        const auto name = entry.path().filename();
        if (name == L"ArmorVariantManager" && can_enter(entry)) {
            append_json(fs::directory_iterator(entry), data, false, paths);
        } else if (name == L"BoneSystem" && can_enter(entry)) {
            append_json(fs::recursive_directory_iterator(entry), data, false, paths);
        } else if (case_equal(name, L"WildsMakeoverProject") && can_enter(entry)) {
            for (const auto& child : fs::directory_iterator(entry)) {
                const auto folder = child.path().filename();
                if (case_equal(folder, L"Rules") && can_enter(child)) {
                    append_json(fs::directory_iterator(child), data, true, paths);
                } else if (name == L"WildsMakeoverProject" && folder == L"Skeleton" && can_enter(child)) {
                    for (const auto& target : fs::directory_iterator(child)) {
                        if (target.path().filename() == L"Targets" && can_enter(target))
                            append_json(fs::recursive_directory_iterator(target), data, false, paths);
                    }
                }
            }
        }
    }
    return paths;
}
} // namespace wmp::startup_files
