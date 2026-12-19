#pragma once
#include <reframework/API.hpp>
#include <sdk/Math.hpp>
extern "C" {
#include <lua.h>
#include <lauxlib.h>
}
#include <array>
#include <cmath>
#include <cstring>
#include <limits>

namespace sks::portable_void_setter {
inline constexpr const char* schema = "sks.portable_void_setter.v1";
static_assert(LUA_VERSION_NUM == 504 && sizeof(void*) == 8 && sizeof(lua_Number) == 8);
static_assert(sizeof(float) == 4 && sizeof(glm::quat) == 16);
static_assert(sizeof(reframework::InvokeRet) == 129);

enum class Result { unsupported, written, api_error, native_error, cpp_error };
struct Outcome { Result result{Result::unsupported}; REFrameworkResult api_result{}; };

inline bool available(const REFrameworkSDKData* api) noexcept {
    // 加载器负责插件 ABI 协商。功能只看实际接口是否可用。
    return api && api->functions && api->tdb && api->type_definition && api->method
        && api->functions->get_tdb && api->tdb->find_type
        && api->type_definition->get_full_name && api->type_definition->find_method
        && api->type_definition->is_valuetype && api->type_definition->get_vm_obj_type
        && api->method->get_name && api->method->get_declaring_type
        && api->method->get_num_params && api->method->get_params
        && api->method->get_return_type && api->method->is_static && api->method->invoke;
}

inline bool exact_type(const REFrameworkSDKData* api, REFrameworkTypeDefinitionHandle type,
                       const char* expected) {
    if (!type) return false;
    char name[256]{}; unsigned length{};
    const auto result = api->type_definition->get_full_name(type, name, sizeof(name), &length);
    const auto wanted = std::strlen(expected);
    return result == REFRAMEWORK_ERROR_NONE && length == wanted
        && std::memcmp(name, expected, wanted) == 0;
}

inline REFrameworkMethodHandle resolve(const REFrameworkSDKData* api, REFrameworkTypeDefinitionHandle joint,
                                       const char* name, const char* argument) {
    const auto method = api->type_definition->find_method(joint, name);
    if (!method || api->method->is_static(method) || api->method->get_declaring_type(method) != joint)
        return nullptr;
    const char* actual = api->method->get_name(method);
    if (!actual || std::strcmp(actual, name) || api->method->get_num_params(method) != 1) return nullptr;
    REFrameworkMethodParameter param{}; unsigned count{};
    if (api->method->get_params(method, &param, sizeof(param), &count) != REFRAMEWORK_ERROR_NONE
        || count != 1 || !exact_type(api, param.t, argument)
        || !api->type_definition->is_valuetype(param.t)) return nullptr;
    const auto returns = api->method->get_return_type(method);
    if (!exact_type(api, returns, "System.Void") || !api->type_definition->is_valuetype(returns)
        || api->type_definition->get_vm_obj_type(returns) != REFRAMEWORK_VM_OBJ_TYPE_VALTYPE) return nullptr;
    return method;
}

inline bool scalar(lua_State* l, int index, float& result) noexcept {
    if (lua_type(l, index) != LUA_TNUMBER) return false;
    const double value = lua_tonumber(l, index);
    if (!std::isfinite(value) || value > std::numeric_limits<float>::max()
        || value < -std::numeric_limits<float>::max()) return false;
    result = static_cast<float>(value);
    return std::isfinite(result);
}

// No Lua calls, actors retained, or native pointers escaping this C++ scope.
inline Outcome invoke(const REFrameworkSDKData* api, REFrameworkMethodHandle method,
                      void* joint, void* value) noexcept {
    try {
        reframework::InvokeRet out{};
        void* arguments[1]{value};
        const auto status = api->method->invoke(method, joint, arguments, sizeof(arguments), &out, sizeof(out));
        if (status != REFRAMEWORK_ERROR_NONE) return {Result::api_error, status};
        if (out.exception_thrown) return {Result::native_error, status};
        return {Result::written, status};
    } catch (...) { return {Result::cpp_error, REFRAMEWORK_ERROR_UNKNOWN}; }
}

inline int finish(lua_State* l, Outcome outcome) {
    // All packed values and invoke-side C++ exceptions have unwound before Lua longjmp.
    if (outcome.result == Result::api_error)
        return luaL_error(l, "sks_void_setter: method.invoke failed (%d); write outcome unknown", outcome.api_result);
    if (outcome.result == Result::native_error) return luaL_error(l, "Invoke threw an exception");
    if (outcome.result == Result::cpp_error)
        return luaL_error(l, "sks_void_setter: native invoke failed; write outcome unknown");
    lua_pushboolean(l, outcome.result == Result::written);
    return 1;
}

inline int position(lua_State* l) {
    Outcome outcome;
    if (lua_gettop(l) != 4 || lua_type(l, 1) != LUA_TLIGHTUSERDATA || !lua_touserdata(l, 1))
        return finish(l, outcome);
    {
        alignas(16) std::array<float, 4> packed{};
        if (scalar(l, 2, packed[0]) && scalar(l, 3, packed[1]) && scalar(l, 4, packed[2])) {
            const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
            const auto method = static_cast<REFrameworkMethodHandle>(lua_touserdata(l, lua_upvalueindex(2)));
            outcome = invoke(api, method, lua_touserdata(l, 1), packed.data());
        }
    }
    return finish(l, outcome);
}

inline int rotation(lua_State* l) {
    Outcome outcome;
    if (lua_gettop(l) != 5 || lua_type(l, 1) != LUA_TLIGHTUSERDATA || !lua_touserdata(l, 1))
        return finish(l, outcome);
    {
        float x{}, y{}, z{}, w{};
        if (scalar(l, 2, x) && scalar(l, 3, y) && scalar(l, 4, z) && scalar(l, 5, w)) {
            alignas(16) const glm::quat packed(w, x, y, z);
            const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
            const auto method = static_cast<REFrameworkMethodHandle>(lua_touserdata(l, lua_upvalueindex(2)));
            outcome = invoke(api, method, lua_touserdata(l, 1), const_cast<glm::quat*>(&packed));
        }
    }
    return finish(l, outcome);
}

inline int bind(lua_State* l) {
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
    REFrameworkMethodHandle pos{}, rot{};
    try {
        const auto database = api->functions->get_tdb();
        const auto joint = database ? api->tdb->find_type(database, "via.Joint") : nullptr;
        if (exact_type(api, joint, "via.Joint")) {
            pos = resolve(api, joint, "set_LocalPosition", "via.vec3");
            rot = resolve(api, joint, "set_LocalRotation", "via.Quaternion");
        }
    } catch (...) { pos = rot = nullptr; }
    if (!pos || !rot) { lua_pushnil(l); lua_pushnil(l); return 2; }
    lua_pushvalue(l, lua_upvalueindex(1)); lua_pushlightuserdata(l, pos); lua_pushcclosure(l, position, 2);
    lua_pushvalue(l, lua_upvalueindex(1)); lua_pushlightuserdata(l, rot); lua_pushcclosure(l, rotation, 2);
    return 2;
}

// Main supplies plugin lifecycle/version negotiation. No foreign Sol layout access.
inline bool install(lua_State* l, const REFrameworkSDKData* api) {
    if (!available(api)) return false;
    lua_createtable(l, 0, 2);
    lua_pushstring(l, schema); lua_setfield(l, -2, "schema");
    lua_pushlightuserdata(l, const_cast<REFrameworkSDKData*>(api)); lua_pushcclosure(l, bind, 1);
    lua_setfield(l, -2, "bind"); lua_setglobal(l, "sks_void_setter");
    return true;
}
}
