#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <MinHook.h>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <cwchar>

struct lua_State;
namespace {
using P = uintptr_t;
using I = int64_t;
constexpr P solver = 0xa6b2a50, cpu = 0xa6b2410, vt = 0xe0025c0, caller = 0xa6b24d2;
constexpr char prologue[] = "\x41\x57\x41\x56\x41\x55\x41\x54\x56\x57\x55\x53\x48\x81\xec\x38\x08\x00\x00\xc5\x78\x29\xbc\x24\x20\x08\x00\x00";
constexpr std::array<uint32_t,2> hashes{0x0bd29dfe,0xae62e71b};
enum : I { OK=1, Args=-1, Image=-2, OwnerMismatch=-3, Used=-4, Token=-5,
    Hook=-6, RowMissing=-7, Unpatch=-8 };
enum : I {
    RootBacking=-30, RigOwner=-31, RigVtable=-32, GameObjectRoot=-33,
    FacadeArray=-34, MetadataArray=-35, PositionArray=-36, RotationArray=-37,
    ArrayLayout=-38, FacadeCount=-39, SameIndex=-40, OwnerRecheck=-41,
    GameObjectRootPointer=-42, RigVtablePointer=-43, RigCpuSlotPointer=-44
};
// Joint diagnostics are -50..-58 for left, -60..-68 for right.
bool fail(I* diagnostic, I code) {
    if (diagnostic) *diagnostic=code;
    return false;
}
static_assert(sizeof(P)==8);

struct Lock {
    SRWLOCK& p;
    explicit Lock(SRWLOCK& v) : p(v) { AcquireSRWLockExclusive(&p); }
    ~Lock() { ReleaseSRWLockExclusive(&p); }
    Lock(const Lock&) = delete;
};
bool range(P p, size_t n) {
    return p >= 0x10000 && p < 0x800000000000ULL && n <= 0x800000000000ULL-p;
}
template<class T> bool read(P p, size_t offset, T& out) {
    SIZE_T got{};
    return range(p,offset+sizeof(out)) && ReadProcessMemory(GetCurrentProcess(),
        reinterpret_cast<const void*>(p+offset), &out, sizeof(out), &got) && got==sizeof(out);
}
bool ptr(P p, size_t off, P& out) {
    return read(p,off,out) && range(out,8) && out%8==0;
}
template<size_t N> bool same(P addr, const char (&value)[N]) {
    char actual[N-1]{};
    return read(addr,0,actual) && std::memcmp(actual,value,N-1)==0;
}
bool image(P base) {
    wchar_t path[32768]{};
    auto n=GetModuleFileNameW(reinterpret_cast<HMODULE>(base),path,32768);
    auto leaf=std::wcsrchr(path,L'\\');
    if (!n || n>=32768 || !leaf || _wcsicmp(leaf+1,L"MonsterHunterWilds.exe")) return false;
    IMAGE_DOS_HEADER dos{};
    IMAGE_NT_HEADERS64 nt{};
    P slot{};
    return read(base,0,dos) && dos.e_magic==IMAGE_DOS_SIGNATURE &&
        dos.e_lfanew>=64 && dos.e_lfanew<=3072 && read(base,dos.e_lfanew,nt) &&
        nt.Signature==IMAGE_NT_SIGNATURE && nt.FileHeader.Machine==IMAGE_FILE_MACHINE_AMD64 &&
        nt.FileHeader.TimeDateStamp==0x6aceca63 && nt.OptionalHeader.SizeOfImage==0x20dda000 &&
        nt.FileHeader.SizeOfOptionalHeader==sizeof(IMAGE_OPTIONAL_HEADER64) &&
        nt.OptionalHeader.Magic==IMAGE_NT_OPTIONAL_HDR64_MAGIC &&
        read(base,vt+0xf8,slot) && slot==base+cpu &&
        same(base+solver,prologue) &&
        same(base+0xa6b24c4,"\x48\x89\xf1\x4d\x89\xf0\x49\x89\xf9\xe8\x7e\x05\x00\x00\x8b\x86") &&
        same(base+0xb084d5c,"\x48\x8d\x9e\xa8\x00\x00\x00\x48\x8d\xbe\x40\x02\x00\x00\x48\x89\xfa\x49\x89\xd8\xe8\xab\x40\xfe\xf4\x80\xbe\x09\x05\x00\x00\x00\x0f\x84\x94\x00\x00\x00\x48\x8b\x46\x10\x4c\x8b\x70\x18") &&
        same(base+0xb084e5c,"\x48\x8b\x8e\x38\x05\x00\x00\x48\x8b\x01\x48\x89\xda\x49\x89\xf8\xff\x90\xf8\x00\x00\x00") &&
        same(base+0xb02d4b0,"\x56\x48\x83\xec\x20\x48\x8b\xb1\xc8\x00\x00\x00\x48\x85\xf6\x0f\x84\x8f\x00\x00\x00") &&
        same(base+0xc295cd0,"\x56\x48\x83\xec\x20\x48\x8b\x42\x10\x48\x85\xc0\x74\x21\x48\x63\x4a\x18\x48\x8b\x40\x58\x48\xc1") &&
        same(base+0xc295dd0,"\x56\x48\x83\xec\x20\x48\x89\xce\x49\x8b\x40\x10\x48\x85\xc0\x74\x30\x49\x63\x48\x18\x48\x8b\x40\x18") &&
        same(base+0xc2960b0,"\x56\x48\x83\xec\x20\x48\x89\xce\x49\x8b\x40\x10\x48\x85\xc0\x74\x1e\x49\x63\x48\x18\x48\x8b\x40\x28");
}

struct Owner {
    P base{}, rig{}, root{}, backing{}, go{};
    std::array<P,2> joints{};
    std::array<int32_t,2> index{-1,-1};
};
struct Joint { std::array<float,3> pos{}; std::array<float,4> rot{}; };
using Pose=std::array<Joint,2>;
struct Stores { P facades{}, meta{}, pos{}, rot{}; bool operator==(const Stores&) const=default; };
struct Row { Pose pre{}, post{}; I dispatch{}, tid{}; };
I rig_entry(const Owner& o) {
    P head{}, entry{};
    if (!ptr(o.rig,0,head)) return RigVtablePointer;
    if (!read(head,0xf8,entry)) return RigCpuSlotPointer;
    // Motion loads [self] and calls +F8 with that same self; no metadata hop.
    if (entry!=o.base+cpu) return RigVtable;
    return OK;
}
bool owner(const Owner& o, I* diagnostic=nullptr) {
    P go{}, root{}, backing{};
    const auto entry=rig_entry(o);
    if (entry!=OK) return fail(diagnostic,entry);
    if (!ptr(o.rig,0x10,go) || go!=o.go) return fail(diagnostic,RigOwner);
    if (!ptr(go,0x18,root)) return fail(diagnostic,GameObjectRootPointer);
    if (root!=o.root) return fail(diagnostic,GameObjectRoot);
    if (!ptr(root,0xc8,backing) || backing!=o.backing) return fail(diagnostic,OwnerRecheck);
    return true;
}
bool stores(const Owner& o, Stores& s, I* diagnostic=nullptr) {
    if (!ptr(o.backing,0x68,s.facades)) return fail(diagnostic,FacadeArray);
    if (!ptr(o.backing,0x58,s.meta)) return fail(diagnostic,MetadataArray);
    if (!ptr(o.backing,0x18,s.pos)) return fail(diagnostic,PositionArray);
    if (!ptr(o.backing,0x28,s.rot)) return fail(diagnostic,RotationArray);
    if (s.pos==s.rot || s.pos%16 || s.rot%16) return fail(diagnostic,ArrayLayout);
    return true;
}
bool sample(const Owner& o, const Stores& s, Pose& out, std::array<int32_t,2>& idx,
            I* diagnostic=nullptr) {
    uint32_t count{};
    if (!read(s.facades,0x1c,count) || count<2 || count>8192) return fail(diagnostic,FacadeCount);
    for (size_t side=0;side<2;++side) {
        const I error=-50-10*static_cast<I>(side);
        P b{}, facade{};
        int32_t i{};
        uint32_t hash{};
        if (!ptr(o.joints[side],0x10,b) || b!=o.backing) return fail(diagnostic,error);
        if (!read(o.joints[side],0x18,i) || i<0 || uint32_t(i)>=count ||
            (o.index[side]>=0 && i!=o.index[side])) return fail(diagnostic,error-1);
        if (!ptr(s.facades,0x20+8*size_t(i),facade) || facade!=o.joints[side])
            return fail(diagnostic,error-2);
        if (!read(s.meta,8+64*size_t(i),hash)) return fail(diagnostic,error-3);
        if (hash!=hashes[side]) return fail(diagnostic,error-4);
        if (!read(s.pos,16*size_t(i),out[side].pos)) return fail(diagnostic,error-5);
        if (!read(s.rot,16*size_t(i),out[side].rot)) return fail(diagnostic,error-6);
        idx[side]=i;
        for (float x:out[side].pos)
            if (!std::isfinite(x) || std::abs(x)>20) return fail(diagnostic,error-7);
        float norm{};
        for (float x:out[side].rot) norm+=x*x;
        if (!std::isfinite(norm) || norm<0.96f || norm>1.04f) return fail(diagnostic,error-8);
    }
    return idx[0]!=idx[1] || fail(diagnostic,SameIndex);
}
I arm_owner(Owner& o) {
    P check{};
    const auto entry=rig_entry(o);
    if (entry!=OK) return entry;
    if (!ptr(o.rig,0x10,o.go)) return RigOwner;
    if (!ptr(o.go,0x18,check)) return GameObjectRootPointer;
    if (check!=o.root) return GameObjectRoot;
    if (!ptr(o.root,0xc8,o.backing)) return RootBacking;
    Stores s{};
    Pose pose{};
    I diagnostic=OwnerMismatch;
    if (!owner(o,&diagnostic) || !stores(o,s,&diagnostic) ||
        !sample(o,s,pose,o.index,&diagnostic)) return diagnostic;
    return OK;
}
bool dispatched(const Owner& o,P ret,P provider,P work) {
    // The pinned Motion CPU caller passes embedded +A8 and +240 fields.
    if (ret!=o.base+caller || provider<0x100a8 || work<0x10240 ||
        provider-0xa8!=work-0x240) return false;
    P motion=provider-0xa8, rig{}, go{};
    return ptr(motion,0x538,rig) && rig==o.rig && ptr(motion,0x10,go) && go==o.go;
}

struct Slot {
    uint64_t value{};
    uint8_t tag{3};
    std::array<uint8_t,7> pad{};
    static Slot integer(I v) { return {static_cast<uint64_t>(v),3,{}}; }
    static Slot number(double v) { Slot s{}; s.tag=19; std::memcpy(&s.value,&v,8); return s; }
};
static_assert(sizeof(Slot)==16);
bool writable(P p,size_t n) {
    MEMORY_BASIC_INFORMATION m{};
    if (!range(p,n) || !VirtualQuery(reinterpret_cast<void*>(p),&m,sizeof(m)) ||
        m.State!=MEM_COMMIT || m.Protect!=PAGE_READWRITE) return false;
    auto base=reinterpret_cast<P>(m.BaseAddress);
    return p>=base && p-base<m.RegionSize && n<=m.RegionSize-(p-base);
}
// The x64 Lua 5.4 bridge uses only numeric slots, not host VM calls or allocations.
struct Lua {
    P vm{}, first{}, limit{};
    size_t count{};
    std::array<I,7> arg{};
    bool parse(lua_State* L) {
        vm=reinterpret_cast<P>(L);
        P ci{}, func{}, top{};
        if (!ptr(vm,0x20,ci) || !ptr(ci,0,func) || !ptr(ci,8,limit) || !ptr(vm,0x10,top) ||
            limit<top || top<func+16 || top-func>16*8 || (top-func)%16 || (limit-func)%16 ||
            limit-top>16*256) return false;
        uint8_t tag{};
        if (!read(func,8,tag) || (tag!=22 && tag!=102)) return false;
        first=func+16;
        count=(top-first)/16;
        for (size_t j=0;j<count;++j) {
            Slot s{};
            if (!read(first,16*j,s) || s.tag!=3) return false;
            std::memcpy(&arg[j],&s.value,8);
        }
        return true;
    }
    template<size_t N> int out(const std::array<Slot,N>& slots) const {
        if (first+sizeof(slots)>limit || !writable(first,sizeof(slots)) || !writable(vm+0x10,8))
            return 0;
        std::memcpy(reinterpret_cast<void*>(first),slots.data(),sizeof(slots));
        const P top=first+sizeof(slots);
        std::memcpy(reinterpret_cast<void*>(vm+0x10),&top,8);
        return int(N);
    }
    int status(I s) const { return out(std::array{Slot::integer(s)}); }
};
}
