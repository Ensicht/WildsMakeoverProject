#include <windows.h>
#include <bcrypt.h>
#include <cstdio>
#include <vector>
#include <string>
#include <cstddef>
#include <reframework/API.h>
#include "native_vm.hpp"

static const REFrameworkPluginFunctions *api = nullptr;
static constexpr char expected_hash[] =
    "4f0bd2768f8eb081da1f83a24c2b7d4bf1f69636857b9d3444b275a8014c20f4";
static_assert(offsetof(REFrameworkPluginFunctions, create_script_state) == 0x68);
static_assert(offsetof(REFrameworkPluginInitializeParam, functions) == 0x10);

// Pair the host Lua lock on every return path; this adapter runs only at startup.
struct LuaLock {
    LuaLock() {
        api->lock_lua();
    }
    ~LuaLock() {
        api->unlock_lua();
    }
};

// Private entry points are accepted only when loaded bytes match the pinned file.
static bool same_entry_bytes(uintptr_t base, const wchar_t *path) {
    HANDLE file =
        CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
    if (file == INVALID_HANDLE_VALUE)
        return false;
    unsigned char header[4096]{};
    DWORD count = 0;
    bool ok = ReadFile(file, header, sizeof(header), &count, nullptr) && count == sizeof(header);
    auto dos = reinterpret_cast<const IMAGE_DOS_HEADER *>(header);
    ok = ok && dos->e_magic == IMAGE_DOS_SIGNATURE && dos->e_lfanew > 0 &&
         static_cast<size_t>(dos->e_lfanew) + sizeof(IMAGE_NT_HEADERS64) < sizeof(header);
    if (!ok) {
        CloseHandle(file);
        return false;
    }
    auto nt = reinterpret_cast<const IMAGE_NT_HEADERS64 *>(header + dos->e_lfanew);
    auto sections = IMAGE_FIRST_SECTION(nt);
    auto section_end =
        reinterpret_cast<const unsigned char *>(sections + nt->FileHeader.NumberOfSections);
    ok = nt->Signature == IMAGE_NT_SIGNATURE &&
         nt->FileHeader.Machine == IMAGE_FILE_MACHINE_AMD64 &&
         section_end <= header + sizeof(header) &&
         nt->OptionalHeader.SizeOfImage > stock_vm::state_rva + 8;
    for (auto rva : {uintptr_t(0x60d0), stock_vm::load_rva, stock_vm::pcall_rva,
                     stock_vm::settop_rva, stock_vm::index_rva}) {
        if (!ok)
            break;
        bool found = false;
        for (unsigned i = 0; i < nt->FileHeader.NumberOfSections; ++i) {
            const auto &section = sections[i];
            if (rva < section.VirtualAddress ||
                rva - section.VirtualAddress + 32 > section.SizeOfRawData)
                continue;
            DWORD offset =
                section.PointerToRawData + static_cast<DWORD>(rva - section.VirtualAddress);
            unsigned char expected[32];
            auto memory = reinterpret_cast<void *>(base + rva);
            found = SetFilePointer(file, offset, nullptr, FILE_BEGIN) != INVALID_SET_FILE_POINTER &&
                    ReadFile(file, expected, sizeof(expected), &count, nullptr) &&
                    count == sizeof(expected) && stock_vm::readable(memory, sizeof(expected)) &&
                    std::memcmp(memory, expected, sizeof(expected)) == 0;
            break;
        }
        ok = found;
    }
    CloseHandle(file);
    return ok;
}

static bool hash_file(const wchar_t *path, std::string &result) {
    HANDLE file =
        CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
    if (file == INVALID_HANDLE_VALUE)
        return false;
    BCRYPT_ALG_HANDLE algorithm{};
    BCRYPT_HASH_HANDLE hash{};
    bool ok = BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) >= 0;
    if (ok)
        ok = BCryptCreateHash(algorithm, &hash, nullptr, 0, nullptr, 0, 0) >= 0;
    unsigned char buffer[16384], digest[32];
    DWORD count = 0;
    while (ok) {
        if (!ReadFile(file, buffer, sizeof(buffer), &count, nullptr)) {
            ok = false;
            break;
        }
        if (!count)
            break;
        ok = BCryptHashData(hash, buffer, count, 0) >= 0;
    }
    if (ok)
        ok = BCryptFinishHash(hash, digest, sizeof(digest), 0) >= 0;
    if (hash)
        BCryptDestroyHash(hash);
    if (algorithm)
        BCryptCloseAlgorithmProvider(algorithm, 0);
    CloseHandle(file);
    if (ok) {
        char hex[65];
        for (int i = 0; i < 32; ++i)
            std::snprintf(hex + i * 2, 3, "%02x", digest[i]);
        result = hex;
    }
    return ok;
}

extern "C" __declspec(dllexport) void
reframework_plugin_required_version(REFrameworkPluginVersion *v) {
    v->major = 1;
    v->minor = 15;
    v->patch = 0;
    v->game_name = nullptr;
}

extern "C" __declspec(dllexport) bool
reframework_plugin_initialize(const REFrameworkPluginInitializeParam *param) {
    if (!param || !param->functions)
        return false;
    api = param->functions;
    api->log_info("[WMPBoneSystemBridge] loaded; startup-only bridge, no frame/lifecycle hooks");
    return true;
}

// The host supplies the registrar. No Lua state or game object survives this call.
// 入口随原生桥一起构建。旧的散装入口即使还在磁盘上也不再读取。
static constexpr unsigned char bootstrap[] = {
#include "WMPPrivateBootstrap.inc"
};

extern "C" __declspec(dllexport) const char *wmp_bonesystem_dispatch_checked(
    lua_State *main_state, bool (*prepare)(lua_State *)) noexcept try {
    if (!api) return "bonesystem_bridge_not_initialized";
    HMODULE module = GetModuleHandleW(L"BoneSystem.dll");
    if (!module) return "bonesystem_not_loaded";
    wchar_t path[32768]{};
    std::string hash;
    auto length = GetModuleFileNameW(module, path, 32768);
    if (!length || length >= 32768 || !hash_file(path, hash))
        return "bonesystem_file_unreadable";
    // These private entry points only belong to the verified upstream binary.
    if (hash != expected_hash) return "bonesystem_host_incompatible";
    auto base = reinterpret_cast<uintptr_t>(module);
    if (!same_entry_bytes(base, path)) return "bonesystem_entry_mismatch";
    auto slot = reinterpret_cast<void *>(base + stock_vm::state_rva);
    if (!stock_vm::readable(slot, sizeof(void *))) return "bonesystem_state_unavailable";

    std::string error;
    {
        LuaLock lock;
        void *state = stock_vm::read<void *>(slot, 0);
        if (!state || state == main_state) return "bonesystem_state_unavailable";
        if (stock_vm::top(state) < 0 || !prepare || !prepare(static_cast<lua_State *>(state)))
            return "bonesystem_private_registration_failed";
        if (!stock_vm::run(base, state, reinterpret_cast<const char *>(bootstrap),
                           sizeof(bootstrap), true, error)) {
            api->log_error("[WMPBoneSystemBridge] bootstrap failed: %s", error.c_str());
            return "bonesystem_private_start_failed";
        }
    }
    api->log_info("[WMPBoneSystemBridge] ready: original closures attached in BoneSystem private state");
    return nullptr;
} catch (...) {
    return "bonesystem_bridge_exception";
}

// Older hosts expect a Lua result count, including during an uninstall handshake.
extern "C" __declspec(dllexport) int wmp_bonesystem_dispatch(lua_State *state, bool (*prepare)(lua_State *)) {
    const auto reason = wmp_bonesystem_dispatch_checked(state, prepare);
    if (api && reason) api->log_error("[WMPBoneSystemBridge] failed: %s", reason);
    return 0;
}
