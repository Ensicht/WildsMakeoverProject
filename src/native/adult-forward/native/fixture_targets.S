#include "prologues.inc"

.intel_syntax noprefix
.text

.p2align 5
.globl fixture_outer_target
.seh_proc fixture_outer_target
fixture_outer_target:
    RDX_PROLOGUE 0x838
    vmovaps [rsp+0x820], xmm15
    .seh_savexmm xmm15, 0x820
    .seh_endprologue
    call fixture_outer_body
    RDX_EPILOGUE 0x838
.seh_endproc

.p2align 12
.globl fixture_inner_target
.seh_proc fixture_inner_target
fixture_inner_target:
    RDX_PROLOGUE 0x268
    vmovaps [rsp+0x250], xmm15
    .seh_savexmm xmm15, 0x250
    .seh_endprologue
    mov rax, [rsp+0x2d0]
    mov [rsp+0x20], rax
    mov rax, [rsp+0x2d8]
    mov [rsp+0x28], rax
    call fixture_inner_body
    RDX_EPILOGUE 0x268
.seh_endproc

.globl fixture_outer_call, fixture_outer_return
.seh_proc fixture_outer_call
fixture_outer_call:
    sub rsp, 0x28
    .seh_stackalloc 0x28
    .seh_endprologue
    call fixture_outer_target
fixture_outer_return:
    add rsp, 0x28
    ret
.seh_endproc

.globl fixture_inner_call, fixture_inner_return
.seh_proc fixture_inner_call
fixture_inner_call:
    sub rsp, 0x38
    .seh_stackalloc 0x38
    .seh_endprologue
    mov rax, [rsp+0x60]
    mov [rsp+0x20], rax
    mov rax, [rsp+0x68]
    mov [rsp+0x28], rax
    call fixture_inner_target
fixture_inner_return:
    add rsp, 0x38
    ret
.seh_endproc
