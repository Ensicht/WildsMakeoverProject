#pragma once
#include <bit>
#include "resource_helper.hpp"

namespace wmp_resource {
inline constexpr const char* retarget_type = "via.motion.RetargetRig";
struct RetargetField {
    const char* get;
    const char* set;
    const char* type;
};
inline constexpr RetargetField retarget_fields[]{
    {"get_RetargetRigAsset", "set_RetargetRigAsset", "via.motion.RetargetRigResourceHolder"},
    {"get_SkeletonAsset", "set_SkeletonAsset", "via.motion.SkeletonResourceHolder"},
    {"get_IkCalcType", "set_IkCalcType", "via.motion.SecondaryRetarget.IkCalcType"},
    {"get_LegJointCount", "set_LegJointCount", "System.Int32"},
    {"get_EffectorMinLimitRate", "set_EffectorMinLimitRate", "System.Single"},
};
inline constexpr const char* retarget_resources[]{
    "via.motion.RetargetRigResource", "via.motion.SkeletonResource",
};
inline constexpr const char* retarget_paths[2][2]{
    {"Motion/NPC/Decorate/RetargetRig/_Rig/NpcRig_HumAdl_Male.retargetrig",
     "Art/Model/Character/ch04/2/00/90/ch04_200_9000.fbxskel"},
    {"Motion/NPC/Decorate/RetargetRig/_Rig/NpcRig_HumAdl_Female.retargetrig",
     "Art/Model/Character/ch04/2/01/90/ch04_201_9000.fbxskel"},
};

struct RetargetMethods {
    std::array<REFrameworkMethodHandle, 5> get{}, set{};
    std::array<uint32_t, 5> offsets{};
    REFrameworkMethodHandle valid{}, owner{}, enabled{};
    template<class Memory> bool resolve(const REFrameworkSDKData* sdk, const Memory& memory) {
        // Derive storage from the verified getters. The holder getters construct
        // managed objects; taking a scalar snapshot must not call them.
        static constexpr unsigned char holder_getter[]{0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x20, 0x48, 0x83, 0xba};
        for (unsigned i = 0; i < get.size(); ++i) {
            const auto& f = retarget_fields[i];
            get[i] = wmp_arm::method(sdk, retarget_type, f.get, f.type, {});
            set[i] = wmp_arm::method(sdk, retarget_type, f.set, "System.Void", {f.type});
            if (!get[i] || !set[i]) return false;
            const auto at = reinterpret_cast<uintptr_t>(sdk->method->get_function(get[i]));
            if (!memory.range(at, 64, false)) return false;
            const auto* code = reinterpret_cast<const unsigned char*>(at);
            unsigned field_at{};
            if (i < 2) {
                if (std::memcmp(code, holder_getter, sizeof(holder_getter)) || code[14] != 0
                    || code[15] != 0x74 || std::memcmp(code + 41, "\x48\x85\xc0\x74", 4)
                    || std::memcmp(code + 49, "\x48\x81\xc6", 3)) return false;
                field_at = 10;
            } else if (i < 4) {
                if (code[0] != 0x8b || code[1] != 0x82 || code[6] != 0xc3) return false;
                field_at = 2;
            } else {
                if (std::memcmp(code, "\xc5\xfa\x10\x82", 4) || code[8] != 0xc3) return false;
                field_at = 4;
            }
            std::memcpy(&offsets[i], code + field_at, sizeof(offsets[i]));
            const auto align = i < 2 ? 8U : 4U;
            if (offsets[i] < 0x20 || offsets[i] > 0x3000 || offsets[i] % align) return false;
            if (i < 2) {
                uint32_t copy{};
                std::memcpy(&copy, code + 52, sizeof(copy));
                if (copy != offsets[i]) return false;
            }
        }
        valid = wmp_arm::method(sdk, "via.Component", "get_Valid", "System.Boolean", {});
        owner = wmp_arm::method(sdk, "via.Component", "get_GameObject", "via.GameObject", {});
        enabled = wmp_arm::method(sdk, "via.motion.SecondaryAnimation", "get_Enabled", "System.Boolean", {});
        return valid && owner && enabled;
    }
};

template<class Memory> class RetargetOperation {
    using Handles = std::array<Resource, 2>;
    struct Profile {
        Handles resources{};
        int32_t solver{}, count{};
        double limit{};
        bool operator==(const Profile&) const = default;
    };
    static constexpr Profile native_dragon{{}, 0, 0, static_cast<double>(std::bit_cast<float>(0x34000001U))};
    const REFrameworkSDKData* sdk;
    Memory& memory;
    Operation<Memory> op;
    HelperCredits credits;
    Pin<Resource> rig_resource, skeleton_resource;
    Pin<Object> rig_holder, skeleton_holder, previous_rig_holder;
    Pin<Resource> previous_rig;
    const RetargetMethods& methods;

    bool owner() {
        Object current{};
        uint8_t valid{}, enabled{};
        return op.owner() && op.read(methods.valid, op.component, valid) && valid == 1
            && op.read(methods.owner, op.component, current) && current == op.root
            && op.read(methods.enabled, op.component, enabled) && enabled == 1;
    }
    bool resource(Object holder, unsigned index, Resource& out) {
        if (!holder) { out = nullptr; return true; }
        if (!op.is(holder, retarget_fields[index].type) || sdk->managed_object->get_size(holder) != 24) return false;
        std::memcpy(&out, reinterpret_cast<const unsigned char*>(holder) + 0x10, sizeof(out));
        return !out || memory.range(reinterpret_cast<uintptr_t>(out), 0x30, false);
    }
    bool snapshot(Profile& out) {
        const auto root = reinterpret_cast<uintptr_t>(op.component);
        const auto high = *std::max_element(methods.offsets.begin(), methods.offsets.end());
        if (!memory.range(root, high + sizeof(uintptr_t), false)) return false;
        for (unsigned i = 0; i < 2; ++i) out.resources[i] = forefoot::value<Resource>(root + methods.offsets[i]);
        out.solver = forefoot::value<int32_t>(root + methods.offsets[2]);
        out.count = forefoot::value<int32_t>(root + methods.offsets[3]);
        out.limit = forefoot::value<float>(root + methods.offsets[4]);
        return true;
    }
    bool prepare(unsigned index, unsigned sex, Pin<Resource>& pin, Pin<Object>& holder) {
        const auto manager = sdk->functions->get_resource_manager();
        if (!manager) return false;
        pin.adopt(sdk->resource_manager->create_resource(manager, retarget_resources[index], retarget_paths[sex][index]));
        if (!pin.value) return false;
        return make_holder(index, pin.value, holder);
    }
    bool make_holder(unsigned index, Resource wanted, Pin<Object>& holder) {
        const auto object = sdk->resource->create_holder(wanted, retarget_fields[index].type);
        if (object) holder.acquire(object);
        Resource found{};
        if (!object || !resource(object, index, found)) return false;
        return found == wanted;
    }
    bool set(unsigned index, uintptr_t value) { return op.call(methods.set[index], op.component, {value}); }
    bool solver(const Profile& wanted) {
        Profile current{};
        return snapshot(current) && (current.solver == wanted.solver || set(2, wanted.solver))
            && (current.count == wanted.count || set(3, wanted.count));
    }
    bool restore(const Profile& original) {
        if (!owner()) return false;
        set(0, reinterpret_cast<uintptr_t>(previous_rig_holder.value));
        set(1, original.resources[1] ? reinterpret_cast<uintptr_t>(skeleton_holder.value) : 0);
        Profile after{};
        solver(original);
        if (snapshot(after) && after.limit != original.limit)
            set(4, std::bit_cast<uintptr_t>(original.limit));
        return snapshot(after) && after == original;
    }
public:
    RetargetOperation(const REFrameworkSDKData* s, Memory& m, References& refs, Diagnostic& diagnostic,
        uintptr_t root, uintptr_t component, const RetargetMethods& methods_)
        : sdk(s), memory(m), op(s, m, refs, diagnostic, root, component, false), credits(refs),
          rig_resource(refs), skeleton_resource(refs), rig_holder(refs), skeleton_holder(refs),
          previous_rig_holder(refs), previous_rig(refs), methods(methods_) {
        op.tdb = s->functions->get_tdb();
        op.component_type = retarget_type;
    }
    template<class Lock> int release(unsigned sex, Lock acquire) {
        // Use the same resources, verified owner, low-level setters and lock as the apply/rollback path.
        if (!prepare(0, sex, rig_resource, rig_holder) || !prepare(1, sex, skeleton_resource, skeleton_holder))
            return ResourceFailed;
        auto guard = acquire();
        if (!guard.held) return Busy;
        if (!owner()) return BadOwner;
        Profile current{};
        if (!snapshot(current)) return 41;
        if (current == native_dragon) return Applied;
        const Handles expected{rig_resource.value, skeleton_resource.value};
        if (current.resources != expected || current.solver != 3 || current.count != 6
            || !(current.limit >= 0.0 && current.limit <= native_dragon.limit)) return 40;
        credits.take(op.root);
        credits.take(op.component);
        try {
            if (restore(native_dragon)) return Applied;
        } catch (...) {}
        try {
            if (owner() && set(1, reinterpret_cast<uintptr_t>(skeleton_holder.value))
                && set(0, reinterpret_cast<uintptr_t>(rig_holder.value)) && solver(current)) {
                Profile after{};
                if (snapshot(after) && after.limit != current.limit)
                    set(4, std::bit_cast<uintptr_t>(current.limit));
                if (snapshot(after) && after == current) return 44;
            }
        } catch (...) {}
        return RollbackFailed;
    }

    template<class Lock> int run(unsigned sex, Lock acquire, Resource ubs_rig = nullptr) {
        Profile original{};
        {
            auto guard = acquire();
            if (!guard.held) return Busy;
            if (!owner()) return BadOwner;
            if (!snapshot(original)) return 41;
            auto source = native_dragon;
            source.resources[0] = ubs_rig;
            if (original.resources[0] != ubs_rig || (!ubs_rig && original.resources[1])) return 40;
            if (original.resources[1]) {
                // UBS can replace just the rig after the WMP leg profile was installed.
                // Match the remaining human skeleton to the exact target below.
                if (original.solver != 3 || original.count != 6
                    || !(original.limit >= 0.0 && original.limit <= native_dragon.limit)) return 42;
            } else if (original != source) return 42;
            if (ubs_rig) {
                if (!memory.range(reinterpret_cast<uintptr_t>(ubs_rig), 0x30, false)) return 40;
                previous_rig.acquire(ubs_rig);
            }
            credits.take(op.root);
            credits.take(op.component);
        }
        if (!prepare(0, sex, rig_resource, rig_holder) || !prepare(1, sex, skeleton_resource, skeleton_holder))
            return ResourceFailed;
        if (original.resources[1] && original.resources[1] != skeleton_resource.value) return 40;
        if (previous_rig.value && !make_holder(0, previous_rig.value, previous_rig_holder))
            return ResourceFailed;

        auto guard = acquire();
        if (!guard.held) return Busy;
        if (!owner()) return BadOwner;
        Profile current{};
        if (!snapshot(current) || current != original) return 43;
        const Profile wanted{{rig_resource.value, skeleton_resource.value}, 3, 6, 0.0};
        int failure = 44;
        try {
            if (set(1, reinterpret_cast<uintptr_t>(skeleton_holder.value))
                && set(0, reinterpret_cast<uintptr_t>(rig_holder.value)) && solver(wanted)) {
                // The stock adult asset stores zero; the native public setter
                // clamps to FLT_EPSILON. Both values express the same lower bound.
                if (snapshot(current) && current.resources == wanted.resources
                    && current.solver == wanted.solver && current.count == wanted.count
                    && current.limit >= 0.0 && current.limit <= native_dragon.limit) return Applied;
                failure = 45;
            }
        } catch (...) {}
        try {
            if (restore(original)) return failure;
        } catch (...) {}
        return RollbackFailed;
    }
};

template<class Memory, class Lock> int execute_wyverian_legs(const REFrameworkSDKData* sdk, Memory& memory,
        uintptr_t root, uintptr_t component, unsigned sex, Lock acquire, Resource ubs_rig = nullptr,
        bool release = false) noexcept {
    if (!root || !component || root == component || sex > 1) return BadArguments;
    if (!available(sdk) || !sdk->managed_object->get_size) return MissingApi;
    References refs{sdk};
    Diagnostic diagnostic;
    int result = Unexpected;
    try {
        static const auto methods = [sdk, &memory] {
            RetargetMethods result;
            if (!result.resolve(sdk, memory)) return RetargetMethods{};
            return result;
        }();
        if (!methods.enabled) return BadSignature;
        RetargetOperation<Memory> operation(sdk, memory, refs, diagnostic, root, component, methods);
        result = release ? operation.release(sex, acquire) : operation.run(sex, acquire, ubs_rig);
    } catch (...) { result = Unexpected; }
    return refs.cleanup_failed ? CleanupFailed : result;
}
} // namespace wmp_resource
