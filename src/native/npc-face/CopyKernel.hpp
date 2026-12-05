#pragma once
#include <array>
#include <cmath>
#include <cstddef>
#include <stdexcept>

namespace wmp::npc_face {
using Value = std::array<float, 4>;
enum class Property { position, rotation, scale };

// Stock subtracts first, then adds, even for quaternion components.
inline Value transfer(Value local, const Value& source_base, const Value& target_base) {
    for (std::size_t i = 0; i != local.size(); ++i) {
        local[i] = (local[i] - source_base[i]) + target_base[i];
        if (!std::isfinite(local[i])) throw std::runtime_error("nonfinite_pose");
    }
    return local;
}

template<class Host> std::size_t copy(Host& host) {
    const auto count = host.count();
    if (count < 0 || count > 4096) throw std::runtime_error("invalid_joint_count");
    std::size_t writes{};
    for (int i = 0; i < count; ++i) {
        auto source = host.source(i);
        if (!source) continue;
        auto name = host.name(source);
        auto target = host.target(name);
        if (!target) continue;
        for (auto property : {Property::position, Property::rotation, Property::scale}) {
            const auto local = host.read(source, property, false);
            const auto source_base = host.read(source, property, true);
            const auto target_base = host.read(target, property, true);
            host.write(target, property, transfer(local, source_base, target_base));
            ++writes;
        }
    }
    return writes;
}

// Late-phase WMP callbacks must not transfer body/neck/IK poses. Keep the
// original all-name copy above unchanged as the legacy stock-equivalence path.
template<class Host> std::size_t copy_facial(Host& host) {
    const auto count = host.count();
    if (count < 0 || count > 4096) throw std::runtime_error("invalid_joint_count");
    std::size_t writes{};
    for (int i = 0; i < count; ++i) {
        auto source = host.source(i);
        if (!source) continue;
        auto name = host.name(source);
        if (!host.facial(name)) continue;
        auto target = host.target(name);
        if (!target) continue;
        for (auto property : {Property::position, Property::rotation, Property::scale}) {
            const auto local = host.read(source, property, false);
            const auto source_base = host.read(source, property, true);
            const auto target_base = host.read(target, property, true);
            host.write(target, property, transfer(local, source_base, target_base));
            ++writes;
        }
    }
    return writes;
}
}
