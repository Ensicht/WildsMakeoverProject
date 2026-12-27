#pragma once
#include "PortableVoidSetter.hpp"

namespace sks::pose_batch {
using Pose = std::array<float, 7>;  // Packed position xyz, quaternion xyzw.
static_assert(sizeof(Pose) == 7 * sizeof(float));
inline constexpr std::size_t max_joints = 512;
using portable_void_setter::Outcome;
using portable_void_setter::Result;
using portable_void_setter::finish;
using portable_void_setter::invoke;

// The caller borrows its current via.Joint pointers from FaceHold's live
// wrappers. This operation retains only bound method handles, never joints.
inline int write(lua_State* l) {
    const Outcome unsupported{};
    if (lua_gettop(l) != 4 || lua_type(l, 1) != LUA_TSTRING
        || !lua_isinteger(l, 2) || lua_type(l, 3) != LUA_TTABLE || !lua_isinteger(l, 4)) {
        return finish(l, unsupported);
    }
    std::size_t length{};
    const char* bytes = lua_tolstring(l, 1, &length);
    const auto first = lua_tointeger(l, 2);
    const auto count = lua_tointeger(l, 4);
    if (length % sizeof(Pose) || length / sizeof(Pose) > max_joints
        || first < 1 || count < 2 || count > static_cast<lua_Integer>(max_joints)) {
        return finish(l, unsupported);
    }
    const auto offset = static_cast<std::size_t>(first - 1);
    const auto size = static_cast<std::size_t>(count);
    const auto poses = length / sizeof(Pose);
    if (offset > poses || size > poses - offset) return finish(l, unsupported);
    const char* start = bytes + offset * sizeof(Pose);

    // Validate the whole run before the first native call. False is safe to
    // fall back from. A native error can already have changed some joints.
    std::array<void*, max_joints> joints;
    for (std::size_t i = 0; i < size; ++i) {
        lua_rawgeti(l, 3, static_cast<lua_Integer>(i + 1));
        joints[i] = lua_type(l, -1) == LUA_TLIGHTUSERDATA ? lua_touserdata(l, -1) : nullptr;
        lua_pop(l, 1);
        if (!joints[i]) return finish(l, unsupported);
        Pose values;
        std::memcpy(values.data(), start + i * sizeof(Pose), sizeof(Pose));
        for (float value : values) {
            if (!std::isfinite(value)) return finish(l, unsupported);
        }
    }
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
    const auto position = static_cast<REFrameworkMethodHandle>(lua_touserdata(l, lua_upvalueindex(2)));
    const auto rotation = static_cast<REFrameworkMethodHandle>(lua_touserdata(l, lua_upvalueindex(3)));
    for (std::size_t i = 0; i < size; ++i) {
        Pose values;
        std::memcpy(values.data(), start + i * sizeof(Pose), sizeof(Pose));
        alignas(16) std::array<float, 4> pos{values[0], values[1], values[2], 0};
        alignas(16) glm::quat rot(values[6], values[3], values[4], values[5]);
        const auto p = invoke(api, position, joints[i], pos.data());
        if (p.result != Result::written) return finish(l, p);
        const auto r = invoke(api, rotation, joints[i], &rot);
        if (r.result != Result::written) return finish(l, r);
    }
    return finish(l, {Result::written, REFRAMEWORK_ERROR_NONE});
}

inline int bind(lua_State* l) {
    using namespace portable_void_setter;
    const auto* api = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
    REFrameworkMethodHandle position{}, rotation{};
    try {
        const auto database = api->functions->get_tdb();
        const auto joint = database ? api->tdb->find_type(database, "via.Joint") : nullptr;
        if (exact_type(api, joint, "via.Joint")) {
            position = resolve(api, joint, "set_LocalPosition", "via.vec3");
            rotation = resolve(api, joint, "set_LocalRotation", "via.Quaternion");
        }
    } catch (...) { position = rotation = nullptr; }
    if (!position || !rotation) return 0;
    lua_pushvalue(l, lua_upvalueindex(1));
    lua_pushlightuserdata(l, position);
    lua_pushlightuserdata(l, rotation);
    lua_pushcclosure(l, write, 3);
    return 1;
}

inline void add(lua_State* l, const REFrameworkSDKData* api) {
    lua_getglobal(l, "sks_void_setter");
    lua_pushlightuserdata(l, const_cast<REFrameworkSDKData*>(api));
    lua_pushcclosure(l, bind, 1);
    lua_setfield(l, -2, "bind_batch");
    lua_pop(l, 1);
}
}
