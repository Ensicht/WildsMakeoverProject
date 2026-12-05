#pragma once
#include <stdexcept>
#include "arm_driver.hpp"
#include "native_contract.hpp"
#include "human_driver.hpp"

namespace bsfn_resource {
enum class HelperPreflight { Ready, Unavailable, Mismatch };
inline HelperPreflight helper_preflight(const REFrameworkSDKData* s) {
    if (!s || !s->type_definition || !s->type_definition->get_runtime_type || !s->managed_object
        || !s->managed_object->get_size || !s->method || !s->method->get_name
        || !s->method->get_declaring_type || !s->method->get_function) return HelperPreflight::Unavailable;
    const auto db = s->functions->get_tdb();
    if (!db) return HelperPreflight::Mismatch;
    struct Spec { const char* owner; const char* name; const char* result; bool stat; };
    const Spec getters[]{
        {"via.Component", "get_Valid", "System.Boolean", false},
        {"via.Component", "get_GameObject", "via.GameObject", false},
        {"via.GameObject", "get_Folder", "via.Folder", false},
        {"via.Folder", "get_Valid", "System.Boolean", false},
        {"via.Folder", "get_Scene", "via.Scene", false},
        {"via.SceneManager", "get_CurrentScene", "via.Scene", true}};
    for (const auto& spec : getters) {
        if (!s->tdb->find_type(db, spec.owner) || !s->tdb->find_type(db, spec.result)
            || !s->tdb->find_method(db, spec.owner, spec.name)) return HelperPreflight::Unavailable;
        if (!wmp_arm::method(s, spec.owner, spec.name, spec.result, {}, spec.stat)) return HelperPreflight::Mismatch;
    }
    if (!s->tdb->find_type(db, "System.Type")
        || !s->tdb->find_method(db, "via.GameObject", "getComponent(System.Type)")) return HelperPreflight::Unavailable;
    return wmp_arm::method(s, "via.GameObject", "getComponent(System.Type)", "via.Component", {"System.Type"})
        ? HelperPreflight::Ready : HelperPreflight::Mismatch;
}

// One call's known credits only. No journal, cross-call owner, or destructor SDK
// call while either Scene lock is held. Unknown SDK effects are never replayed.
class HelperCredits {
    References& refs;
    std::array<Object, 256> objects{};
    std::array<Resource, 16> resources{};
    unsigned no{}, nr{};
public:
    explicit HelperCredits(References& r) : refs(r) {}
    void take(Object p) {
        if (!p) return;
        if (no == objects.size()) throw std::runtime_error("helper object credit bound");
        refs.sdk->managed_object->add_ref(p); objects[no++] = p;
    }
    void take(Resource p) {
        if (!p) return;
        if (nr == resources.size()) throw std::runtime_error("helper resource credit bound");
        refs.sdk->resource->add_ref(p); resources[nr++] = p;
    }
    ~HelperCredits() {
        while (nr) refs.release(resources[--nr]);
        while (no) refs.release(objects[--no]);
    }
};
template<class Memory> class HelperOperation {
    using Op = Operation<Memory>;
    const REFrameworkSDKData* sdk;
    Memory& memory;
    HelperCredits credits;
    Op op;
    const wmp_human_aux::Policy* human{};
    std::array<typename Op::Original, 15> prefix{};
    REFrameworkMethodHandle valid{}, owner{}, component{}, folder{}, folder_valid{}, folder_scene{}, current_scene{};
    Object runtime_type{}, first_folder{}, first_scene{};
    bool captured{};
    wmp_arm::Selection selection{};
    bool asset(Object object, Resource& out) {
        if (!op.is(object, layer_type)) return false;
        Object h{};
        if (!op.read(op.get_asset, object, h)) return false;
        if (!h) { out = nullptr; return true; }
        if (!op.is(h, op.holder_type) || sdk->managed_object->get_size(h) != 24
            || !memory.range(reinterpret_cast<uintptr_t>(h), 24, false)) return false;
        credits.take(h);
        if (!op.holder_resource(h, out)) return false;
        if (out && (!memory.range(reinterpret_cast<uintptr_t>(out), 0x30, false)
            || reinterpret_cast<uintptr_t>(out) % alignof(void*))) return false;
        return true;
    }
    bool prove() {
        if (!op.is(op.root, "via.GameObject") || !op.is(op.component, "via.motion.JointConstraints")) return false;
        Object actual{}, parent{}, f{}, s{}, current{};
        uint8_t v{};
        if (!op.read(valid, op.component, v) || v != 1 || !op.read(owner, op.component, parent) || parent != op.root
            || !op.read(component, op.root, actual, {reinterpret_cast<uintptr_t>(runtime_type)}) || actual != op.component) return false;
        credits.take(actual);
        if (!op.read(folder, op.root, f) || !op.is(f, "via.Folder")) return false;
        credits.take(f);
        if (!op.read(folder_valid, f, v) || v != 1 || !op.read(folder_scene, f, s) || !op.is(s, "via.Scene")) return false;
        credits.take(s);
        if (!op.read(current_scene, nullptr, current) || current != s) return false;
        credits.take(current);
        Object recheck{};
        if (!op.read(folder, op.root, recheck) || recheck != f) return false;
        credits.take(recheck);
        if (captured) return f == first_folder && s == first_scene;
        first_folder = f; first_scene = s;
        return true;
    }
    bool matches(unsigned count, unsigned extra = 0) {
        int32_t n{};
        if (!op.read(op.get_count, op.component, n) || n != int32_t(count + extra)) return false;
        for (unsigned i = 0; i < count; ++i) {
            Object l{}; Resource r{};
            if (!op.read(op.get_layer, op.component, l, {i}) || l != prefix[i].layer
                || !op.is(l, layer_type) || !asset(l, r) || r != prefix[i].asset) return false;
        }
        return op.read(op.get_count, op.component, n) && n == int32_t(count + extra);
    }
public:
    HelperOperation(const REFrameworkSDKData* s, Memory& m, References& refs, Diagnostic& d, uintptr_t r, uintptr_t c, const wmp_human_aux::Policy* policy = nullptr)
        : sdk(s), memory(m), credits(refs), op(s, m, refs, d, r, c, true), human(policy) {}
    bool metadata() {
        if (!op.resolve() || !sdk->managed_object->get_size || !sdk->type_definition->get_runtime_type) return false;
        valid = wmp_arm::method(sdk, "via.Component", "get_Valid", "System.Boolean", {});
        owner = wmp_arm::method(sdk, "via.Component", "get_GameObject", "via.GameObject", {});
        component = wmp_arm::method(sdk, "via.GameObject", "getComponent(System.Type)", "via.Component", {"System.Type"});
        folder = wmp_arm::method(sdk, "via.GameObject", "get_Folder", "via.Folder", {});
        folder_valid = wmp_arm::method(sdk, "via.Folder", "get_Valid", "System.Boolean", {});
        folder_scene = wmp_arm::method(sdk, "via.Folder", "get_Scene", "via.Scene", {});
        current_scene = wmp_arm::method(sdk, "via.SceneManager", "get_CurrentScene", "via.Scene", {}, true);
        if (!valid || !owner || !component || !folder || !folder_valid || !folder_scene || !current_scene) return false;
        runtime_type = sdk->type_definition->get_runtime_type(op.type("via.motion.JointConstraints"));
        if (!op.is(runtime_type, "System.Type")) return false;
        credits.take(runtime_type);
        op.helper_context = this;
        op.helper_asset = [](void* p, Object l, Resource& r) { return static_cast<HelperOperation*>(p)->asset(l, r); };
        op.helper_owner = [](void* p) { return static_cast<HelperOperation*>(p)->prove(); };
        return true;
    }
    template<class Lock> int run(unsigned count, bool resident, Lock acquire, wmp_arm::Selection* receipt) {
        {
            auto lock = acquire();
            if (!lock.held) return Busy;
            if (!op.is(op.root, "via.GameObject") || !op.is(op.component, "via.motion.JointConstraints")) return BadOwner;
            credits.take(op.root); credits.take(op.component);
            if (!prove()) return BadOwner;
            int32_t n{};
            if (!op.read(op.get_count, op.component, n) || n != int32_t(count)) return CountChanged;
            selection = {resident, 0, false};
            for (unsigned i = 0; i < count; ++i) {
                auto& row = prefix[i];
                if (!op.read(op.get_layer, op.component, row.layer, {i}) || !op.is(row.layer, layer_type)) return BadOwner;
                credits.take(row.layer);
                if (!asset(row.layer, row.asset)) return ReadbackFailed;
                credits.take(row.asset);
                if (resident) {
                    const auto found = human ? wmp_human_aux::resource(memory, reinterpret_cast<uintptr_t>(row.asset))
                        : wmp_arm::resource(memory, reinterpret_cast<uintptr_t>(row.asset));
                    selection.known &= found.known;
                    selection.existing |= found.existing;
                    selection.pinky_output |= found.pinky_output;
                    selection.extra_output |= found.extra_output;
                }
            }
            captured = true;
            if (!prove() || !matches(count)) return CountChanged;
            if (receipt) *receipt = selection;
            if (human) {
                if (!selection.known) return BadSignature;
                if (!wmp_human_aux::missing(selection)) return Applied;
            } else if (selection.pinky_output) return Applied;
        }
        const auto selected = human ? wmp_human_aux::path(*human, selection) : wmp_arm::path(selection);
        const int prepared = op.prepare(selected.c_str());
        if (prepared != Applied) return prepared;
        {
            auto lock = acquire();
            if (!lock.held) return Busy;
            if (!prove()) return BadOwner;
            if (!matches(count)) return CountChanged;
            if (human) {
                wmp_arm::Selection current{true, 0, false};
                for (unsigned i = 0; i < count; ++i) {
                    const auto found = wmp_human_aux::resource(memory, reinterpret_cast<uintptr_t>(prefix[i].asset));
                    if (!found.known) return BadSignature;
                    current.existing |= found.existing;
                }
                if (current.existing != selection.existing) return CountChanged;
                const auto r = reinterpret_cast<uintptr_t>(op.resource_pin.value);
                if (!wmp_human_aux::loaded(memory, r)) return Busy;
                const auto prepared = wmp_human_aux::candidate(memory, r, human->female);
                if (!prepared.known || prepared.extra_output
                    || prepared.existing != wmp_human_aux::missing(selection)) return BadSignature;
            }
            for (const auto& row : prefix)
                if (row.asset && row.asset == op.resource_pin.value) return Applied;
            // The original prefix is supplied, never recaptured after loading.
            const int result = op.commit(count, &prefix);
            if (result != Applied) return result;
            int failure = ReadbackFailed;
            try {
                Resource assigned{}; Object tail{};
                if (matches(count, 1) && prove() && op.read(op.get_layer, op.component, tail, {count})
                    && tail == op.layer.value && asset(tail, assigned) && assigned == op.resource_pin.value) return Applied;
            } catch (...) { failure = Unexpected; }
            return op.rollback(prefix, count, op.layer.value) ? failure : RollbackFailed;
        }
    }
};
template<class Memory, class Lock> int execute_helpers(const REFrameworkSDKData* sdk, Memory& memory,
        uintptr_t root, uintptr_t component, unsigned count, bool holder_certified, bool resident_certified,
        Lock acquire, Diagnostic* output = nullptr, wmp_arm::Selection* receipt = nullptr) noexcept {
    if (!root || !component || root == component || count < 1 || count > 15) return BadArguments;
    if (!available(sdk)) return MissingApi;
    if (!holder_certified) return BadSignature;
    References refs{sdk};
    Diagnostic local;
    int result = Unexpected;
    try {
        HelperOperation<Memory> operation(sdk, memory, refs, output ? *output : local, root, component);
        result = operation.metadata() ? operation.run(count, resident_certified, acquire, receipt) : BadSignature;
    } catch (...) { result = Unexpected; }
    return refs.cleanup_failed ? CleanupFailed : result;
}

// Legacy fallback is possible only before any helper target/factory dispatch.
// Once the helper path is entered, every status/exception is returned terminally.
template<class Memory, class Lock, class Legacy> int dispatch_helpers(const REFrameworkSDKData* sdk, Memory& memory,
        uintptr_t root, uintptr_t component, unsigned count, wmp_arm::Capabilities capability,
        Lock acquire, Legacy legacy, Diagnostic* output = nullptr, wmp_arm::Selection* receipt = nullptr) noexcept {
    if (!root || !component || root == component || count < 1 || count > 15) return BadArguments;
    if (!available(sdk)) return MissingApi;
    try {
        if (capability.uncertain) return Unexpected;
        if (!capability.holder) return capability.fallback_allowed ? legacy() : BadSignature;
        const auto preflight = helper_preflight(sdk);
        if (preflight == HelperPreflight::Unavailable) return legacy();
        if (preflight == HelperPreflight::Mismatch) return BadSignature;
        return execute_helpers(sdk, memory, root, component, count, true, capability.resident,
            acquire, output, receipt);
    } catch (...) { return Unexpected; }
}
} // namespace bsfn_resource
