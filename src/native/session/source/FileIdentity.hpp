#pragma once
#include <windows.h>
#include <cstring>

namespace wmp::static_npc::file_identity {
// 只有文件系统明确拒绝此查询类型时才换接口。权限、失效句柄和共享冲突照常返回。
inline bool unsupported(DWORD code) noexcept {
    return code == ERROR_INVALID_PARAMETER || code == ERROR_INVALID_FUNCTION ||
           code == ERROR_NOT_SUPPORTED || code == ERROR_CALL_NOT_IMPLEMENTED || code == ERROR_INVALID_LEVEL;
}

struct Identity {
    FILE_ID_INFO value{};
    bool legacy{};

    bool operator==(const Identity& other) const noexcept {
        return legacy == other.legacy && value.VolumeSerialNumber == other.value.VolumeSerialNumber &&
               std::memcmp(&value.FileId, &other.value.FileId, sizeof(value.FileId)) == 0;
    }
};

inline Identity from_legacy(const BY_HANDLE_FILE_INFORMATION& info) noexcept {
    Identity key{};
    key.legacy = true;
    key.value.VolumeSerialNumber = info.dwVolumeSerialNumber;
    const ULONGLONG index = (static_cast<ULONGLONG>(info.nFileIndexHigh) << 32) | info.nFileIndexLow;
    std::memcpy(&key.value.FileId, &index, sizeof(index));
    return key;
}

// 同一文件的两次核对必须使用同一种标识。没有可用文件序号时不能凭路径确认归属。
inline DWORD read(HANDLE file, Identity& key, const BY_HANDLE_FILE_INFORMATION* known = nullptr) noexcept {
    FILE_ID_INFO id{};
    if (GetFileInformationByHandleEx(file, FileIdInfo, &id, sizeof(id))) {
        key = {id, false};
        return ERROR_SUCCESS;
    }
    const DWORD reason = GetLastError();
    if (!unsupported(reason)) return reason;
    BY_HANDLE_FILE_INFORMATION info{};
    if (!known && !GetFileInformationByHandle(file, &info)) return GetLastError();
    const auto& legacy = known ? *known : info;
    if (!legacy.nFileIndexHigh && !legacy.nFileIndexLow) return ERROR_NOT_SUPPORTED;
    key = from_legacy(legacy);
    return ERROR_SUCCESS;
}
} // namespace wmp::static_npc::file_identity
