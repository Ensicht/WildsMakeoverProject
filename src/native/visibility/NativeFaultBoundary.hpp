#pragma once
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <Windows.h>
namespace wmp::visibility {
inline int memory_fault_filter(unsigned long code) noexcept {
    return code == EXCEPTION_ACCESS_VIOLATION || code == EXCEPTION_IN_PAGE_ERROR
        || code == EXCEPTION_DATATYPE_MISALIGNMENT ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH;
}
// POD-only SEH frame: C++ exceptions must reach the outer catch and unwind.
template<class Operation, class Value>
bool memory_guard(Operation operation, Value* value) {
    __try { *value = operation(); return true; }
    __except(memory_fault_filter(GetExceptionCode())) { return false; }
}
}
