#pragma once
// Included within wmp::visibility. Only exact state-install witnesses are admitted.
inline bool exact_wrapper(lua_State* l, int object) {
    if (lua_type(l, object) != LUA_TUSERDATA || !lua_getmetatable(l, object)) return false;
    lua_rawget(l, lua_upvalueindex(5));
    const bool admitted = lua_isboolean(l, -1) && lua_toboolean(l, -1);
    lua_pop(l, 1);
    return admitted;
}
inline char array_witness_counter_key;
inline void count_array_witness(lua_State* l) {
    lua_rawgetp(l, LUA_REGISTRYINDEX, &array_witness_counter_key);
    const bool counted = lua_toboolean(l, -1) != 0; lua_pop(l, 1);
    if (!counted) {
        lua_pushboolean(l, true); lua_rawsetp(l, LUA_REGISTRYINDEX, &array_witness_counter_key);
        bump(counters.array_witnesses);
    }
}
inline void admit_array_wrapper(lua_State* l, const REFrameworkSDKData* a,
                                int sdk, int converter, int wrappers) {
    const int top = lua_gettop(l);
    // Optional support must never veto the already certified base wrapper.
    try {
        rawfield(l, sdk, "create_managed_array");
        if (!lua_iscfunction(l, -1) || !a->tdb->find_type) { lua_settop(l, top); return; }
        REFrameworkTDBHandle database{};
        bool ready{};
        const auto before = [&]() { database = a->functions->get_tdb(); return database != nullptr; };
        if (!memory_guard(before, &ready) || !ready) { lua_settop(l, top); return; }
        lua_pushliteral(l, "System.Object"); lua_pushinteger(l, 0);
        if (lua_pcall(l, 2, 1, 0) != LUA_OK) { lua_settop(l, top); return; }
        const int witness = lua_absindex(l, -1);
        if (lua_type(l, witness) != LUA_TUSERDATA || !lua_getmetatable(l, witness)) {
            lua_settop(l, top); return;
        }
        const int mt = lua_absindex(l, -1);
        lua_pushvalue(l, converter); lua_pushvalue(l, witness);
        if (lua_pcall(l, 1, 1, 0) != LUA_OK || lua_type(l, -1) != LUA_TLIGHTUSERDATA) {
            lua_settop(l, top); return;
        }
        void* pointer = lua_touserdata(l, -1);
        bool verified{};
        const auto operation = [&]() {
            if (!pointer || a->functions->get_tdb() != database) return false;
            const auto expected = a->tdb->find_type(database, "System.Array");
            if (!expected || a->tdb->get_type(database, a->type_definition->get_index(expected)) != expected
                || a->tdb->find_type_by_fqn(database, a->type_definition->get_fqn(expected)) != expected) return false;
            char name[32]{}; unsigned length{};
            if (a->type_definition->get_full_name(expected, name, sizeof(name), &length) != REFRAMEWORK_ERROR_NONE
                || length != sizeof("System.Array") - 1 || std::memcmp(name, "System.Array", length) != 0
                || !a->managed_object->is_managed_object(pointer)) return false;
            const auto actual = a->managed_object->get_type_definition(
                static_cast<REFrameworkManagedObjectHandle>(pointer));
            return actual && a->tdb->get_type(database, a->type_definition->get_index(actual)) == actual
                && a->tdb->find_type_by_fqn(database, a->type_definition->get_fqn(actual)) == actual
                && a->type_definition->is_derived_from(actual, expected)
                && a->functions->get_tdb() == database;
        };
        if (memory_guard(operation, &verified) && verified) {
            lua_pushvalue(l, mt); lua_pushboolean(l, true); lua_rawset(l, wrappers);
            count_array_witness(l);
        }
    } catch (...) {
        // SDK C callbacks may fail; no optional witness can disable base support.
    }
    lua_settop(l, top);
}
