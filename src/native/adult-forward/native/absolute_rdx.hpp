#pragma once

#include <cstdint>

namespace absolute_rdx {
using Word = std::uintptr_t;
using Outer = void (*)(Word rig, Word opaque, Word provider, Word work);
using Inner = void (*)(Word matrices, Word lengths, Word target, Word axis, Word arg5, Word arg6);

struct Pair {
    Outer outer;
    Inner inner;
};

enum class Status : std::uint32_t {
    ok, busy, invalid, image, mitigation, state, thread, rip, bytes,
    protect, write, flush, rollback, thaw
};
struct Result {
    Status status;
    std::uint32_t win32;
    std::uint32_t detail; // Thread ID for thread/rip/thaw; target index + 1 for patch failures.
};

#if defined(ABSOLUTE_RDX_EMBED)
#define ABSOLUTE_RDX_API
#elif defined(ABSOLUTE_RDX_BUILD)
#define ABSOLUTE_RDX_API __declspec(dllexport)
#else
#define ABSOLUTE_RDX_API __declspec(dllimport)
#endif

extern "C" {
ABSOLUTE_RDX_API Result rdx_absolute_attach(Pair detours) noexcept;
ABSOLUTE_RDX_API Result rdx_absolute_restore() noexcept;
// These addresses may be cached before attach, but invoked only from a published detour.
ABSOLUTE_RDX_API Pair rdx_absolute_originals() noexcept;

#ifdef ABSOLUTE_RDX_FIXTURE
ABSOLUTE_RDX_API Result rdx_fixture_attach(Pair targets, Pair detours) noexcept;
ABSOLUTE_RDX_API void rdx_fixture_fail_second_write() noexcept;
#endif
}
#undef ABSOLUTE_RDX_API
}
