#include "VisibilityPredicate.hpp"
namespace {
const REFrameworkPluginFunctions* functions{};
const REFrameworkSDKData* sdk{};
int install(lua_State* l) { lua_pushboolean(l, wmp::visibility::install(l, sdk)); return 1; }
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
