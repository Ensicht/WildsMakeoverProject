#define NOMINMAX
#include <windows.h>
#include "StockGate.hpp"
#include "ControlEpoch.hpp"
#include "FaceOwners.hpp"
#include "../resolver/resolver.hpp"
#include "lua_frame.hpp"
#include "memory.hpp"
extern "C" {
#include <reframework/API.h>
#include <lua.h>
}
#include <array>
#include <bit>
#include <cstring>
#include <memory>
#include <optional>
#include <span>

namespace {
namespace f = wmp::stock_face;
bool copy_read(f::Address p, void* out, std::size_t n) noexcept {
    __try { std::memcpy(out, reinterpret_cast<const void*>(p), n); return true; }
    __except(EXCEPTION_EXECUTE_HANDLER) { return false; }
}
class ProcessMemory final : public f::Memory {
public:
    bool range(f::Address p, std::size_t n, f::Access access) const noexcept override {
        if (!p || !n || n > UINTPTR_MAX - p) return false;
        MEMORY_BASIC_INFORMATION info{};
        if (!VirtualQuery(reinterpret_cast<const void*>(p), &info, sizeof(info))
            || info.State != MEM_COMMIT || (info.Protect & (PAGE_GUARD | PAGE_NOACCESS))) return false;
        const auto base = reinterpret_cast<f::Address>(info.BaseAddress);
        if (p < base || p - base >= info.RegionSize || n > info.RegionSize - (p - base)) return false;
        const DWORD mode = info.Protect & 0xff;
        const bool readable = mode == PAGE_READONLY || mode == PAGE_READWRITE || mode == PAGE_WRITECOPY
            || mode == PAGE_EXECUTE_READ || mode == PAGE_EXECUTE_READWRITE || mode == PAGE_EXECUTE_WRITECOPY;
        const bool writable = mode == PAGE_READWRITE || mode == PAGE_WRITECOPY
            || mode == PAGE_EXECUTE_READWRITE || mode == PAGE_EXECUTE_WRITECOPY;
        const bool executable = mode == PAGE_EXECUTE || mode == PAGE_EXECUTE_READ
            || mode == PAGE_EXECUTE_READWRITE || mode == PAGE_EXECUTE_WRITECOPY;
        switch (access) {
        case f::Access::read: return readable;
        case f::Access::data: return readable && writable && !executable;
        case f::Access::code: return executable;
        case f::Access::constant: return readable && !writable && !executable;
        }
        return false;
    }
    bool read(f::Address p, std::span<std::byte> out) const noexcept override {
        return range(p, out.size(), f::Access::read) && copy_read(p, out.data(), out.size());
    }
    std::optional<f::Module> module(f::Address p) const noexcept override {
        HMODULE mod{};
        if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
            reinterpret_cast<LPCWSTR>(p), &mod)) return {};
        const auto base = reinterpret_cast<f::Address>(mod);
        IMAGE_DOS_HEADER dos{};
        IMAGE_NT_HEADERS64 pe{};
        if (!range(base, sizeof(dos), f::Access::read) || !copy_read(base, &dos, sizeof(dos))
            || dos.e_magic != IMAGE_DOS_SIGNATURE || dos.e_lfanew < 0 || dos.e_lfanew > 4096
            || !range(base + dos.e_lfanew, sizeof(pe), f::Access::read)
            || !copy_read(base + dos.e_lfanew, &pe, sizeof(pe)) || pe.Signature != IMAGE_NT_SIGNATURE
            || pe.OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC
            || !pe.OptionalHeader.SizeOfImage || pe.OptionalHeader.SizeOfImage > UINTPTR_MAX - base
            || p < base || p - base >= pe.OptionalHeader.SizeOfImage) return {};
        return f::Module{base, pe.OptionalHeader.SizeOfImage};
    }
};
ProcessMemory memory;
std::unique_ptr<f::Resolver> resolver;
f::Slot slot(const f::Capture& c) { return {c.receiver, c.location, c.original, c.entry, c.thunk}; }
struct CaptureAccess {
    bool current(const f::Capture& c, f::Address expected) {
        return resolver && resolver->revalidate(slot(c), expected);
    }
    bool exchange(const f::Capture& c, f::Address expected, f::Address next) {
        if (!current(c, expected) || c.location % alignof(void*)
            || !memory.range(c.location, sizeof(void*), f::Access::data)) return false;
        return reinterpret_cast<f::Address>(InterlockedCompareExchangePointer(
            reinterpret_cast<void* volatile*>(c.location), reinterpret_cast<void*>(next),
            reinterpret_cast<void*>(expected))) == expected;
    }
} capture_access;
void dispatch(void*);
f::Gate<CaptureAccess> gate(capture_access, dispatch);
std::mutex control_mutex;
f::ControlEpoch epoch;
f::FaceOwners face_owners;
void state_destroyed(lua_State* state) {
    std::lock_guard lock(control_mutex);
    epoch.destroy(); // Old main reset handlers have not run yet.
    face_owners.destroyed(state);
    gate.end_epoch();
}
void state_created(lua_State* state) {
    std::lock_guard lock(control_mutex);
    epoch.created();
    face_owners.created(state);
}

void dispatch(void* arguments) {
    // This is the original post's borrowed union_args** ABI. The validated
    // native DoCall supplies live arguments; no VM/SDK/page probe runs here.
    const auto values = *static_cast<const f::Address* const*>(arguments);
    const auto decision = gate.decide(values[1]);
    if (decision.allow && decision.original) decision.original(arguments);
}
bool ready() {
    if (resolver) return resolver->supported();
    HMODULE dependency{};
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_PIN, L"BoneSystem.dll", &dependency)) return false;
    const auto base = reinterpret_cast<f::Address>(dependency);
    const auto mod = memory.module(base);
    if (!mod) return false;
    resolver = std::make_unique<f::Resolver>(memory, *mod);
    return resolver->supported();
}
std::int64_t execute(const hc_binding_frame::Scalars& a) {
    if (a[1] > 6 || a[4] > 1 || a[5] || a[6]) return -1;
    const auto op = a[1];
    if (op == 5) {
        const auto s = gate.snapshot();
        switch (a[2]) {
        case 0: return static_cast<std::int64_t>(s.records);
        case 1: return static_cast<std::int64_t>(s.intercepted);
        case 2: return static_cast<std::int64_t>(s.forwarded);
        case 3: return static_cast<std::int64_t>(s.culled);
        case 4: return static_cast<std::int64_t>(s.conflicts);
        case 5: return static_cast<std::int64_t>(s.restored);
        case 6: return static_cast<std::int64_t>(s.forgotten);
        default: return -1;
        }
    }
    if (op == 4) return static_cast<int>(gate.close());
    if (!ready()) return 0;
    if (!op) return 1;
    if (!a[2] || !a[3]) return -1;
    if (op == 2) return static_cast<int>(gate.allow(a[2], a[3], a[4] != 0));
    if (op == 3) return static_cast<int>(gate.detach(a[2], a[3]));
    if (op == 6) return static_cast<int>(gate.forget_retired(a[2], a[3]));
    const auto found = resolver->discover(a[2]);
    if (!found) return 0;
    const auto& s = *found;
    return static_cast<int>(gate.attach({s.receiver, s.capture_address, s.original, s.entry, s.thunk},
        a[3], a[4] != 0));
}
}
extern "C" __declspec(dllexport) int wmp_npc_face_gate_control(lua_State* state) {
    hc_probe::Memory frame_memory;
    hc_binding_frame::Frame frame(frame_memory);
    if (!frame.parse(state)) return 0;
    std::int64_t result = -1;
    try {
        std::lock_guard lock(control_mutex);
        if (frame.path().empty() && epoch.admit(state)) result = execute(frame.args());
    } catch (...) {}
    return frame.finish(result);
}
// A complete set uses fixed little-endian pairs of positive identities.
extern "C" __declspec(dllexport) int wmp_sks_publish_face_owners(lua_State* state) {
    static_assert(LUA_VERSION_NUM == 504 && std::endian::native == std::endian::little);
    static_assert(sizeof(f::FaceIdentity) == 2 * sizeof(std::uint64_t));
    bool accepted = false;
    try {
        std::size_t bytes{};
        const char* data = lua_gettop(state) == 1 && lua_type(state, 1) == LUA_TSTRING
            ? lua_tolstring(state, 1, &bytes) : nullptr;
        if (data && bytes % sizeof(f::FaceIdentity) == 0
            && bytes / sizeof(f::FaceIdentity) <= f::FaceOwners::capacity) {
            std::array<f::FaceIdentity, f::FaceOwners::capacity> entries;
            std::memcpy(entries.data(), data, bytes);
            accepted = face_owners.publish(state, {entries.data(), bytes / sizeof(f::FaceIdentity)});
        }
    } catch (...) {}
    lua_pushboolean(state, accepted);
    return 1;
}

extern "C" __declspec(dllexport) int wmp_bone_query_face_owners(lua_State* state) {
    try {
        const int args = lua_gettop(state);
        if (args == 0) {
            const auto data = face_owners.snapshot();
            lua_pushinteger(state, data.revision);
            lua_pushinteger(state, static_cast<lua_Integer>(data.entries));
            return 2;
        }
        if (args == 2 && lua_isinteger(state, 1) && lua_isinteger(state, 2)) {
            const auto source = lua_tointeger(state, 1);
            const auto mesh = lua_tointeger(state, 2);
            const bool owns = source > 0 && mesh > 0 && face_owners.contains({
                static_cast<std::uint64_t>(source), static_cast<std::uint64_t>(mesh)});
            lua_pushboolean(state, owns);
            return 1;
        }
    } catch (...) {}
    return 0;
}

extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* v) {
    v->major = REFRAMEWORK_PLUGIN_VERSION_MAJOR;
    v->minor = REFRAMEWORK_PLUGIN_VERSION_MINOR;
    v->patch = REFRAMEWORK_PLUGIN_VERSION_PATCH;
    v->game_name = nullptr;
}
extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* p) {
    return p && p->version && p->version->major == REFRAMEWORK_PLUGIN_VERSION_MAJOR
        && p->functions && p->functions->on_lua_state_destroyed
        && p->functions->on_lua_state_created
        && p->functions->on_lua_state_destroyed(state_destroyed)
        && p->functions->on_lua_state_created(state_created);
}
