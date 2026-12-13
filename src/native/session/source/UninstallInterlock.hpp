#pragma once
#include <windows.h>
#include <filesystem>
#include <string>

// Shared by the plug-in and the after-exit helper. A directory's volume serial
// and 128-bit file ID survive DLL replacement, aliases and a version change.
namespace wmp::static_npc::uninstall {
namespace interlock {
constexpr DWORD startup_limit_ms = 15000;

struct Handle {
    HANDLE value{};
    Handle() = default;
    Handle(const Handle&) = delete;
    Handle& operator=(const Handle&) = delete;
    ~Handle() { reset(); }
    void reset() noexcept {
        if (value && value != INVALID_HANDLE_VALUE) CloseHandle(value);
        value = nullptr;
    }
};

class Gate {
    Handle directory_, mutex_;
    bool owned_{};
public:
    std::wstring active;
    ~Gate() { release(); }

    void release() noexcept {
        if (owned_) {
            ReleaseMutex(mutex_.value);
            owned_ = false;
        }
        mutex_.reset();
        directory_.reset();
    }

    DWORD enter(const std::filesystem::path& root, DWORD wait_ms) noexcept try {
        if (!root.is_absolute()) return ERROR_INVALID_NAME;
        // A session holds this handle only for registration. The helper pins
        // the root against renames for the duration of its cleanup.
        directory_.value = CreateFileW(root.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE,
            nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
        if (directory_.value == INVALID_HANDLE_VALUE) return GetLastError();
        FILE_STANDARD_INFO info{};
        FILE_ID_INFO id{};
        if (!GetFileInformationByHandleEx(directory_.value, FileStandardInfo, &info, sizeof(info)) ||
            !GetFileInformationByHandleEx(directory_.value, FileIdInfo, &id, sizeof(id))) return GetLastError();
        if (!info.Directory) return ERROR_DIRECTORY;
        std::wstring name = L"Global\\WildsMakeoverProject.Install.";
        constexpr wchar_t hex[] = L"0123456789abcdef";
        for (int shift = 60; shift >= 0; shift -= 4)
            name += hex[(id.VolumeSerialNumber >> shift) & 15];
        for (const auto byte : id.FileId.Identifier) {
            name += hex[byte >> 4];
            name += hex[byte & 15];
        }
        active = name + L".Active";
        name += L".Gate";
        mutex_.value = CreateMutexExW(nullptr, name.c_str(), 0, SYNCHRONIZE | MUTEX_MODIFY_STATE);
        if (!mutex_.value) return GetLastError();
        // An abandoned owner no longer has a cleaning thread. The activity
        // event is still checked under the newly acquired mutex.
        switch (WaitForSingleObject(mutex_.value, wait_ms)) {
        case WAIT_OBJECT_0:
        case WAIT_ABANDONED:
            owned_ = true;
            return ERROR_SUCCESS;
        case WAIT_TIMEOUT: return wait_ms ? ERROR_TIMEOUT : ERROR_BUSY;
        case WAIT_FAILED: return GetLastError();
        default: return ERROR_GEN_FAILURE;
        }
    } catch (...) {
        return ERROR_NOT_ENOUGH_MEMORY;
    }
};
} // namespace interlock

// Keep one per plug-in lifetime. The event is only a presence marker. The last
// process to close its handle removes it automatically, including on a crash.
class SessionGuard final {
    interlock::Handle active_;
    DWORD error_{};
public:
    explicit SessionGuard(const std::filesystem::path& root, DWORD wait_ms = interlock::startup_limit_ms) noexcept {
        interlock::Gate gate;
        error_ = gate.enter(root, wait_ms > interlock::startup_limit_ms ? interlock::startup_limit_ms : wait_ms);
        if (error_ != ERROR_SUCCESS) return;
        active_.value = CreateEventExW(nullptr, gate.active.c_str(), CREATE_EVENT_MANUAL_RESET, SYNCHRONIZE);
        if (!active_.value) error_ = GetLastError();
    }
    explicit operator bool() const noexcept { return error_ == ERROR_SUCCESS; }
    DWORD error() const noexcept { return error_; }
    // 仅在用户确认停用且全部发布句柄已关闭后交还本会话的标记。
    void retire() noexcept { active_.reset(); }
};

// Construct and destroy on the cleaning thread. Refuse immediately on conflict
// or uncertainty. Only a successful guard owns the mutex until cleanup ends.
class CleanupGuard final {
    interlock::Gate gate_;
    DWORD error_{};
public:
    explicit CleanupGuard(const std::filesystem::path& root) noexcept {
        error_ = gate_.enter(root, 0);
        if (error_ == ERROR_SUCCESS) {
            interlock::Handle active;
            active.value = OpenEventW(SYNCHRONIZE, FALSE, gate_.active.c_str());
            if (active.value) error_ = ERROR_BUSY;
            else {
                const DWORD reason = GetLastError();
                if (reason != ERROR_FILE_NOT_FOUND) error_ = reason;
            }
        }
        if (error_ != ERROR_SUCCESS) gate_.release();
    }
    explicit operator bool() const noexcept { return error_ == ERROR_SUCCESS; }
    DWORD error() const noexcept { return error_; }
};
} // namespace wmp::static_npc::uninstall
