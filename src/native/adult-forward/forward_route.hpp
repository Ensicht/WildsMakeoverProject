namespace {
constexpr P solve_return = 0xa6b640f;
bool stock_route(P rig) {
    std::uint8_t setup{}, legs{};
    std::uint32_t mode{}, joints{};
    return read(rig, 0xc9, setup) && setup == 1 && read(rig, 0xca, legs) && legs == 1 &&
        read(rig, 0xaf0, mode) && mode == 3 && read(rig, 0xb0c, joints) && joints == 6
#ifdef WMP_ENDPOINT_FORWARD
        && read(rig, 0xaf8, mode) && mode == 0
#endif
        ;
}

int side_of(P ret, P base, P matrices, P lengths, P target) {
    if (ret != base + solve_return || lengths < 0x10500 || lengths % 16) return -1;
    const auto frame = lengths - 0x500;
    ULONG_PTR low{}, high{};
    GetCurrentThreadStackLimits(&low, &high);
    if (frame < low || frame > high || high - frame < 0x780) return -1;
    if (matrices == frame + 0x300 && target == frame + 0x6c0) return 0;
    if (matrices == frame + 0x400 && target == frame + 0x6d0) return 1;
    return -1;
}

bool target_path(P base) {
    return same(base + 0xa6b2e97, "\xc5\xfc\x11\x84\x24\x00\x07\x00\x00") &&
        same(base + 0xa6b2f35, "\xc5\xfc\x11\x84\x24\x40\x07\x00\x00") &&
        same(base + 0xa6b3045, "\x49\x81\xc6\xc0\x06\x00\x00\xc5\xfb\x10\x4a\x30") &&
        same(base + 0xa6b63da, "\x4e\x8d\x84\x3c\xc0\x06\x00\x00\x4c\x8d\xa4\x1c\x00\x03\x00\x00") &&
        same(base + 0xa6b63ff, "\x48\x8d\x94\x24\x00\x05\x00\x00\xc5\xf8\x77\xe8\x61\x1e\xf2\xff")
#ifdef WMP_ENDPOINT_CONTEXT
        && same(base + 0xa6b440c, "\xc5\xf8\x13\xbc\x3c\x10\x06\x00\x00\xc5\xfa\x11\xb4\x3c\x18\x06\x00\x00")
        && same(base + 0xa6b4d73, "\xc4\xc1\x78\x28\x66\x30")
#endif
#ifdef WMP_ENDPOINT_FORWARD
        && same(base + 0xa5d8305, "\x4c\x89\xc3")
        && same(base + 0xa5d83f1, "\xc4\xc1\x7b\x10\x00")
        && same(base + 0xa5d8405, "\xc4\xc3\x71\x21\x48\x08\x30")
        && same(base + 0xa5d855c, "\x4c\x8d\x84\x24\xd0\x00\x00\x00")
#endif
        ;
}

}
