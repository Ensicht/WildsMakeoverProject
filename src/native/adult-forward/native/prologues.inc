# Shared only by the static trampolines and synthetic image targets.
.macro RDX_PROLOGUE frame
    push r15
    .seh_pushreg r15
    push r14
    .seh_pushreg r14
    push r13
    .seh_pushreg r13
    push r12
    .seh_pushreg r12
    push rsi
    .seh_pushreg rsi
    push rdi
    .seh_pushreg rdi
    push rbp
    .seh_pushreg rbp
    push rbx
    .seh_pushreg rbx
    sub rsp, \frame
    .seh_stackalloc \frame
.endm

.macro RDX_EPILOGUE frame
    add rsp, \frame
    pop rbx
    pop rbp
    pop rdi
    pop rsi
    pop r12
    pop r13
    pop r14
    pop r15
    ret
.endm
