#pragma once
#include "forefoot_core.hpp"
namespace forefoot_heel {
using namespace forefoot;
struct Mapping { Address slot{}; int16_t target{}; };
struct Plan { std::array<Mapping,16> maps{}; unsigned count{}; };
inline Pose bind_pose(Address data,int index) {
    Pose result{};
    const auto at = data+index*64;
    std::memcpy(result.position,reinterpret_cast<void*>(at+0x20),12);
    std::memcpy(result.rotation,reinterpret_cast<void*>(at+0x10),16);
    std::memcpy(result.scale,reinterpret_cast<void*>(at+0x2c),12);
    return result;
}
template<class Memory>
Status prepare(Memory& memory, const Request& r, Plan& plan, bool adult = false, bool native_small = false, bool separated_toe = false, unsigned shared_mask = 0, bool measured = false) {
    plan = {};
    if (!r.root || r.root == r.body || r.root_object == r.body_object ||
        !memory.range(r.root, 0x100, false) || !memory.range(r.body, 0x100, false) ||
        !memory.range(r.root_object, 0x20, false) || !memory.range(r.body_object, 0x20, false) ||
        !memory.range(r.mesh, 0x2a0, false)) return BadOwner;
    if (value<Address>(r.root, 0x10) != r.root_object ||
        value<Address>(r.root_object, 0x18) != r.root ||
        value<Address>(r.body, 0x10) != r.body_object ||
        value<Address>(r.body_object, 0x18) != r.body ||
        value<Address>(r.body, 0x60) != r.root ||
        value<Address>(r.mesh, 0x10) != r.body_object ||
        value<uint8_t>(r.body, 0xfa) != 1 ||
        (value<uint8_t>(r.mesh, 0x298) & 0xc0)) return BadOwner;
    const Address rs = value<Address>(r.root, 0xc8), bs = value<Address>(r.body, 0xc8);
    if (rs == bs || !memory.range(rs, 0x70, false) || !memory.range(bs, 0x70, false) ||
        value<Address>(rs, 0x10) != r.root || value<Address>(bs, 0x10) != r.body) return BadSkeleton;
    const uint32_t rn = value<uint32_t>(rs, 0x20), bn = value<uint32_t>(bs, 0x20);
    if (rn < 6 || bn < 6 || rn > 2048 || bn > 2048) return BadSkeleton;
    const Address rb = value<Address>(rs, 0x58), bb = value<Address>(bs, 0x58);
    const Address map = value<Address>(bs, 0x48), root_map = value<Address>(rs, 0x48);
    if (value<uint64_t>(bs, 0x50) != bn || !memory.range(map, bn*2, true) ||
        !memory.range(rb, rn*64, false) || !memory.range(bb, bn*64, false) ||
        (root_map && (!memory.range(root_map, rn*2, false) || overlap(map, bn*2, root_map, rn*2))) ||
        overlap(map, bn*2, rb, rn*64) || overlap(map, bn*2, bb, bn*64)) return BadSkeleton;
    std::array<int, 6> ri{}, bi{};
    ri.fill(-1); bi.fill(-1);
    std::array<int, 6> proxies{};
    proxies.fill(-1);
    constexpr uint32_t proxy_hashes[]{0xe4d0ac52U,0x60efa59cU,0x316f3847U,0x170f394fU,0xd1fbb574U,0x538a6304U};
    for (unsigned which = 0; which < 2; ++which) {
        const Address bind = which ? bb : rb;
        const unsigned count = which ? bn : rn;
        auto& ids = which ? bi : ri;
        for (unsigned n = 0; n < count; ++n) {
            const auto hash = value<uint32_t>(bind, n*64+8);
            if (!which) for (unsigned k = 0; k < proxies.size(); ++k) {
                if (hash != proxy_hashes[k]) continue;
                if (proxies[k] >= 0) return BadChain;
                proxies[k] = static_cast<int>(n);
            }
            for (unsigned k = 0; k < hashes.size(); ++k) if (hash == hashes[k]) {
                if (ids[k] >= 0) return BadChain;
                ids[k] = static_cast<int>(n);
            }
        }
        // Render carriers may omit Toe or an entire side. Existing descendants
        // still require their real parents; the character's IK chain stays complete.
        if (!which) for (int id : ids) if (id < 0) return BadChain;
        for (unsigned side : {0u, 3u}) {
            if (ids[side+1] >= 0 && (ids[side] < 0 ||
                value<int16_t>(bind, ids[side+1]*64+12) != ids[side])) return BadChain;
            const bool native_toe = !which && native_small && ids[side] >= 0 && ids[side+2] >= 0 &&
                value<int16_t>(bind,ids[side+2]*64+12) == ids[side];
            if (!native_toe && ids[side+2] >= 0 && (ids[side+1] < 0 ||
                value<int16_t>(bind, ids[side+2]*64+12) != ids[side+1])) return BadChain;
        }
    }
    const Address list = value<Address>(bs, 0x68);
    if (!memory.range(list, 0x20, false) || value<uint32_t>(list, 0x1c) != bn ||
        !memory.range(list+0x20, bn*8, false)) return BadJoint;
    std::array<Address, 3> own{}, parent{};
    const std::array<unsigned, 3> fields{0x18, 0x28, 0x38};
    for (unsigned k = 0; k < 3; ++k) {
        own[k] = value<Address>(bs, fields[k]); parent[k] = value<Address>(rs, fields[k]);
        if (!memory.range(own[k], bn*16, true) || !memory.range(parent[k], rn*16, false)) return BadPose;
        if (overlap(map, bn*2, parent[k], rn*16) ||
            (root_map && overlap(own[k], bn*16, root_map, rn*2))) return BadPose;
    }
    for (unsigned a = 0; a < 3; ++a) {
        for (unsigned b = 0; b < 3; ++b)
            if (overlap(own[a], bn*16, parent[b], rn*16) ||
                (a != b && overlap(own[a], bn*16, own[b], bn*16))) return BadPose;
        if (overlap(own[a], bn*16, map, bn*2) || overlap(own[a], bn*16, bb, bn*64) ||
            overlap(own[a], bn*16, rb, rn*64)) return BadPose;
    }
#include "small_heel_mapping.inc"
} // namespace forefoot_heel
