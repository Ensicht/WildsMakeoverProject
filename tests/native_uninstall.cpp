// Build as MonsterHunterWilds.exe in an isolated fixture. Never pass any path from the command line.
#define WIN32_LEAN_AND_MEAN
#include "../src/native/session/source/UninstallClient.hpp"
#include <fstream>
#include <cstdio>
int main() {
    namespace fs=std::filesystem;
    namespace remove=wmp::static_npc::uninstall;
    wchar_t buf[MAX_PATH]{};
    DWORD n=GetModuleFileNameW(nullptr,buf,MAX_PATH);
    if (!n || n>=MAX_PATH) return 10;
    const auto root=fs::path(buf).parent_path();
    if (!fs::is_regular_file(root/L"offline-wmp-only.fixture") ||
        fs::exists(root/L"reframework/plugins/REFramework.dll") || fs::exists(root/L"dinput8.dll")) return 11;
    const auto doc=root / L"reframework/data/WildsMakeoverProject";
    const auto generation=wmp::static_npc::publication::detail::generation_name();
    const auto own=root / L"reframework/WMPStaticPayloads" / generation / L"Group-1";
    const auto baseline=doc / L"Baseline" / generation.substr(wmp::static_npc::publication::detail::payload_prefix.size());
    const bool normal=fs::exists(root / L"ordinary.fixture");
    const auto file=own / L"acc000_052.pfb.18";
    const auto source=baseline / L"VisualSetting_0.user.3";
    fs::create_directories(own);
    fs::create_directories(baseline);
    if (!(std::ofstream(file)<<"private") || !(std::ofstream(source)<<"baseline")) return 29;
    if (normal) {
        if (!remove::schedule(root,true)) return 30;
        const auto old=doc/L"Baseline/417772-132456700112776750/VisualSetting_7.user.3";
        for (int i=0;i<500 && fs::exists(old);++i) Sleep(10);
        if (fs::exists(old) || !fs::exists(file) || !fs::exists(source) || !fs::exists(doc/L"Settings.json")) return 31;
        std::puts("expired_only_while_active");
        return 0;
    }
    if (remove::pending.load() || remove::begin(root)) return 12;
    if (auto error=remove::request(root)) {
        std::puts(error);
        return remove::pending.load()?13:2;
    }
    if (!remove::pending.load() || remove::request(root)) return 14;
    Sleep(150);
    if (!fs::exists(doc/L"Settings.json") || !fs::exists(file)) return 15;
    std::ofstream(doc/L"HuntersReport.json")<<"late";
    const HANDLE locked=CreateFileW((doc/L"Settings.json").c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,
                                     OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
    if (locked==INVALID_HANDLE_VALUE) return 16;
    const auto wait=[](bool retry) {
        LONG max_seen=0;
        for (int i=0;i<1000;++i) {
            const auto progress=remove::snapshot();
            if (progress.percent<max_seen || progress.percent>100) return false;
            max_seen=progress.percent;
            if (progress.state==remove::failed)
                return !retry && progress.errors && progress.percent<100;
            if (progress.state==remove::done)
                return retry && progress.percent==100 && !progress.errors && progress.files>0;
            Sleep(10);
        }
        return false;
    };
    if (!remove::begin(root) || !wait(false) || !fs::exists(doc/L"Settings.json")) return 17;
    const auto report=root/L"reframework"/(L"WMP-Uninstall-"+generation.substr(
        wmp::static_npc::publication::detail::payload_prefix.size())+L".txt");
    if (!remove::snapshot().notice || !fs::is_regular_file(report)) return 20;
    {
        std::ifstream failed(report,std::ios::binary);
        const std::string text((std::istreambuf_iterator<char>(failed)),{});
        if (text.find("reframework/data/wildsmakeoverproject/settings.json")==std::string::npos ||
            text.find("MyNote.txt")!=std::string::npos) return 21;
    }
    CloseHandle(locked);
    if (!remove::begin(root) || !wait(true)) return 18;
    if (fs::exists(report) || remove::snapshot().notice) return 22;
    if (fs::exists(file) || fs::exists(source) || fs::exists(doc/L"Settings.json") ||
        fs::exists(doc/L"HuntersReport.json")) return 19;
    std::puts("armed_after_confirmation; busy_retry_completed_before_exit");
    return 0;
}
