#include "PublicSdk.hpp"
#include "../stock-face-gate/native/lua_frame.hpp"
#include "../stock-face-gate/native/memory.hpp"
#include <mutex>

namespace {
const REFrameworkSDKData* sdk{};
REFrameworkTDBHandle database{};
wmp::npc_face::Methods methods;
std::recursive_mutex mutex;
bool poisoned{};

bool ready() {
    if (!sdk || poisoned) return false;
    auto db = wmp::npc_face::native([&] { return sdk->functions->get_tdb(); });
    if (!db) return false;
    if (database != db) { methods = wmp::npc_face::native([&] { return wmp::npc_face::resolve(sdk); }); database = db; }
    return true;
}
int execute(lua_State* state, int mode) noexcept {
    hc_probe::Memory memory;
    hc_binding_frame::Frame frame(memory);
    if (!frame.parse(state)) return 0;
    std::lock_guard lock(mutex);
    std::int64_t result = -1;
    try {
        if (ready()) {
            if (mode == 0) result = 1;
            else {
                const auto& a = frame.args();
                if (a[1] <= 0 || a[2] <= 0 || a[3] <= 0 || a[4] <= 0
                    || a[5] <= 0 || std::uint64_t(a[5]) > UINT32_MAX || a[6] <= 0)
                    throw wmp::npc_face::Error("invalid_scope", -42);
                std::size_t writes{};
                {
                    wmp::npc_face::Host host(sdk, methods, poisoned);
                    host.prepare(reinterpret_cast<wmp::npc_face::Object>(a[1]),
                        reinterpret_cast<wmp::npc_face::Object>(a[2]),
                        reinterpret_cast<wmp::npc_face::Object>(a[3]),
                        reinterpret_cast<wmp::npc_face::Object>(a[4]), std::uint32_t(a[5]));
                    if (mode == 2) writes = wmp::npc_face::copy_facial(host);
                    else {
                        const auto count = host.count();
                        if (count <= 0 || count > 4096) throw wmp::npc_face::Error("invalid_joint_count", -34);
                        // Validate all actual Joint/name/target lease types at bind,
                        // without reading or writing an animated pose.
                        std::size_t matched{};
                        for (int i = 0; i < count; ++i) {
                            const auto joint = host.source(i);
                            if (joint) {
                                const auto name = host.name(joint);
                                if (host.facial(name) && host.target(name)) ++matched;
                            }
                        }
                        if (!matched) throw wmp::npc_face::Error("no_facial_matching_joints", -32);
                        writes = 1;
                    }
                }
                result = poisoned ? -2 : static_cast<std::int64_t>(writes);
            }
        }
    } catch (const wmp::npc_face::Error& error) { result = poisoned ? -2 : error.code; }
      catch (...) { result = poisoned ? -2 : -1; }
    return frame.finish(result);
}
}
extern "C" __declspec(dllexport) int wmp_npc_face_probe(lua_State* state) { return execute(state, 0); }
extern "C" __declspec(dllexport) int wmp_npc_face_validate(lua_State* state) { return execute(state, 1); }
extern "C" __declspec(dllexport) int wmp_npc_face_copy(lua_State* state) { return execute(state, 2); }
extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* v) {
    v->major = REFRAMEWORK_PLUGIN_VERSION_MAJOR;
    v->minor = REFRAMEWORK_PLUGIN_VERSION_MINOR;
    v->patch = REFRAMEWORK_PLUGIN_VERSION_PATCH;
    v->game_name = nullptr;
}
extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* p) {
    std::lock_guard lock(mutex);
    if (sdk || !p || !p->version || p->version->major != REFRAMEWORK_PLUGIN_VERSION_MAJOR
        || p->version->minor < REFRAMEWORK_PLUGIN_VERSION_MINOR || !wmp::npc_face::available(p->sdk)) return false;
    // Resolve metadata lazily, after TDB startup. No hooks, callbacks or VM/object
    // retention; loadlib reaches BoneSystem's private VM without assuming the
    // main-state on_lua_state_created notification includes it.
    sdk = p->sdk;
    return true;
}
