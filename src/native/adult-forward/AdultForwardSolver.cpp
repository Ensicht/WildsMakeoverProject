#include "witness_shared.hpp"
#include "absolute_rdx.hpp"
#include "AdultForwardTarget.hpp"
#include "forward_route.hpp"
#include <limits>

namespace {
using absolute_rdx::Outer;
using absolute_rdx::Inner;
using adult_forward::Shifts;

struct Binding : Owner { P motion{}; };
using Registry = adult_forward::Registry<Binding>;
struct SharedLock {
    SRWLOCK& lock;
    explicit SharedLock(SRWLOCK& value) : lock(value) { AcquireSRWLockShared(&lock); }
    ~SharedLock() { ReleaseSRWLockShared(&lock); }
};

Registry registry;
SRWLOCK registrations = SRWLOCK_INIT, install_lock = SRWLOCK_INIT;
std::atomic<bool> has_bindings{};
std::atomic<Outer> original_outer{};
std::atomic<Inner> original_inner{};
struct Invocation {
    Binding owner{};
    I ticket{};
    Shifts shifts{};
};
thread_local const Invocation* calling{};
bool installed{}, install_disabled{};
unsigned install_attempts{};
ULONGLONG next_attempt{};
P game_image{};
I last_ticket{};
constexpr I retry_install = -20;

bool motion_owner(const Binding& binding) {
    P go{};
    return ptr(binding.motion,0x10,go) && go == binding.go;
}

void inner(P matrices, P lengths, P target, P axis, P arg5, P arg6) {
    const auto forward = original_inner.load(std::memory_order_acquire);
    const auto* entry = calling;
    if (entry && (arg6 & 0xff) == 0) {
        const P ret = reinterpret_cast<P>(__builtin_return_address(0));
        const int side = side_of(ret,entry->owner.base,matrices,lengths,target);
        if (side >= 0) {
            SharedLock lock(registrations);
            const auto* live = registry.find(entry->owner.rig);
            alignas(16) adult_forward::Target copy{};
            if (live && live->ticket == entry->ticket && entry->shifts[side] != 0.f &&
#ifdef WMP_ADULT_FORWARD_OBSERVED
                live->observe_enabled &&
#endif
                read(target,0,copy) && adult_forward::shift_z(copy,entry->shifts[side])) {
                // Retirement waits for the admitted solve, never for a whole animation frame.
                forward(matrices,lengths,reinterpret_cast<P>(copy.data()),axis,arg5,arg6);
#ifdef WMP_ADULT_FORWARD_OBSERVED
                live->applied[side].fetch_add(1,std::memory_order_relaxed);
#endif
                return;
            }
        }
    }
    forward(matrices,lengths,target,axis,arg5,arg6);
}

void outer(P rig, P opaque, P provider, P work) {
    const auto forward = original_outer.load(std::memory_order_acquire);
    const auto* prior = calling;
    calling = nullptr;
    Invocation snapshot{};
    if (!prior && has_bindings.load(std::memory_order_acquire)) {
        const P ret = reinterpret_cast<P>(__builtin_return_address(0));
        SharedLock lock(registrations);
        if (const auto* live = registry.find(rig); live && provider >= 0xa8 &&
            provider - 0xa8 == live->owner.motion && dispatched(live->owner,ret,provider,work) &&
            owner(live->owner) && stock_route(rig)) {
            snapshot = {live->owner,live->ticket,live->shifts};
            calling = &snapshot;
        }
    }
    forward(rig,opaque,provider,work);
    calling = prior;
}

I bind(P rig, P transform, P motion, P left, P right, I left_um, I right_um) {
    Shifts shifts{};
    if (!rig || !transform || !motion || !left || !right || left == right ||
        !adult_forward::offsets(left_um,right_um,shifts)) return Args;
    Lock install(install_lock);
    if (install_disabled) return Hook;
    if (!installed && GetTickCount64() < next_attempt) return retry_install;
    if (!game_image) {
        const P base = reinterpret_cast<P>(GetModuleHandleW(nullptr));
        if (!image(base) || !target_path(base)) return Image;
        game_image = base;
    }
    Binding binding{{game_image,rig,transform,0,0,{left,right}},motion};
    const I code = arm_owner(binding);
    if (code != OK) return code;
    // The producer can publish its rig and enabled solve mode after equipment setup.
    // The detour still checks both on every actual solve before editing a target.
    if (!motion_owner(binding)) return OwnerMismatch;
    if (!installed) {
        ++install_attempts;
        const auto originals = absolute_rdx::rdx_absolute_originals();
        original_outer.store(originals.outer,std::memory_order_release);
        original_inner.store(originals.inner,std::memory_order_release);
        const auto result = absolute_rdx::rdx_absolute_attach({outer,inner});
        if (result.status != absolute_rdx::Status::ok) {
            using absolute_rdx::Status;
            // These statuses occur before an instruction is changed, with peers resumed.
            install_disabled = install_attempts >= 3 || (result.status != Status::thread &&
                result.status != Status::rip && result.status != Status::busy);
            next_attempt = GetTickCount64() + 1000;
            return install_disabled ? Hook : retry_install;
        }
        installed = true;
    }
    Lock lock(registrations);
    if (registry.find(rig)) return Used;
    if (last_ticket == std::numeric_limits<I>::max()) return Used;
    const I ticket = ++last_ticket;
    try {
        if (!registry.insert(binding,ticket,shifts)) return Args;
    } catch (...) { return Hook; }
    has_bindings.store(true,std::memory_order_release);
    return ticket;
}

I unbind(P rig, I ticket) {
    if (!rig || ticket <= 0) return Args;
    Lock lock(registrations);
    if (!registry.erase(rig,ticket)) return Token;
    if (registry.empty()) has_bindings.store(false,std::memory_order_release);
    return OK;
}
}

extern "C" __declspec(dllexport) int wmp_adult_forward_bind(lua_State* vm) {
    Lua l{};
    if (!l.parse(vm)) return 0;
    const auto& a = l.arg;
    return l.status(l.count == 7 && a[0] > 0 && a[1] > 0 && a[2] > 0 && a[3] > 0 && a[4] > 0
        ? bind(a[0],a[1],a[2],a[3],a[4],a[5],a[6]) : Args);
}

extern "C" __declspec(dllexport) int wmp_adult_forward_unbind(lua_State* vm) {
    Lua l{};
    if (!l.parse(vm)) return 0;
    return l.status(l.count == 2 && l.arg[0] > 0 ? unbind(l.arg[0],l.arg[1]) : Args);
}

#ifdef WMP_ADULT_FORWARD_OBSERVED
extern "C" __declspec(dllexport) int wmp_adult_forward_counts(lua_State* vm) {
    Lua l{};
    if (!l.parse(vm)) return 0;
    if (l.count != 2 || l.arg[0] <= 0 || l.arg[1] <= 0) return l.status(Args);
    SharedLock lock(registrations);
    const auto* live = registry.find(l.arg[0]);
    if (!live || live->ticket != l.arg[1]) return l.status(Token);
    return l.out(std::array{Slot::integer(OK),
        Slot::integer(live->applied[0].load(std::memory_order_relaxed)),
        Slot::integer(live->applied[1].load(std::memory_order_relaxed))});
}

extern "C" __declspec(dllexport) int wmp_adult_forward_window(lua_State* vm) {
    Lua l{};
    if (!l.parse(vm)) return 0;
    const auto& a = l.arg;
    if (l.count != 4 || a[0] <= 0 || a[1] <= 0 || a[2] <= 0 || (a[3] != 0 && a[3] != 1)) return l.status(Args);
    Lock lock(registrations);
    const auto* live = registry.find(a[0]);
    if (!live || live->ticket != a[1] || live->owner.go != static_cast<P>(a[2])) return l.status(Token);
    live->observe_enabled = a[3] == 1;
    return l.out(std::array{Slot::integer(OK),Slot::integer(live->applied[0].load(std::memory_order_relaxed)),
                           Slot::integer(live->applied[1].load(std::memory_order_relaxed))});
}
#endif
