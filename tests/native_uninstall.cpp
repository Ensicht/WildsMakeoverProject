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
    if (remove::pending.load()) return 12;
    if (auto error=remove::request(root)) {
        std::puts(error);
        return remove::pending.load()?13:2;
    }
    if (!remove::pending.load() || remove::request(root)) return 14;
    Sleep(150);
    const auto doc=root / L"reframework/data/WildsMakeoverProject";
    if (!fs::exists(doc/L"Settings.json")) return 15;
    std::ofstream(doc/L"HuntersReport.json")<<"late";
    std::puts("armed_after_confirmation");
    return 0;
}
