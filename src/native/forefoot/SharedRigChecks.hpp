#pragma once
#include <windows.h>
#include <atomic>
#include "host_resolver.hpp"

// 三个 WMP 骨架插件校验同一组接口。仅复用本进程已成功验证的全域候选，
// 不缓存演员、服装、关节、场景或 REFramework 对象。每个插件仍独立验算全部依赖。
namespace wmp_rig_checks {
using Candidates = host_resolver::Candidates;
using Methods = std::array<uintptr_t, 6>;
struct Snapshot {
    uintptr_t base;
    Methods methods;
    Candidates candidates;
};
static Snapshot snapshot{};
static std::atomic<unsigned> state{0};

// 校验参与复用的查询定义，避免安装的三个模块不一致时交叉使用结果。
constexpr uint64_t table_id() {
    uint64_t h = 14695981039346656037ull;
    for (const auto& row : host_patterns::values)
        for (auto s : {row.bytes, row.mask}) {
            for (unsigned char c : s) h = (h ^ c) * 1099511628211ull;
            h = (h ^ s.size()) * 1099511628211ull;
        }
    return h;
}
inline constexpr auto definitions = table_id();

static void publish(uintptr_t base, const Methods& methods, const Candidates& all) {
    unsigned empty = 0;
    if (!state.compare_exchange_strong(empty, 1)) return;
    snapshot.base = base;
    snapshot.methods = methods;
    snapshot.candidates = all;
    state.store(2, std::memory_order_release);
}
} // namespace wmp_rig_checks

extern "C" __declspec(dllexport) bool wmp_rig_read_checks(
        uint64_t layout, uintptr_t base, const void* keys, size_t key_bytes,
        void* out, size_t out_bytes) {
    using namespace wmp_rig_checks;
    if (!keys || !out || layout != definitions || key_bytes != sizeof(Methods) ||
        out_bytes != sizeof(Candidates) || state.load(std::memory_order_acquire) != 2 ||
        base != snapshot.base || std::memcmp(keys, &snapshot.methods, key_bytes)) return false;
    std::memcpy(out, &snapshot.candidates, out_bytes);
    return true;
}

namespace wmp_rig_checks {
static bool acquire(uintptr_t base, const Methods& methods, Candidates& out) {
    for (auto name : {L"WMPForefoot.dll", L"WMPAdultForefoot.dll", L"WMPAdultSupport.dll"}) {
        auto mod = GetModuleHandleW(name);
        if (!mod) continue;
        auto entry = GetProcAddress(mod, "wmp_rig_read_checks");
        decltype(&wmp_rig_read_checks) fn = nullptr;
        static_assert(sizeof(entry) == sizeof(fn));
        std::memcpy(&fn, &entry, sizeof(fn));
        if (fn && fn(definitions, base, &methods, sizeof(methods), &out, sizeof(out))) return true;
    }
    return false;
}
} // namespace wmp_rig_checks


// 只在一个同步调用内共用同一次系统查询返回的只读范围。
// 每次仍检查节类型、边界、访问权限和模块归属。记录不跨帧或跨插件。
namespace wmp_rig_checks {
struct LookupRanges {
    struct Entry { uintptr_t begin, end; DWORD protection; };
    std::array<Entry, 8> parts{};
    unsigned count = 0;
    bool contains(uintptr_t base, uintptr_t p, size_t n, bool code) {
        if (!p || !n || n > UINTPTR_MAX - p) return false;
        const auto fits = [code](DWORD mode) noexcept {
            return mode != PAGE_EXECUTE && (!code || mode == PAGE_EXECUTE_READ ||
                mode == PAGE_EXECUTE_READWRITE || mode == PAGE_EXECUTE_WRITECOPY);
        };
        for (unsigned j=0; j<count; ++j) {
            const auto& row = parts[j];
            if (p >= row.begin && p+n <= row.end) return fits(row.protection);
        }
        MEMORY_BASIC_INFORMATION page{};
        if (!VirtualQuery(reinterpret_cast<const void*>(p), &page, sizeof(page)) ||
            page.State != MEM_COMMIT || (page.Protect & (PAGE_GUARD|PAGE_NOACCESS)) ||
            reinterpret_cast<uintptr_t>(page.AllocationBase) != base) return false;
        const auto begin=reinterpret_cast<uintptr_t>(page.BaseAddress);
        if (p < begin || page.RegionSize > UINTPTR_MAX-begin) return false;
        const auto end=begin+page.RegionSize;
        if (p+n>end || !fits(page.Protect & 0xff)) return false;
        // 只缓存映像页，其他情况沿用单次查询。容量不限制有效候选数。
        if (page.Type==MEM_IMAGE && count < parts.size()) parts[count++] = {begin,end,page.Protect & 0xff};
        return true;
    }
};
} // namespace wmp_rig_checks
