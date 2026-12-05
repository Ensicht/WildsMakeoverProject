#pragma once
#include <atomic>
#include <cstdint>

namespace wmp::visibility {
inline constexpr std::uint64_t counter_limit = INT64_MAX;
static_assert(std::atomic<std::uint64_t>::is_always_lock_free);
struct Counters {
    std::atomic<std::uint64_t> calls{}, supported{}, unsupported{}, errors{}, native_queries{};
    std::atomic<std::uint64_t> unsupported_arguments{}, unsupported_callbacks{}, unsupported_wrapper{};
    std::atomic<std::uint64_t> binds{}, bound{}, bind_unsupported{}, bind_errors{}, registrations{};
    std::atomic<std::uint64_t> array_witnesses{};
};
inline Counters counters;
inline void bump(std::atomic<std::uint64_t>& counter) noexcept {
    auto value = counter.load(std::memory_order_relaxed);
    while (value < counter_limit && !counter.compare_exchange_weak(value, value + 1,
        std::memory_order_relaxed, std::memory_order_relaxed)) {}
}
// All counter storage is plugin-lifetime scalars; no reset or per-state actor data.
inline int snapshot(lua_State* l) {
    if (lua_gettop(l) != 0) return luaL_error(l, "visibility_public: snapshot takes no arguments");
    struct Value { const char* name; std::uint64_t value; };
    const Value values[] = {
#define WMP_READ_COUNTER(name) {#name, counters.name.load(std::memory_order_relaxed)}
        WMP_READ_COUNTER(calls), WMP_READ_COUNTER(supported), WMP_READ_COUNTER(unsupported),
        WMP_READ_COUNTER(errors), WMP_READ_COUNTER(native_queries),
        WMP_READ_COUNTER(unsupported_arguments), WMP_READ_COUNTER(unsupported_callbacks),
        WMP_READ_COUNTER(unsupported_wrapper), WMP_READ_COUNTER(binds), WMP_READ_COUNTER(bound),
        WMP_READ_COUNTER(bind_unsupported), WMP_READ_COUNTER(bind_errors), WMP_READ_COUNTER(registrations),
        WMP_READ_COUNTER(array_witnesses)
#undef WMP_READ_COUNTER
    };
    bool saturated = false;
    lua_createtable(l, 0, 21);
    for (const auto& value : values) {
        lua_pushinteger(l, static_cast<lua_Integer>(value.value)); lua_setfield(l, -2, value.name);
        saturated = saturated || value.value == counter_limit;
    }
    lua_pushliteral(l, "wmp.visibility_predicate.counters.v1"); lua_setfield(l, -2, "schema");
    lua_pushliteral(l, "plugin_lifetime_all_lua_states"); lua_setfield(l, -2, "scope");
    lua_pushboolean(l, false); lua_setfield(l, -2, "resettable");
    lua_pushboolean(l, false); lua_setfield(l, -2, "coherent");
    lua_pushboolean(l, saturated); lua_setfield(l, -2, "saturated");
    lua_pushinteger(l, static_cast<lua_Integer>(counter_limit)); lua_setfield(l, -2, "limit");
    lua_pushliteral(l, "metadata_admission_not_actors_once_per_lua_state");
    lua_setfield(l, -2, "array_witnesses_scope");
    return 1;
}
}
