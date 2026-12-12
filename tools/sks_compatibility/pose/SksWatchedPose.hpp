#pragma once
#include "RawPositions.hpp"

namespace sks::watched_pose {
using portable_void_setter::exact_type;

inline REFrameworkMethodHandle resolve_rotation(const REFrameworkSDKData* api, REFrameworkTypeDefinitionHandle joint) {
    constexpr auto name = "get_LocalRotation";
    const auto method = api->type_definition->find_method(joint, name);
    if (!method || api->method->is_static(method) || api->method->get_declaring_type(method) != joint
        || api->method->get_num_params(method) != 0) return nullptr;
    const auto actual = api->method->get_name(method);
    const auto type = api->method->get_return_type(method);
    if (!actual || std::strcmp(actual, name) || !exact_type(api, type, "via.Quaternion")
        || !api->type_definition->is_valuetype(type)
        || api->type_definition->get_vm_obj_type(type) != REFRAMEWORK_VM_OBJ_TYPE_VALTYPE
        || api->type_definition->get_valuetype_size(type) != sizeof(glm::quat)) return nullptr;
    return method;
}

template<std::size_t Size>
bool get(const REFrameworkSDKData* api, REFrameworkMethodHandle method, void* joint,
         std::array<float, Size>& result) {
    alignas(16) reframework::InvokeRet value{};
    if (api->method->invoke(method, joint, nullptr, 0, &value, sizeof(value)) != REFRAMEWORK_ERROR_NONE
        || value.exception_thrown) return false;
    std::memcpy(result.data(), value.bytes.data(), sizeof(result));
    for (const auto component : result) if (!std::isfinite(component)) return false;
    return true;
}

inline int read(lua_State* state) {
    if (lua_gettop(state) != 1 || lua_type(state, 1) != LUA_TLIGHTUSERDATA) return 0;
    auto* joint = lua_touserdata(state, 1);
    if (!joint) return 0;
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(state, lua_upvalueindex(1)));
    const auto joint_type = static_cast<REFrameworkTypeDefinitionHandle>(lua_touserdata(state, lua_upvalueindex(2)));
    const auto position = static_cast<REFrameworkMethodHandle>(lua_touserdata(state, lua_upvalueindex(3)));
    const auto rotation = static_cast<REFrameworkMethodHandle>(lua_touserdata(state, lua_upvalueindex(4)));
    std::array<float, 3> p{};
    std::array<float, 4> q{};
    try {
        if (!api->managed_object->is_managed_object(joint)
            || api->managed_object->get_type_definition(static_cast<REFrameworkManagedObjectHandle>(joint)) != joint_type
            || !get(api, position, joint, p) || !get(api, rotation, joint, q)) return 0;
    } catch (...) { return 0; }
    for (const float component : p) lua_pushnumber(state, component);
    for (const float component : q) lua_pushnumber(state, component);
    return 7;
}

inline int bind(lua_State* state) {
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(state, lua_upvalueindex(1)));
    if (!api->managed_object || !api->managed_object->is_managed_object || !api->managed_object->get_type_definition
        || !api->type_definition->get_valuetype_size) return 0;
    REFrameworkTypeDefinitionHandle type{};
    REFrameworkMethodHandle position{}, rotation{};
    try {
        const auto database = api->functions->get_tdb();
        type = database ? api->tdb->find_type(database, "via.Joint") : nullptr;
        if (!exact_type(api, type, "via.Joint")) return 0;
        position = raw_positions::resolve(api);
        rotation = resolve_rotation(api, type);
    } catch (...) { return 0; }
    if (!position || !rotation || api->method->get_declaring_type(position) != type) return 0;
    lua_pushvalue(state, lua_upvalueindex(1));
    lua_pushlightuserdata(state, type);
    lua_pushlightuserdata(state, position);
    lua_pushlightuserdata(state, rotation);
    lua_pushcclosure(state, read, 4);
    return 1;
}

#ifdef WMP_SKS_EYE_ROTATION
// Return false only for the same engine exception that REFramework raises
// after a stock read. An unavailable capability returns no values.
inline int read_eye_rotation(lua_State* state) {
    if (lua_gettop(state) != 1 || lua_type(state, 1) != LUA_TLIGHTUSERDATA) return 0;
    auto* joint = lua_touserdata(state, 1);
    if (!joint) return 0;
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(state, lua_upvalueindex(1)));
    const auto database = static_cast<REFrameworkTDBHandle>(lua_touserdata(state, lua_upvalueindex(2)));
    const auto joint_type = static_cast<REFrameworkTypeDefinitionHandle>(lua_touserdata(state, lua_upvalueindex(3)));
    const auto rotation = static_cast<REFrameworkMethodHandle>(lua_touserdata(state, lua_upvalueindex(4)));
    alignas(16) reframework::InvokeRet value{};
    try {
        if (api->functions->get_tdb() != database || !api->managed_object->is_managed_object(joint)
            || api->managed_object->get_type_definition(static_cast<REFrameworkManagedObjectHandle>(joint)) != joint_type) {
            return 0;
        }
        const auto status = api->method->invoke(rotation, joint, nullptr, 0, &value, sizeof(value));
        if (value.exception_thrown) {
            lua_pushboolean(state, 0);
            return 1;
        }
        if (status != REFRAMEWORK_ERROR_NONE) return 0;
    } catch (...) { return 0; }
    std::array<float, 4> q{};
    std::memcpy(q.data(), value.bytes.data(), sizeof(q));
    for (const float component : q) lua_pushnumber(state, component);
    return 4;
}

inline int bind_eye_rotation(lua_State* state) {
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(state, lua_upvalueindex(1)));
    if (!api->managed_object || !api->managed_object->is_managed_object || !api->managed_object->get_type_definition
        || !api->type_definition->get_valuetype_size) return 0;
    REFrameworkTDBHandle database{};
    REFrameworkTypeDefinitionHandle type{};
    REFrameworkMethodHandle rotation{};
    try {
        database = api->functions->get_tdb();
        type = database ? api->tdb->find_type(database, "via.Joint") : nullptr;
        if (!exact_type(api, type, "via.Joint")) return 0;
        rotation = resolve_rotation(api, type);
    } catch (...) { return 0; }
    if (!rotation) return 0;
    lua_pushvalue(state, lua_upvalueindex(1));
    lua_pushlightuserdata(state, database);
    lua_pushlightuserdata(state, type);
    lua_pushlightuserdata(state, rotation);
    lua_pushcclosure(state, read_eye_rotation, 4);
    return 1;
}
#endif

inline void add(lua_State* state, const REFrameworkSDKData* api) {
    lua_getglobal(state, "sks_void_setter");
    lua_pushlightuserdata(state, const_cast<REFrameworkSDKData*>(api));
    lua_pushcclosure(state, bind, 1);
    lua_setfield(state, -2, "bind_watched_pose");
#ifdef WMP_SKS_EYE_ROTATION
    lua_pushlightuserdata(state, const_cast<REFrameworkSDKData*>(api));
    lua_pushcclosure(state, bind_eye_rotation, 1);
    lua_setfield(state, -2, "bind_eye_rotation");
#endif
    lua_pop(state, 1);
}
}
