#include "wyverian_legs.hpp"

namespace {
int apply_wyverian_legs(const Arguments& args, bool release = false) {
    if (!args.values[1] || !args.values[2] || args.values[1] == args.values[2]
        || args.values[3] > 1 || args.values[5] || (release && args.values[4])) return wmp_resource::BadArguments;
    if (!supported_host()) return wmp_resource::UnsupportedHost;
    if (!wmp_resource::available(host->sdk)) return wmp_resource::MissingApi;
    if (!host->sdk->functions->get_vm_context()) return wmp_resource::MissingContext;
    Memory memory;
    const auto slot = game_base + resolved_host.scene_slot;
    if (!memory.range(slot, sizeof(uintptr_t), false)) return wmp_resource::UnsupportedHost;
    const auto scene = forefoot::value<uintptr_t>(slot);
    if (!scene) return wmp_resource::Busy;
    return wmp_resource::execute_wyverian_legs(host->sdk, memory, args.values[1], args.values[2],
        static_cast<unsigned>(args.values[3]), [&] { return ResourceSceneLock(memory, scene); },
        reinterpret_cast<wmp_resource::Resource>(args.values[4]), release);
}
}

extern "C" __declspec(dllexport) int wmp_resource_wyverian_legs(lua_State* state) {
    Arguments args;
    if (!args.parse(state)) return 0;
    int status = wmp_resource::Unexpected;
    try { status = apply_wyverian_legs(args); } catch (...) {}
    return args.finish(status);
}

extern "C" __declspec(dllexport) int wmp_resource_wyverian_legs_release(lua_State* state) {
    Arguments args;
    if (!args.parse(state)) return 0;
    int status = wmp_resource::Unexpected;
    try { status = apply_wyverian_legs(args, true); } catch (...) {}
    return args.finish(status);
}
