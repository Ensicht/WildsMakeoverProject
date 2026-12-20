// Run against an empty absolute test directory, without the game.
// Only this translation unit simulates unsupported Windows information classes.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>

namespace fixture {
DWORD id_error{}, directory_error{}, volume_error{};
unsigned standard_queries{}, volume_queries{}, name_queries{}, id_queries{};
bool no_junctions{};
BOOL WINAPI information(HANDLE file, FILE_INFO_BY_HANDLE_CLASS kind, LPVOID data, DWORD bytes) {
    if (kind == FileStandardInfo) { ++standard_queries; SetLastError(ERROR_INVALID_PARAMETER); return FALSE; }
    if (kind == FileIdInfo) {
        ++id_queries;
        if (id_error) { SetLastError(id_error); return FALSE; }
    }
    return GetFileInformationByHandleEx(file, kind, data, bytes);
}
BOOL WINAPI volume(HANDLE file, LPWSTR label, DWORD size, LPDWORD serial, LPDWORD component,
                   LPDWORD flags, LPWSTR format, DWORD count) {
    ++volume_queries;
    if (format || count || label || size) ++name_queries;
    if (volume_error) { SetLastError(volume_error); return FALSE; }
    const auto ok = GetVolumeInformationByHandleW(file, label, size, serial, component, flags, format, count);
    if (ok && flags) {
        if (no_junctions) *flags &= ~DWORD(FILE_SUPPORTS_REPARSE_POINTS);
        else *flags |= FILE_SUPPORTS_REPARSE_POINTS;
    }
    return ok;
}
HANDLE WINAPI open(LPCWSTR path, DWORD access, DWORD share, LPSECURITY_ATTRIBUTES sa,
                   DWORD disposition, DWORD flags, HANDLE pattern) {
    if (directory_error) { SetLastError(directory_error); return INVALID_HANDLE_VALUE; }
    return CreateFileW(path, access, share, sa, disposition, flags, pattern);
}
}
#define GetFileInformationByHandleEx fixture::information
#define GetVolumeInformationByHandleW fixture::volume
#define CreateFileW fixture::open
#include "../src/native/session/source/UninstallInterlock.hpp"
#include "../src/native/session/source/FileIdentity.hpp"
#undef CreateFileW
#undef GetVolumeInformationByHandleW
#undef GetFileInformationByHandleEx

using namespace wmp::static_npc;
using namespace wmp::static_npc::uninstall;
namespace fs = std::filesystem;
static void require(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
int wmain(int argc, wchar_t** argv) try {
    using namespace fixture;
    require(argc == 2, "pass a new fixture path");
    const auto root = fs::path(argv[1]).make_preferred();
    require(root.is_absolute() && fs::create_directory(root), "use a new absolute directory");
    auto busy = [&]() {
        CleanupGuard guard(root);
        require(!guard && guard.error() == ERROR_BUSY, "cleaner entered during live session");
    };
    for (const auto code : {ERROR_INVALID_PARAMETER, ERROR_INVALID_FUNCTION, ERROR_NOT_SUPPORTED,
                            ERROR_CALL_NOT_IMPLEMENTED, ERROR_INVALID_LEVEL}) {
        id_error = code;
        SessionGuard session(root);
        require(bool(session), "old ID blocked registration");
        require(!session.runtime_only(), "missing ID changed working static mode");
        id_error = 0;
        busy();
        session.retire();
        require(bool(CleanupGuard(root)), "retire did not release marker");
    }
    std::cout << "PASS unsupported ID queries, active marker, explicit retire\n";
    {
        SessionGuard session(root);
        require(bool(session), "live marker unavailable");
        id_error = ERROR_INVALID_PARAMETER;
        busy();
    }
    {
        SessionGuard session(root);
        require(bool(session), "unavailable information classes blocked registration");
        busy();
    }
    id_error = 0;
    {
        directory_error = ERROR_INVALID_PARAMETER;
        SessionGuard session(root);
        require(bool(session) && !session.runtime_only(), "directory query prevented registration");
        require(!CleanupGuard(root), "cleanup accepted unpinned root");
        directory_error = 0;
        busy();
    }
    std::cout << "PASS asymmetric support, standard info and directory handle faults\n";
    {
        no_junctions = true;
        SessionGuard session(root);
        require(bool(session) && session.runtime_only(), "unsupported mount mode");
        no_junctions = false;
        volume_error = ERROR_INVALID_PARAMETER;
        SessionGuard unknown(root);
        require(bool(unknown) && !unknown.runtime_only(),
                "unknown capabilities were interpreted as unsupported");
        volume_error = 0;
    }
    require(standard_queries == 0 && name_queries == 0, "unexpected diagnostic-only query");
    require(id_queries && volume_queries, "legacy interlock or volume capability probe missing");
    const auto before_cleanup = volume_queries;
    require(bool(CleanupGuard(root)) && volume_queries == before_cleanup, "cleanup queried volume capabilities");
    std::cout << "PASS no diagnostic queries, flag-only volume check, unknown volume preserves static mode\n";
    {
        const auto path = root / L"test.txt";
        std::ofstream(path) << "unrelated";
        interlock::Handle file;
        file.value = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
        require(file.value != INVALID_HANDLE_VALUE, "cannot open test file");
        file_identity::Identity first{}, again{}, native{};
        const auto native_result = file_identity::read(file.value, native);
        id_error = ERROR_INVALID_PARAMETER;
        require(!file_identity::read(file.value, first) && first.legacy && !file_identity::read(file.value, again) &&
                first == again, "legacy file proof unavailable");
        if (!native_result && !native.legacy) require(!(native == first), "different schemes were compared as equal");
        BY_HANDLE_FILE_INFORMATION blank{};
        require(file_identity::read(file.value, again, &blank) != ERROR_SUCCESS, "zero index accepted");
        id_error = ERROR_ACCESS_DENIED;
        require(file_identity::read(file.value, again) == ERROR_ACCESS_DENIED, "permission check ignored");
        id_error = 0;
    }
    require(bool(CleanupGuard(root)), "leaked session");
    std::cout << "PASS legacy file proof, distinct schemes, no unverified deletion\n";
    return 0;
} catch (const std::exception& e) {
    std::cerr << e.what() << "\n";
    return 1;
}
