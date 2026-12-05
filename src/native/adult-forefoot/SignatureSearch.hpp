#pragma once

#include <cstring>
#include <emmintrin.h>
#include <intrin.h>
#include <string_view>

namespace wmp_forefoot {
// The caller bounds each candidate so the complete signature fits the readable
// region. Filter 16 start positions, then verify the whole literal of each hit.
template<class Accept>
bool scan_literal(const unsigned char* start, const unsigned char* last_start,
                  std::string_view literal, Accept accept) {
    const auto tail_offset = literal.size() - 1;
    const auto first_byte = _mm_set1_epi8(literal.front());
    const auto last_byte = _mm_set1_epi8(literal.back());
    auto check = [&](const unsigned char* candidate) {
        return std::memcmp(candidate, literal.data(), literal.size()) != 0 || accept(candidate);
    };

    for (; last_start - start >= 15; start += 16) {
        const auto first = _mm_loadu_si128(reinterpret_cast<const __m128i*>(start));
        const auto last = _mm_loadu_si128(reinterpret_cast<const __m128i*>(start + tail_offset));
        auto mask = static_cast<unsigned>(_mm_movemask_epi8(_mm_and_si128(
            _mm_cmpeq_epi8(first, first_byte), _mm_cmpeq_epi8(last, last_byte))));
        while (mask) {
            unsigned long offset = 0;
            _BitScanForward(&offset, mask);
            if (!check(start + offset)) return false;
            mask &= mask - 1;
        }
    }
    for (; start <= last_start; ++start)
        if (!check(start)) return false;
    return true;
}
} // namespace wmp_forefoot
