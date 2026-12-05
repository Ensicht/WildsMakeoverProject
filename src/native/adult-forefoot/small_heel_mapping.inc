    bool linked_small = false;
    if (native_small) for (unsigned n = 0; n < rn; ++n)
        if (value<uint32_t>(rb, n*64+8) == 0x28283ba6U) { linked_small = true; break; }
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
        if (!valid_pose(hinge)) return BadPose;
        if (!measured) {
            if ((!native_small && (hinge.rotation[0] < 0 ||
                hinge.rotation[0] > .208f || hinge.rotation[3] < .978f)) ||
                std::abs(hinge.rotation[1]) > 1e-4f || std::abs(hinge.rotation[2]) > 1e-4f ||
                hinge.rotation[3] < 0) return BadPose;
            // The adaptive adult pivot is unit length and bounded to [0, 15] degrees.
            const auto x = hinge.rotation[0], w = hinge.rotation[3];
            if (adult ? (x > .1305362f || w < .9914348f || std::abs(x*x+w*w-1.f) > 1e-4f)
                      : !native_small && x == 0) return BadPose;
        }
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
                } else if (adult && separated_toe && k == foot+2 && !follows_toe
                           && !same_pose(root_bind,part_bind)) {
                    // The render toe keeps the original outfit bind; only the driver may move.
                    const auto render = bind_pose(rb,proxies[k]);
                    if (!valid_pose(root_bind) || !valid_pose(part_bind) || !valid_pose(render)) return BadPose;
                    float displacement = 0.f;
                    auto driver = root_bind;
                    for (unsigned i = 0; i < 3; ++i) {
                        const auto d = driver.position[i] - part_bind.position[i];
                        displacement += d*d;
                        driver.position[i] = part_bind.position[i];
                    }
                    if ((!measured && displacement > .15f*.15f) || !same_pose(driver,part_bind)) return BadChain;
                    expected = part_bind;
                } else if (!same_pose(root_bind,part_bind)) {
                    return BadChain;
                } else if (follows_toe && k == foot+2) {
                    // Stock small-Wyverian Toe bind is -70 degrees around local X.
                    constexpr float x = .5735765099525452f, w = .8191519975662231f;
                    const auto& q = root_bind.rotation;
                    expected = {{0,0,0,0}, {w*q[0]+x*q[3], w*q[1]-x*q[2],
                        w*q[2]+x*q[1], w*q[3]-x*q[0]}, {1,1,1,0}};
                }
                if (!linked_small) {
                    auto display = bind_pose(rb,proxies[k]);
                    if (measured) {
                        if (!valid_pose(display)) return BadPose;
                        // Native pose supplies the display rotations. Keep the authored offsets.
                        for (unsigned axis = 0; axis < 4; ++axis)
                            display.rotation[axis] = expected.rotation[axis];
                    }
                    if (!same_pose(display,expected)) return BadChain;
                }
            }
            const auto slot = map+bi[k]*2;
            const int16_t current = value<int16_t>(slot);
            if (current == proxies[k]) ++mapped;
            else if (current != ri[k]) return BadMapping;
            plan.maps[plan.count++] = {slot,static_cast<int16_t>(proxies[k])};
        }
    }
    if (native_small) {
        constexpr uint32_t originals[]{0x0444f390U, 0x12d8c876U, 0x0bd29dfeU, 0xa38aa67dU, 0x817df63bU, 0xae62e71bU};
        constexpr uint32_t children[]{0x28283ba6U, 0x79913b3bU, 0x2110c298U, 0x3d49b6b3U, 0x0de1beecU, 0x62d2feccU};
        std::array<int, 6> roots, targets;
        roots.fill(-1); targets.fill(-1);
        const auto note = [](int& id, unsigned n) {
            id = id == -1 ? static_cast<int>(n) : -2;
        };
        struct FootHelper { unsigned foot; uint32_t driver, display; };
        constexpr FootHelper helpers[] = {
            {0,0xbeb4a7a7U,0xa0ae5d28U}, {0,0xb69b65deU,0xbe0f7c89U},
            {3,0x34de52ffU,0xebd10689U}, {3,0x74eab84dU,0x2ba0a279U},
        };
        std::array<int,4> helper_root, helper_display;
        helper_root.fill(-1); helper_display.fill(-1);
        bool linked = false, use_sole_helpers = false;
        for (unsigned n = 0; n < rn; ++n) {
            const auto hash = value<uint32_t>(rb, n*64+8);
            for (unsigned k = 0; k < roots.size(); ++k) {
                if (hash == originals[k]) note(roots[k], n);
                if (hash == children[k]) { note(targets[k], n); linked = true; }
            }
            for (unsigned k = 0; k < helper_root.size(); ++k) {
                if (hash == helpers[k].driver) note(helper_root[k],n);
                if (hash == helpers[k].display) { note(helper_display[k],n); use_sole_helpers = true; }
            }
        }
        // An already-loaded test57 rig can still use its unextended sole plan.
        if (linked) {
            constexpr Pose identity{{0,0,0,0}, {0,0,0,1}, {1,1,1,0}};
            for (unsigned k = 0; k < roots.size(); ++k) {
                if (roots[k] < 0 || targets[k] <= roots[k] ||
                    value<int16_t>(rb, targets[k]*64+12) != roots[k]) return BadChain;
                const auto bind = bind_pose(rb, targets[k]);
                if (!valid_pose(bind) || !same_pose(bind, identity)) return BadPose;
            }
            std::array<int, 6> parts;
            std::array<int,4> helper_part;
            parts.fill(-1); helper_part.fill(-1);
            for (unsigned n = 0; n < bn; ++n) {
                const auto hash = value<uint32_t>(bb, n*64+8);
                for (unsigned k = 0; k < parts.size(); ++k) {
                    if (hash == originals[k]) note(parts[k], n);
                }
                if (use_sole_helpers && shared_mask) for (unsigned k = 0; k < helper_part.size(); ++k)
                    if ((shared_mask & (1u<<k)) && hash == helpers[k].driver) note(helper_part[k],n);
            }
            // A carrier can contain any subset, including legs without feet.
            for (unsigned k = 0; k < parts.size(); ++k) {
                if (parts[k] == -1) continue;
                if (parts[k] < 0) return BadChain;
                const auto slot = map+parts[k]*2;
                const auto current = value<int16_t>(slot);
                if (current == targets[k]) ++mapped;
                else if (current != roots[k]) return BadMapping;
                plan.maps[plan.count++] = {slot, static_cast<int16_t>(targets[k])};
            }
            for (unsigned k = 0; k < helper_part.size(); ++k) {
                const int driver = helper_root[k], display = helper_display[k], part = helper_part[k];
                const unsigned foot = helpers[k].foot;
                if (driver < 0 || display < 0 || part < 0 || bi[foot] < 0 || proxies[foot] < 0) continue;
                if (value<int16_t>(rb,driver*64+12) != ri[foot] ||
                    value<int16_t>(rb,display*64+12) != proxies[foot] ||
                    value<int16_t>(bb,part*64+12) != bi[foot]) continue;
                auto relay = bind_pose(rb,display);
                const auto authored = bind_pose(bb,part);
                if (!valid_pose(relay) || !valid_pose(authored)) continue;
                float similarity = 0.f;
                for (unsigned axis = 0; axis < 4; ++axis) similarity += relay.rotation[axis]*authored.rotation[axis];
                if (similarity < 0.f) for (auto& v : relay.rotation) v = -v;
                if (!same_pose(relay,authored)) continue;
                const auto slot = map+part*2;
                const auto current = value<int16_t>(slot);
                if (current != display && current != driver) continue;
                if (current == display) ++mapped;
                plan.maps[plan.count++] = {slot,static_cast<int16_t>(display)};
            }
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
