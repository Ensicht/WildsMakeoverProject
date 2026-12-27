#include "PortableVoidSetter.hpp"
#ifdef WMP_SKS_POSE_BATCH
#include "PoseBatch.hpp"
#endif
#ifdef WMP_SKS_RAW_POSITIONS
#include "RawPositions.hpp"
#include "SksAnimatedPoseBatch.hpp"
#include "SksWatchedPose.hpp"
#ifdef WMP_SKS_ORDERED
#include "SksChildSignature.hpp"
#include "SksStableReads.hpp"
#include "SksEmptyCheck.hpp"
#endif
#endif

namespace {
const REFrameworkPluginFunctions* functions{};
const REFrameworkSDKData* sdk{};
int install(lua_State* state) {
    lua_getglobal(state, "sks_void_setter");
    const bool occupied = !lua_isnil(state, -1);
    lua_pop(state, 1);
    if (occupied) return 0;
#ifdef WMP_SKS_POSE_BATCH
    if (sks::portable_void_setter::install(state, sdk)) {
        sks::pose_batch::add(state, sdk);
#ifdef WMP_SKS_RAW_POSITIONS
        sks::raw_positions::add(state, sdk);
        sks::animated_pose_batch::add(state, sdk);
        sks::watched_pose::add(state, sdk);
#ifdef WMP_SKS_ORDERED
        sks::child_signature::add(state, sdk);
        sks::stable_reads::add(state, sdk);
        sks::empty_check::add(state, sdk);
#endif
#endif
    }
#else
    sks::portable_void_setter::install(state, sdk);
#endif
    return 0;
}
void state_created(lua_State* state) {
    functions->lock_lua();
    const int top = lua_gettop(state);
    lua_pushcfunction(state, install);
    const int status = lua_pcall(state, 0, 0, 0);
    lua_settop(state, top);
    functions->unlock_lua();
    if (status != LUA_OK && functions->log_error)
        functions->log_error("[WMPSksSetter] Lua registration failed (%d)", status);
}
}
extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* out) {
    out->major = 1;
    out->minor = 15;
    out->patch = 0;
    out->game_name = nullptr;
}
extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* p) {
    if (functions || !p || !p->functions
        || !p->functions->on_lua_state_created || !p->functions->lock_lua
        || !p->functions->unlock_lua
        || !sks::portable_void_setter::available(p->sdk)) return false;
    functions = p->functions;
    sdk = p->sdk;
    if (!functions->on_lua_state_created(state_created)) {
        functions = nullptr;
        sdk = nullptr;
        return false;
    }
    return true;
}
