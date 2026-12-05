#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "absolute_rdx.hpp"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>

using namespace absolute_rdx;

extern "C" {
void fixture_outer_target(Word,Word,Word,Word);
void fixture_inner_target(Word,Word,Word,Word,Word,Word);
void fixture_outer_call(Word,Word,Word,Word);
void fixture_inner_call(Word,Word,Word,Word,Word,Word);
extern const char fixture_outer_return, fixture_inner_return;
}

namespace {
constexpr Pair targets{fixture_outer_target,fixture_inner_target};
Pair originals{};
unsigned outer_stock{}, inner_stock{}, outer_hits{}, inner_hits{};
Word expected_lengths=2;

void check(bool condition, const char* what) {
    if (!condition) {
        std::fprintf(stderr,"FAIL: %s (win32 %lu)\n",what,GetLastError());
        std::exit(1);
    }
}

void expect(Result result, Status status, const char* what) {
    if (result.status != status)
        std::fprintf(stderr,"status=%u win32=%u detail=%u expected=%u\n",
            unsigned(result.status),result.win32,result.detail,unsigned(status));
    check(result.status==status,what);
}

void outer(Word a,Word b,Word c,Word d) {
    check(__builtin_return_address(0)==&fixture_outer_return,"outer native return address");
    ++outer_hits;
    originals.outer(a,b,c,d);
}

void inner(Word a,Word b,Word c,Word d,Word e,Word f) {
    check(__builtin_return_address(0)==&fixture_inner_return,"inner native return address");
    check(b==2,"incoming RDX");
    ++inner_hits;
    originals.inner(a,20,c,d,e,f);
}

constexpr Pair detours{outer,inner};

using ImageBytes=std::array<unsigned char,28>;

ImageBytes snapshot(Word address) {
    ImageBytes bytes{};
    std::memcpy(bytes.data(),reinterpret_cast<const void*>(address),bytes.size());
    MEMORY_BASIC_INFORMATION info{};
    check(VirtualQuery(reinterpret_cast<void*>(address),&info,sizeof(info)) &&
        info.Protect==PAGE_EXECUTE_READ,"RX restored");
    return bytes;
}

void check_unwind(Word address, Word frame, bool native) {
    DWORD64 base{};
    auto* entry=RtlLookupFunctionEntry(address,&base,nullptr);
    check(entry && base+entry->BeginAddress==address,"static runtime function");
    const auto* xdata=reinterpret_cast<const unsigned char*>(base+entry->UnwindData);
    const std::array<unsigned char,24> metadata{1,19,10,0,19,1,
        static_cast<unsigned char>(frame/8),static_cast<unsigned char>(frame/2048),
        12,0x30,11,0x50,10,0x70,9,0x60,8,0xc0,6,0xd0,4,0xe0,2,0xf0};
    if (!native) {
        check(entry->EndAddress-entry->BeginAddress==29,"trampoline length");
        check(std::memcmp(xdata,metadata.data(),metadata.size())==0,"static unwind bytes");
        const auto* body=reinterpret_cast<const unsigned char*>(address);
        check(body[19]==0x4c && body[20]==0x8b && body[21]==0x1d &&
            body[26]==0x41 && body[27]==0xff && body[28]==0xe3,"exact non-epilogue tail");
    }
    constexpr std::array<unsigned,8> pushes{2,4,6,8,9,10,11,12};
    const std::array<unsigned,11> positions{0,2,4,6,8,9,10,11,12,19,native?28u:26u};
    for (const auto offset : positions) {
        if (native && offset && offset<19) continue; // The patched entry has no interior instructions.
        alignas(16) std::array<DWORD64,600> stack{};
        auto* top=stack.data()+551;
        constexpr DWORD64 ret=0x12345678;
        *top=ret;
        CONTEXT ctx{};
        const std::array<DWORD64*,8> regs{&ctx.R15,&ctx.R14,&ctx.R13,&ctx.R12,
            &ctx.Rsi,&ctx.Rdi,&ctx.Rbp,&ctx.Rbx};
        unsigned saved=0;
        for (std::size_t i=0; i<regs.size(); ++i) {
            *regs[i]=0x100+i;
            if (offset>=pushes[i]) {
                ++saved;
                *(top-saved)=0x200+i;
            }
        }
        ctx.Rip=address+offset;
        ctx.Rsp=reinterpret_cast<Word>(top-saved)-(offset>=19?frame:0);
        if (native && offset==28)
            *reinterpret_cast<DWORD64*>(ctx.Rsp+(frame==0x838?0x820:0x250))=0xabcd;
        void* handler{};
        DWORD64 establisher{};
        RtlVirtualUnwind(UNW_FLAG_NHANDLER,base,ctx.Rip,entry,&ctx,&handler,&establisher,nullptr);
        check(ctx.Rip==ret && ctx.Rsp==reinterpret_cast<Word>(top+1),"virtual unwind RIP and RSP");
        for (std::size_t i=0; i<regs.size(); ++i)
            check(*regs[i]==(offset>=pushes[i]?0x200u:0x100u)+i,"virtual unwind saved GPR");
        if (native && offset==28) check(ctx.Xmm15.Low==0xabcd,"native continuation XMM save");
    }
}

DWORD WINAPI idle(void*) { return 0; }

void calls(bool patched, unsigned hits) {
    expected_lengths=patched?20:2;
    fixture_outer_call(1,2,3,4);
    fixture_inner_call(1,2,3,4,0x5123456789abcdefULL,0x6123456789abcdefULL);
    check(outer_hits==hits && inner_hits==hits,"paired detour counts");
}
}

extern "C" void fixture_outer_body(Word a,Word b,Word c,Word d) {
    check(a==1 && b==2 && c==3 && d==4,"stock outer arguments");
    ++outer_stock;
}

extern "C" void fixture_inner_body(Word a,Word b,Word c,Word d,Word e,Word f) {
    check(a==1 && b==expected_lengths && c==3 && d==4 &&
        e==0x5123456789abcdefULL && f==0x6123456789abcdefULL,"stock inner register and stack arguments");
    ++inner_stock;
}

int main() {
    const auto t1=reinterpret_cast<Word>(targets.outer), t2=reinterpret_cast<Word>(targets.inner);
    SYSTEM_INFO system{};
    GetSystemInfo(&system);
    check(t1/system.dwPageSize!=t2/system.dwPageSize,"distinct synthetic target pages");
    const auto before1=snapshot(t1), before2=snapshot(t2);
    originals=rdx_absolute_originals();
    check(std::memcmp(before1.data(),reinterpret_cast<const void*>(originals.outer),19)==0 &&
        std::memcmp(before2.data(),reinterpret_cast<const void*>(originals.inner),19)==0,"copied exact prologues");
    check_unwind(reinterpret_cast<Word>(originals.outer),0x838,false);
    check_unwind(reinterpret_cast<Word>(originals.inner),0x268,false);
    expect(rdx_absolute_attach(detours),Status::image,"refuse non-game main image");
    expect(rdx_absolute_restore(),Status::state,"restore before attach");
    calls(false,0);

    DWORD id{};
    HANDLE peer=CreateThread(nullptr,0,idle,nullptr,CREATE_SUSPENDED,&id);
    check(peer!=nullptr,"create synthetic suspended peer");
    CONTEXT parked{};
    parked.ContextFlags=CONTEXT_CONTROL;
    check(GetThreadContext(peer,&parked),"read fixture peer context");
    const auto starting=parked;
    auto interior=parked;
    interior.Rip=t2+2;
    check(SetThreadContext(peer,&interior),"park fixture peer in overwritten interior");
    auto blocked=rdx_fixture_attach(targets,detours);
    expect(blocked,Status::rip,"refuse unsafe peer RIP");
    check(blocked.detail==id && snapshot(t1)==before1 && snapshot(t2)==before2,"refusal is write-free");
    auto current=parked;
    check(GetThreadContext(peer,&current) && current.Rip==interior.Rip,"refusal does not migrate RIP");
    parked.Rip=t2; // The entry boundary is safe; keep the peer suspended for both transactions.
    check(SetThreadContext(peer,&parked),"park fixture peer at entry");

    expect(rdx_fixture_attach({targets.outer,fixture_inner_call},detours),Status::bytes,"pin second target bytes");
    rdx_fixture_fail_second_write();
    expect(rdx_fixture_attach(targets,detours),Status::write,"rollback after first attach write");
    check(snapshot(t1)==before1 && snapshot(t2)==before2,"attach rollback bytes and protection");
    calls(false,0);

    expect(rdx_fixture_attach(targets,detours),Status::ok,"attach pair");
    const auto patched1=snapshot(t1), patched2=snapshot(t2);
    check(patched1[0]==0xff && patched1[1]==0x25 && patched2[0]==0xff && patched2[1]==0x25,
        "entry uses one indirect jump");
    check_unwind(t1,0x838,true);
    check_unwind(t2,0x268,true);
    calls(true,1);

    rdx_fixture_fail_second_write();
    expect(rdx_absolute_restore(),Status::write,"rollback after first restore write");
    check(snapshot(t1)==patched1 && snapshot(t2)==patched2,"restore rollback bytes and protection");
    calls(true,2);

    expect(rdx_absolute_restore(),Status::ok,"restore both");
    expect(rdx_absolute_restore(),Status::ok,"idempotent restore");
    check(snapshot(t1)==before1 && snapshot(t2)==before2,"original bytes and protection");
    calls(false,2);
    expect(rdx_fixture_attach(targets,detours),Status::state,"reject second attach");

    check(SetThreadContext(peer,&starting) && ResumeThread(peer)==1 &&
        WaitForSingleObject(peer,5000)==WAIT_OBJECT_0,"restore peer context and original suspend count");
    CloseHandle(peer);
    check(outer_stock==5 && inner_stock==5,"all original calls completed");
    std::puts("absolute RDX fixture: ABI, unwind, thread RIP, rollback, attach, restore PASS");
}
