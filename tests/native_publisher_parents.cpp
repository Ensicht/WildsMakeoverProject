// Windows. Link bcrypt.lib and add src/native/session/generated to the include path.
// Pass a new absolute fixture directory. No game files or running game required.
#include "../src/native/session/source/ProcessResourcePublisher.hpp"
#include <fstream>
#include <iostream>
#include <stdexcept>

namespace fs = std::filesystem;
namespace files = wmp::static_npc::publication::detail;
using Check = files::PlanningDirectories;
using Kind = Check::Kind;

static void require(bool ok, const char* why) {
    if (!ok) throw std::runtime_error(why);
}
static std::size_t opens{};
static std::wstring_view denied;
static NTSTATUS NTAPI counting(PHANDLE out, ACCESS_MASK access, POBJECT_ATTRIBUTES attrs,
        PIO_STATUS_BLOCK io, PLARGE_INTEGER size, ULONG flags, ULONG share, ULONG create,
        ULONG mode, PVOID extra, ULONG extra_size) {
    ++opens;
    const auto& name = *attrs->ObjectName;
    if (std::wstring_view(name.Buffer, name.Length / sizeof(wchar_t)) == denied)
        return static_cast<NTSTATUS>(0xC0000022u);
    return files::opener()(out, access, attrs, io, size, flags, share, create, mode, extra, extra_size);
}

int wmain(int argc, wchar_t** argv) try {
    require(argc == 2, "provide a new local directory");
    const auto root = fs::path(argv[1]).make_preferred();
    require(root.is_absolute() && fs::create_directory(root), "fixture root already present");
    const auto prefix = root / L"中文路径" / L"Catalog";
    fs::create_directories(prefix / L"First");
    fs::create_directory(prefix / L"Private");
    fs::create_directory(root / L"unrelated");
    std::ofstream(prefix / L"file") << "owned by another mod";
    const files::Handle base(CreateFileW(root.c_str(), files::read_directory, FILE_SHARE_READ,
        nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    require(files::opener() && base && files::ordinary(base.value), "cannot open fixture");
    const auto path = [](std::wstring parent) -> files::Segments {
        return {L"中文路径", L"Catalog", std::move(parent), L"face.user.3"};
    };
    Check dirs(counting, base.value);
    auto verify = [&](const files::Segments& name, Kind expected) {
        const auto obs = dirs.check(name);
        const auto old = files::inspect(&counting, base.value, name, name.size() - 1);
        auto want = old.blocked ? Kind::blocked_parent : Kind::missing_parent;
        if (!old.blocked && !old.absent) {
            NTSTATUS status{};
            const auto leaf = files::open(counting, old.parent(base.value), name.back(), FILE_READ_ATTRIBUTES,
                FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, files::open_existing, 0, status);
            want = (leaf || !files::missing(status)) ? Kind::occupied : Kind::missing_leaf;
        }
        require(want == expected && obs.kind == want && obs.depth == old.depth, "path classification changed");
        require(obs.conflict() == (want == Kind::occupied || want == Kind::blocked_parent), "wrong source priority");
    };
    verify(path(L"First"), Kind::missing_leaf);
    opens = 0;
    for (int i = 0; i != 100; ++i)
        require(dirs.check(path(L"First")).kind == Kind::missing_leaf, "lost empty leaf");
    require(opens == 100, "reopened an existing prefix or cached a file");
    const auto leaf = prefix / L"First" / L"face.user.3";
    std::ofstream(leaf) << "custom";
    verify(path(L"First"), Kind::occupied);
    verify(path(L"first"), Kind::occupied);
    verify(path(L"file"), Kind::blocked_parent);
    verify(path(L"Absent"), Kind::missing_parent);
    fs::create_directory(prefix / L"Absent");
    verify(path(L"Absent"), Kind::missing_leaf);
    denied = L"Private";
    verify(path(L"Private"), Kind::blocked_parent);
    denied = L"face.user.3";
    verify(path(L"Private"), Kind::occupied);
    denied = {};
    verify(path(L"Private"), Kind::missing_leaf);
    const auto junction = prefix / L"Link";
    fs::create_directory(junction);
    {
        const files::Handle mount(CreateFileW(junction.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
            OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
        require(mount && files::mount(mount.value, (root / L"unrelated").make_preferred().native()), "cannot mount fixture link");
    }
    verify(path(L"Link"), Kind::blocked_parent);
    verify({L"中文路径", L"Catalog", L"Link"}, Kind::occupied);
    verify({L"Another", L"Catalog", L"First", L"face.user.3"}, Kind::missing_parent);
    dirs.release();
    fs::rename(prefix / L"First", prefix / L"Retired");
    verify(path(L"First"), Kind::missing_parent);
    verify(path(L"Retired"), Kind::occupied);
    require(fs::is_empty(root / L"unrelated") && fs::file_size(prefix / L"Retired" / leaf.filename()) == 6, "foreign fixture changed");
    std::cout << "PASS shared parents, fresh file checks, Unicode, access errors, reparse, late folders, release\n";
    return 0;
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n'; return 1;
}
