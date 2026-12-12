// Run only after the in-game uninstall confirmation. No path is read from arguments.
#define WIN32_LEAN_AND_MEAN
#include "../session/source/UninstallFiles.hpp"
#include "../session/source/UninstallInterlock.hpp"
#include <cwchar>

namespace {
using namespace wmp::static_npc;
namespace fs = std::filesystem;
HANDLE inherited(const wchar_t* value) {
    if (!value || !*value || std::wcsspn(value,L"0123456789")!=std::wcslen(value)) return nullptr;
    auto h=reinterpret_cast<HANDLE>(static_cast<std::uintptr_t>(std::wcstoull(value,nullptr,10)));
    DWORD flags{};
    return h && GetHandleInformation(h,&flags) && (flags & HANDLE_FLAG_INHERIT) ? h : nullptr;
}
int run(int argc,wchar_t** argv) {
    if (argc!=5 || std::wcscmp(argv[1],L"--after-game")) return 2;
    const auto game=inherited(argv[2]), ready=inherited(argv[3]), confirm=inherited(argv[4]);
    if (!game || !ready || !confirm || game==ready || game==confirm || ready==confirm ||
        !GetProcessId(game) || WaitForSingleObject(game,0)!=WAIT_TIMEOUT) return 3;
    wchar_t image[MAX_PATH]{}, self[MAX_PATH]{};
    DWORD count=MAX_PATH;
    const auto n=GetModuleFileNameW(nullptr,self,MAX_PATH);
    if (!n || n>=MAX_PATH || !QueryFullProcessImageNameW(game,0,image,&count)) return 4;
    const fs::path exe(image), root=exe.parent_path();
    if (!root.is_absolute() || _wcsicmp(exe.filename().c_str(),L"MonsterHunterWilds.exe") ||
        _wcsicmp((root / L"reframework/plugins/WMPUninstall.exe").make_preferred().c_str(),self)) return 5;
    if (!SetEvent(ready) || WaitForSingleObject(confirm,10000)!=WAIT_OBJECT_0) return 6;
    if (WaitForSingleObject(game,INFINITE)!=WAIT_OBJECT_0) return 7;
    // 正常退出和崩溃都必须先让游戏交回文件。若此时又启动了游戏，则不碰该次运行。
    uninstall::CleanupGuard guard(root);
    if (!guard) return 8;
    const auto stats=uninstall::Cleanup{}.run(root);
    return stats.failed ? 9 : 0;
}
}

int wmain(int argc,wchar_t** argv) {
    int result{};
    try {result=run(argc,argv);} catch (...) {result=10;}
    if (result>=8) {
        MessageBoxW(nullptr,L"部分 WMP 文件仍被占用或无法清理。请先关闭游戏，再从 WMP 菜单重试。\n"
                    L"Some WMP files could not be cleaned up. Close the game and retry from WMP.",
                    L"Wilds Makeover Project",MB_OK|MB_ICONWARNING);
    }
    return result;
}
