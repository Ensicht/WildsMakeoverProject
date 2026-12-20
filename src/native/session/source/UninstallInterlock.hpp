#pragma once
#include <windows.h>
#include <filesystem>
#include <string>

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

// 同步只使用 Windows 内核对象。每台机器的启动和退出清理共用这对名字。
// Gate 短暂串行化登记和清理，Active 由所有仍在使用资源的游戏进程持有。
class Gate {
    Handle directory_, primary_, legacy_;
    bool primary_owned_{}, legacy_owned_{};
    std::wstring old_active_;

    static DWORD take(Handle& mutex, bool& owned, const wchar_t* name, DWORD wait_ms) noexcept {
        mutex.value = CreateMutexExW(nullptr, name, 0, SYNCHRONIZE | MUTEX_MODIFY_STATE);
        if (!mutex.value) return GetLastError();
        switch (WaitForSingleObject(mutex.value, wait_ms)) {
        case WAIT_OBJECT_0:
        case WAIT_ABANDONED:
            owned = true;
            return ERROR_SUCCESS;
        case WAIT_TIMEOUT: return wait_ms ? ERROR_TIMEOUT : ERROR_BUSY;
        case WAIT_FAILED: return GetLastError();
        default: return ERROR_GEN_FAILURE;
        }
    }

public:
    static constexpr auto active = L"Global\\WildsMakeoverProject.Session.Active";
    const wchar_t* old_active() const noexcept { return old_active_.empty() ? nullptr : old_active_.c_str(); }
    ~Gate() { release(); }

    // 仅在卷明确不支持目录联接时换用运行时装配。查询失败仍使用默认路径。
    bool runtime_only() const noexcept {
        DWORD flags{};
        return directory_.value && directory_.value != INVALID_HANDLE_VALUE &&
               GetVolumeInformationByHandleW(directory_.value, nullptr, 0, nullptr, nullptr, &flags, nullptr, 0) &&
               !(flags & FILE_SUPPORTS_REPARSE_POINTS);
    }

    void release() noexcept {
        if (legacy_owned_) ReleaseMutex(legacy_.value);
        if (primary_owned_) ReleaseMutex(primary_.value);
        legacy_owned_ = primary_owned_ = false;
        legacy_.reset();
        primary_.reset();
        directory_.reset();
    }

    DWORD enter(const std::filesystem::path& root, DWORD wait_ms, bool cleanup) noexcept try {
        if (!root.is_absolute()) return ERROR_INVALID_NAME;
        const auto attrs = GetFileAttributesW(root.c_str());
        if (attrs == INVALID_FILE_ATTRIBUTES) return GetLastError();
        if (!(attrs & FILE_ATTRIBUTE_DIRECTORY)) return ERROR_DIRECTORY;
        const auto started = GetTickCount64();
        const auto err = take(primary_, primary_owned_, L"Global\\WildsMakeoverProject.Session.Gate", wait_ms);
        if (err) return err;

        // 清理器在操作期间固定根目录。游戏只借句柄查询能力，登记本身不要求磁盘支持文件 ID。
        directory_.value = CreateFileW(root.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE,
            nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
        if (directory_.value == INVALID_HANDLE_VALUE) return cleanup ? GetLastError() : ERROR_SUCCESS;

        // 仅供与已在运行的旧版清理器/游戏互认。即使驱动不提供 FileIdInfo，新版仍共用主锁。
        FILE_ID_INFO id{};
        if (!GetFileInformationByHandleEx(directory_.value, FileIdInfo, &id, sizeof(id)))
            return ERROR_SUCCESS;
        std::wstring name = L"Global\\WildsMakeoverProject.Install.";
        constexpr wchar_t hex[] = L"0123456789abcdef";
        for (int shift = 60; shift >= 0; shift -= 4)
            name += hex[(id.VolumeSerialNumber >> shift) & 15];
        for (const auto byte : id.FileId.Identifier) {
            name += hex[byte >> 4];
            name += hex[byte & 15];
        }
        old_active_ = name + L".Active";
        name += L".Gate";
        const auto elapsed = GetTickCount64() - started;
        return take(legacy_, legacy_owned_, name.c_str(), elapsed >= wait_ms ? 0 : wait_ms - static_cast<DWORD>(elapsed));
    } catch (...) {
        return ERROR_NOT_ENOUGH_MEMORY;
    }
};
} // namespace interlock

class SessionGuard final {
    interlock::Handle active_, old_active_;
    bool runtime_only_{};
    DWORD error_{};
public:
    explicit SessionGuard(const std::filesystem::path& root, DWORD wait_ms = interlock::startup_limit_ms) noexcept {
        interlock::Gate gate;
        error_ = gate.enter(root, wait_ms > interlock::startup_limit_ms ? interlock::startup_limit_ms : wait_ms, false);
        if (error_) return;
        active_.value = CreateEventExW(nullptr, gate.active, CREATE_EVENT_MANUAL_RESET, SYNCHRONIZE);
        if (!active_.value) { error_ = GetLastError(); return; }
        if (gate.old_active()) {
            old_active_.value = CreateEventExW(nullptr, gate.old_active(), CREATE_EVENT_MANUAL_RESET, SYNCHRONIZE);
            if (!old_active_.value) { error_ = GetLastError(); retire(); return; }
        }
        runtime_only_ = gate.runtime_only();
    }
    explicit operator bool() const noexcept { return error_ == ERROR_SUCCESS; }
    DWORD error() const noexcept { return error_; }
    bool runtime_only() const noexcept { return runtime_only_; }
    // 主动停用时，调用者已撤销发布。正常退出和异常终止由 Windows 关闭两个句柄。
    void retire() noexcept { old_active_.reset(); active_.reset(); }
};

class CleanupGuard final {
    interlock::Gate gate_;
    DWORD error_{};
    static DWORD check(const wchar_t* name) noexcept {
        interlock::Handle event;
        event.value = OpenEventW(SYNCHRONIZE, FALSE, name);
        if (event.value) return ERROR_BUSY;
        const auto reason = GetLastError();
        return reason == ERROR_FILE_NOT_FOUND ? ERROR_SUCCESS : reason;
    }
public:
    explicit CleanupGuard(const std::filesystem::path& root) noexcept {
        error_ = gate_.enter(root, 0, true);
        if (!error_) error_ = check(gate_.active);
        if (!error_ && gate_.old_active()) error_ = check(gate_.old_active());
        if (error_) gate_.release();
    }
    explicit operator bool() const noexcept { return error_ == ERROR_SUCCESS; }
    DWORD error() const noexcept { return error_; }
};
} // namespace wmp::static_npc::uninstall
