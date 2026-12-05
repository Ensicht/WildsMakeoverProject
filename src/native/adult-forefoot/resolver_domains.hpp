#pragma once
#include <algorithm>
#include "wmp_aim_semantics.hpp"
#pragma once
#include <vector>

namespace wmp_lookup {
// b02d4b0 uses b02d560's unsigned-hash binary search on 8-byte (hash,index)
// entries when +0x60 is populated, and an ordered Joint-list walk otherwise.
// Nothing here calls the game, creates a native cache or retains a native object.
template<class Memory> struct Domains {
    using Address = std::uintptr_t;
    using Cache = wmp_aim_semantics::CachedBindings<Memory>;
    enum State { Unread, Ready, Pending, Unknown, Invalid };
    struct Domain {
        State state{Unread};
        Address transform{}, skeleton{}, list{}, info{}, search{}, joint_begin{}, joint_bytes{};
        bool bulk_joints{};
        std::uint32_t count{};
        struct Entry { Address joint; std::uint32_t hash; std::int32_t index; };
        struct MapEntry { std::uint32_t hash; std::int32_t index; };
        std::vector<Entry> entries;
        std::vector<MapEntry> map_entries;
    };
    const Cache& cache;
    Address layer{}, part{}, component{};
    mutable Domain local, parent;
    mutable Address transform{}, parent_value{};
    mutable bool host_read{}, host_valid{};
    mutable State host_state{Unread};
    Domains(const Cache& c, Address l, Address p, Address component_)
        : cache(c), layer(l), part(p), component(component_) {}
    bool host() const {
        if (host_read) return host_valid;
        host_read = true;
        host_state = Invalid;
        const auto& m = cache.m;
        if (!part || !component || !wmp_aim_semantics::span(m, component, 1, 0x18)
            || !wmp_aim_semantics::span(m, part, 1, 0x20)
            || forefoot::value<Address>(layer, 0x10) != component
            || forefoot::value<Address>(component, 0x10) != part) return false;
        transform = forefoot::value<Address>(part, 0x18);
        if (!transform) { host_state = Pending; return false; }
        if (!wmp_aim_semantics::span(m, transform, 1, 0xd0)
            || forefoot::value<Address>(transform, 0x10) != part) return false;
        parent_value = forefoot::value<Address>(transform, 0x60);
        host_valid = true;
        host_state = Ready;
        return true;
    }
    State read(Domain& d, Address t) const {
        if (d.state != Unread) return d.state;
        const auto& m = cache.m;
        d.transform = t;
        if (!wmp_aim_semantics::span(m, t, 1, 0xd0)) return d.state = Invalid;
        d.skeleton = forefoot::value<Address>(t, 0xc8);
        if (!d.skeleton) return d.state = Pending;
        if (!wmp_aim_semantics::span(m, d.skeleton, 1, 0x70)
            || forefoot::value<Address>(d.skeleton, 0x10) != t) return d.state = Invalid;
        d.search = forefoot::value<Address>(d.skeleton, 0x60);
        d.count = forefoot::value<std::uint32_t>(d.skeleton, 0x20);
        d.list = forefoot::value<Address>(d.skeleton, 0x68);
        d.info = forefoot::value<Address>(d.skeleton, 0x58);
        if (d.count > 2048 || !wmp_aim_semantics::span(m, d.list, 1, 0x20)
            || forefoot::value<std::uint32_t>(d.list, 0x1c) != d.count
            || !wmp_aim_semantics::span(m, d.list + 0x20, d.count, 8)
            || !wmp_aim_semantics::span(m, d.info, d.count, 64)) return d.state = Invalid;
        if (d.search) {
            if (!wmp_aim_semantics::span(m, d.search, d.count, 8)) return d.state = Invalid;
            d.map_entries.reserve(d.count);
            for (unsigned i = 0; i < d.count; ++i) {
                const auto hash = forefoot::value<std::uint32_t>(d.search + i * 8ULL);
                const auto index = forefoot::value<std::int32_t>(d.search + i * 8ULL, 4);
                // Negative entries are native misses, not unsigned array indices.
                if (index >= std::int32_t(d.count)
                    || (i && hash < d.map_entries.back().hash)) return d.state = Invalid;
                d.map_entries.push_back({hash, index});
            }
            return d.state = Ready;
        }
        // The list and all Joint relations are still checked. Only permission
        // checks share one span when the complete Joint set is readable together.
        if (d.count) {
            Address lo = UINTPTR_MAX, hi = 0;
            for (unsigned i = 0; i < d.count; ++i) {
                const auto p = forefoot::value<Address>(d.list + 0x20 + i * 8ULL);
                lo = std::min(lo, p); hi = std::max(hi, p);
            }
            if (hi <= UINTPTR_MAX - 0x20) {
                d.joint_begin = lo; d.joint_bytes = hi - lo + 0x20;
                d.bulk_joints = wmp_aim_semantics::span(m, lo, 1, d.joint_bytes);
            }
        }
        d.entries.reserve(d.count);
        for (unsigned i = 0; i < d.count; ++i) {
            const auto p = forefoot::value<Address>(d.list + 0x20 + i * 8ULL);
            if ((!d.bulk_joints && !wmp_aim_semantics::span(m, p, 1, 0x20))
                || forefoot::value<Address>(p, 0x10) != d.skeleton
                || forefoot::value<std::int32_t>(p, 0x18) != std::int32_t(i)) return d.state = Invalid;
            const auto hash = forefoot::value<std::uint32_t>(d.info + i * 64ULL, 8);
            d.entries.push_back({p, hash, std::int32_t(i)});
        }
        return d.state = Ready;
    }
    struct Lookup { State state{Pending}; Address joint{}; bool absent{}; };
    Lookup search(Domain& d, std::uint32_t hash) const {
        if (!d.search) {
            for (const auto& e : d.entries) if (e.hash == hash) return {Ready, e.joint};
            return {Ready, 0, true};
        }
        // Exact b02d560 midpoint, unsigned comparison and signed-index result.
        std::int32_t low{}, high = std::int32_t(d.count) - 1, index = -1;
        while (low <= high) {
            const auto mid = (low + high) >> 1;
            const auto e = d.map_entries[unsigned(mid)];
            if (e.hash == hash) { index = e.index; break; }
            if (e.hash < hash) low = mid + 1;
            else high = mid - 1;
        }
        if (index < 0) return {Ready, 0, true};
        const auto& m = cache.m;
        const auto p = forefoot::value<Address>(d.list + 0x20 + unsigned(index) * 8ULL);
        if (!wmp_aim_semantics::span(m, p, 1, 0x20)
            || forefoot::value<Address>(p, 0x10) != d.skeleton
            || forefoot::value<std::int32_t>(p, 0x18) != index
            || forefoot::value<std::uint32_t>(d.info + unsigned(index) * 64ULL, 8) != hash) return {Invalid};
        d.entries.push_back({p, hash, index});
        return {Ready, p};
    }
    Lookup find(std::uint32_t hash) const {
        if (!host()) return {host_state};
        auto s = read(local, transform);
        if (s != Ready) return {s};
        const auto own = search(local, hash);
        if (!own.absent) return own;
        // a6299e0 only searches the immediate untagged parent, not arbitrary
        // ancestors and not an assumed Root supplied by a name-based query.
        if (!parent_value || (parent_value & 1)) return {Ready, 0, true};
        s = read(parent, parent_value);
        if (s != Ready) return {s};
        return search(parent, hash);
    }
    bool stable() const {
        if (!host_read) return true;
        const auto& m = cache.m;
        if (!host_valid || !wmp_aim_semantics::span(m, layer, 1, 0x18)
            || !wmp_aim_semantics::span(m, component, 1, 0x18) || !wmp_aim_semantics::span(m, part, 1, 0x20)
            || !wmp_aim_semantics::span(m, transform, 1, 0xd0)
            || forefoot::value<Address>(layer, 0x10) != component
            || forefoot::value<Address>(component, 0x10) != part
            || forefoot::value<Address>(part, 0x18) != transform
            || forefoot::value<Address>(transform, 0x10) != part
            || forefoot::value<Address>(transform, 0x60) != parent_value) return false;
        for (const auto* d : {&local, &parent}) {
            if (d->state != Ready) continue;
            if (!wmp_aim_semantics::span(m, d->transform, 1, 0xd0)
                || !wmp_aim_semantics::span(m, d->skeleton, 1, 0x70)
                || !wmp_aim_semantics::span(m, d->list, 1, 0x20)
                || !wmp_aim_semantics::span(m, d->info, d->count, 64)
                || !wmp_aim_semantics::span(m, d->list + 0x20, d->count, 8)
                || forefoot::value<Address>(d->transform, 0xc8) != d->skeleton
                || forefoot::value<Address>(d->skeleton, 0x10) != d->transform
                || forefoot::value<Address>(d->skeleton, 0x60) != d->search
                || forefoot::value<Address>(d->skeleton, 0x68) != d->list
                || forefoot::value<Address>(d->skeleton, 0x58) != d->info
                || forefoot::value<std::uint32_t>(d->skeleton, 0x20) != d->count
                || forefoot::value<std::uint32_t>(d->list, 0x1c) != d->count) return false;
            if (d->search) {
                if (!wmp_aim_semantics::span(m, d->search, d->count, 8)) return false;
                for (unsigned i = 0; i < d->count; ++i) {
                    if (forefoot::value<std::uint32_t>(d->search + i * 8ULL) != d->map_entries[i].hash
                        || forefoot::value<std::int32_t>(d->search + i * 8ULL, 4) != d->map_entries[i].index) return false;
                }
            }
            if (d->bulk_joints && !wmp_aim_semantics::span(m, d->joint_begin, 1, d->joint_bytes)) return false;
            for (const auto& entry : d->entries) {
                const auto p = entry.joint;
                const auto index = unsigned(entry.index);
                if ((!d->bulk_joints && !wmp_aim_semantics::span(m, p, 1, 0x20))
                    || forefoot::value<Address>(d->list + 0x20 + index * 8ULL) != p
                    || forefoot::value<Address>(p, 0x10) != d->skeleton
                    || forefoot::value<std::int32_t>(p, 0x18) != entry.index
                    || forefoot::value<std::uint32_t>(d->info + index * 64ULL, 8) != entry.hash) return false;
            }
        }
        return true;
    }
};
}

namespace wmp_lookup {
using Address = std::uintptr_t;
template<class Memory> struct Bindings {
    wmp_aim_semantics::CachedBindings<Memory> cached;
    mutable bool cold{}, unproved{};
    mutable unsigned absent{};
    Domains<Memory> domains;
    Bindings(const Memory& m, Address layer, std::uint32_t count, Address part, Address component)
        : cached(wmp_aim_semantics::CachedBindings<Memory>::from_layer(m, layer, count)), domains{cached, layer, part, component} {}
    wmp_aim_semantics::Binding resolved(std::int32_t index, std::uint32_t expected, bool symmetric, Address p) const {
        wmp_aim_semantics::Binding b{};
        b.index = index; b.expected_hash = expected;
        typename wmp_aim_semantics::CachedBindings<Memory>::Joint j{};
        if (!cached.joint(p, j) || j.hash != expected) { b.invalid = true; return b; }
        b.cached_joint = p; b.cached_owner = j.owner; b.cached_joint_index = j.index; b.cached_hash = j.hash;
        const auto& m = cached.m;
        const auto count = forefoot::value<std::uint64_t>(j.owner, 0x50);
        if (count) {
            const auto map = forefoot::value<Address>(j.owner, 0x48);
            if (count != j.count || !wmp_aim_semantics::span(m, map, count, 2)) { b.invalid = true; return b; }
            b.map_index = forefoot::value<std::int16_t>(map + std::uint32_t(j.index) * 2ULL);
            if (b.map_index >= 0) {
                const auto t = forefoot::value<Address>(j.owner, 0x10);
                if (!wmp_aim_semantics::span(m, t, 1, 0x68)) { b.invalid = true; return b; }
                const auto parent = forefoot::value<Address>(t, 0x60);
                if ((parent & 1) || !wmp_aim_semantics::span(m, parent, 1, 0xd0)) { b.invalid = true; return b; }
                const auto skeleton = forefoot::value<Address>(parent, 0xc8);
                if (!skeleton) { cold = unproved = true; return b; }
                if (!wmp_aim_semantics::span(m, skeleton, 1, 0x70)) { b.invalid = true; return b; }
                const auto list = forefoot::value<Address>(skeleton, 0x68);
                if (!wmp_aim_semantics::span(m, list, 1, 0x20)) { b.invalid = true; return b; }
                const auto n = forefoot::value<std::uint32_t>(list, 0x1c);
                if (!n || n > 2048 || unsigned(b.map_index) >= n || !wmp_aim_semantics::span(m, list + 0x20, n, 8)) { b.invalid = true; return b; }
                typename wmp_aim_semantics::CachedBindings<Memory>::Joint target{};
                if (!cached.joint(forefoot::value<Address>(list + 0x20 + unsigned(b.map_index) * 8ULL), target)
                    || target.owner != skeleton || target.index != b.map_index) { b.invalid = true; return b; }
                j = target;
            }
        }
        b.verified = true; b.effective_hash = j.hash; b.effective_joint = j.p;
        b.effective_owner = j.owner; b.effective_joint_index = j.index;
        (void)symmetric; // Aim has one effective output.
        return b;
    }
    wmp_aim_semantics::Binding operator()(std::int32_t index, std::uint32_t expected, bool symmetric) const {
        wmp_aim_semantics::Binding invalid{}; invalid.invalid = true;
        const auto& m = cached.m;
        const auto p = cached.state;
        const auto n = cached.hash_count;
        if (!n || n > 2048 || index < 0 || std::uint32_t(index) >= n
            || !wmp_aim_semantics::span(m, p, 1, 0x78)) return invalid;
        const auto c = forefoot::value<Address>(p, 0x38), h = forefoot::value<Address>(p, 0x68);
        const auto cn = forefoot::value<std::uint64_t>(p, 0x40), hn = forefoot::value<std::uint64_t>(p, 0x70);
        // Canonically empty storage or a valid matching hash table with an
        // empty destination slot is unresolved, never proved harmless. The
        // existing caller bounds readiness retries; a null slot alone does
        // not prove native fallback will ever find the author's target bone.
        // Mixed pointer/length or stale nonnull Joint data is not a cold cache.
        if (!c && !cn && !h && !hn) { cold = unproved = true; return {}; }
        if (cn != n || hn != n || !wmp_aim_semantics::span(m, c, n, 8)
            || !wmp_aim_semantics::span(m, h, n, 4)
            || forefoot::value<std::uint32_t>(h + std::uint32_t(index) * 4ULL) != expected) return invalid;
        auto b = cached(index, expected, symmetric);
        if (!b.invalid && !b.verified) {
            const auto found = domains.find(expected);
            if (found.state == Domains<Memory>::Invalid) { b.invalid = true; return b; }
            if (found.absent) { ++absent; return b; }
            if (found.joint) return resolved(index, expected, symmetric, found.joint);
            unproved = true;
            cold |= found.state == Domains<Memory>::Pending;
        }
        return b;
    }
};


}
