#pragma once
#include <cmath>
#include <cstring>
#include "resource_helper.hpp"
#include "helper_append.hpp"

namespace bsfn_resource {

inline constexpr char support_reset[] = "WildsMakeoverProject/Constraints/WMPAdultSupportReset.jcns";
inline constexpr uint32_t support_bone = 3158730936U; // WMP_AdultSupport

enum class SupportOutput { Other, WritesSupport, Unknown };

// The certified resident JCNS102 General layout also used by the arm helper.
// Match a declared output, not a resource path string or merely a source hash.
template<class Memory> SupportOutput support_output(const Memory& memory, Resource resource) {
    using forefoot::value;
    using wmp_arm::span;
    const auto r = reinterpret_cast<uintptr_t>(resource);
    if (!r) return SupportOutput::Other;
    if (!span(memory, r, 1, 0x68) || value<uint8_t>(r, 0x39) != 1) return SupportOutput::Unknown;
    const auto d = value<uintptr_t>(r, 0x60);
    if (!span(memory, d, 1, 48) || value<uint32_t>(d) != 102 ||
        value<uint32_t>(d, 4) != 0x736e636a || value<uint32_t>(d, 40) != 1) return SupportOutput::Unknown;
    const auto kinds = value<uintptr_t>(d, 16), sections = value<uintptr_t>(d, 32);
    if (!span(memory, kinds, 1, 1) || !span(memory, sections, 1, 8) || value<uint8_t>(kinds) != 15)
        return SupportOutput::Unknown;
    const auto g = value<uintptr_t>(sections);
    if (!span(memory, g, 1, 160)) return SupportOutput::Unknown;
    const auto count = value<uint16_t>(g, 134);
    const auto hashes_count = value<uint32_t>(g, 128);
    const auto records = value<uintptr_t>(g, 8), hashes = value<uintptr_t>(g, 112);
    if (count > 2048 || hashes_count > 2048 || !span(memory, records, count, 80) ||
        !span(memory, hashes, hashes_count, 4)) return SupportOutput::Unknown;
    for (unsigned i = 0; i < count; ++i) {
        const auto row = records + i * 80ULL;
        if (value<uint32_t>(row, 36) != support_bone) continue;
        const auto index = value<int32_t>(row, 32);
        if (index < 0 || unsigned(index) >= hashes_count || value<uint32_t>(hashes + index * 4ULL) != support_bone)
            return SupportOutput::Unknown;
        return SupportOutput::WritesSupport;
    }
    return SupportOutput::Other;
}

template<class Memory> class SupportPairOperation {
    using Op = Operation<Memory>;
    static constexpr unsigned max_layers = 16;
    static constexpr int32_t placement_after_late_update = 1;
    HelperCredits credits;
    Op target, reset, place;
    REFrameworkMethodHandle get_stage{}, set_stage{};
    std::array<typename Op::Original, max_layers> prefix{};

    bool count(unsigned expected) {
        int32_t n{};
        auto& t = target;
        return t.read(t.get_count, t.component, n) && n == static_cast<int32_t>(expected);
    }
    bool read_layer(unsigned i, Object& out) {
        auto& t = target;
        return t.read(t.get_layer, t.component, out, {i});
    }
    bool asset(Object layer, Resource& out) {
        auto& t = target;
        out = nullptr;
        if (!layer) return true;
        Object holder{};
        if (!t.is(layer, layer_type) || !t.read(t.get_asset, layer, holder)) return false;
        if (!holder) return true;
        if (!t.holder_resource(holder, out)) return false;
        credits.take(holder);
        return true;
    }
    bool settings(Object layer, int32_t stage, bool paused) {
        auto& t = target;
        uint8_t pause{}, timing{};
        int32_t actual{};
        double blend{};
        return t.read(t.get_pause, layer, pause) && pause == static_cast<uint8_t>(paused)
            && t.read(t.get_timing, layer, timing) && timing == 1
            && t.read(get_stage, layer, actual) && actual == stage
            && t.read(t.get_blend, layer, blend) && blend == 1.0;
    }
    int prepare(Op& op, const char* path, unsigned stage) {
        const int result = op.prepare(path);
        if (result != Applied) return result;
        const auto layer = op.layer.value;
        if (!op.call(set_stage, layer, {stage}) || !op.call(op.set_timing, layer, {1})) return InvokeFailed;
        return settings(layer, static_cast<int32_t>(stage), true) ? Applied : ReadbackFailed;
    }
    bool unchanged(unsigned n) {
        for (unsigned i = 0; i < n; ++i) {
            Object l{}; Resource r{};
            if (!read_layer(i, l) || l != prefix[i].layer ||
                !asset(l, r) || r != prefix[i].asset) return false;
        }
        return true;
    }
    bool attached(unsigned index, const Op& expected) {
        Object l{}; Resource r{};
        return read_layer(index, l) && l == expected.layer.value &&
            asset(l, r) && r == expected.resource_pin.value;
    }
    bool state(unsigned n, bool active) {
        return target.owner() && count(n + 2) && unchanged(n) &&
            attached(n, reset) && attached(n + 1, place) &&
            settings(reset.layer.value, 0, !active) && settings(place.layer.value, placement_after_late_update, !active);
    }
    bool rollback(unsigned n, bool activation_started) noexcept {
        try {
            auto& t = target;
            if (!t.owner()) return false;
            if (count(n)) return unchanged(n);
            if (!count(n + 2) || !unchanged(n)) return false;
            Object a{}, b{};
            if (!read_layer(n, a) || (a && a != reset.layer.value) ||
                !read_layer(n + 1, b) || (b && b != place.layer.value)) return false;
            if (activation_started) {
                // Park only proven private layers. If shrink fails, a retained
                // half-pair stays inert where the native setters permit it.
                for (auto l : {a, b}) if (l) {
                    try { t.call(t.set_blend, l, {0}); } catch (...) {}
                    try { t.call(t.set_pause, l, {1}); } catch (...) {}
                }
                Object check_a{}, check_b{};
                if (!t.owner() || !count(n + 2) || !unchanged(n) ||
                    !read_layer(n, check_a) || check_a != a ||
                    !read_layer(n + 1, check_b) || check_b != b) return false;
            }
            // A throwing/error return may already have shrunk the list. Observe, don't replay.
            try { t.call(t.set_count, t.component, {n}); } catch (...) {}
            return t.owner() && count(n) && unchanged(n);
        } catch (...) { return false; }
    }
    int commit(unsigned expected) {
        auto& t = target;
        // The live-proven prototype checks the typed component's owner slot.
        // ResourceSceneLock already guards the captured current scene.
        if (!t.owner()) return BadOwner;
        credits.take(t.root);
        credits.take(t.component);
        int32_t actual{};
        if (!t.read(t.get_count, t.component, actual)) return InvokeFailed;
        if (actual < 0 || actual > static_cast<int32_t>(max_layers)) return CountChanged;
        const auto n = static_cast<unsigned>(actual);
        const auto reset_resource = reset.resource_pin.value, place_resource = place.resource_pin.value;
        unsigned support_count = 0;
        for (unsigned i = 0; i < n; ++i) {
            auto& row = prefix[i];
            if (!read_layer(i, row.layer) || (row.layer && !t.is(row.layer, layer_type))) return ReadbackFailed;
            credits.take(row.layer);
            if (!asset(row.layer, row.asset)) return ReadbackFailed;
            credits.take(row.asset);
            if (row.asset == reset_resource || row.asset == place_resource) {
                ++support_count;
            } else if (support_output(t.memory, row.asset) == SupportOutput::WritesSupport) {
                return ReadbackFailed;
            }
        }
        if (!t.owner()) return BadOwner;
        if (!count(n) || !unchanged(n)) return CountChanged;
        if (support_count) {
            if (support_count != 2 || prefix[n - 2].asset != reset_resource || prefix[n - 1].asset != place_resource
                || prefix[n - 2].layer == prefix[n - 1].layer || (n != expected && n != expected + 2))
                return ReadbackFailed;
            const auto place_layer = prefix[n - 1].layer;
            const bool correct_phase = settings(place_layer, placement_after_late_update, false);
            const bool legacy_phase = !correct_phase && settings(place_layer, 2, false);
            return settings(prefix[n - 2].layer, 0, false) && (correct_phase || legacy_phase)
                ? Applied : ReadbackFailed;
        }
        if (n != expected || n > max_layers - 2) return CountChanged;
        int failure = InvokeFailed;
        bool activation_started = false;
        try {
            Object a{}, b{};
            if (t.call(t.set_count, t.component, {n + 2}) && count(n + 2) && unchanged(n)
                && read_layer(n, a) && !a && read_layer(n + 1, b) && !b && t.owner()
                && t.call(t.set_layer, t.component, {n, reinterpret_cast<uintptr_t>(reset.layer.value)})
                && count(n + 2) && attached(n, reset) && read_layer(n + 1, b) && !b && t.owner()
                && t.call(t.set_layer, t.component, {n + 1, reinterpret_cast<uintptr_t>(place.layer.value)})
                && state(n, false)) {
                activation_started = true;
                if (t.call(t.set_pause, reset.layer.value, {0}) && t.call(t.set_pause, place.layer.value, {0})
                    && state(n, true)) return Applied;
            }
        } catch (...) { failure = Unexpected; }
        return rollback(n, activation_started) ? failure : RollbackFailed;
    }
public:
    SupportPairOperation(const REFrameworkSDKData* sdk, Memory& m, References& refs, Diagnostic& d,
                         uintptr_t root, uintptr_t component)
        : credits(refs), target(sdk, m, refs, d, root, component, true), reset(sdk, m, refs, d, root, component, true),
          place(sdk, m, refs, d, root, component, true) {}
    template<class Lock> int run(unsigned count, unsigned value, Lock acquire, bool geometry) {
        auto& t = target;
        if (!t.resolve()) return BadSignature;
        get_stage = t.method(layer_type, "get_OverrideUpdateTiming", "via.motion.ConstraintsUpdate", {});
        set_stage = t.method(layer_type, "set_OverrideUpdateTiming", "System.Void", {"via.motion.ConstraintsUpdate"});
        if (!get_stage || !set_stage) return BadSignature;
        char path[80]{};
        if (geometry)
            std::snprintf(path, sizeof(path), "WMPSkeleton/Constraints/WMPAdultSupportGeometry%08x.jcns", value);
        else
            std::snprintf(path, sizeof(path), "WildsMakeoverProject/Constraints/WMPAdultSupportPlace%02u.jcns", value);
        const int a = prepare(reset, support_reset, 0);
        if (a != Applied) return a;
        const int b = prepare(place, path, placement_after_late_update);
        if (b != Applied) return b;
        if (reset.resource_pin.value == place.resource_pin.value || reset.layer.value == place.layer.value)
            return ReadbackFailed;
        // The two factory paths are build-pinned. Only nonmatching existing
        // resources are inspected, to detect other writers when recognizable.
        auto lock = acquire();
        return lock.held ? commit(count) : Busy;
    }
};

template<class Memory, class Lock>
int execute_support_pair(const REFrameworkSDKData* sdk, Memory& memory, uintptr_t root, uintptr_t component,
                         unsigned count, unsigned value, Lock acquire, bool geometry = false) noexcept {
    if (!root || !component || root == component || count > 16) return BadArguments;
    if (geometry) {
        float centimetres{};
        static_assert(sizeof(centimetres) == sizeof(value));
        std::memcpy(&centimetres, &value, sizeof(value));
        if (!std::isfinite(centimetres)) return BadArguments;
    } else if (value < 17 || value > 48) {
        return BadArguments; // Original integer-mm API remains available.
    }
    if (!available(sdk)) return MissingApi;
    References refs{sdk};
    Diagnostic diagnostic;
    int result = Unexpected;
    try {
        SupportPairOperation<Memory> operation(sdk, memory, refs, diagnostic, root, component);
        result = operation.run(count, value, acquire, geometry);
    } catch (...) { result = Unexpected; }
    return refs.cleanup_failed ? CleanupFailed : result;
}

} // namespace bsfn_resource
