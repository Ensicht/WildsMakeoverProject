#include "VisibilityPredicate.hpp"
#include <windows.h>
#include <cwchar>
namespace {
const REFrameworkPluginFunctions* functions{};
const REFrameworkSDKData* sdk{};
// 只有会话插件没有注册接口时，主脚本才请求一次诊断。只检查同目录的固定文件，
// 不加载 DLL、不接受脚本路径，也不在帧回调中检查文件。
const char* probe_session(DWORD& error) noexcept {
    HMODULE self{};
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&functions), &self))
        return "skeleton_detection_unavailable";
    wchar_t path[32768]{};
    const DWORD count = GetModuleFileNameW(self, path, 32768);
    if (!count || count >= 32768) return "skeleton_detection_unavailable";
    auto* tail = std::wcsrchr(path, L'\\');
    constexpr wchar_t name[] = L"WMPStaticSession.dll";
    if (!tail || sizeof(name) > sizeof(path) - static_cast<size_t>(tail + 1 - path) * sizeof(wchar_t))
        return "skeleton_detection_unavailable";
    std::memcpy(tail + 1, name, sizeof(name));
    if (GetModuleHandleW(path)) return "session_not_registered";
    const auto file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                  nullptr, OPEN_EXISTING, 0, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
        CloseHandle(file);
        return "session_present_unloaded";
    }
    error = GetLastError();
    if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND) return "session_file_missing";
    if (error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION) return "session_file_busy";
    if (error == ERROR_ACCESS_DENIED) return "session_access_denied";
    return "skeleton_detection_unavailable";
}
int session_status(lua_State* l) {
    DWORD error{};
    lua_pushstring(l, probe_session(error));
    lua_pushinteger(l, error);
    return 2;
}
int install(lua_State* l) {
    const auto ready = wmp::visibility::install(l, sdk);
    if (ready) {
        lua_getglobal(l, "wmp_visibility_predicate_v1");
        lua_pushcfunction(l, session_status);
        lua_setfield(l, -2, "session_status");
        lua_pop(l, 1);
    }
    lua_pushboolean(l, ready);
    return 1;
}
void state_created(lua_State* l) {
    functions->lock_lua();
    const int top = lua_gettop(l);
    lua_pushcfunction(l, install);
    const int status = lua_pcall(l, 0, 1, 0);
    const bool ready = status == LUA_OK && lua_toboolean(l, -1);
    lua_settop(l, top);
    functions->unlock_lua();
    if (!ready && functions->log_error)
        functions->log_error("[WMPVisibility] binding unavailable (%d)", status);
}
}
extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* v) {
    v->major = REFRAMEWORK_PLUGIN_VERSION_MAJOR;
    v->minor = REFRAMEWORK_PLUGIN_VERSION_MINOR;
    v->patch = REFRAMEWORK_PLUGIN_VERSION_PATCH;
    v->game_name = nullptr;
}
extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* p) {
    if (functions || !p || !p->version || !p->functions
        || p->version->major != REFRAMEWORK_PLUGIN_VERSION_MAJOR
        || p->version->minor < REFRAMEWORK_PLUGIN_VERSION_MINOR
        || (p->version->minor == REFRAMEWORK_PLUGIN_VERSION_MINOR && p->version->patch < REFRAMEWORK_PLUGIN_VERSION_PATCH)
        || !p->functions->on_lua_state_created || !p->functions->lock_lua || !p->functions->unlock_lua
        || !wmp::visibility::available(p->sdk)) return false;
    functions = p->functions; sdk = p->sdk;
    if (!functions->on_lua_state_created(state_created)) { functions = nullptr; sdk = nullptr; return false; }
    return true;
}

#include "JointRead.hpp"
#include "PoseOwner.hpp"
#include "FaceReview.hpp"
#include "RigReview.hpp"
#include "AnimationFrame.hpp"
#include "ActorRoot.hpp"
#include "ExpressionPoint.hpp"
#include "SeatedOrigin.hpp"

#include "JointWrite.hpp"
#include "JointRotation.hpp"
#include "SeatedSample.hpp"
#include "LinkedNumeric.hpp"
#include "LinkedSit.hpp"
#include "SeatedHands.hpp"
#include "LinkedDrive.hpp"
#include "HeelDrive.hpp"
#include "GroundReview.hpp"
#include "SeatedLoop.hpp"
