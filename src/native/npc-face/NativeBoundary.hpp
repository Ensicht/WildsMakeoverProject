#pragma once
#include <windows.h>
#include <stdexcept>

namespace wmp::npc_face {
inline int memory_filter(unsigned long code) {
    return code == EXCEPTION_ACCESS_VIOLATION || code == EXCEPTION_IN_PAGE_ERROR
        || code == EXCEPTION_DATATYPE_MISALIGNMENT ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH;
}
// A POD-only SEH frame. C++ exceptions and debugger exceptions continue their
// normal unwind; only hardware memory faults become a failed SDK boundary.
inline bool memory_boundary(void (*work)(void*), void* context) {
    __try { work(context); return true; }
    __except(memory_filter(GetExceptionCode())) { return false; }
}
template<class Operation> auto native(Operation operation) {
    using Value = decltype(operation());
    Value result{};
    struct Context { Operation* operation; Value* result; } context{&operation, &result};
    if (!memory_boundary([](void* p) {
        auto& c = *static_cast<Context*>(p);
        *c.result = (*c.operation)();
    }, &context)) throw std::runtime_error("native_memory_fault");
    return result;
}
}
