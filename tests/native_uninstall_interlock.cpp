// Standalone Windows test. Pass a new, absolute local directory. Uses child
// copies of this executable, synthetic files and Win32 events. No game required.
#define WIN32_LEAN_AND_MEAN
#include "../src/native/session/source/UninstallInterlock.hpp"
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string_view>

namespace fs = std::filesystem;
using wmp::static_npc::uninstall::SessionGuard;
using wmp::static_npc::uninstall::CleanupGuard;
using Handle = wmp::static_npc::uninstall::interlock::Handle;

static void require(bool ok, const char* why) {
    if (!ok) throw std::runtime_error(why);
}

struct Signals {
    Handle entering, acquired, finish;

    Signals(const std::wstring& prefix, bool child) {
        const auto event = [&](Handle& handle, const wchar_t* suffix) {
            const auto name = prefix + suffix;
            if (child) handle.value = OpenEventW(SYNCHRONIZE | EVENT_MODIFY_STATE, FALSE, name.c_str());
            else {
                SetLastError(ERROR_SUCCESS);
                handle.value = CreateEventW(nullptr, TRUE, FALSE, name.c_str());
                require(GetLastError() != ERROR_ALREADY_EXISTS, "test event collision");
            }
            require(handle.value != nullptr, "test event unavailable");
        };
        event(entering, L".entering");
        event(acquired, L".acquired");
        event(finish, L".finish");
    }
};

static int worker(const fs::path& root, std::wstring_view mode, const std::wstring& prefix) {
    Signals signals(prefix, true);
    require(SetEvent(signals.entering.value) != FALSE, "signal entering");
    const auto hold = [&]() {
        require(SetEvent(signals.acquired.value) != FALSE, "signal acquired");
        require(WaitForSingleObject(signals.finish.value, 20000) == WAIT_OBJECT_0, "worker timed out");
    };
    if (mode == L"clean" || mode == L"abandon") {
        CleanupGuard cleaner(root);
        require(bool(cleaner), "worker cleanup refused");
        hold();
        if (mode == L"abandon") ExitProcess(0); // Intentionally skip the guard's destructor.
    } else if (mode == L"session") {
        SessionGuard session(root);
        require(bool(session), "worker session refused");
        hold();
    } else throw std::runtime_error("unknown worker");
    return 0;
}

class Child {
    static std::wstring unique() {
        static unsigned serial{};
        return L"Local\\WMP.InterlockTest." + std::to_wstring(GetCurrentProcessId()) + L"." + std::to_wstring(++serial);
    }
    std::wstring prefix_ = unique();
    Signals signals_{prefix_, false};
    Handle process_;

public:
    Child(const fs::path& root, const wchar_t* mode) {
        wchar_t exe[MAX_PATH]{};
        const auto n = GetModuleFileNameW(nullptr, exe, MAX_PATH);
        require(n && n < MAX_PATH, "test executable path unavailable");
        std::wstring command = L"\"" + std::wstring(exe) + L"\" --worker \"" + root.native() + L"\" "
            + mode + L" " + prefix_;
        PROCESS_INFORMATION process{};
        STARTUPINFOW startup{};
        startup.cb = sizeof(startup);
        require(CreateProcessW(exe, command.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr,
                               &startup, &process) != FALSE, "worker launch failed");
        CloseHandle(process.hThread);
        process_.value = process.hProcess;
        require(WaitForSingleObject(signals_.entering.value, 5000) == WAIT_OBJECT_0, "worker did not enter");
        std::cout << "worker " << process.dwProcessId << '\n';
    }
    void ready() const {
        HANDLE objects[]{signals_.acquired.value, process_.value};
        require(WaitForMultipleObjects(2, objects, FALSE, 5000) == WAIT_OBJECT_0, "worker did not acquire");
    }
    void waiting() const {
        HANDLE objects[]{signals_.acquired.value, process_.value};
        require(WaitForMultipleObjects(2, objects, FALSE, 150) == WAIT_TIMEOUT, "worker bypassed cleanup");
    }
    void stop() {
        require(SetEvent(signals_.finish.value) != FALSE, "signal finish");
        DWORD code{};
        require(WaitForSingleObject(process_.value, 5000) == WAIT_OBJECT_0 &&
                GetExitCodeProcess(process_.value, &code) && code == 0, "worker failed");
        process_.reset();
    }
    ~Child() {
        if (process_.value) {
            SetEvent(signals_.finish.value);
            WaitForSingleObject(process_.value, 1000);
        }
    }
};

int wmain(int argc, wchar_t** argv) {
    try {
        if (argc == 5 && std::wstring_view(argv[1]) == L"--worker") return worker(argv[2], argv[3], argv[4]);
        require(argc == 2, "usage: test.exe <new fixture directory>");
        const fs::path base = fs::path(argv[1]).make_preferred();
        require(base.is_absolute() && fs::create_directory(base), "use a fresh absolute directory");
        const auto root = base / L"instance";
        const auto other = base / L"other";
        const auto dll = root / L"reframework/plugins/WMPStaticSession.dll";
        require(fs::create_directories(dll.parent_path()) && fs::create_directory(other), "cannot create fixture");
        std::ofstream(dll) << "old";
        require(!SessionGuard(base / L"missing") && !CleanupGuard(base / L"missing") &&
                !SessionGuard(dll) && !CleanupGuard(dll), "invalid root accepted");
        require(bool(CleanupGuard(root)), "idle installation not available");
        const auto busy = [](const fs::path& path) {
            CleanupGuard check(path);
            require(!check && check.error() == ERROR_BUSY, "cleanup overlapped a protected root");
        };
        {
            Child first(root, L"session");
            first.ready();
            busy(root);
            busy(other); // 机器上只要有活动会话，另一份安装的清理也暂缓。
            fs::rename(dll, dll.parent_path() / L"old.dll");
            std::ofstream(dll) << "new";
            busy(root);
            Child second(root / L".", L"session");
            second.ready();
            first.stop();
            busy(root);
            second.stop();
            require(bool(CleanupGuard(root)), "last session handle not released");
            std::cout << "PASS same root, DLL replacement, concurrent sessions, alias and machine-wide guard\n";
        }
        {
            Child restarted(root, L"session");
            restarted.ready();
            CleanupGuard refused(root);
            require(!refused && refused.error() == ERROR_BUSY, "restart lost protection");
            restarted.stop();
            Child next(root, L"session");
            next.ready();
            next.stop();
            std::cout << "PASS restart and immediate release on refusal\n";
        }
        for (const auto mode : {L"clean", L"abandon"}) {
            Child cleaner(root, mode);
            cleaner.ready();
            busy(root);
            SessionGuard busy_elsewhere(other, 0);
            require(!busy_elsewhere && busy_elsewhere.error() == ERROR_BUSY, "other root ignored active cleanup");
            SessionGuard limited(root, 75);
            require(!limited && limited.error() == ERROR_TIMEOUT, "bounded wait was not enforced");
            Child waiter(root, L"session");
            waiter.waiting();
            cleaner.stop();
            waiter.ready();
            busy(root);
            waiter.stop();
            require(bool(CleanupGuard(root)), "cleanup not permitted after worker exit");
            std::cout << "PASS cleanup first, bounded wait, "
                      << (std::wstring_view(mode) == L"clean" ? "normal release" : "abandoned owner") << '\n';
        }
        std::cout << "PASS\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << " last_error=" << GetLastError() << '\n';
        return 1;
    }
}
