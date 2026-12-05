#include "prologues.inc"

.intel_syntax noprefix
.text

.macro original name, cell, frame
.globl \name
.seh_proc \name
\name:
    RDX_PROLOGUE \frame
    .seh_endprologue
    # Keep the exact encodings: FF 25 here would look like an unwind epilogue.
    mov r11, qword ptr [rip+\cell]
    .byte 0x41, 0xff, 0xe3
.seh_endproc
.endm

original rdx_outer_original, rdx_outer_resume, 0x838
original rdx_inner_original, rdx_inner_resume, 0x268

.data
.p2align 3
.globl rdx_outer_resume
rdx_outer_resume:
    .quad 0
.globl rdx_inner_resume
rdx_inner_resume:
    .quad 0
