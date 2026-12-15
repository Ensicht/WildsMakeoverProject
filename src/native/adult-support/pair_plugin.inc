#include "adult_support_pair.hpp"
#include <mutex>
#include <unordered_map>

namespace {
int append_adult_support_pair(const Arguments& args) {
    const auto& v = args.values;
    const bool geometry = v[5] == 1;
    if (!v[1] || !v[2] || v[1] == v[2] || v[3] > 16 || v[5] > 1 || v[6]
        || (geometry ? v[4] > UINT32_MAX : v[4] < 17 || v[4] > 48))
        return bsfn_resource::BadArguments;
    if (!supported_host()) return bsfn_resource::UnsupportedHost;
    if (!bsfn_resource::available(host->sdk)) return bsfn_resource::MissingApi;
    if (!host->sdk->functions->get_vm_context()) return bsfn_resource::MissingContext;
    Memory memory;
    const auto slot = game_base + resolved_host.scene_slot;
    if (!memory.range(slot, sizeof(uintptr_t), false)) return bsfn_resource::UnsupportedHost;
    const auto scene = forefoot::value<uintptr_t>(slot);
    if (!scene) return bsfn_resource::Busy;
    return bsfn_resource::execute_support_pair(host->sdk, memory, v[1], v[2],
        static_cast<unsigned>(v[3]), static_cast<unsigned>(v[4]),
        [&] { return ResourceSceneLock(memory, scene); }, geometry);
}
}

extern "C" __declspec(dllexport) int wmp_adult_support_apply(lua_State* state) {
    Arguments args;
    return args.parse(state) ? args.finish(append_adult_support_pair(args)) : 0;
}

// Both Lua states call this export. Store identities only; no native pointers
// are dereferenced here. Each runtime verifies its own controller/actor.
extern "C" __declspec(dllexport) int wmp_owned_wyverian(lua_State* state) {
    Arguments args;
    if (!args.parse(state)) return 0;
    const auto& v = args.values;
    // Empty-slot refresh only needs a definite absence. Zero keeps the full
    // actor/visual check, including with an older plugin or a malformed call.
    const bool absent=v[1]==4 && v[2] && !v[3] && !v[4] && !v[5] && !v[6];
    if (!absent && (v[1] < 1 || v[1] > 3 || !v[2] || !v[3] || v[2] == v[3] ||
        (v[1] == 1 ? v[4] < 20000000 || v[4] > 39999999 : v[4] != 0) || v[5])) {
        return args.finish(0);
    }
    struct Entry { uintptr_t visual; int outfit; };
    static std::mutex mutex;
    static std::unordered_map<uintptr_t, Entry> owners;
    try {
        std::lock_guard lock(mutex);
        const auto found = owners.find(v[2]);
        if (absent) return args.finish(found == owners.end() ? 1 : 0);
        if (v[1] == 1) {
            if (found != owners.end()) found->second = {v[3], static_cast<int>(v[4])};
            else if (owners.size() < 1024) owners.emplace(v[2], Entry{v[3], static_cast<int>(v[4])});
            else return args.finish(0);
            return args.finish(1);
        }
        if (found == owners.end() || found->second.visual != v[3]) return args.finish(0);
        if (v[1] == 3) return args.finish(found->second.outfit);
        owners.erase(found);
        return args.finish(1);
    } catch (...) {
        return args.finish(0);
    }
}

extern "C" __declspec(dllexport) int wmp_small_foot_pose_for_process(lua_State* state) {
    Arguments args;
    if (!args.parse(state)) return 0;
    const auto& v = args.values;
    if ((v[1] != 1 && v[1] != 2) || v[2] || v[3] || v[4] || v[5]) return args.finish(0);

    // REF reloads Lua states, but keeps this native plugin loaded.
    static std::atomic<int> pose{0};
    const auto requested = static_cast<int>(v[1]);
    int prior = 0;
    return args.finish(pose.compare_exchange_strong(prior, requested) ? requested : prior);
}