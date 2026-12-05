#pragma once

#include <array>
#ifdef WMP_ADULT_FORWARD_OBSERVED
#include <atomic>
#endif
#include <cmath>
#include <cstdint>
#include <unordered_map>

namespace adult_forward {
using Address = std::uintptr_t;
using Ticket = std::int64_t;
using Shifts = std::array<float, 2>;
using Target = std::array<float, 4>;

inline bool offsets(Ticket left_um, Ticket right_um, Shifts& result) noexcept {
    if (left_um == 0 && right_um == 0) return false;
    result = {static_cast<float>(left_um) * 1e-6f, static_cast<float>(right_um) * 1e-6f};
    return true;
}

inline bool shift_z(Target& copy, float z) noexcept {
    if (z == 0.f || !std::isfinite(z)) return false;
    for (int axis=0; axis<3; ++axis)
        if (!std::isfinite(copy[axis]) || std::abs(copy[axis]) > 10000.f) return false;
    copy[2] += z;
    return true;
}

template<class Owner> class Registry {
public:
    struct Entry {
        Owner owner;
        Ticket ticket;
        Shifts shifts;
#ifdef WMP_ADULT_FORWARD_OBSERVED
        mutable std::array<std::atomic<Ticket>,2> applied{};
        mutable bool observe_enabled = true;
#endif
        Entry(const Owner& value, Ticket nonce, Shifts delta) : owner(value), ticket(nonce), shifts(delta) {}
    };

    bool insert(const Owner& owner, Ticket ticket, Shifts shifts) {
        if (!owner.rig || ticket <= 0) return false;
        return entries.try_emplace(owner.rig,owner,ticket,shifts).second;
    }

    const Entry* find(Address rig) const noexcept {
        const auto item = entries.find(rig);
        return item == entries.end() ? nullptr : &item->second;
    }

    bool erase(Address rig, Ticket ticket) noexcept {
        const auto item = entries.find(rig);
        if (item == entries.end() || item->second.ticket != ticket) return false;
        entries.erase(item);
        return true;
    }

    bool empty() const noexcept { return entries.empty(); }

private:
    std::unordered_map<Address, Entry> entries;
};
}
