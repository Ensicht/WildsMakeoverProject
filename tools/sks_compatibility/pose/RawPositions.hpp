#pragma once
#include "PortableVoidSetter.hpp"

namespace sks::raw_positions {
using portable_void_setter::exact_type;
inline constexpr std::size_t max_parameters = 201;

inline REFrameworkMethodHandle resolve(const REFrameworkSDKData* api) {
    const auto database = api->functions->get_tdb();
    const auto joint = database ? api->tdb->find_type(database, "via.Joint") : nullptr;
    if (!exact_type(api, joint, "via.Joint") || !api->type_definition->get_valuetype_size)
        return nullptr;
    constexpr auto name = "get_LocalPosition";
    const auto method = api->type_definition->find_method(joint, name);
    if (!method || api->method->is_static(method) || api->method->get_declaring_type(method) != joint
        || api->method->get_num_params(method) != 0) return nullptr;
    const auto actual = api->method->get_name(method);
    const auto type = api->method->get_return_type(method);
    if (!actual || std::strcmp(actual, name) || !exact_type(api, type, "via.vec3")
        || !api->type_definition->is_valuetype(type)) return nullptr;
    const auto size = api->type_definition->get_valuetype_size(type);
    return size == 12 || size == 16 ? method : nullptr;
}

struct Sample {
    void* joint;
    lua_Integer key;
    float z;
};

inline bool plain_table(lua_State* state, int index) {
    if (lua_type(state, index) != LUA_TTABLE) return false;
    if (!lua_getmetatable(state, index)) return true;
    lua_pop(state, 1);
    return false;
}

inline bool validate(lua_State* state, std::array<Sample, max_parameters>& samples, std::size_t count) {
    for (std::size_t i = 0; i < count; ++i) {
        lua_rawgeti(state, 2, static_cast<lua_Integer>(i + 1));
        const auto address = lua_isinteger(state, -1) ? lua_tointeger(state, -1) : 0;
        lua_pop(state, 1);
        lua_rawgeti(state, 1, static_cast<lua_Integer>(i * 2 + 1));
        const auto key = lua_isinteger(state, -1) ? lua_tointeger(state, -1) : -1;
        lua_pop(state, 1);
        if (address <= 0 || key < 0 || key >= static_cast<lua_Integer>(max_parameters)) return false;
        samples[i] = {reinterpret_cast<void*>(static_cast<std::uintptr_t>(address)), key, 0};
    }
    return true;
}

inline bool read(const REFrameworkSDKData* api, REFrameworkMethodHandle method,
                 std::array<Sample, max_parameters>& samples, std::size_t count) noexcept {
    try {
        for (std::size_t i = 0; i < count; ++i) {
            alignas(16) reframework::InvokeRet value{};
            auto& sample = samples[i];
            if (api->method->invoke(method, sample.joint, nullptr, 0, &value, sizeof(value))
                    != REFRAMEWORK_ERROR_NONE || value.exception_thrown) return false;
            std::memcpy(&sample.z, value.bytes.data() + 2 * sizeof(float), sizeof(float));
            if (!std::isfinite(sample.z)) return false;
        }
    } catch (...) {
        return false;
    }
    return true;
}

// Reuse the caller's SKS expression inputs. Read the live bindings synchronously
// and publish the full result only when all getters succeed.
inline int positions_into(lua_State* state) {
    if (lua_gettop(state) != 4 || !plain_table(state, 1) || !plain_table(state, 2)
        || !plain_table(state, 3) || lua_type(state, 4) != LUA_TNUMBER) {
        lua_pushboolean(state, false);
        return 1;
    }
    const auto scale = lua_tonumber(state, 4);
    const auto count = lua_rawlen(state, 2);
    if (!std::isfinite(scale) || count == 0 || count > max_parameters
        || lua_rawlen(state, 1) != count * 2) {
        lua_pushboolean(state, false);
        return 1;
    }
    std::array<Sample, max_parameters> samples;
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(state, lua_upvalueindex(1)));
    const auto method = static_cast<REFrameworkMethodHandle>(lua_touserdata(state, lua_upvalueindex(2)));
    if (!validate(state, samples, count) || !read(api, method, samples, count)) {
        lua_pushboolean(state, false);
        return 1;
    }
    for (std::size_t i = 0; i < count; ++i) {
        lua_pushnumber(state, static_cast<lua_Number>(samples[i].z) * scale);
        lua_rawseti(state, 3, samples[i].key);
    }
    lua_pushboolean(state, true);
    return 1;
}

inline int bind(lua_State* state) {
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(state, lua_upvalueindex(1)));
    REFrameworkMethodHandle method{};
    try { method = resolve(api); } catch (...) {}
    if (!method) return 0;
    lua_pushvalue(state, lua_upvalueindex(1));
    lua_pushlightuserdata(state, method);
    lua_pushcclosure(state, positions_into, 2);
    return 1;
}

inline void add(lua_State* state, const REFrameworkSDKData* api) {
    lua_getglobal(state, "sks_void_setter");
    lua_pushlightuserdata(state, const_cast<REFrameworkSDKData*>(api));
    lua_pushcclosure(state, bind, 1);
    lua_setfield(state, -2, "bind_raw_positions");
    lua_pop(state, 1);
}
}
