#pragma once
#include "ProcessResourcePublisher.hpp"
#include "UninstallToolDigest.hpp"
#include "CleanupProgress.hpp"
#include <atomic>
#include <mutex>
#include <algorithm>
#include <memory>

namespace wmp::static_npc::uninstall {
namespace fs = std::filesystem;
using publication::detail::Handle;
inline std::atomic_bool pending{false};
inline std::mutex request_mutex;
inline Handle process, action;
inline ProgressView view;
inline std::atomic_bool allow_prune{false};
inline std::atomic_bool start_failed{false};
inline Handle own(HANDLE h) noexcept { return Handle(h ? h : INVALID_HANDLE_VALUE); }

inline const char* start_locked(const fs::path& root) {
    if (process && WaitForSingleObject(process.value,0)==WAIT_TIMEOUT) return nullptr;
    const auto file = (root / L"reframework/plugins/WMPUninstall.exe").make_preferred();
    // 只运行本次发行配套工具。不依赖游戏、框架或外观包版本。
    Handle image(CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                             FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    BY_HANDLE_FILE_INFORMATION info{};
    if (!image || !GetFileInformationByHandle(image.value, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) ||
        info.nFileSizeHigh || !info.nFileSizeLow || info.nFileSizeLow > 16 * 1024 * 1024)
        return "uninstall_tool_missing";
    Bytes bytes(info.nFileSizeLow);
    DWORD count{};
    if (!ReadFile(image.value, bytes.data(), info.nFileSizeLow, &count, nullptr) ||
        count != info.nFileSizeLow || sha256(bytes) != tool_digest) return "uninstall_tool_mismatch";
    SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
    const Handle game = own(OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, TRUE, GetCurrentProcessId()));
    const Handle ready = own(CreateEventW(&sa, TRUE, FALSE, nullptr));
    const Handle confirm = own(CreateEventW(&sa, TRUE, FALSE, nullptr));
    Handle trigger = own(CreateEventW(&sa, TRUE, FALSE, nullptr));
    const Handle mapping = own(CreateFileMappingW(INVALID_HANDLE_VALUE, &sa, PAGE_READWRITE, 0, sizeof(Progress), nullptr));
    if (!game || !ready || !confirm || !trigger || !mapping || !view.attach(mapping.value))
        return "uninstall_sync_unavailable";
    InterlockedExchange(&view.data->prune, allow_prune ? 1 : 0);
    HANDLE pass[]{game.value, ready.value, confirm.value, trigger.value, mapping.value};
    std::wstring cmd = L"\"" + file.wstring() + L"\" --session";
    for (const auto h : pass) cmd += L" " + std::to_wstring(reinterpret_cast<std::uintptr_t>(h));
    SIZE_T sz{};
    InitializeProcThreadAttributeList(nullptr, 1, 0, &sz);
    if (!sz) return "uninstall_handle_list_unavailable";
    std::vector<std::byte> storage(sz);
    STARTUPINFOEXW si{};
    si.StartupInfo.cb = sizeof(si);
    si.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
    if (!InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, &sz)) return "uninstall_handle_list_unavailable";
    PROCESS_INFORMATION child{};
    const bool started = UpdateProcThreadAttribute(si.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                                   pass, sizeof(pass), nullptr, nullptr)
        && CreateProcessW(file.c_str(), cmd.data(), nullptr, nullptr, TRUE,
                          EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW, nullptr, root.c_str(),
                          &si.StartupInfo, &child);
    DeleteProcThreadAttributeList(si.lpAttributeList);
    if (!started) return "uninstall_tool_start_failed";
    Handle worker(child.hProcess), thread(child.hThread);
    const HANDLE events[]{ready.value, worker.value};
    if (WaitForMultipleObjects(2, events, FALSE, 5000)!=WAIT_OBJECT_0 || !SetEvent(confirm.value))
        return "uninstall_tool_not_ready";
    process=std::move(worker);
    action=std::move(trigger);
    return nullptr;
}

// 一次性的启动工作。装配与 autorun 不等磁盘扫描或子进程握手。
inline DWORD WINAPI start_worker(void* user) noexcept {
    std::unique_ptr<fs::path> root(static_cast<fs::path*>(user));
    try {
        std::scoped_lock lock(request_mutex);
        if (!pending.load()) return start_locked(*root) ? 1 : 0;
    } catch (...) { return 1; }
    return 0;
}
inline bool schedule(const fs::path& root, bool safe) noexcept try {
    allow_prune=safe;
    auto* box=new fs::path(root);
    if (!QueueUserWorkItem(start_worker,box,WT_EXECUTEDEFAULT)) {
        delete box;
        return false;
    }
    return true;
} catch (...) { return false; }

inline const char* request(const fs::path& root) {
    std::scoped_lock lock(request_mutex);
    if (pending.load()) return nullptr;
    if (const auto why=start_locked(root)) return why;
    pending.store(true);
    return nullptr;
}
inline bool begin(const fs::path& root) {
    std::scoped_lock lock(request_mutex);
    if (!pending.load()) return false;
    if (view.data && read_count(view.data->phase)==done) return true;
    start_failed.store(true);
    if (start_locked(root)) return false;
    auto& state=*view.data;
    if (read_count(state.phase)!=cleaning) {
        InterlockedExchange(&state.percent,0);
        InterlockedExchange(&state.failures,0);
        InterlockedExchange(&state.files,0);
        InterlockedExchange(&state.notice,0);
        InterlockedExchange(&state.folders,0);
        InterlockedExchange(&state.phase,cleaning);
        if (!SetEvent(action.value)) {
            InterlockedExchange(&state.phase,failed);
            return false;
        }
    }
    start_failed.store(false);
    return true;
}
struct Snapshot { Phase state; LONG percent, files, folders, errors; bool notice; };
inline Snapshot snapshot() {
    std::scoped_lock lock(request_mutex);
    if (!view.data || start_failed.load()) return {failed,0,0,0,1,false};
    auto& v=*view.data;
    auto phase=static_cast<Phase>(read_count(v.phase));
    if (phase!=done && (!process || WaitForSingleObject(process.value,0)!=WAIT_TIMEOUT))
        phase=read_count(v.phase)==done ? done : failed;
    return {phase,read_count(v.percent),read_count(v.files),read_count(v.folders),
            phase==failed ? (std::max)(1L,read_count(v.failures)) : 0, phase==failed && read_count(v.notice)!=0};
}
} // namespace wmp::static_npc::uninstall
