// Run with the real game EXE; its code is mapped without execution.
#define WIN32_LEAN_AND_MEAN
#include "../src/native/session/source/GlobalFrameScope.hpp"
#include <iostream>
#include <stdexcept>
#include <vector>

using wmp::global_frame::Functions;
namespace {
void check(bool value, const char* message) {
    if (!value) throw std::runtime_error(message);
}

struct Prefab { int refs{1}; bool alive{true}; };
struct Manager {
    unsigned char pad[0x458]{};
    std::uint32_t frames{};
    std::vector<Prefab*> deferred;
};
struct Context { unsigned char pad[0x58]{}; Manager* manager{}; };
static_assert(offsetof(Manager, frames) == 0x458 && offsetof(Context, manager) == 0x58);
struct Trace { std::uint32_t before, during, after; int status; };
struct Fixture {
    Manager first, second;
    Context one{{}, &first}, two{{}, &second};
    Context* current{&one};
    Functions functions;
    unsigned context_reads{}, callbacks{};
    bool no_context{}, prefab_retained{};
    Prefab prefab;
    std::vector<Trace> traces;
};
Fixture* fixture{};

bool retain(Prefab& value) {
    if (!value.alive) return false;
    ++value.refs;
    return true;
}
void release(Manager& manager, Prefab& value) {
    check(value.alive && value.refs > 0, "release used a destroyed Prefab");
    if (--value.refs) return;
    if (manager.frames) {
        retain(value);
        manager.deferred.push_back(&value);
    } else value.alive = false;
}
void begin(void* address) { ++static_cast<Context*>(address)->manager->frames; }
void end(void* address) {
    auto& manager = *static_cast<Context*>(address)->manager;
    check(manager.frames > 0, "unbalanced EndGlobalFrame");
    if (--manager.frames) return;
    auto deferred = std::move(manager.deferred);
    manager.deferred.clear();
    for (auto* value : deferred) release(manager, *value);
}
int scoped(lua_State* state) {
    return wmp::global_frame::call(state, fixture->functions,
        []() -> void* {
            ++fixture->context_reads;
            return fixture->no_context ? nullptr : fixture->current;
        }, [](std::uint32_t before, std::uint32_t during, std::uint32_t after, int status) {
            fixture->traces.push_back({before, during, after, status});
        });
}
int normal(lua_State* state) {
    ++fixture->callbacks;
    check(fixture->current->manager->frames > 0, "callback had no global frame");
    lua_pushliteral(state, "result");
    lua_pushinteger(state, 17);
    return 2;
}
int failure(lua_State* state) {
    ++fixture->callbacks;
    lua_getglobal(state, "failure_object");
    return lua_error(state);
}
int nested(lua_State* state) {
    ++fixture->callbacks;
    lua_pushcfunction(state, scoped);
    lua_pushcfunction(state, normal);
    lua_call(state, 1, 2);
    return 2;
}
int setup(lua_State*) {
    ++fixture->callbacks;
    // BaseCreator.setup releases duplicate()'s refs=1 temporary before
    // PartsCreator.setup retains the same pointer for its _Prefab field.
    release(*fixture->current->manager, fixture->prefab);
    fixture->prefab_retained = retain(fixture->prefab);
    return 0;
}
void push_call(lua_State* state, lua_CFunction callback) {
    lua_settop(state, 0);
    lua_pushcfunction(state, scoped);
    lua_pushcfunction(state, callback);
}

void scope_tests() {
    auto* state = luaL_newstate();
    check(state != nullptr, "Lua state unavailable");
    Fixture f;
    fixture = &f;
    f.functions = {begin, end};
    push_call(state, normal);
    check(lua_pcall(state, 1, LUA_MULTRET, 0) == LUA_OK, "normal callback failed");
    check(lua_gettop(state) == 2 && std::string_view(lua_tostring(state, 1)) == "result"
        && lua_tointeger(state, 2) == 17, "callback results changed");
    check(f.first.frames == 0 && f.context_reads == 1 && f.traces.back().during == 1,
          "normal callback frame leaked");

    f.current = &f.two;
    push_call(state, normal);
    check(lua_pcall(state, 1, LUA_MULTRET, 0) == LUA_OK && f.context_reads == 2 && f.second.frames == 0,
          "context was cached across requests");

    lua_newtable(state);
    const auto error_object = lua_topointer(state, -1);
    lua_setglobal(state, "failure_object");
    push_call(state, failure);
    check(lua_pcall(state, 1, LUA_MULTRET, 0) == LUA_ERRRUN, "callback error swallowed");
    check(lua_topointer(state, -1) == error_object && f.second.frames == 0
        && f.traces.back().status == LUA_ERRRUN, "error object or EndGlobalFrame lost");

    f.traces.clear();
    push_call(state, nested);
    check(lua_pcall(state, 1, LUA_MULTRET, 0) == LUA_OK && lua_gettop(state) == 2,
          "nested callback failed");
    check(f.traces.size() == 2 && f.traces[0].before == 1 && f.traces[0].during == 2
        && f.traces[0].after == 1 && f.traces[1].after == 0, "nested global frames unbalanced");

    const auto callbacks = f.callbacks, reads = f.context_reads;
    f.functions = {};
    push_call(state, normal);
    check(lua_pcall(state, 1, LUA_MULTRET, 0) == LUA_OK && lua_isnil(state, 1)
        && f.callbacks == callbacks && f.context_reads == reads, "unresolved scope executed callback");
    f.functions = {begin, end};
    f.no_context = true;
    push_call(state, normal);
    check(lua_pcall(state, 1, LUA_MULTRET, 0) == LUA_OK && lua_isnil(state, 1)
        && f.callbacks == callbacks, "missing current SDK context executed callback");
    f.no_context = false;

    Prefab unscoped;
    release(f.first, unscoped);
    check(!unscoped.alive && !retain(unscoped), "frame-zero release-before-retain did not reproduce");
    push_call(state, setup);
    check(lua_pcall(state, 1, LUA_MULTRET, 0) == LUA_OK && f.prefab_retained && f.prefab.alive
        && f.prefab.refs == 1 && f.second.frames == 0 && f.second.deferred.empty(),
          "scope failed to preserve PartsCreator's native Prefab reference");
    release(f.second, f.prefab);
    check(!f.prefab.alive, "retiring Creator leaked Prefab");
    lua_close(state);
    std::cout << "Lua returns/errors/nesting/current context, unavailable scope, native release-before-retain passed\n";
}

void resolver_test(const wchar_t* path) {
    check(!wmp::global_frame::resolve(nullptr), "missing module resolved");
    const auto file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                  nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    check(file != INVALID_HANDLE_VALUE, "game EXE open failed");
    const auto mapping = CreateFileMappingW(file, nullptr, PAGE_READONLY | SEC_IMAGE_NO_EXECUTE, 0, 0, nullptr);
    check(mapping != nullptr, "game EXE image mapping failed");
    auto* image = static_cast<unsigned char*>(MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0));
    check(image != nullptr, "game EXE view failed");
    const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(image);
    const auto* nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(image + dos->e_lfanew);
    const auto& directory = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXCEPTION];
    auto* table = reinterpret_cast<PRUNTIME_FUNCTION>(image + directory.VirtualAddress);
    check(RtlAddFunctionTable(table, directory.Size / sizeof(RUNTIME_FUNCTION), reinterpret_cast<DWORD64>(image)),
          "fixture unwind table registration failed");
    const auto functions = wmp::global_frame::resolve(image);
    check(static_cast<bool>(functions), "real EXE signatures, unique entries or lock pairing failed");
    const auto base = reinterpret_cast<std::uintptr_t>(image);
    std::cout << "Real EXE unique resolver entries: begin RVA 0x" << std::hex
        << reinterpret_cast<std::uintptr_t>(functions.begin) - base << ", end RVA 0x"
        << reinterpret_cast<std::uintptr_t>(functions.end) - base << std::dec << '\n';
    check(RtlDeleteFunctionTable(table), "fixture unwind table removal failed");
    check(UnmapViewOfFile(image) && CloseHandle(mapping) && CloseHandle(file), "fixture image cleanup failed");
}
} // namespace

int wmain(int argc, wchar_t** argv) {
    try {
        check(argc == 2, "usage: native_global_frame.exe <MonsterHunterWilds.exe>");
        scope_tests();
        resolver_test(argv[1]);
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
