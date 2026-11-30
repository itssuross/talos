.equ PIPE_MAX,        4
.equ PIPE_BUF_SIZE,   512
.equ PIPE_BUF_MASK,   511
.equ PIPE_DESC_SIZE,  32
.equ PIPE_DESC_SHIFT, 5
.equ PIPE_BUF_SHIFT,  9
.equ PIPE_HEAD,       0
.equ PIPE_TAIL,       4
.equ PIPE_COUNT,      8
.equ PIPE_READERS,    12
.equ PIPE_WRITERS,    16
.equ PIPE_IN_USE,     20
.equ TCB_SIG_PENDING, 216
.equ SIG_FATAL_MASK,  0xa204 // SIGINT(2), SIGKILL(9), SIGPIPE(13), SIGTERM(15)

.section .bss, "aw", @nobits
.balign 4
pipe_lock:
    .word 0
.balign 16
pipe_descs:
    .skip (PIPE_MAX * PIPE_DESC_SIZE)
.balign 16
pipe_bufs:
    .skip (PIPE_MAX * PIPE_BUF_SIZE)

.section .text, "ax"

.global pipe_init
.type pipe_init, %function

// ABI: Boot CPU, IRQs masked. Clobbers x0–x2 and NZCV.
pipe_init:
    adrp x0, pipe_lock
    str wzr, [x0, :lo12:pipe_lock]
    adrp x0, pipe_descs
    add x0, x0, :lo12:pipe_descs
    mov x1, #(PIPE_MAX * PIPE_DESC_SIZE)
.Lpi_clear_descs:
    stp xzr, xzr, [x0], #16
    subs x1, x1, #16
    b.ne .Lpi_clear_descs
    adrp x0, pipe_bufs
    add x0, x0, :lo12:pipe_bufs
    mov x1, #(PIPE_MAX * PIPE_BUF_SIZE)
.Lpi_clear_bufs:
    stp xzr, xzr, [x0], #16
    subs x1, x1, #16
    b.ne .Lpi_clear_bufs
    ret
.size pipe_init, . - pipe_init

.global pipe_create
.type pipe_create, %function

// ABI: Returns pipe index (0..3) or -1 in x0. Preserves DAIF and callee-saved registers.
pipe_create:
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mrs x19, daif
    msr daifset, #2
    isb
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_lock

    adrp x1, pipe_descs
    add x1, x1, :lo12:pipe_descs
    mov x20, #0
.Lpc_scan:
    add x2, x1, x20, lsl #PIPE_DESC_SHIFT
    ldr w3, [x2, #PIPE_IN_USE]
    cbz w3, .Lpc_alloc
    add x20, x20, #1
    cmp x20, #PIPE_MAX
    b.lo .Lpc_scan
    mov x20, #-1
    b .Lpc_unlock

.Lpc_alloc:
    stp xzr, xzr, [x2, #0]
    stp xzr, xzr, [x2, #16]
    mov w3, #1
    str w3, [x2, #PIPE_READERS]
    str w3, [x2, #PIPE_WRITERS]
    str w3, [x2, #PIPE_IN_USE]

.Lpc_unlock:
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x19
    isb
    mov x0, x20
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.size pipe_create, . - pipe_create

.global pipe_ref_inc
.type pipe_ref_inc, %function

// ABI: Pipe index in x0, is_write in w1 (0 = read, 1 = write). Returns 0 or -1 in x0. Preserves DAIF and callee-saved registers.
pipe_ref_inc:
    cmp x0, #PIPE_MAX
    b.hs .Lpri_bad
    stp x19, x20, [sp, #-32]!
    stp x21, x30, [sp, #16]
    mov x19, x0
    mov w20, w1
    mrs x21, daif
    msr daifset, #2
    isb
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_lock

    adrp x1, pipe_descs
    add x1, x1, :lo12:pipe_descs
    add x1, x1, x19, lsl #PIPE_DESC_SHIFT
    ldr w2, [x1, #PIPE_IN_USE]
    cbz w2, .Lpri_err
    cbnz w20, .Lpri_wr
    ldr w3, [x1, #PIPE_READERS]
    add w3, w3, #1
    str w3, [x1, #PIPE_READERS]
    mov x19, #0
    b .Lpri_unlock
.Lpri_wr:
    ldr w3, [x1, #PIPE_WRITERS]
    add w3, w3, #1
    str w3, [x1, #PIPE_WRITERS]
    mov x19, #0
    b .Lpri_unlock
.Lpri_err:
    mov x19, #-1
.Lpri_unlock:
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x21
    isb
    mov x0, x19
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.Lpri_bad:
    mov x0, #-1
    ret
.size pipe_ref_inc, . - pipe_ref_inc

.global pipe_close_end
.type pipe_close_end, %function

// ABI: Pipe index in x0, is_write in w1 (0 = read, 1 = write). Returns 0 or -1 in x0. Preserves DAIF and callee-saved registers.
pipe_close_end:
    cmp x0, #PIPE_MAX
    b.hs .Lpce_bad
    stp x19, x20, [sp, #-32]!
    stp x21, x30, [sp, #16]
    mov x19, x0
    mov w20, w1
    mrs x21, daif
    msr daifset, #2
    isb
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_lock

    adrp x1, pipe_descs
    add x1, x1, :lo12:pipe_descs
    add x1, x1, x19, lsl #PIPE_DESC_SHIFT
    ldr w2, [x1, #PIPE_IN_USE]
    cbz w2, .Lpce_err
    cbnz w20, .Lpce_wr
    ldr w3, [x1, #PIPE_READERS]
    cbz w3, .Lpce_check_free
    sub w3, w3, #1
    str w3, [x1, #PIPE_READERS]
    b .Lpce_check_free
.Lpce_wr:
    ldr w3, [x1, #PIPE_WRITERS]
    cbz w3, .Lpce_check_free
    sub w3, w3, #1
    str w3, [x1, #PIPE_WRITERS]
.Lpce_check_free:
    ldr w3, [x1, #PIPE_READERS]
    ldr w4, [x1, #PIPE_WRITERS]
    orr w3, w3, w4
    cbnz w3, .Lpce_ok
    stp xzr, xzr, [x1, #0]
    stp xzr, xzr, [x1, #16]
.Lpce_ok:
    mov x19, #0
    b .Lpce_unlock
.Lpce_err:
    mov x19, #-1
.Lpce_unlock:
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x21
    isb
    mov x0, x19
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.Lpce_bad:
    mov x0, #-1
    ret
.size pipe_close_end, . - pipe_close_end

.global pipe_read
.type pipe_read, %function

// ABI: Pipe index in x0, dest buf in x1, count in x2. Returns bytes read (0 on EOF) or -1 in x0. Preserves DAIF and callee-saved registers.
pipe_read:
    cmp x0, #PIPE_MAX
    b.hs .Lpr_bad
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2

.Lpr_retry:
    mrs x22, daif
    msr daifset, #2
    isb
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_lock

    adrp x1, pipe_descs
    add x1, x1, :lo12:pipe_descs
    add x1, x1, x19, lsl #PIPE_DESC_SHIFT
    ldr w2, [x1, #PIPE_IN_USE]
    cbz w2, .Lpr_err
    cbz x21, .Lpr_zero

    ldr w3, [x1, #PIPE_COUNT]
    cbz w3, .Lpr_empty

    uxtw x4, w3
    cmp x21, x4
    csel x23, x21, x4, lo
    ldr w5, [x1, #PIPE_HEAD]
    adrp x6, pipe_bufs
    add x6, x6, :lo12:pipe_bufs
    add x6, x6, x19, lsl #PIPE_BUF_SHIFT
    mov x7, x23
    mov x8, x20
.Lpr_copy:
    ldrb w9, [x6, w5, uxtw]
    strb w9, [x8], #1
    add w5, w5, #1
    and w5, w5, #PIPE_BUF_MASK
    subs x7, x7, #1
    b.ne .Lpr_copy

    str w5, [x1, #PIPE_HEAD]
    sub w3, w3, w23
    str w3, [x1, #PIPE_COUNT]
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x22
    isb
    mov x0, x23
    b .Lpr_ret

.Lpr_empty:
    ldr w4, [x1, #PIPE_WRITERS]
    cbz w4, .Lpr_zero
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x22
    isb

    mrs x0, tpidr_el1
    ldr w1, [x0, #TCB_SIG_PENDING]
    movz w2, #SIG_FATAL_MASK
    tst w1, w2
    b.ne .Lpr_intr
    mov x0, #1
    bl sched_sleep
    b .Lpr_retry

.Lpr_zero:
    mov x23, #0
    b .Lpr_unlock
.Lpr_err:
    mov x23, #-1
.Lpr_unlock:
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x22
    isb
    mov x0, x23
    b .Lpr_ret
.Lpr_intr:
    mov x0, #-1
.Lpr_ret:
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.Lpr_bad:
    mov x0, #-1
    ret
.size pipe_read, . - pipe_read

.global pipe_write
.type pipe_write, %function

// ABI: Pipe index in x0, src buf in x1, count in x2. Returns bytes written or -1 (EPIPE/err) in x0. Preserves DAIF and callee-saved registers.
pipe_write:
    cmp x0, #PIPE_MAX
    b.hs .Lpw_bad
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov x21, x2

.Lpw_retry:
    mrs x22, daif
    msr daifset, #2
    isb
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_lock

    adrp x1, pipe_descs
    add x1, x1, :lo12:pipe_descs
    add x1, x1, x19, lsl #PIPE_DESC_SHIFT
    ldr w2, [x1, #PIPE_IN_USE]
    cbz w2, .Lpw_err
    ldr w4, [x1, #PIPE_READERS]
    cbz w4, .Lpw_err
    cbz x21, .Lpw_zero

    ldr w3, [x1, #PIPE_COUNT]
    mov w4, #PIPE_BUF_SIZE
    subs w4, w4, w3
    b.eq .Lpw_full

    uxtw x4, w4
    cmp x21, x4
    csel x23, x21, x4, lo
    ldr w5, [x1, #PIPE_TAIL]
    adrp x6, pipe_bufs
    add x6, x6, :lo12:pipe_bufs
    add x6, x6, x19, lsl #PIPE_BUF_SHIFT
    mov x7, x23
    mov x8, x20
.Lpw_copy:
    ldrb w9, [x8], #1
    strb w9, [x6, w5, uxtw]
    add w5, w5, #1
    and w5, w5, #PIPE_BUF_MASK
    subs x7, x7, #1
    b.ne .Lpw_copy

    str w5, [x1, #PIPE_TAIL]
    add w3, w3, w23
    str w3, [x1, #PIPE_COUNT]
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x22
    isb
    mov x0, x23
    b .Lpw_ret

.Lpw_full:
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x22
    isb

    mrs x0, tpidr_el1
    ldr w1, [x0, #TCB_SIG_PENDING]
    movz w2, #SIG_FATAL_MASK
    tst w1, w2
    b.ne .Lpw_intr
    mov x0, #1
    bl sched_sleep
    b .Lpw_retry

.Lpw_zero:
    mov x23, #0
    b .Lpw_unlock
.Lpw_err:
    mov x23, #-1
.Lpw_unlock:
    adrp x0, pipe_lock
    add x0, x0, :lo12:pipe_lock
    bl spin_unlock
    msr daif, x22
    isb
    mov x0, x23
    b .Lpw_ret
.Lpw_intr:
    mov x0, #-1
.Lpw_ret:
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.Lpw_bad:
    mov x0, #-1
    ret
.size pipe_write, . - pipe_write
