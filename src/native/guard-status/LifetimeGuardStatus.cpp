#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <lua.hpp>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cwchar>

namespace {
constexpr wchar_t path[] = L"reframework\\plugins\\DStorageFileLifetimeGuard.dll";
constexpr std::uint32_t stats_abi = 9;

// ABI 9 records from LifetimeGuard's public statistics exports.
struct GuardStats {
    std::uint32_t version, install_state;
    std::uint64_t guarded_requests, completed_requests, active_leases, deferred_closes,
        replayed_closes, unpaired_requests, registry_collisions;
};
struct LoadingStats {
    std::uint32_t version, lifecycle, active, requires_fade_in, end_seen, saw_loading;
    std::uint64_t generation;
};
struct RetryStats {
    std::uint64_t receipts, queued, recovered, failed, cancelled, capacity_rejected,
        wake_failed, resident;
};
static_assert(sizeof(GuardStats) == 64 && sizeof(LoadingStats) == 32 && sizeof(RetryStats) == 64);

template <class Function, class... Args>
bool read(HMODULE source, const char* name, Args... args) noexcept {
    const auto address = GetProcAddress(source, name);
    if (!address) return false;
    Function getter{};
    static_assert(sizeof(getter) == sizeof(address));
    std::memcpy(&getter, &address, sizeof(getter));
    __try { return getter(args...); }
    __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}

void number(lua_State* state, const char* name, std::uint64_t value) {
    if (value <= LUA_MAXINTEGER) {
        lua_pushinteger(state, static_cast<lua_Integer>(value));
        lua_setfield(state, -2, name);
    }
}
void flag(lua_State* state, const char* name, bool value) {
    lua_pushboolean(state, value);
    lua_setfield(state, -2, name);
}
}

extern "C" __declspec(dllexport) int wmp_lifetimeguard_external_status(lua_State* state) {
    if (lua_gettop(state) != 0) return 0;
    wchar_t full[4096]{};
    // Resolve against the running game, even if a launcher changed the working directory.
    constexpr DWORD capacity = static_cast<DWORD>(sizeof(full) / sizeof(full[0]));
    const auto length = GetModuleFileNameW(nullptr, full, capacity);
    if (!length || length >= capacity) return 0;
    auto* slash = std::wcsrchr(full, L'\\');
    if (!slash || static_cast<std::size_t>(slash + 1 - full) + sizeof(path) / sizeof(path[0]) > capacity)
        return 0;
    std::memcpy(slash + 1, path, sizeof(path));

    HMODULE module{};
    // Hold an already loaded module only for the readback. This never loads a
    // provider, starts protection, or reads a previous process's diagnostics.
    const bool loaded = GetModuleHandleExW(0, full, &module) != FALSE;
    if (!loaded) {
        const auto attributes = GetFileAttributesW(full);
        if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY)) return 0;
    }

    GuardStats guard{};
    LoadingStats loading{};
    RetryStats retry{};
    std::uint32_t retry_state{};
    const bool got_guard = loaded && read<bool (*)(GuardStats*, std::size_t)>(
        module, "dstorage_file_lifetime_guard_get_stats", &guard, sizeof(guard));
    const bool valid = got_guard && guard.version == stats_abi;
    const bool got_loading = valid && read<bool (*)(LoadingStats*, std::size_t)>(
        module, "dstorage_file_lifetime_guard_get_loading_stats", &loading, sizeof(loading))
        && loading.version == stats_abi;
    const bool got_retry = valid && read<bool (*)(RetryStats*, std::size_t, std::uint32_t*)>(
        module, "dstorage_file_lifetime_guard_get_texture_retry_stats", &retry, sizeof(retry), &retry_state);
    if (loaded) FreeLibrary(module);

    lua_createtable(state, 0, 15);
    flag(state, "loaded", loaded);
    flag(state, "available", valid);
    if (got_guard) number(state, "stats_abi", guard.version);
    if (valid) {
        number(state, "file_state", guard.install_state);
        number(state, "active_leases", guard.active_leases);
        number(state, "guarded_requests", guard.guarded_requests);
        number(state, "completed_requests", guard.completed_requests);
        number(state, "deferred_closes", guard.deferred_closes);
    }
    if (got_loading) {
        // Environment start, one matching end, and the five stable-context flags.
        flag(state, "lifecycle_available", (loading.lifecycle & 1) != 0
            && (loading.lifecycle & 6) != 0 && (loading.lifecycle & 0xf8) == 0xf8);
        flag(state, "loading", loading.active != 0);
        number(state, "loading_generation", loading.generation);
    }
    if (got_retry) {
        number(state, "retry_state", retry_state);
        number(state, "retry_queued", retry.queued);
        number(state, "retry_recovered", retry.recovered);
        number(state, "retry_failed", retry.failed);
    }
    return 1;
}
