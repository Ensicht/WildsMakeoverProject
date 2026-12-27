#pragma once

#include <windows.h>
#include <lua.hpp>
#include <cstring>
#include <cwchar>

namespace wmp::bindings {
// REF 在脚本启动前已经装入插件。只找与本插件同目录的已加载模块，
// 不从 Lua 接受文件名、导出名或地址，也不改变 REF 的文件访问规则。
inline HMODULE sibling(const wchar_t* name) noexcept {
    static int anchor;
    HMODULE self{};
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&anchor), &self)) return nullptr;
    wchar_t path[4096]{};
    constexpr DWORD count = sizeof(path) / sizeof(wchar_t);
    const DWORD n = GetModuleFileNameW(self, path, count);
    if (!n || n >= count) return nullptr;
    auto* tail = std::wcsrchr(path, L'\\');
    if (!tail) return nullptr;
    ++tail;
    const auto length = std::wcslen(name) + 1;
    if (length > count - static_cast<size_t>(tail - path)) return nullptr;
    std::memcpy(tail, name, length * sizeof(*name));
    // 这些插件的生命周期由 REF 管理。重置 Lua 时不增加模块引用计数。
    return GetModuleHandleW(path);
}

template<typename Function = lua_CFunction>
inline Function entry(HMODULE plugin, const char* name) noexcept {
    if (!plugin) return nullptr;
    const auto symbol = GetProcAddress(plugin, name);
    Function function{};
    static_assert(sizeof(function) == sizeof(symbol));
    std::memcpy(&function, &symbol, sizeof(function));
    return function;
}

template<typename... Names>
inline void group(lua_State* state, const wchar_t* plugin, Names... exports) {
    const auto module = sibling(plugin);
    if (!module) return;
    for (const char* name : {exports...}) {
        if (const auto fn = entry(module, name)) {
            lua_pushcfunction(state, fn);
            lua_setfield(state, -2, name);
        }
    }
}

// 主脚本与 BoneSystem 的私有脚本共用函数实现，各自拥有独立的 Lua 表。
inline void skeleton(lua_State* state) {
    group(state, L"WMPVisibility.dll", "wmp_joint_read_bind", "wmp_joint_read_batch",
          "wmp_pose_owner", "wmp_npc_receiver_current", "wmp_joint_write_bind", "wmp_joint_rotation_bind", "wmp_seated_sample", "wmp_linked_walk", "wmp_linked_sit",
          "wmp_linked_drive", "wmp_heel_drive", "wmp_seated_hands", "wmp_expression_position", "wmp_rig_current",
          "wmp_actor_root_current", "wmp_ground_animation", "wmp_seated_origin",
          "wmp_ground_current", "wmp_seated_loop_bind");
    group(state, L"WMPForefoot.dll",
          "wmp_forefoot_apply", "wmp_forefoot_constraint", "wmp_forefoot_inspect", "wmp_forefoot_probe",
          "wmp_resource_probe", "wmp_resource_fingers", "wmp_resource_fingers_helpers",
          "wmp_resource_human_aux", "wmp_resource_ik", "wmp_resource_wyverian_legs",
          "wmp_resource_wyverian_legs_release");
    group(state, L"WMPAdultForefoot.dll", "wmp_adult_forefoot_apply", "wmp_adult_forefoot_inspect");
    group(state, L"WMPAdultSupport.dll",
          "wmp_adult_support_apply", "wmp_owned_wyverian", "wmp_small_foot_pose_for_process");
    group(state, L"WMPStockFaceGate.dll", "wmp_bone_query_face_owners", "wmp_npc_face_gate_control");
}

using Prepare = bool (*)(lua_State*);
using Dispatch = int (*)(lua_State*, Prepare);
inline Dispatch bridge() noexcept {
    static const auto dispatch = entry<Dispatch>(sibling(L"WMPBoneSystemBridge.dll"), "wmp_bonesystem_dispatch");
    return dispatch;
}

using CheckedDispatch = const char* (*)(lua_State*, Prepare);
inline CheckedDispatch checked_bridge() noexcept {
    static const auto fn = entry<CheckedDispatch>(sibling(L"WMPBoneSystemBridge.dll"), "wmp_bonesystem_dispatch_checked");
    return fn;
}

inline void main_table(lua_State* state, lua_CFunction bootstrap, lua_CFunction exchange) {
    lua_createtable(state, 0, 25);
    skeleton(state);
    group(state, L"WMPStockFaceGate.dll", "wmp_sks_publish_face_owners");
    group(state, L"WMPNpcFace.dll", "wmp_npc_face_validate", "wmp_npc_face_copy");
    group(state, L"BoneSystemLookupFix.dll", "bonesystem_lookup_bootstrap");
    group(state, L"WMPLifetimeGuard.dll",
          "wmp_lifetimeguard_start", "wmp_lifetimeguard_close", "wmp_lifetimeguard_snapshot");
    if (bridge()) {
        lua_pushcfunction(state, bootstrap);
        lua_setfield(state, -2, "wmp_bonesystem_bootstrap");
        if (checked_bridge()) {
            lua_pushcfunction(state, exchange);
            lua_setfield(state, -2, "wmp_bonesystem_exchange");
        }
    } else if (sibling(L"WMPBoneSystemBridge.dll")) {
        lua_pushboolean(state, true);
        lua_setfield(state, -2, "bonesystem_bridge_incompatible");
    }
    lua_setfield(state, -2, "bindings");
}
} // namespace wmp::bindings
