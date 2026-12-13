// Windows x64, C++20, link bcrypt.lib. No installed game or files required.
// Optional arguments are generation names only. Never open any file by name.
#define WIN32_LEAN_AND_MEAN
#include "../src/native/session/source/ProcessResourcePublisher.hpp"
#include <iostream>

using namespace wmp::static_npc::publication::detail;

static void check(bool ok, const char* reason) {
    if (!ok) throw std::runtime_error(reason);
}

static void test_names() {
    for (const auto name : {L"", L"StaticPayload-1-0", L"StaticPayload-0-1", L"StaticPayload-2-01",
             L"StaticPayload-0002-3", L"StaticPayload-1-2-", L"StaticPayload-4294967296-2",
             L"StaticPayload-4-18446744073709551616", L"StaticPayload-1-3/Group-1"})
        check(!retired_generation(name), "malformed generation");
    for (const auto name : {L"", L"System", L"MONSTE~1.EXE", L"MonsterHunterWilds.exe",
             L"MONSTERHUNTERWILDS.EXE", L"C:\\game\\other.exe", L"unknown."}) {
        wchar_t image[MAX_PATH]{};
        check(!wcscpy_s(image, name) && possible_publisher(image), "ambiguous publisher");
    }
    wchar_t truncated[MAX_PATH]{};
    std::fill_n(truncated, MAX_PATH, L'a');
    check(possible_publisher(truncated), "missing terminator");
    wchar_t other[MAX_PATH] = L"DifferentProcess.EXE";
    check(!possible_publisher(other), "valid other executable");
}

static void test_snapshot() {
    const auto self = GetCurrentProcessId();
    PublisherSnapshot live;
    check(!live.excludes(self, 1) && live.complete, "real snapshot protects caller");
    constexpr DWORD absent = MAXDWORD;
    constexpr DWORD candidate = MAXDWORD - 1;
    live.possible = {candidate};
    live.complete = false;
    check(!live.excludes(absent, 1), "partial snapshot");
    live.complete = true;
    check(!live.excludes(candidate, 1), "matching or ambiguous executable");
    check(!live.excludes(absent, live.before), "same-tick generation");
    check(!live.excludes(absent, live.before + 1), "new generation");
    const auto first = live.before;
    for (unsigned i = 0; i < 1000; ++i)
        check(live.excludes(absent, 1), "old absent publisher");
    check(first == live.before, "batch re-enumerated");
    live.complete = false;
    live.tick -= 1000;
    check(!live.excludes(self, 1) && live.complete, "expired snapshot");
    live.before = ~std::uint64_t{};
    check(!live.excludes(self, 1) && live.before < ~std::uint64_t{}, "clock rollback");
}

static void test_process() {
    const auto birth = process_birth(GetCurrentProcess());
    const auto prefix = std::wstring(payload_prefix) + std::to_wstring(GetCurrentProcessId()) + L"-";
    check(birth && !retired_generation(generation_name()), "live process");
    check(retired_generation(prefix + std::to_wstring(birth - 1)), "reused PID");
    wchar_t exe[MAX_PATH]{};
    const auto size = GetModuleFileNameW(nullptr, exe, MAX_PATH);
    check(size && size < MAX_PATH, "fixture executable");
    auto cmd = L"\"" + std::wstring(exe) + L"\" --exit-child";
    PROCESS_INFORMATION child{};
    STARTUPINFOW startup{};
    startup.cb = sizeof(startup);
    check(CreateProcessW(exe, cmd.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr,
        &startup, &child), "create child");
    const Handle process(child.hProcess), thread(child.hThread);
    const auto created = process_birth(process.value);
    check(created && WaitForSingleObject(process.value, 5000) == WAIT_OBJECT_0, "wait for child");
    const auto name = std::wstring(payload_prefix) + std::to_wstring(child.dwProcessId) + L"-" + std::to_wstring(created);
    check(retired_generation(name), "exited child, retained handle");
}

int wmain(int argc, wchar_t** argv) {
    if (argc == 2 && std::wstring_view(argv[1]) == L"--exit-child") return 0;
    try {
        test_names();
        test_snapshot();
        test_process();
        std::cout << "identity, exit, fail-closed enumeration and batch reuse passed\n";
        for (int i = 1; i < argc; ++i) {
            const bool retired = retired_generation(argv[i]);
            std::wcout << argv[i] << (retired ? L" retired\n" : L" retained\n");
        }
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
    return 0;
}
