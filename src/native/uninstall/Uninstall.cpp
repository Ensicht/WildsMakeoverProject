// Serve one game lifetime. Only an explicit in-game confirmation can remove settings. No path is read from arguments.
#define WIN32_LEAN_AND_MEAN
#include "../session/source/UninstallFiles.hpp"
#include "../session/source/UninstallInterlock.hpp"
#include <cwchar>
#include "../session/source/UninstallReport.hpp"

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
    if (argc!=7 || std::wcscmp(argv[1],L"--session")) return 2;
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
    const auto trigger=inherited(argv[5]), mapping=inherited(argv[6]);
    const HANDLE handles[]{game,ready,confirm,trigger,mapping};
    for (std::size_t i=0; i<std::size(handles); ++i) {
        if (!handles[i]) return 3;
        for (std::size_t j=0;j<i;++j) if (handles[i]==handles[j]) return 3;
    }
    const auto birth=publication::detail::process_birth(game);
    uninstall::ProgressView shared;
    if (!birth || !shared.attach(mapping)) return 4;
    const auto owner=std::wstring(publication::detail::payload_prefix)+
        std::to_wstring(GetProcessId(game))+L"-"+std::to_wstring(birth);
    if (!SetEvent(ready) || WaitForSingleObject(confirm,10000)!=WAIT_OBJECT_0) return 6;
    auto& state=*shared.data;
    using Job=uninstall::Cleanup;
    if (uninstall::read_count(state.prune)) {
        // 只处理上次中断留下的过期目录。切到后台 I/O 优先级，避免与游戏首批装配争用。
        const bool slow=SetThreadPriority(GetCurrentThread(),THREAD_MODE_BACKGROUND_BEGIN)!=FALSE;
        try {
            Job job;
            job.mode=Job::Mode::stale;
            job.owner=owner;
            job.game=game;
            job.stop=trigger;
            job.run(root);
        } catch (...) {}
        if (slow) SetThreadPriority(GetCurrentThread(),THREAD_MODE_BACKGROUND_END);
    }
    // 等待内核信号，不轮询。卸载与进程退出同时发生时优先完成已确认的卸载。
    uninstall::FailureReport report;
    const HANDLE events[]{trigger,game};
    for (;;) {
        const auto wake=WaitForMultipleObjects(2,events,FALSE,INFINITE);
        if (wake!=WAIT_OBJECT_0 && wake!=WAIT_OBJECT_0+1) return 7;
        const bool full=wake==WAIT_OBJECT_0;
        if (full && (!ResetEvent(trigger) || uninstall::read_count(state.phase)!=uninstall::cleaning)) return 6;
        LONG errors=1;
        std::string notes;
        try {
            uninstall::CleanupGuard guard(root);
            if (guard) {
                Job job;
                job.mode=full ? Job::Mode::uninstall : Job::Mode::exit;
                job.owner=owner;
                job.progress=full ? shared.data : nullptr;
                const auto result=job.run(root);
                errors=static_cast<LONG>(result.failed);
                job.report(errors ? 0 : 100);
                notes=std::move(job.notes);
            } else if (full) {
                notes="未取得独占权，未清理。请退出同目录的其他游戏进程后重试。\r\n"
                      "Another session may still be using this installation. No files were removed.\r\n";
            }
        } catch (...) {
            notes="目录核对中断，以下范围可能尚未处理。请排除占用后重试。\r\n"
                  "The scan stopped before all entries could be checked. Retry first.\r\n";
        }
        if (!full) return errors ? 9 : 0;
        // 完成信号必须晚于目录句柄及互斥锁释放。占用时由用户在游戏内重试。
        if (!errors) report.clear(root);
        else {
            std::string text=
                "WMP 卸载未完成 / Incomplete WMP uninstall\r\n"
                "下列路径相对于游戏目录。先关闭占用文件的程序，在游戏内重试。\r\n"
                "如需手动处理，请退出游戏后只处理已确认由 WMP 生成的残留文件。\r\n"
                "目录表示检查范围，请勿整目录删除。标为保护或共享的条目请先核对来源。\r\n"
                "请保留外置规则、原始骨架、其他 Mod 和个人文件。\r\n"
                "Paths are relative to the game. Release file locks and retry in game.\r\n"
                "After exit remove only confirmed WMP output. Never remove a whole folder.\r\n"
                "Keep other mods, external rules and personal files. Verify shared or protected entries.\r\n\r\n";
            text+=notes.empty() ? "无法确认全部残留，请重试。 / Incomplete inventory. Retry.\r\n" : notes;
            InterlockedExchange(&state.notice,report.save(root,owner,text) ? 1 : 0);
        }
        InterlockedExchange(&state.failures,errors);
        InterlockedExchange(&state.phase,errors ? uninstall::failed : uninstall::done);
        if (!errors) return 0;
    }
}
}

int wmain(int argc,wchar_t** argv) {
    try {return run(argc,argv);} catch (...) {return 10;}
}
