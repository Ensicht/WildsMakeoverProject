    unsigned mapped = 0;
    for (unsigned foot : {0u, 3u}) {
        if (bi[foot + (adult || native_small ? 0 : 1)] < 0) continue;
        const int heel = proxies[foot], front = proxies[foot+1], toe = proxies[foot+2];
        if (heel < 0 || front < 0 || toe < 0 ||
            value<int16_t>(rb,heel*64+12) != ri[foot]) return BadChain;
        const auto front_parent = value<int16_t>(rb,front*64+12);
        const auto toe_parent = value<int16_t>(rb,toe*64+12);
        const bool follows_toe = toe_parent == ri[foot+2];
        if (native_small) {
            if (front_parent != heel || !follows_toe) return BadChain;
        } else if (front_parent == heel) {
            // Linked soles use the driven ankle pivot, not an offset heel or the native toe.
            if (toe_parent != front) return BadChain;
        } else if (adult || front_parent != ri[foot]) {
            return BadChain;
        }
        if (!follows_toe && toe_parent != front) return BadChain;
        const auto hinge = bind_pose(rb,heel);
        if (!valid_pose(hinge) || (!native_small && (hinge.rotation[0] < 0 ||
            hinge.rotation[0] > .208f || hinge.rotation[3] < .978f)) ||
            std::abs(hinge.rotation[1]) > 1e-4f || std::abs(hinge.rotation[2]) > 1e-4f ||
            hinge.rotation[3] < 0) return BadPose;
        // The adaptive adult pivot is unit length and bounded to [0, 15] degrees.
        const auto x = hinge.rotation[0], w = hinge.rotation[3];
        if (adult ? (x > .1305362f || w < .9914348f || std::abs(x*x+w*w-1.f) > 1e-4f)
                  : !native_small && x == 0) return BadPose;
        for (unsigned i = 0; i < 3; ++i)
            if (std::abs(hinge.scale[i]-1.f) > 1e-4f ||
                std::abs(hinge.position[i]) > (front_parent == heel ? 1e-4f : .1f)) return BadPose;
        for (unsigned k = foot; k < foot+3; ++k) {
            if (bi[k] < 0) continue;
            if (k != foot) {
                const auto root_bind = bind_pose(rb,ri[k]);
                const auto part_bind = bind_pose(bb,bi[k]);
                auto expected = root_bind;
                if (native_small) {
                    const auto render = bind_pose(rb,proxies[k]);
                    if (!valid_pose(part_bind) || !valid_pose(render) || !valid_pose(root_bind)) return BadPose;
                    if (k == foot+1) {
                        expected = part_bind;
                    } else {
                        // A zero-offset child keeps the exact animated toe
                        // position while translating its rest rotation.
                        expected = {{0,0,0,0}, {render.rotation[0],render.rotation[1],
                            render.rotation[2],render.rotation[3]}, {1,1,1,0}};
                    }
                } else if (!same_pose(root_bind,part_bind)) {
                    return BadChain;
                } else if (follows_toe && k == foot+2) {
                    // Stock small-Wyverian Toe bind is -70 degrees around local X.
                    constexpr float x = .5735765099525452f, w = .8191519975662231f;
                    const auto& q = root_bind.rotation;
                    expected = {{0,0,0,0}, {w*q[0]+x*q[3], w*q[1]-x*q[2],
                        w*q[2]+x*q[1], w*q[3]-x*q[0]}, {1,1,1,0}};
                }
                if (!same_pose(bind_pose(rb,proxies[k]),expected)) return BadChain;
            }
            const auto slot = map+bi[k]*2;
            const int16_t current = value<int16_t>(slot);
            if (current == proxies[k]) ++mapped;
            else if (current != ri[k]) return BadMapping;
            plan.maps[plan.count++] = {slot,static_cast<int16_t>(proxies[k])};
        }
    }
    if (!plan.count) return NoForefoot;
    if (mapped == plan.count) return Already;
    if (mapped) return BadMapping;
    return Applied;
}

inline Status commit(const Plan& plan) {
    // The native same-joints path follows all three root proxies on its normal
    // update. No per-frame callbacks or mutable joint locals are involved.
    for (unsigned i = 0; i < plan.count; ++i) {
        const auto& map = plan.maps[i];
        std::memcpy(reinterpret_cast<void*>(map.slot),&map.target,sizeof(map.target));
    }
    return Applied;
}
