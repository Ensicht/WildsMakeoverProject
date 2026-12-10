#pragma once
#include <windows.h>
#include <lua.hpp>
#include <array>
#include <cstdint>
#include <cstring>
#include <string_view>
#include "../../adult-support/SignatureSearch.hpp"

namespace wmp::global_frame {
using Function = void (*)(void*);
struct Functions {
    Function begin{}, end{};
    explicit operator bool() const { return begin && end; }
};

namespace detail {
// Context::BeginGlobalFrame/EndGlobalFrame both load the current context's
// manager and update its deferred native-release count under the same lock.
inline constexpr std::array<short, 39> begin_pattern{
    0x48,0x8b,0x79,0x58,0x0f,0xb6,0x97,0x38,0x05,0,0,
    0x48,0x8d,0x74,0x24,-1,0x48,0x89,0xf1,0xe8,-1,-1,-1,-1,
    0xf0,0xff,0x87,0x58,0x04,0,0,0x48,0x89,0xf1,0xe8,-1,-1,-1,-1};
inline constexpr std::array<short, 49> end_pattern{
    0x48,0x8b,0x71,0x58,0x0f,0xb6,0x96,0x38,0x05,0,0,
    0x48,0x8d,0x4c,0x24,-1,0xe8,-1,-1,-1,-1,
    0xf0,0xff,0x8e,0x58,0x04,0,0,0x75,-1,0x83,0xbe,0x64,0x04,0,0,0x02,
    0x73,-1,0x48,0x8d,0x4c,0x24,-1,0xe8,-1,-1,-1,-1};

template<std::size_t N>
bool matches(const unsigned char* address, const std::array<short, N>& pattern) {
    for (std::size_t i=0; i<N; ++i)
        if (pattern[i] >= 0 && address[i] != pattern[i]) return false;
    return true;
}

inline const unsigned char* call_target(const unsigned char* instruction) {
    std::int32_t offset{};
    std::memcpy(&offset, instruction + 1, sizeof(offset));
    return instruction + 5 + offset;
}

template<std::size_t N>
const unsigned char* find(const unsigned char* image, const IMAGE_NT_HEADERS64& header,
                          const std::array<short, N>& pattern) {
    const auto sections = IMAGE_FIRST_SECTION(&header);
    const unsigned char* found = nullptr;
    std::array<char, 11> prefix{};
    for (std::size_t i=0; i<prefix.size(); ++i) prefix[i] = static_cast<char>(pattern[i]);
    for (unsigned i=0; i<header.FileHeader.NumberOfSections; ++i) {
        const auto& section = sections[i];
        if (!(section.Characteristics & IMAGE_SCN_MEM_EXECUTE)) continue;
        const auto length = section.Misc.VirtualSize;
        if (length < N || section.VirtualAddress > header.OptionalHeader.SizeOfImage
            || length > header.OptionalHeader.SizeOfImage - section.VirtualAddress) return nullptr;
        const auto start = image + section.VirtualAddress;
        const bool unique = wmp_forefoot::scan_literal(start, start + length - N,
            std::string_view(prefix.data(), prefix.size()), [&](const unsigned char* candidate) {
                if (!matches(candidate, pattern)) return true;
                if (found) return false;
                found = candidate;
                return true;
            });
        if (!unique) return nullptr;
    }
    return found;
}

inline Function entry(const unsigned char* image, std::uint32_t image_size,
                      const unsigned char* body, std::size_t length) {
    DWORD64 base{};
    const auto address = reinterpret_cast<DWORD64>(body);
    const auto info = RtlLookupFunctionEntry(address, &base, nullptr);
    if (!info || base != reinterpret_cast<DWORD64>(image) || info->BeginAddress >= info->EndAddress
        || info->EndAddress > image_size || body < image + info->BeginAddress || body >= image + info->EndAddress
        || length > static_cast<std::size_t>(image + info->EndAddress - body)) return nullptr;
    return reinterpret_cast<Function>(base + info->BeginAddress);
}
} // namespace detail

inline Functions resolve(void* module) {
    if (!module) return {};
    const auto image = static_cast<const unsigned char*>(module);
    const auto& dos = *reinterpret_cast<const IMAGE_DOS_HEADER*>(image);
    if (dos.e_magic != IMAGE_DOS_SIGNATURE || dos.e_lfanew <= 0) return {};
    const auto& nt = *reinterpret_cast<const IMAGE_NT_HEADERS64*>(image + dos.e_lfanew);
    if (nt.Signature != IMAGE_NT_SIGNATURE || nt.OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) return {};
    const auto begin = detail::find(image, nt, detail::begin_pattern);
    const auto end = detail::find(image, nt, detail::end_pattern);
    if (!begin || !end || detail::call_target(begin + 19) != detail::call_target(end + 16)
        || detail::call_target(begin + 34) != detail::call_target(end + 44)) return {};
    const auto size = nt.OptionalHeader.SizeOfImage;
    const auto lock = detail::call_target(begin + 19), unlock = detail::call_target(begin + 34);
    if (lock < image || lock >= image + size || unlock < image || unlock >= image + size) return {};
    return {detail::entry(image, size, begin, detail::begin_pattern.size()),
            detail::entry(image, size, end, detail::end_pattern.size())};
}

inline std::uint32_t count(void* context) {
    const unsigned char* manager{};
    std::memcpy(&manager, static_cast<unsigned char*>(context) + 0x58, sizeof(manager));
    std::uint32_t value{};
    std::memcpy(&value, manager + 0x458, sizeof(value));
    return value;
}

template<class GetContext, class Log>
int call(lua_State* state, Functions functions, GetContext current_context, Log log) {
    luaL_checktype(state, 1, LUA_TFUNCTION);
    lua_settop(state, 1);
    void* context = functions ? current_context() : nullptr;
    if (!context) {
        lua_pushnil(state);
        lua_pushstring(state, functions ? "native_global_frame_context_unavailable" : "native_global_frame_unavailable");
        return 2;
    }
    const auto before = count(context);
    functions.begin(context);
    const auto during = count(context);
    if (!during) {
        functions.end(context);
        lua_pushnil(state);
        lua_pushliteral(state, "native_global_frame_not_active");
        return 2;
    }
    // Protected Lua calls return before EndGlobalFrame; lua_error must only run
    // after the native scope has closed, preserving the original error object.
    const int status = lua_pcall(state, 0, LUA_MULTRET, 0);
    functions.end(context);
    log(before, during, count(context), status);
    if (status != LUA_OK) return lua_error(state);
    return lua_gettop(state);
}
} // namespace wmp::global_frame
