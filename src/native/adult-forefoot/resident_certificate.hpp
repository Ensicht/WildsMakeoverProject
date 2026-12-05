#pragma once
#include <algorithm>
#include <array>
#include <string_view>
#include "forefoot_core.hpp"
#include "host_layout.hpp"
#include "lookup_witnesses.hpp"
namespace wmp_arm_certificate {
using Address = uintptr_t;
struct Witness { uint32_t rva; std::string_view bytes; };
template<std::size_t N> constexpr Witness witness(std::uint32_t rva, const char (&s)[N]) {
    return {rva, std::string_view(s, N - 1)};
}
// Bounded native semantic anchors from r44's frozen current-disk proof. These
// are inspected, never invoked. The existing SDK Outputs anchor remains intact.
inline const auto witnesses = std::to_array<Witness>({
    witness(0xc3d87c0, "\x48\x89\xd1\xe9\xf8\x6c\xa3\x00"),
    witness(0xce0f4c0, "\x48\x8b\x41\x10\x48\x85\xc0"),
    witness(0xce0f4d9, "\x0f\x84\xd1\x43\x25\xf3"),
    witness(0xce0f4e5, "\x0f\x85\xc5\x43\x25\xf3"),
    witness(0x6393a, "\x48\x89\xce\x48\x8b\x49\x20"),
    witness(0x63fd2, "\x48\x89\xf1\x48\x89\xda\x4c\x8b\x44\x24\x38\xe8\xee\xb5\xda\x0c"),
    witness(0xce0f5f6, "\x49\x89\xce"),
    witness(0xce0f693, "\x4c\x89\xf1\x48\x89\xda\x49\x89\xf1\xe8\xdf\x7b\x81\xfd"),
    witness(0xa627295, "\x45\x0f\xb7\xa9\x8c\x00\x00\x00\x4d\x85\xed\x0f\x84\x22\x01\x00\x00\x4c\x89\xce\x66\x41\x83\xb9\x8e\x00\x00\x00\x00"),
    witness(0xa6272d9, "\x48\x8b\x7e\x18\x48\x8b\x46\x30\x8b\x54\xa8\xfc\x48\x89\xd9\x4c\x8b\x44\x24\x28\xe8\xee\x26\x00\x00"),
    witness(0xa627336, "\x42\xf6\x44\x37\x28\x02\x74\x6a"),
    witness(0xa627348, "\x49\x63\x4c\x24\x18\x48\x8b\x50\x58\x48\xc1\xe1\x06\x0f\xb7\x4c\x0a\x0e\x66\x85\xc9\x78\x49\x48\x8b\x40\x68\x48\x8b\x4c\xc8\x20"),
    witness(0xa6273a8, "\x4c\x39\xed\x73\x1b\x48\x8d\x45\x01\x49\x83\xc6\x38\x0f\xb7\x8e\x8e\x00\x00\x00\x48\x39\xcd\x48\x89\xc5"),
    witness(0xa6299f4, "\x4c\x8b\x79\x38\x4b\x8b\x34\xf7"),
    witness(0xa629a1a, "\x48\x8b\x43\x68\x42\x8b\x1c\xb0"),
    witness(0xa629a57, "\x48\x83\x78\x50\x00\x74\x43\x48\x63\x4e\x18\x48\x8b\x40\x48\x66\x83\x3c\x48\x00\x78\x34"),
    witness(0xb00fab0, "\x48\x89\xc8\x48\x8b\x49\x10\x48\x85\xc9\x74\x08\x8b\x50\x18\xe9\xac\x6a\xff\xf4"),
    witness(0x6570, "\x48\x83\x79\x50\x00\x74\x32\x48\x63\xc2\x48\x8b\x51\x48\x0f\xb7\x04\x42\x66\x85\xc0\x78\x22\x48\x8b\x49\x10\x48\x8b\x49\x60\x31\xd2\xf6\xc1\x01\x48\x0f\x44\xd1\x48\x8b\x8a\xc8\x00\x00\x00\x48\x8b\x49\x68\x48\x8b\x44\xc1\x20"),
    witness(0x63b7e, "\x44\x8b\xa8\x80\x00\x00\x00"),
    witness(0x63c7f, "\x4c\x89\x7e\x38\x4c\x89\x6e\x40"),
    witness(0x64139, "\x4c\x89\x7e\x68\x4c\x89\x6e\x70"),
    witness(0x64154, "\x48\x8b\x44\x24\x78\x48\x8b\x50\x70\x49\x8b\x0e\x4d\x89\xe8\xe8\x38\x68\x10\x0d")
});

template<class Memory, class ImagePolicy> bool semantic_host(const Memory& m, const ImagePolicy& policy, Address outputs) {
    const auto base = policy.module();
    if (!base || !outputs || outputs < 0x200) return false;
    const auto& image = policy;
    if (!image.read()) return false;
    const auto code = [&](Address p, std::size_t n) {
        return p >= base && image.range(p - base, n, true)
            && policy.pages(base, p, n, true) && m.range(p, n, false);
    };
    const auto relative = [&](Address p, unsigned skip) -> Address {
        if (!code(p, skip + 4)) return 0;
        const auto d = forefoot::value<std::int32_t>(p, skip);
        const auto end = p + skip + 4;
        if (d < 0 && std::uint64_t(-std::int64_t(d)) > end) return 0;
        if (d > 0 && end > UINTPTR_MAX - unsigned(d)) return 0;
        return Address(std::intptr_t(end) + d);
    };
    // Search only bounded native bodies reached from the existing SDK method.
    // Internal relative-call displacements are decoded, not build-allowlisted.
    const auto find = [&](Address p, std::size_t n, unsigned which, unsigned tail = 0) -> Address {
        const auto bytes = witnesses[which].bytes;
        if (tail >= bytes.size() || n < bytes.size() || !code(p, n)) return 0;
        Address match{};
        for (std::size_t i = 0; i <= n - bytes.size(); ++i) {
            if (std::memcmp(reinterpret_cast<const void*>(p + i), bytes.data(), bytes.size() - tail)) continue;
            if (which == 7) {
                const auto callee = relative(p + i, 10);
                if (!code(callee, 352)) continue;
                const auto first = reinterpret_cast<const char*>(callee);
                const auto count_pattern = witnesses[8].bytes;
                if (std::search(first, first + 352, count_pattern.begin(), count_pattern.end()) == first + 352) continue;
            }
            if (match) return 0;
            match = p + i;
        }
        return match;
    };
    const auto has = [&](Address p, std::size_t n, std::string_view bytes) {
        if (!code(p,n)) return false;
        const auto first = reinterpret_cast<const char*>(p);
        return std::search(first,first+n,bytes.begin(),bytes.end()) != first+n;
    };
    if (!code(outputs - 0x200, 0x400)) return false;
    Address updater{};
    for (Address p = outputs - 0x200; p + 8 <= outputs + 0x200; ++p) {
        if (std::memcmp(reinterpret_cast<const void*>(p), "\x48\x89\xd1\xe9", 4)) continue;
        const auto wrapper = relative(p, 4);
        if (!code(wrapper, 0x2b) || std::memcmp(reinterpret_cast<const void*>(wrapper), witnesses[1].bytes.data(), witnesses[1].bytes.size())
            || forefoot::value<std::uint16_t>(wrapper, 0x19) != 0x840f
            || forefoot::value<std::uint16_t>(wrapper, 0x25) != 0x850f) continue;
        const auto a = relative(wrapper + 0x19, 2), b = relative(wrapper + 0x25, 2);
        if (!a || a != b) continue;
        if (updater) return false;
        updater = a;
    }
    if (!updater || !find(updater, 4096, 4)) return false;
    if (!has(updater,4096,std::string_view("\x48\x8b\x46\x10\x48\x8b\x40\x10\x48\x8b\x78\x18",12))
        || !has(updater,4096,std::string_view("\x48\x89\x7c\x24\x30",5))
        || !has(updater,4096,std::string_view("\x48\x8b\x5c\x24\x30\x4c\x8b\xa4\x24\x98\x00\x00\x00",13))) return false;
    const auto general_call = find(updater, 4096, 5, 4);
    const auto dispatcher = relative(general_call, 12);
    if (!general_call || !dispatcher || !find(dispatcher, 256, 6)) return false;
    if (!has(dispatcher,256,std::string_view("\x4c\x89\xce\x4c\x89\xc7\x48\x89\xd3\x49\x89\xce",12))) return false;
    const auto rotation_call = find(dispatcher, 256, 7, 4);
    const auto rotation = relative(rotation_call, 10);
    if (!rotation_call || !rotation) return false;
    if (!has(rotation,352,std::string_view("\x48\x89\x54\x24\x28",5))) return false;
    for (unsigned i : {8U, 10U, 11U, 12U}) if (!find(rotation, 352, i)) return false;
    const auto resolver_call = find(rotation, 352, 9, 4);
    const auto resolver = relative(resolver_call, 21);
    if (!resolver_call || !resolver) return false;
    for (unsigned i : {13U, 14U, 15U}) if (!find(resolver, 208, i)) return false;
    const auto hash_read = find(resolver, 208, 14);
    if (!code(hash_read, 18) || std::memcmp(reinterpret_cast<const void*>(hash_read + 8), "\x48\x89\xf9\x89\xda\xe8", 6)) return false;
    const auto lookup = relative(hash_read + 13, 1);
    const auto native_lookup = wmp_arm_native_proof::lookup;
    if (!code(lookup, native_lookup.size())) return false;
    for (unsigned i = 0; i < native_lookup.size(); ++i) {
        if (i >= 46 && i < 50) continue; // rel32 to the binary-search helper
        if (forefoot::value<std::uint8_t>(lookup + i) != std::uint8_t(native_lookup[i])) return false;
    }
    const auto binary_search = relative(lookup + 45, 1);
    const auto native_search = wmp_arm_native_proof::binary_search;
    if (!code(binary_search, native_search.size())) return false;
    for (unsigned i = 0; i < native_search.size(); ++i) {
        if (i >= 17 && i < 32) continue; // unreachable alignment padding
        if (forefoot::value<std::uint8_t>(binary_search+i) != std::uint8_t(native_search[i])) return false;
    }
    // Resolver's nonnegative-map tail dispatch must land at the known effective
    // Joint remapper, whose own tail dispatch selects the actual parent list.
    Address remapper{};
    if (!code(resolver, 208)) return false;
    for (Address p = resolver; p + 5 <= resolver + 208; ++p) {
        if (forefoot::value<std::uint8_t>(p) != 0xe9) continue;
        const auto target = relative(p, 1);
        if (code(target, witnesses[16].bytes.size())
            && !std::memcmp(reinterpret_cast<const void*>(target), witnesses[16].bytes.data(), witnesses[16].bytes.size() - 4)) {
            if (remapper) return false;
            remapper = target;
        }
    }
    const auto parent_lookup = relative(remapper + 15, 1);
    if (!remapper || !parent_lookup || !find(parent_lookup, 60, 17)) return false;
    for (unsigned i : {18U, 19U, 20U}) if (!find(updater, 4096, i)) return false;
    if (!find(updater, 4096, 21, 4)) return false;
    return true;
}

}
