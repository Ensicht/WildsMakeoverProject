#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>

#include "absolute_rdx.hpp"
#include <array>
#include <cstddef>
#include <cstring>
#include <cwchar>

namespace absolute_rdx {
extern "C" {
void rdx_outer_original(Word, Word, Word, Word);
void rdx_inner_original(Word, Word, Word, Word, Word, Word);
extern Word rdx_outer_resume, rdx_inner_resume;
}

namespace {
using Bytes = std::array<unsigned char, 19>;
constexpr Bytes outer_head{0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x56,0x57,0x55,0x53,
    0x48,0x81,0xec,0x38,0x08,0x00,0x00};
constexpr Bytes inner_head{0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x56,0x57,0x55,0x53,
    0x48,0x81,0xec,0x68,0x02,0x00,0x00};
constexpr std::array<unsigned char, 9> outer_next{0xc5,0x78,0x29,0xbc,0x24,0x20,0x08,0,0};
constexpr std::array<unsigned char, 9> inner_next{0xc5,0x78,0x29,0xbc,0x24,0x50,0x02,0,0};
constexpr std::array<DWORD, 2> rvas{0x0a6b2a50,0x0a5d8270};
constexpr std::array<DWORD, 2> ends{0x0a6b683f,0x0a5d9513};
constexpr std::array<DWORD, 2> unwind{0x0e6630ac,0x0e65367c};
constexpr auto native_unwind(unsigned frame, unsigned xmm15) noexcept {
    std::array<unsigned char,64> bytes{1,0x6d,0x1e,0};
    for (unsigned i=0; i<10; ++i) {
        bytes[4+4*i]=static_cast<unsigned char>(0x6d-9*i);
        bytes[5+4*i]=static_cast<unsigned char>(0x68+0x10*i);
        bytes[6+4*i]=static_cast<unsigned char>(xmm15/16-9+i);
    }
    const std::array<unsigned char,20> stack{0x13,1,static_cast<unsigned char>(frame/8),
        static_cast<unsigned char>(frame/2048),12,0x30,11,0x50,10,0x70,9,0x60,
        8,0xc0,6,0xd0,4,0xe0,2,0xf0};
    for (unsigned i=0; i<stack.size(); ++i) bytes[44+i]=stack[i];
    return bytes;
}
constexpr std::array native_xdata{native_unwind(0x838,0x820),native_unwind(0x268,0x250)};
constexpr Result ok{Status::ok,0,0};
constexpr DWORD rx = PAGE_EXECUTE_READ;
static_assert(sizeof(Word)==8);

enum class State { fresh, attached, restored, poisoned };
SRWLOCK lifecycle = SRWLOCK_INIT;
State state = State::fresh;
struct Guard {
    bool held = TryAcquireSRWLockExclusive(&lifecycle) != FALSE;
    ~Guard() { if (held) ReleaseSRWLockExclusive(&lifecycle); }
};

struct Site {
    Word target{};
    Bytes patch{};
};
std::array<Site, 2> active{};
Word active_image{};
#ifdef ABSOLUTE_RDX_FIXTURE
volatile LONG fail_second{};
#endif

Result error(Status status, DWORD detail = 0) noexcept {
    return {status,GetLastError(),detail};
}

template<class T> bool read(Word address, T& out) noexcept {
    SIZE_T got{};
    return ReadProcessMemory(GetCurrentProcess(),reinterpret_cast<const void*>(address),
        &out,sizeof(out),&got) && got == sizeof(out);
}

bool region(Word address, SIZE_T length, Word image, DWORD protect) noexcept {
    MEMORY_BASIC_INFORMATION info{};
    if (!VirtualQuery(reinterpret_cast<const void*>(address),&info,sizeof(info))) return false;
    const auto begin = reinterpret_cast<Word>(info.BaseAddress);
    return info.State == MEM_COMMIT && info.Type == MEM_IMAGE && info.Protect == protect &&
        reinterpret_cast<Word>(info.AllocationBase) == image && address >= begin &&
        length <= info.RegionSize && address - begin <= info.RegionSize - length;
}

bool pin_detour(Word address) noexcept {
    MEMORY_BASIC_INFORMATION info{};
    if (!VirtualQuery(reinterpret_cast<const void*>(address),&info,sizeof(info)) ||
        info.State != MEM_COMMIT || info.Type != MEM_IMAGE || info.Protect != rx) return false;
    HMODULE module{};
    return GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
        reinterpret_cast<LPCWSTR>(address),&module) != FALSE;
}

bool pinned_image(Word base) noexcept {
    wchar_t path[32768]{};
    const DWORD n = GetModuleFileNameW(reinterpret_cast<HMODULE>(base),path,32768);
    const auto leaf = n && n < 32768 ? std::wcsrchr(path,L'\\') : nullptr;
    IMAGE_DOS_HEADER dos{};
    IMAGE_NT_HEADERS64 nt{};
    if (!leaf || _wcsicmp(leaf+1,L"MonsterHunterWilds.exe") ||
        !read(base,dos) || dos.e_magic != IMAGE_DOS_SIGNATURE ||
        dos.e_lfanew < 64 || dos.e_lfanew > 3072 || !read(base+dos.e_lfanew,nt)) return false;
    return nt.Signature == IMAGE_NT_SIGNATURE && nt.FileHeader.Machine == IMAGE_FILE_MACHINE_AMD64 &&
        nt.FileHeader.TimeDateStamp == 0x6aceca63 && nt.OptionalHeader.SizeOfImage == 0x20dda000 &&
        nt.FileHeader.SizeOfOptionalHeader == sizeof(IMAGE_OPTIONAL_HEADER64) &&
        nt.OptionalHeader.Magic == IMAGE_NT_OPTIONAL_HDR64_MAGIC;
}

bool pinned_unwind(Word base) noexcept {
    for (std::size_t i=0; i<rvas.size(); ++i) {
        DWORD64 image{};
        const auto* f = RtlLookupFunctionEntry(base+rvas[i],&image,nullptr);
        std::array<unsigned char,64> xdata{};
        if (!f || image != base || f->BeginAddress != rvas[i] || f->EndAddress != ends[i] ||
            f->UnwindData != unwind[i] || !read(base+unwind[i],xdata) || xdata != native_xdata[i])
            return false;
    }
    return true;
}

struct Peer { HANDLE handle; DWORD id; DWORD before; };

struct Freeze {
    std::array<Peer,1024> peers{};
    std::size_t count{};

    Result acquire(const std::array<Site,2>& sites) noexcept {
        const DWORD pid=GetCurrentProcessId(), self=GetCurrentThreadId();
        // A clean re-enumeration after suspension closes the in-process creation race.
        // External thread creation or context changes are excluded by the caller contract.
        bool stable=false;
        for (unsigned pass=0; pass<8 && !stable; ++pass) {
            HANDLE snapshot=CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD,0);
            if (snapshot == INVALID_HANDLE_VALUE) return error(Status::thread);
            THREADENTRY32 entry{};
            entry.dwSize=sizeof(entry);
            Result result=ok;
            bool self_seen=false;
            const auto previous=count;
            if (!Thread32First(snapshot,&entry)) result=error(Status::thread);
            else for (;;) {
                if (entry.dwSize < offsetof(THREADENTRY32,th32OwnerProcessID)+sizeof(DWORD)) {
                    result={Status::thread,ERROR_BAD_LENGTH,0};
                    break;
                }
                if (entry.th32OwnerProcessID == pid) {
                    const auto id=entry.th32ThreadID;
                    if (id == self) self_seen=true;
                    else {
                        std::size_t i=0;
                        while (i<count && peers[i].id != id) ++i;
                        if (i == count) {
                            result=add(id,pid);
                            if (result.status != Status::ok) break;
                        }
                    }
                }
                entry.dwSize=sizeof(entry);
                if (!Thread32Next(snapshot,&entry)) {
                    const auto last=GetLastError();
                    if (last != ERROR_NO_MORE_FILES) result={Status::thread,last,0};
                    break;
                }
            }
            CloseHandle(snapshot);
            if (result.status != Status::ok) return result;
            if (!self_seen) return {Status::thread,ERROR_NOT_FOUND,self};
            stable=count == previous;
        }
        if (!stable) return {Status::thread,ERROR_RETRY,0};
        for (std::size_t i=0; i<count; ++i) {
            const auto& peer=peers[i];
            CONTEXT ctx{};
            ctx.ContextFlags=CONTEXT_CONTROL;
            if (!GetThreadContext(peer.handle,&ctx)) return error(Status::thread,peer.id);
            if (!ctx.Rip) return {Status::thread,ERROR_INVALID_ADDRESS,peer.id};
            for (const auto& s : sites)
                if (ctx.Rip>s.target && ctx.Rip-s.target<s.patch.size())
                    return {Status::rip,0,peer.id};
        }
        return ok;
    }

    Result add(DWORD id, DWORD pid) noexcept {
        if (count == peers.size()) return {Status::thread,ERROR_INSUFFICIENT_BUFFER,id};
        HANDLE thread=OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT |
            THREAD_QUERY_LIMITED_INFORMATION,FALSE,id);
        if (!thread) return error(Status::thread,id);
        Result result=ok;
        const auto owner=GetProcessIdOfThread(thread);
        if (!owner) result=error(Status::thread,id);
        else if (owner != pid) result={Status::thread,ERROR_INVALID_PARAMETER,id};
        else {
            const auto before=SuspendThread(thread);
            if (before != DWORD(-1)) {
                peers[count++]={thread,id,before};
                return ok;
            }
            result=error(Status::thread,id);
        }
        CloseHandle(thread);
        return result;
    }

    Result release() noexcept {
        Result result=ok;
        while (count) {
            const auto& peer=peers[--count];
            const auto before=ResumeThread(peer.handle);
            if (before != peer.before+1 && result.status == Status::ok)
                result=before == DWORD(-1) ? error(Status::thaw,peer.id) :
                    Result{Status::thaw,ERROR_INVALID_STATE,peer.id};
            CloseHandle(peer.handle);
        }
        return result;
    }
};

const Bytes& original(std::size_t i) noexcept { return i ? inner_head : outer_head; }

bool matches(const Site& site, std::size_t i, bool patched) noexcept {
    Bytes head{};
    std::array<unsigned char,9> next{};
    return read(site.target,head) && read(site.target+head.size(),next) &&
        head == (patched ? site.patch : original(i)) && next == (i ? inner_next : outer_next);
}

struct Page {
    Word address{};
    DWORD original_protect=rx;
    bool writable{};
};

bool protect(Page& page, DWORD size, bool writable) noexcept {
    DWORD previous{};
    const auto protection=writable ? PAGE_EXECUTE_READWRITE : page.original_protect;
    if (!VirtualProtect(reinterpret_cast<void*>(page.address),size,protection,&previous))
        return false;
    if (writable) page.original_protect=previous;
    page.writable=writable;
    return true;
}

bool write(const Site& site, const Bytes& bytes) noexcept {
    SIZE_T done{};
    if (!WriteProcessMemory(GetCurrentProcess(),reinterpret_cast<void*>(site.target),
            bytes.data(),bytes.size(),&done)) return false;
    if (done == bytes.size()) return true;
    SetLastError(ERROR_PARTIAL_COPY);
    return false;
}

bool flush(const Site& site) noexcept {
    return FlushInstructionCache(GetCurrentProcess(),
        reinterpret_cast<const void*>(site.target),site.patch.size()) != FALSE;
}

Result change(const std::array<Site,2>& sites, Word image, DWORD page_size, bool attach) noexcept {
    std::array<Page,2> pages{};
    std::array<std::size_t,2> indices{};
    std::size_t n=0, dirty=0;
    for (std::size_t i=0; i<sites.size(); ++i) {
        const auto& site=sites[i];
        const auto page=site.target-site.target%page_size;
        if (site.target-page+site.patch.size()+outer_next.size()>page_size ||
            !region(page,page_size,image,rx)) return {Status::protect,0,DWORD(i+1)};
        if (!matches(site,i,!attach)) return {Status::bytes,0,DWORD(i+1)};
        if (!n || pages[0].address != page) pages[n++].address=page;
        indices[i]=n-1;
    }
    if (attach) {
        rdx_outer_resume=sites[0].target+outer_head.size();
        rdx_inner_resume=sites[1].target+inner_head.size();
        MemoryBarrier();
    }
    Result result=ok;
    for (std::size_t i=0; i<n && result.status == Status::ok; ++i) {
        if (!protect(pages[i],page_size,true)) result=error(Status::protect);
        else if (pages[i].original_protect != rx) result={Status::protect,ERROR_INVALID_STATE,0};
    }
    for (std::size_t i=0; i<sites.size() && result.status == Status::ok; ++i) {
#ifdef ABSOLUTE_RDX_FIXTURE
        if (i==1 && InterlockedExchange(&fail_second,0)) {
            result={Status::write,ERROR_WRITE_FAULT,2};
            break;
        }
#endif
        dirty=i+1; // A failed write can still have changed part of the span.
        if (!write(sites[i],attach ? sites[i].patch : original(i)))
            result=error(Status::write,DWORD(i+1));
    }
    for (std::size_t i=0; i<dirty && result.status == Status::ok; ++i) {
        if (!matches(sites[i],i,attach)) result={Status::bytes,0,DWORD(i+1)};
        else if (!flush(sites[i])) result=error(Status::flush,DWORD(i+1));
    }
    if (result.status == Status::ok) {
        for (std::size_t i=0; i<n && result.status == Status::ok; ++i) {
            if (!protect(pages[i],page_size,false)) result=error(Status::protect);
            else if (!region(pages[i].address,page_size,image,rx))
                result={Status::protect,ERROR_INVALID_STATE,0};
        }
    }
    if (result.status == Status::ok) return ok;

    // Roll back both bytes and protections before any peer can run again.
    bool rollback=true;
    for (std::size_t i=0; i<dirty; ++i) {
        auto& page=pages[indices[i]];
        if (!page.writable && !protect(page,page_size,true)) rollback=false;
        if (!page.writable || !write(sites[i],attach ? original(i) : sites[i].patch)) rollback=false;
        if (!flush(sites[i])) rollback=false;
    }
    for (std::size_t i=0; i<n; ++i) {
        auto& page=pages[i];
        if (page.writable && !protect(page,page_size,false)) rollback=false;
        if (!region(page.address,page_size,image,rx)) rollback=false;
    }
    for (std::size_t i=0; i<sites.size(); ++i)
        if (!matches(sites[i],i,!attach)) rollback=false;
    return rollback ? result : Result{Status::rollback,result.win32,result.detail};
}

Result transact(const std::array<Site,2>& sites, Word image, bool attach) noexcept {
    SYSTEM_INFO system{};
    GetSystemInfo(&system);
    if (!system.dwPageSize) return {Status::protect,ERROR_INVALID_STATE,0};
    Freeze frozen;
    auto result=frozen.acquire(sites);
    if (result.status == Status::ok) result=change(sites,image,system.dwPageSize,attach);
    if (result.status == Status::rollback) {
        // Never let peers execute a possibly torn instruction stream.
        RaiseFailFastException(nullptr,nullptr,0);
        __builtin_trap();
    }
    const auto resumed=frozen.release();
    if (resumed.status != Status::ok) {
        state=State::poisoned;
        return resumed;
    }
    return result;
}

Site site(Word target, Word detour) noexcept {
    Site s{target};
    s.patch.fill(0x90);
    s.patch[0]=0xff; s.patch[1]=0x25;
    for (std::size_t i=2; i<6; ++i) s.patch[i]=0;
    std::memcpy(s.patch.data()+6,&detour,sizeof(detour));
    return s;
}

Result attach_locked(Word image, Word outer, Word inner, Pair detours) noexcept {
    if (state != State::fresh) return {Status::state,0,0};
    const auto d1=reinterpret_cast<Word>(detours.outer), d2=reinterpret_cast<Word>(detours.inner);
    const auto gap=outer>inner ? outer-inner : inner-outer;
    auto overlaps=[](Word pc, Word target) { return pc>=target && pc-target<outer_head.size(); };
    if (!outer || !inner || gap<outer_head.size()+outer_next.size() || !d1 || !d2 ||
        overlaps(d1,outer) || overlaps(d1,inner) || overlaps(d2,outer) || overlaps(d2,inner))
        return {Status::invalid,0,0};
    PROCESS_MITIGATION_DYNAMIC_CODE_POLICY dynamic{};
    PROCESS_MITIGATION_CONTROL_FLOW_GUARD_POLICY cfg{};
    if (!GetProcessMitigationPolicy(GetCurrentProcess(),ProcessDynamicCodePolicy,&dynamic,sizeof(dynamic)) ||
        !GetProcessMitigationPolicy(GetCurrentProcess(),ProcessControlFlowGuardPolicy,&cfg,sizeof(cfg)))
        return error(Status::mitigation);
    if (dynamic.ProhibitDynamicCode || cfg.EnableControlFlowGuard)
        return {Status::mitigation,ERROR_ACCESS_DENIED,0};
    if (!pin_detour(d1) || !pin_detour(d2) ||
        !pin_detour(reinterpret_cast<Word>(&rdx_outer_original))) return {Status::invalid,0,0};
    const std::array sites{site(outer,d1),site(inner,d2)};
    const auto result=transact(sites,image,true);
    if (result.status == Status::ok) {
        active=sites;
        active_image=image;
        state=State::attached;
    }
    return result;
}
}

extern "C" Result rdx_absolute_attach(Pair detours) noexcept {
    Guard lock;
    if (!lock.held) return {Status::busy,0,0};
    const auto base=reinterpret_cast<Word>(GetModuleHandleW(nullptr));
    if (!pinned_image(base) || !pinned_unwind(base)) return {Status::image,0,0};
    return attach_locked(base,base+rvas[0],base+rvas[1],detours);
}

extern "C" Result rdx_absolute_restore() noexcept {
    Guard lock;
    if (!lock.held) return {Status::busy,0,0};
    if (state == State::restored) return ok;
    if (state != State::attached) return {Status::state,0,0};
    const auto result=transact(active,active_image,false);
    if (result.status == Status::ok) state=State::restored;
    return result;
}

extern "C" Pair rdx_absolute_originals() noexcept {
    return {rdx_outer_original,rdx_inner_original};
}

#ifdef ABSOLUTE_RDX_FIXTURE
extern "C" Result rdx_fixture_attach(Pair targets, Pair detours) noexcept {
    Guard lock;
    if (!lock.held) return {Status::busy,0,0};
    return attach_locked(reinterpret_cast<Word>(GetModuleHandleW(nullptr)),
        reinterpret_cast<Word>(targets.outer),reinterpret_cast<Word>(targets.inner),detours);
}

extern "C" void rdx_fixture_fail_second_write() noexcept {
    InterlockedExchange(&fail_second,1);
}
#endif
}
