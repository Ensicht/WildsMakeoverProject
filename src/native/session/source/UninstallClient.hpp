#pragma once
#include "ProcessResourcePublisher.hpp"
#include "UninstallToolDigest.hpp"
#include <atomic>
#include <mutex>

// 只有在菜单二次确认后才启动一次。进程尚在使用的资源必须留到游戏真正退出。
// 不向子进程提供可指定的删除路径。只传本次游戏的只读同步句柄与两枚握手事件。
namespace wmp::static_npc::uninstall {
namespace fs = std::filesystem;
using publication::detail::Handle;
inline std::atomic_bool pending{false};
inline std::mutex request_mutex;

inline Handle own(HANDLE h) noexcept { return Handle(h ? h : INVALID_HANDLE_VALUE); }

inline const char* request(const fs::path& root) {
    std::scoped_lock lock(request_mutex);
    if (pending.load()) return nullptr;
    const auto file = (root / L"reframework/plugins/WMPUninstall.exe").make_preferred();
    // 只运行本次发行的配套清理器；安装中断、被替换或缺文件时不执行，也不停用。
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
    if (!game || !ready || !confirm) return "uninstall_sync_unavailable";
    HANDLE pass[]{game.value, ready.value, confirm.value};
    std::wstring cmd = L"\"" + file.wstring() + L"\" --after-game";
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
    const Handle process(child.hProcess), thread(child.hThread);
    const HANDLE events[]{ready.value, process.value};
    const DWORD signal=WaitForMultipleObjects(2, events, FALSE, 5000);
    if (signal==WAIT_OBJECT_0+1) {
        DWORD code{};
        if (GetExitCodeProcess(process.value,&code)) {
            if (code==3) return "uninstall_handle_not_inherited";
            if (code==4) return "uninstall_image_unavailable";
            if (code==5) return "uninstall_location_mismatch";
        }
        return "uninstall_helper_exited";
    }
    if (signal!=WAIT_OBJECT_0 || !SetEvent(confirm.value)) return "uninstall_tool_not_ready";
    pending.store(true);
    return nullptr;
}
} // namespace wmp::static_npc::uninstall
