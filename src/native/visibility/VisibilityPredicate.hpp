#pragma once
#include <reframework/API.h>
extern "C" {
#include <lua.h>
#include <lauxlib.h>
}
#include <cstring>
#include <algorithm>
#include <cstdlib>
#include <new>
#include <cstdint>
#include "NativeFaultBoundary.hpp"
#include "NativeCounters.hpp"
namespace wmp::visibility {
inline constexpr const char* schema = "wmp.visibility_predicate.v1";
static_assert(LUA_VERSION_NUM == 504 && sizeof(lua_Integer) == 8 && sizeof(void*) == 8);
inline bool available(const REFrameworkSDKData* a) noexcept {
    return a && a->functions && a->tdb && a->type_definition && a->managed_object
        && a->functions->get_tdb && a->functions->typeof_ && a->tdb->find_type_by_fqn
        && a->tdb->get_type && a->type_definition->get_index && a->type_definition->get_fqn
        && a->type_definition->get_full_name && a->type_definition->is_derived_from
        && a->managed_object->is_managed_object && a->managed_object->get_type_definition;
}
inline int unsupported(lua_State* l, const char* why) {
    lua_pushnil(l); lua_pushstring(l, why); return 2;
}
inline int query_unsupported(lua_State* l, const char* why, std::atomic<std::uint64_t>& detail) {
    bump(counters.unsupported); bump(detail); return unsupported(l, why);
}
inline int bind_unsupported(lua_State* l, const char* why, bool fault = false) {
    bump(counters.bind_unsupported);
    if (fault) bump(counters.bind_errors);
    return unsupported(l, why);
}
enum class Result { no, yes, missing_type, stale_database, native_failure };
inline Result observe(const REFrameworkSDKData* a, REFrameworkTDBHandle database, void* object,
                      REFrameworkTypeDefinitionHandle expected) noexcept {
    try {
        const auto operation = [=]() {
            if (a->functions->get_tdb() != database) return Result::stale_database;
            if (!object || !a->managed_object->is_managed_object(object)) return Result::no;
            const auto actual = a->managed_object->get_type_definition(static_cast<REFrameworkManagedObjectHandle>(object));
            if (!actual) return Result::missing_type;
            return a->type_definition->is_derived_from(actual, expected) ? Result::yes : Result::no;
        };
        Result value{};
        return memory_guard(operation, &value) ? value : Result::native_failure;
    } catch (...) { return Result::native_failure; }
}
inline void rawfield(lua_State* l, int table, const char* key) {
    table = lua_absindex(l, table); lua_pushstring(l, key); lua_rawget(l, table);
}
// Bind upvalues: API, original sdk table, to_ptr, managed callback, exact wrapper MT.
// Query adds immutable expected handle + current TDB; no actor/witness is retained.
inline bool current(lua_State* l) {
    lua_getglobal(l, "sdk");
    bool same = lua_rawequal(l, -1, lua_upvalueindex(2)) != 0; lua_pop(l, 1);
    rawfield(l, lua_upvalueindex(2), "to_ptr");
    same = same && lua_rawequal(l, -1, lua_upvalueindex(3)); lua_pop(l, 1);
    rawfield(l, lua_upvalueindex(2), "is_managed_object");
    same = same && lua_rawequal(l, -1, lua_upvalueindex(4)); lua_pop(l, 1);
    return same;
}
#include "ArrayWitness.inc.hpp"
inline int query(lua_State* l) {
    bump(counters.calls);
    if (lua_gettop(l) != 1) return query_unsupported(l, "argument_count", counters.unsupported_arguments);
    if (!current(l)) return query_unsupported(l, "sdk_callbacks_changed", counters.unsupported_callbacks);
    if (!exact_wrapper(l, 1))
        return query_unsupported(l, "wrapper_not_supported", counters.unsupported_wrapper);
    lua_pushvalue(l, lua_upvalueindex(3)); lua_pushvalue(l, 1);
    if (lua_pcall(l, 1, 1, 0) != LUA_OK) { bump(counters.errors); return lua_error(l); }
    if (lua_type(l, -1) != LUA_TLIGHTUSERDATA) {
        bump(counters.errors);
        return luaL_error(l, "visibility_public: converter did not return a pointer");
    }
    auto* object = lua_touserdata(l, -1); lua_pop(l, 1);
    const auto* a = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
    const auto expected = static_cast<REFrameworkTypeDefinitionHandle>(lua_touserdata(l, lua_upvalueindex(6)));
    const auto database = static_cast<REFrameworkTDBHandle>(lua_touserdata(l, lua_upvalueindex(7)));
    bump(counters.native_queries);
    const auto result = observe(a, database, object, expected);
    if (result == Result::missing_type) {
        bump(counters.errors); return luaL_error(l, "visibility_public: attempt to index a nil type definition");
    }
    if (result == Result::stale_database) {
        bump(counters.errors); return luaL_error(l, "visibility_public: bound TDB changed");
    }
    if (result == Result::native_failure) {
        bump(counters.errors); return luaL_error(l, "visibility_public: native metadata query failed");
    }
    bump(counters.supported);
    lua_pushboolean(l, result == Result::yes); return 1;
}
#include "MetadataLookup.inc.hpp"
inline int bind(lua_State* l) {
    bump(counters.binds);
    if (lua_gettop(l) != 2 || !lua_isinteger(l, 1) || lua_type(l, 2) != LUA_TSTRING)
        return bind_unsupported(l, "binding_arguments");
    if (!current(l)) return bind_unsupported(l, "sdk_callbacks_changed");
    const auto hash = lua_tointeger(l, 1);
    std::size_t length{}; const auto* name = lua_tolstring(l, 2, &length);
    if (hash < 0 || hash > UINT32_MAX || !length || length > 1023 || std::memchr(name, 0, length))
        return bind_unsupported(l, "type_key_unsupported");
    const auto* a = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
    REFrameworkTDBHandle database{};
    REFrameworkTypeDefinitionHandle expected{};
    bool matched{}, failed{};
    auto batch = metadata_lookup(l);
    try {
        const auto operation = [&]() {
            database = a->functions->get_tdb();
            if (!database) return false;
            expected = MetadataLookup::lookup(batch, a, database, static_cast<unsigned>(hash));
            if (!expected || a->type_definition->get_fqn(expected) != static_cast<unsigned>(hash)) return false;
            char full[1024]{}; unsigned size{};
            return a->type_definition->get_full_name(expected, full, sizeof(full), &size) == REFRAMEWORK_ERROR_NONE
                && size == length && std::memcmp(full, name, length) == 0
                && a->tdb->get_type(database, a->type_definition->get_index(expected)) == expected
                && a->functions->get_tdb() == database;
        };
        failed = !memory_guard(operation, &matched);
    } catch (...) { failed = true; }
    if (failed) return bind_unsupported(l, "type_resolution_failed", true);
    if (!matched) return bind_unsupported(l, "type_not_resolved_exactly");
    for (int i = 1; i <= 5; ++i) lua_pushvalue(l, lua_upvalueindex(i));
    lua_pushlightuserdata(l, expected); lua_pushlightuserdata(l, database);
    lua_pushcclosure(l, query, 7); bump(counters.bound); return 1;
}
#include "FieldKey.inc.hpp"
// 临时绑定器只在受保护的同步回调中有效。查询闭包仍只复制原有五个上值。
// 无论正常返回还是 Lua 抛错，都在这里释放数组，不等下次 Lua 回收。
inline int with_metadata(lua_State* l) {
    if (lua_gettop(l) != 3 || !lua_isfunction(l, 3)
        || !lua_rawequal(l, 1, lua_upvalueindex(1)) || !lua_rawequal(l, 2, lua_upvalueindex(2))
        || lua_tocfunction(l, 1) != bind || lua_tocfunction(l, 2) != field_key::bind) return 0;
    auto batch = ::new (lua_newuserdatauv(l, sizeof(MetadataLookup), 0)) MetadataLookup{};
    lua_pushvalue(l, 3);
    for (int source = 1; source <= 2; ++source) {
        for (int i = 1; i <= 5; ++i) if (!lua_getupvalue(l, source, i)) return 0;
        lua_pushvalue(l, 4);
        lua_pushcclosure(l, source == 1 ? bind : field_key::bind, 6);
    }
    const int status = lua_pcall(l, 2, 1, 0);
    batch->close();
    if (status != LUA_OK) return lua_error(l);
    return 1;
}
// Called at state creation, before autorun/instrumentation can replace SDK callbacks.
// A temporary System.Type is a metadata-only exact ManagedObject wrapper witness.
inline bool install(lua_State* l, const REFrameworkSDKData* a) {
    const int top = lua_gettop(l);
    if (!available(a)) return false;
    lua_getglobal(l, "sdk");
    if (!lua_istable(l, -1)) { lua_settop(l, top); return false; }
    const int sdk = lua_absindex(l, -1);
    rawfield(l, sdk, "to_ptr"); rawfield(l, sdk, "is_managed_object"); rawfield(l, sdk, "typeof");
    if (!lua_iscfunction(l, -1) || !lua_iscfunction(l, -2) || !lua_iscfunction(l, -3)) {
        lua_settop(l, top); return false;
    }
    lua_pushliteral(l, "System.Object");
    if (lua_pcall(l, 1, 1, 0) != LUA_OK) return lua_error(l), false;
    const int witness = lua_absindex(l, -1);
    if (lua_type(l, witness) != LUA_TUSERDATA || !lua_getmetatable(l, witness)) {
        lua_settop(l, top); return false;
    }
    const int mt = lua_absindex(l, -1);
    lua_pushvalue(l, sdk + 1); lua_pushvalue(l, witness);
    if (lua_pcall(l, 1, 1, 0) != LUA_OK) return lua_error(l), false;
    bool verified{};
    if (lua_type(l, -1) == LUA_TLIGHTUSERDATA) {
        const auto pointer = lua_touserdata(l, -1);
        try {
            const auto operation = [&]() {
                return pointer && static_cast<void*>(a->functions->typeof_("System.Object")) == pointer
                    && a->managed_object->is_managed_object(pointer);
            };
            if (!memory_guard(operation, &verified)) verified = false;
        } catch (...) { verified = false; }
    }
    lua_pop(l, 1);
    if (!verified) { lua_settop(l, top); return false; }
    lua_createtable(l, 0, 2);
    const int wrappers = lua_absindex(l, -1);
    lua_pushvalue(l, mt); lua_pushboolean(l, true); lua_rawset(l, wrappers);
    admit_array_wrapper(l, a, sdk, sdk + 1, wrappers);
    lua_createtable(l, 0, 3);
    lua_pushstring(l, schema); lua_setfield(l, -2, "schema");
    lua_pushlightuserdata(l, const_cast<REFrameworkSDKData*>(a));
    lua_pushvalue(l, sdk); lua_pushvalue(l, sdk + 1); lua_pushvalue(l, sdk + 2); lua_pushvalue(l, wrappers);
    lua_pushcclosure(l, bind, 5); lua_setfield(l, -2, "bind");
    lua_pushcfunction(l, snapshot); lua_setfield(l, -2, "snapshot");
    if (field_key::available(a)) {
        lua_pushlightuserdata(l, const_cast<REFrameworkSDKData*>(a));
        lua_pushvalue(l, sdk); lua_pushvalue(l, sdk + 1); lua_pushvalue(l, sdk + 2); lua_pushvalue(l, wrappers);
        lua_pushcclosure(l, field_key::bind, 5); lua_setfield(l, -2, "bind_field_key");
        lua_pushcfunction(l, field_key::snapshot); lua_setfield(l, -2, "snapshot_field_keys");
        lua_getfield(l, -1, "bind"); lua_getfield(l, -2, "bind_field_key");
        lua_pushcclosure(l, with_metadata, 2); lua_setfield(l, -2, "with_metadata");
    }
    lua_setglobal(l, "wmp_visibility_predicate_v1");
    bump(counters.registrations);
    lua_settop(l, top); return true;
}
}
