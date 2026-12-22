#include <windows.h>
#include <array>
#include <atomic>
#include <cstring>
#include <limits>
#include <reframework/API.h>
#include "forefoot_core.hpp"
#include "forefoot_heel_mapping.hpp"
#include "host_layout.hpp"
#include "../forefoot/SharedRigChecks.hpp"
#include "constraint_reader.hpp"

namespace {
REFrameworkPluginInitializeParam host_copy{};
const REFrameworkPluginInitializeParam* host = nullptr;
using Setter = void (*)(void*, void*, const float*);
std::array<Setter, 3> setters{};
uintptr_t game_base = 0;
int host_state = 0;
host_resolver::Resolution resolved_host{};

struct Memory {
    bool range(uintptr_t p, size_t n, bool write) const {
        MEMORY_BASIC_INFORMATION info{};
        if (!p || !n || p > std::numeric_limits<uintptr_t>::max()-n ||
            !VirtualQuery(reinterpret_cast<void*>(p), &info, sizeof(info))) return false;
        if (info.State != MEM_COMMIT || (info.Protect & (PAGE_GUARD|PAGE_NOACCESS))) return false;
        const DWORD mode = info.Protect & 0xff;
        if (write && mode != PAGE_READWRITE && mode != PAGE_WRITECOPY &&
            mode != PAGE_EXECUTE_READWRITE && mode != PAGE_EXECUTE_WRITECOPY) return false;
        if (!write && mode == PAGE_EXECUTE) return false;
        const auto end = reinterpret_cast<uintptr_t>(info.BaseAddress) + info.RegionSize;
        return p <= end && n <= end-p;
    }
};

// 仅接收七个 Lua 5.4 整数，在现有末参数槽返回整数；无分配、Lua 回调或私有 VM 调用。
// 先检查整段栈与 CallInfo 容量，再解码；不接受 float、userdata 或指针字符串。
struct Arguments {
    std::array<uintptr_t, 7> values{};
    uintptr_t result = 0;
    bool parse(lua_State* state) {
        Memory m;
        const auto s = reinterpret_cast<uintptr_t>(state);
        if (!m.range(s, 0x28, false)) return false;
        const auto ci = forefoot::value<uintptr_t>(s, 0x20);
        if (!m.range(ci, 16, false)) return false;
        const auto begin = forefoot::value<uintptr_t>(ci);
        const auto top = forefoot::value<uintptr_t>(s, 0x10);
        const auto limit = forefoot::value<uintptr_t>(ci, 8);
        if (begin > top || top-begin != 16*8 || limit < top ||
            !m.range(begin, 16*8, true)) return false;
        for (size_t i = 0; i < values.size(); ++i) {
            const auto slot = begin+(i+1)*16;
            if (forefoot::value<uint8_t>(slot, 8) != 3) return false;
            const auto value = forefoot::value<int64_t>(slot);
            if (value < 0) return false;
            values[i] = static_cast<uintptr_t>(value);
        }
        if (values[0] != 0x42534638 || (values[6] != 3 && values[6] != 4 && values[6] != 5 && values[6] != 6 && (values[6] < 9 || values[6] > 23))) return false;
        result = top-16;
        return true;
    }
    int finish(int status) const {
        const int64_t answer = status;
        std::memcpy(reinterpret_cast<void*>(result), &answer, sizeof(answer));
        return 1;
    }
};

bool reject_host(const char* reason, uintptr_t detail = 0) {
    host_state = -1;
    if (host && host->functions && host->functions->log_error)
        host->functions->log_error("[WMPAdultForefoot] host validation refused: %s; detail=0x%llx",
                                  reason, static_cast<unsigned long long>(detail));
    return false;
}

// PE 只负责体系结构和边界，不以编译时间戳/整文件大小认定兼容性。
// 所有探测均限定在镜像节内，失败不调用原生代码，不靠试加锁验证布局。
struct ImageContract {
    wmp_rig_checks::LookupRanges* scope = nullptr;
    const IMAGE_NT_HEADERS64* nt = nullptr;
    const IMAGE_SECTION_HEADER* sections = nullptr;
    bool read(const Memory& memory) {
        if (!memory.range(game_base, 4096, false)) return false;
        const auto dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(game_base);
        if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < 0 || dos->e_lfanew > 3072) return false;
        nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(game_base + dos->e_lfanew);
        if (nt->Signature != IMAGE_NT_SIGNATURE || nt->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64 ||
            nt->FileHeader.SizeOfOptionalHeader < sizeof(IMAGE_OPTIONAL_HEADER64) ||
            nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC ||
            !nt->FileHeader.NumberOfSections || nt->FileHeader.NumberOfSections > 96 ||
            nt->OptionalHeader.SizeOfHeaders < static_cast<size_t>(dos->e_lfanew) + sizeof(IMAGE_NT_HEADERS64) ||
            nt->OptionalHeader.SizeOfHeaders > nt->OptionalHeader.SizeOfImage ||
            game_base > std::numeric_limits<uintptr_t>::max() - nt->OptionalHeader.SizeOfImage) return false;
        const size_t offset = static_cast<size_t>(dos->e_lfanew) + offsetof(IMAGE_NT_HEADERS64, OptionalHeader) +
                              nt->FileHeader.SizeOfOptionalHeader;
        const size_t bytes = nt->FileHeader.NumberOfSections * sizeof(IMAGE_SECTION_HEADER);
        if (offset > nt->OptionalHeader.SizeOfHeaders || bytes > nt->OptionalHeader.SizeOfHeaders - offset ||
            !memory.range(game_base + offset, bytes, false)) return false;
        sections = reinterpret_cast<const IMAGE_SECTION_HEADER*>(game_base + offset);
        // 节区重叠/溢出不能为同一地址提供相互矛盾的权限证明。
        for (unsigned i = 0; i < nt->FileHeader.NumberOfSections; ++i) {
            const auto& s = sections[i];
            const size_t size = s.Misc.VirtualSize;
            if (s.VirtualAddress > nt->OptionalHeader.SizeOfImage ||
                size > nt->OptionalHeader.SizeOfImage - s.VirtualAddress) return false;
            for (unsigned j = 0; j < i; ++j)
                if (size && sections[j].Misc.VirtualSize && s.VirtualAddress <
                    static_cast<size_t>(sections[j].VirtualAddress) + sections[j].Misc.VirtualSize &&
                    sections[j].VirtualAddress < static_cast<size_t>(s.VirtualAddress) + size) return false;
        }
        return true;
    }
    bool range(const Memory& memory, uintptr_t rva, size_t size, bool code) const {
        if (!size || rva > nt->OptionalHeader.SizeOfImage || size > nt->OptionalHeader.SizeOfImage - rva)
            return false;
        for (unsigned i = 0; i < nt->FileHeader.NumberOfSections; ++i) {
            const auto& s = sections[i];
            if (rva < s.VirtualAddress || rva - s.VirtualAddress > s.Misc.VirtualSize ||
                size > s.Misc.VirtualSize - (rva - s.VirtualAddress)) continue;
            const bool executable = (s.Characteristics & IMAGE_SCN_MEM_EXECUTE) != 0;
            if (scope) {
                if (!(s.Characteristics & IMAGE_SCN_MEM_READ) || executable != code) return false;
                return scope->contains(game_base, game_base + rva, size, code);
            }
            if (!(s.Characteristics & IMAGE_SCN_MEM_READ) || executable != code ||
                !memory.range(game_base + rva, size, false)) return false;
            MEMORY_BASIC_INFORMATION region{};
            if (!VirtualQuery(reinterpret_cast<void*>(game_base + rva), &region, sizeof(region)) ||
                reinterpret_cast<uintptr_t>(region.AllocationBase) != game_base) return false;
            const DWORD mode = region.Protect & 0xff;
            return !code || mode == PAGE_EXECUTE_READ || mode == PAGE_EXECUTE_READWRITE ||
                   mode == PAGE_EXECUTE_WRITECOPY;
        }
        return false;
    }
};

// 首次使用解析 SDK 入口及关联的接口/布局证据，成功与失败均缓存，不新增帧扫描。
// UpdateTransform 仅检查 REFramework 未挂钩的内部窗口；不调用或覆盖它。
bool supported_host() {
    if (host_state) return host_state > 0;
    if (!host) return false;
    if (!host->sdk || !host->sdk->functions || !host->sdk->tdb || !host->sdk->method ||
        !host->sdk->functions->get_tdb || !host->sdk->functions->get_vm_context ||
        !host->sdk->tdb->find_method || !host->sdk->tdb->find_type || !host->sdk->method->get_function ||
        !host->sdk->method->get_return_type || !host->sdk->method->get_num_params || !host->sdk->method->get_params)
        return reject_host("SDK interface unavailable");
    host_state = -1;
    game_base = reinterpret_cast<uintptr_t>(GetModuleHandleW(L"MonsterHunterWilds.exe"));
    Memory m;
    ImageContract image;
    if (!image.read(m)) return reject_host("invalid x64 PE structure");
    wmp_rig_checks::LookupRanges local_ranges;
    image.scope = &local_ranges;
    const auto tdb = host->sdk->functions->get_tdb();
    if (!tdb) return reject_host("TDB unavailable");
    const char* names[] = {"set_LocalPosition", "set_LocalRotation", "set_LocalScale",
                           "get_ConstraintJoint", "get_OutputTargetCount", "get_CurrentScene"};
    const char* parameters[] = {"via.vec3", "via.Quaternion", "via.vec3"};
    std::array<uintptr_t, 6> typed{};
    for (unsigned i = 0; i < typed.size(); ++i) {
        auto method = host->sdk->tdb->find_method(tdb,
            i == 5 ? "via.SceneManager" : i == 4 ? "via.motion.JointConstraintsLayer" : "via.Joint", names[i]);
        if (!method) return reject_host("Joint setter method missing", i);
        const auto expected_return = host->sdk->tdb->find_type(tdb,
            i < 3 ? "System.Void" : i == 3 ? "via.Joint" : i == 4 ? "System.Int32" : "via.Scene");
        if (!expected_return || host->sdk->method->get_return_type(method) != expected_return ||
            host->sdk->method->get_num_params(method) != (i < 3 ? 1u : 0u))
            return reject_host("typed method signature mismatch", i);
        if (i < 3) {
            REFrameworkMethodParameter parameter{};
            uint32_t count = 0;
            if (host->sdk->method->get_params(method, &parameter, sizeof(parameter), &count) != REFRAMEWORK_ERROR_NONE ||
                count != 1 || parameter.t != host->sdk->tdb->find_type(tdb, parameters[i]))
                return reject_host("Joint setter parameter mismatch", i);
        }
        auto fn = host->sdk->method->get_function(method);
        const auto address = reinterpret_cast<uintptr_t>(fn);
        if (address < game_base || !image.range(m, address - game_base, 8, true))
            return reject_host("typed method outside executable image", i);
        typed[i] = address - game_base;
        if (i < setters.size()) setters[i] = reinterpret_cast<Setter>(fn);
    }
    LARGE_INTEGER q0{}, q1{}, freq{};
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&q0);
    using Check = host_resolver::Resolver<ImageContract, Memory>;
    Check resolver(game_base, image, m);
    wmp_rig_checks::Candidates prior{};
    const bool shared = wmp_rig_checks::acquire(game_base, typed, prior);
    if (shared) resolver.reuse(prior);
    if (!resolver.run(typed, resolved_host)) {
        if (!shared) return reject_host("native structure unresolved or ambiguous; stage", resolver.stage);
        // 即使先前的线索已过期，本次仍可从头独立验证。
        image.scope = nullptr;
        Check retry(game_base, image, m);
        resolved_host = {};
        if (!retry.run(typed, resolved_host)) return reject_host("native structure unresolved or ambiguous; stage", retry.stage);
    }
    const auto kernel = GetModuleHandleW(L"kernel32.dll");
    const uintptr_t imports[] = {resolved_host.enter_iat, resolved_host.leave_iat};
    const char* import_names[] = {"EnterCriticalSection", "LeaveCriticalSection"};
    for (unsigned i = 0; i < 2; ++i) {
        const auto expected = kernel ? GetProcAddress(kernel, import_names[i]) : nullptr;
        if (!expected || forefoot::value<uintptr_t>(game_base + imports[i]) != reinterpret_cast<uintptr_t>(expected))
            return reject_host("scene lock import mismatch", imports[i]);
    }
    if (!shared) wmp_rig_checks::publish(game_base, typed, resolver.results());
    QueryPerformanceCounter(&q1);
    if (host && host->functions && host->functions->log_info)
        host->functions->log_info("[WMP-RigTrial] adult-forefoot shared=%d reused=%u span=%.3fms", int(shared), resolver.reused_count(),
            1000.0 * double(q1.QuadPart - q0.QuadPart) / double(freq.QuadPart));
    host_state = 1;
    return true;
}

struct SceneLock {
    CRITICAL_SECTION* lock;
    bool held;
    explicit SceneLock(CRITICAL_SECTION* p) : lock(p), held(TryEnterCriticalSection(p) != 0) {}
    ~SceneLock() { if (held) LeaveCriticalSection(lock); }
};
struct NativeSetters {
    void* context;
    void position(uintptr_t joint, const float* data) { setters[0](context, reinterpret_cast<void*>(joint), data); }
    void rotation(uintptr_t joint, const float* data) { setters[1](context, reinterpret_cast<void*>(joint), data); }
    void scale(uintptr_t joint, const float* data) { setters[2](context, reinterpret_cast<void*>(joint), data); }
};

int apply(const Arguments& args, bool inspect_only = false) {
    if (!supported_host()) return forefoot::UnsupportedHost;
    Memory memory;
    const auto slot = game_base+resolved_host.scene_slot;
    if (!memory.range(slot, sizeof(uintptr_t), false)) return forefoot::UnsupportedHost;
    const auto scene = forefoot::value<uintptr_t>(slot);
    if (!scene || scene > std::numeric_limits<uintptr_t>::max() - host_layout::scene_lock ||
        !memory.range(scene+host_layout::scene_lock, sizeof(CRITICAL_SECTION), true)) return forefoot::Busy;
    auto context = host->sdk->functions->get_vm_context();
    if (!context) return forefoot::MissingContext;
    SceneLock guard(reinterpret_cast<CRITICAL_SECTION*>(scene+host_layout::scene_lock));
    if (!guard.held) return forefoot::Busy;
    if (forefoot::value<uintptr_t>(slot) != scene) return forefoot::Busy;
    const forefoot::Request request{args.values[1], args.values[2], args.values[3], args.values[4], args.values[5]};
    forefoot_heel::Plan plan;
    const auto status = forefoot_heel::prepare(memory, request, plan, args.values[6] == 3 || args.values[6] == 5 || args.values[6] == 6, args.values[6] == 4 || args.values[6] >= 9,
        args.values[6] == 5 || args.values[6] == 6,
        args.values[6] >= 9 ? static_cast<unsigned>(args.values[6]-8) : 0u, args.values[6] == 6);
    if (status != forefoot::Applied || inspect_only) return status;
    return forefoot_heel::commit(plan);
}

} // namespace

extern "C" __declspec(dllexport) void reframework_plugin_required_version(REFrameworkPluginVersion* v) {
    v->major = 1; v->minor = 15; v->patch = 0; v->game_name = nullptr;
}
extern "C" __declspec(dllexport) bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* p) {
    if (!p || !p->functions || !p->sdk) return false;
    host_copy = *p;
    host = &host_copy;
    return true;
}
extern "C" __declspec(dllexport) int wmp_adult_forefoot_inspect(lua_State* state) {
    Arguments args;
    return args.parse(state) ? args.finish(apply(args, true)) : 0;
}
extern "C" __declspec(dllexport) int wmp_adult_forefoot_apply(lua_State* state) {
    Arguments args;
    return args.parse(state) ? args.finish(apply(args)) : 0;
}
