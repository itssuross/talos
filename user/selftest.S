.equ SYS_EXIT,      0
.equ SYS_WRITE,     1
.equ SYS_GETTICKS,  2
.equ SYS_OPEN,      4
.equ SYS_READ,      5
.equ SYS_CLOSE,     6
.equ SYS_CPU_ID,    7
.equ SYS_SLEEP,     8
.equ SYS_BLK_READ,  9
.equ SYS_BLK_WRITE, 10
.equ SYS_CREATE,    12
.equ SYS_FD_WRITE,  13
.equ SYS_UNLINK,    14
.equ SYS_GETPID,    15
.equ SYS_SPAWN,     16
.equ SYS_WAIT,      17
.equ SYS_PIPE,      18
.equ SYS_DUP2,      19
.equ SYS_KILL,      20
.equ SIGINT,        2
.equ SIGKILL,       9
.equ SIGPIPE,       13
.equ SIGTERM,       15

.section .text.entry, "ax"
.global _start
.type _start, %function

// ABI: EL0t entry with 16-byte aligned SP_EL0. Exits via SYS_EXIT (0 on pass, check N on failure).
_start:
    sub sp, sp, #512

    mov x20, #17
    mov x0, sp
    add x1, sp, #512
.Lcheck_stack_zero:
    ldp x2, x3, [x0], #16
    orr x2, x2, x3
    cbnz x2, .Lfail
    cmp x0, x1
    b.lo .Lcheck_stack_zero
    movz x0, #0x4030, lsl #16
    ldp x2, x3, [x0]
    orr x2, x2, x3
    cbnz x2, .Lfail

    mov x20, #1
    mov x8, #99
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #2
    mov x8, #-1
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #3
    movz x0, #0x4008, lsl #16
    mov x1, #16
    mov x8, #SYS_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #4
    movz x0, #0xfff0
    movk x0, #0x403f, lsl #16
    mov x1, #32
    mov x8, #SYS_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #5
    movz x0, #0x4020, lsl #16
    mov x1, #-16
    mov x8, #SYS_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #6
    movz x0, #0x4008, lsl #16
    mov x8, #SYS_OPEN
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #7
    adr x0, .Lmissing
    mov x8, #SYS_OPEN
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #8
    mov x19, #0
.Lopen_loop:
    adr x0, .Lmotd
    mov x8, #SYS_OPEN
    svc #0
    cmp x0, x19
    b.ne .Lfail
    add x19, x19, #1
    cmp x19, #4
    b.lo .Lopen_loop
    adr x0, .Lmotd
    mov x8, #SYS_OPEN
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #9
    mov x0, #0
    movz x1, #0x4008, lsl #16
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #10
    mov x0, #7
    mov x1, sp
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #11
    mov x19, #0
.Lclose_loop:
    mov x0, x19
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    add x19, x19, #1
    cmp x19, #4
    b.lo .Lclose_loop
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #12
    mov x0, #0
    movz x1, #0x4008, lsl #16
    mov x8, #SYS_BLK_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #13
    mov x0, #0
    movz x1, #0xff00
    movk x1, #0x403f, lsl #16
    mov x8, #SYS_BLK_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #14
    movz x0, #0xffff
    movk x0, #0xffff, lsl #16
    mov x1, sp
    mov x8, #SYS_BLK_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #15
    movz x0, #0x4040, lsl #16
    mov x1, #0
    mov x8, #SYS_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #16
    adr x0, .Lmotd
    mov x8, #SYS_OPEN
    svc #0
    cmn x0, #1
    b.eq .Lfail
    mov x19, x0
    movz x1, #0x4040, lsl #16
    mov x2, #0
    mov x8, #SYS_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x19
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x20, #18
    mov x8, #SYS_CPU_ID
    svc #0
    cmp x0, #4
    b.hs .Lfail
    mov x0, #0
    mov x8, #SYS_SLEEP
    svc #0
    cbnz x0, .Lfail
    mov x8, #SYS_GETTICKS
    svc #0
    mov x19, x0
    mov x0, #1
    mov x8, #SYS_SLEEP
    svc #0
    cbnz x0, .Lfail
    mov x8, #SYS_GETTICKS
    svc #0
    sub x0, x0, x19
    cmp x0, #1
    b.lo .Lfail
    mov x8, #SYS_GETTICKS
    svc #0
    mov x19, x0
    mov x0, #2
    mov x8, #SYS_SLEEP
    svc #0
    cbnz x0, .Lfail
    mov x8, #SYS_GETTICKS
    svc #0
    sub x0, x0, x19
    cmp x0, #2
    b.lo .Lfail

    mov x20, #19
    mov x8, #SYS_GETPID
    svc #0
    cmp x0, #8
    b.hs .Lfail
    mov x8, #18
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #20
    movz x0, #0x4008, lsl #16
    mov x8, #SYS_SPAWN
    svc #0
    cmn x0, #1
    b.ne .Lfail
    movz x0, #0x4040, lsl #16
    mov x8, #SYS_SPAWN
    svc #0
    cmn x0, #1
    b.ne .Lfail
    adr x0, .Lmissing
    mov x8, #SYS_SPAWN
    svc #0
    cmn x0, #1
    b.ne .Lfail
    adr x0, .Lmotd
    mov x8, #SYS_SPAWN
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #99
    mov x1, #0
    mov x8, #SYS_WAIT
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #1
    mov x1, #0
    mov x8, #SYS_WAIT
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #-1
    add x1, sp, #1
    mov x8, #SYS_WAIT
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #-1
    movz x1, #0x4008, lsl #16
    mov x8, #SYS_WAIT
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #21
    adr x0, .Lmotd
    mov x8, #SYS_OPEN
    svc #0
    cbnz x0, .Lfail
    adr x0, .Labout
    mov x8, #SYS_OPEN
    svc #0
    cmp x0, #1
    b.ne .Lfail
    mov x0, #0
    mov x1, sp
    mov x2, #10
    mov x8, #SYS_READ
    svc #0
    cmp x0, #10
    b.ne .Lfail
    adr x0, .Lreader
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    adr x0, .Lreader
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    cmp x0, x21
    b.eq .Lfail
    mov x22, x0
    mov x0, #1
    mov x8, #SYS_SLEEP
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    add x1, sp, #32
    mov x2, #9
    mov x8, #SYS_READ
    svc #0
    cmp x0, #9
    b.ne .Lfail
    ldr x2, [sp, #32]
    adr x3, .Lmotd_slice
    ldr x4, [x3]
    cmp x2, x4
    b.ne .Lfail
    ldrb w2, [sp, #40]
    cmp w2, #' '
    b.ne .Lfail
    mov x0, #-1
    stp x0, x0, [sp, #16]
    mov x0, x21
    add x1, sp, #16
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    mov x0, x22
    add x1, sp, #24
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x22
    b.ne .Lfail
    ldp x2, x3, [sp, #16]
    orr x2, x2, x3
    cbnz x2, .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, #1
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x20, #22
    movz x0, #0x4008, lsl #16
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    movz x0, #0x4040, lsl #16
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    adr x0, .Lmotd
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    adr x0, .Ldisk_empty
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    movz x0, #0x4008, lsl #16
    mov x8, #SYS_UNLINK
    svc #0
    cmn x0, #1
    b.ne .Lfail
    adr x0, .Lmotd
    mov x8, #SYS_UNLINK
    svc #0
    cmn x0, #1
    b.ne .Lfail
    adr x0, .Ldisk_missing
    mov x8, #SYS_UNLINK
    svc #0
    cmn x0, #1
    b.ne .Lfail
    adr x0, .Lmotd
    mov x8, #SYS_OPEN
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    mov x1, sp
    mov x2, #4
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x20, #23
    adr x0, .Ldisk_self
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    movz x1, #0x4008, lsl #16
    mov x2, #8
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #0
    movz x1, #0x4040, lsl #16
    mov x2, #0
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #0
    mov x1, sp
    mov x2, #4097
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #0
    adr x1, .Ldisk_part1
    mov x2, #9
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #9
    b.ne .Lfail
    mov x0, #0
    adr x1, .Ldisk_part2
    mov x2, #7
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #7
    b.ne .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_self
    mov x8, #SYS_OPEN
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    mov x1, sp
    mov x2, #4
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    stp xzr, xzr, [sp, #64]
    mov x0, #0
    add x1, sp, #64
    mov x2, #32
    mov x8, #SYS_READ
    svc #0
    cmp x0, #16
    b.ne .Lfail
    ldp x2, x3, [sp, #64]
    adr x4, .Ldisk_expected
    ldp x4, x5, [x4]
    cmp x2, x4
    ccmp x3, x5, #0, eq
    b.ne .Lfail
    mov x0, #0
    add x1, sp, #64
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_self
    mov x8, #SYS_UNLINK
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_self
    mov x8, #SYS_OPEN
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #24
    adr x0, .Ldisk_boot
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    adr x1, .Lpersist_data
    mov x2, #17
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #17
    b.ne .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_boot
    mov x8, #SYS_OPEN
    svc #0
    cbnz x0, .Lfail
    stp xzr, xzr, [sp, #96]
    str xzr, [sp, #112]
    mov x0, #0
    add x1, sp, #96
    mov x2, #32
    mov x8, #SYS_READ
    svc #0
    cmp x0, #17
    b.ne .Lfail
    ldp x2, x3, [sp, #96]
    adr x4, .Lpersist_data
    ldp x4, x5, [x4]
    cmp x2, x4
    ccmp x3, x5, #0, eq
    b.ne .Lfail
    ldrb w2, [sp, #112]
    cmp w2, #10
    b.ne .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x20, #25
    adr x0, .Ldisk_u_a
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cbnz x0, .Lfail
    mov x21, x0
    adr x1, .Lu_a_data
    mov x2, #13
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #13
    b.ne .Lfail
    adr x0, .Ldisk_u_a
    mov x8, #SYS_OPEN
    svc #0
    cmp x0, #1
    b.ne .Lfail
    mov x22, x0
    adr x0, .Ldisk_u_a
    mov x8, #SYS_UNLINK
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_u_b
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cmp x0, #2
    b.ne .Lfail
    mov x23, x0
    adr x1, .Lu_b_data
    mov x2, #19
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #19
    b.ne .Lfail
    mov x0, x23
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x22
    add x1, sp, #128
    mov x2, #19
    mov x8, #SYS_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x21
    adr x1, .Lu_hack
    mov x2, #6
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x22
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_u_b
    mov x8, #SYS_OPEN
    svc #0
    cbnz x0, .Lfail
    mov x21, x0
    stp xzr, xzr, [sp, #128]
    stp xzr, xzr, [sp, #144]
    mov x0, x21
    add x1, sp, #128
    mov x2, #32
    mov x8, #SYS_READ
    svc #0
    cmp x0, #19
    b.ne .Lfail
    ldp x2, x3, [sp, #128]
    adr x4, .Lu_b_data
    ldp x5, x6, [x4]
    cmp x2, x5
    ccmp x3, x6, #0, eq
    b.ne .Lfail
    ldrh w2, [sp, #144]
    ldrh w5, [x4, #16]
    cmp w2, w5
    b.ne .Lfail
    ldrb w2, [sp, #146]
    ldrb w5, [x4, #18]
    cmp w2, w5
    b.ne .Lfail
    adr x0, .Ldisk_u_b
    mov x1, #0
    mov x8, #SYS_CREATE
    svc #0
    cmp x0, #1
    b.ne .Lfail
    mov x22, x0
    adr x1, .Lu_trunc
    mov x2, #8
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #8
    b.ne .Lfail
    mov x0, x21
    add x1, sp, #128
    mov x2, #8
    mov x8, #SYS_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x21
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x22
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_u_b
    mov x8, #SYS_UNLINK
    svc #0
    cbnz x0, .Lfail

    mov x20, #26
    adrp x21, selftest_bss_guard
    add x21, x21, :lo12:selftest_bss_guard
    ldr x0, [x21]
    cbnz x0, .Lfail
    movz x22, #0x1337
    movk x22, #0xcafe, lsl #16
    str x22, [x21]
    adr x0, .Lhello
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x23, x0
    mov x1, sp
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x23
    b.ne .Lfail
    ldr x0, [sp]
    cbnz x0, .Lfail
    ldr x0, [x21]
    cmp x0, x22
    b.ne .Lfail
    adr x0, .Ldisk_bigbss
    mov x1, #1
    mov x8, #SYS_CREATE
    svc #0
    cbnz x0, .Lfail
    mov x21, x0
    adr x1, .Lbigbss_img
    mov x2, #(.Lbigbss_end - .Lbigbss_img)
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #(.Lbigbss_end - .Lbigbss_img)
    b.ne .Lfail
    mov x0, x21
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_bigbss
    mov x8, #SYS_SPAWN
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #27
    adr x0, .Lfault
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    str xzr, [sp, #128]
    add x1, sp, #128
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    ldr x2, [sp, #128]
    cmn x2, #1
    b.ne .Lfail

    mov x20, #28
    mov x8, #21
    svc #0
    cmn x0, #1
    b.ne .Lfail
    movz x0, #0x4008, lsl #16
    mov x8, #SYS_PIPE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    movz x0, #0xfff8
    movk x0, #0x403f, lsl #16
    mov x8, #SYS_PIPE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    movz x0, #0x4040, lsl #16
    mov x8, #SYS_PIPE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    add x0, sp, #1
    mov x8, #SYS_PIPE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x19, #0
.Lpipe_emfile_open:
    adr x0, .Lmotd
    mov x8, #SYS_OPEN
    svc #0
    cmp x0, x19
    b.ne .Lfail
    add x19, x19, #1
    cmp x19, #3
    b.lo .Lpipe_emfile_open
    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x19, #0
.Lpipe_emfile_close:
    mov x0, x19
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    add x19, x19, #1
    cmp x19, #3
    b.lo .Lpipe_emfile_close
    mov x21, #20
.Lpipe_leak_loop:
    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    ldp x22, x23, [sp]
    mov x0, x22
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x23
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    subs x21, x21, #1
    b.ne .Lpipe_leak_loop

    mov x20, #29
    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    ldp x21, x22, [sp]
    mov x0, x22
    add x1, sp, #256
    mov x2, #4
    mov x8, #SYS_READ
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x21
    add x1, sp, #256
    mov x2, #4
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x23, #0
.Lpipe_wrap_chunk:
    mov x24, #0
.Lpipe_fill_tx:
    add w2, w24, w23, lsl #5
    add w2, w2, #0x41
    strb w2, [sp, x24]
    add x24, x24, #1
    cmp x24, #256
    b.lo .Lpipe_fill_tx
    mov x0, x22
    mov x1, sp
    mov x2, #256
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #256
    b.ne .Lfail
    mov x0, x21
    add x1, sp, #256
    mov x2, #256
    mov x8, #SYS_READ
    svc #0
    cmp x0, #256
    b.ne .Lfail
    mov x24, #0
.Lpipe_cmp_rx:
    ldrb w2, [sp, x24]
    add x3, sp, #256
    ldrb w4, [x3, x24]
    cmp w2, w4
    b.ne .Lfail
    add x24, x24, #1
    cmp x24, #256
    b.lo .Lpipe_cmp_rx
    add x23, x23, #1
    cmp x23, #3
    b.lo .Lpipe_wrap_chunk
    mov x0, x22
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    add x1, sp, #256
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    ldp x21, x22, [sp]
    mov x0, x21
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x22
    add x1, sp, #256
    mov x2, #8
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x22
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x20, #30
    mov x0, #4
    mov x1, #0
    mov x8, #SYS_DUP2
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #-1
    mov x1, #0
    mov x8, #SYS_DUP2
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #0
    mov x1, #4
    mov x8, #SYS_DUP2
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #0
    mov x1, #-1
    mov x8, #SYS_DUP2
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #0
    mov x1, #1
    mov x8, #SYS_DUP2
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    mov x0, #1
    mov x1, #1
    mov x8, #SYS_DUP2
    svc #0
    cmp x0, #1
    b.ne .Lfail
    mov x0, #1
    mov x1, #2
    mov x8, #SYS_DUP2
    svc #0
    cmp x0, #2
    b.ne .Lfail
    adr x0, .Lmotd
    mov x8, #SYS_OPEN
    svc #0
    cmp x0, #3
    b.ne .Lfail
    mov x0, #1
    mov x1, #3
    mov x8, #SYS_DUP2
    svc #0
    cmp x0, #3
    b.ne .Lfail
    mov x0, #1
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, #3
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, #2
    adr x1, .Ldup2_msg
    mov x2, #8
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #8
    b.ne .Lfail
    str xzr, [sp, #64]
    mov x0, #0
    add x1, sp, #64
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cmp x0, #8
    b.ne .Lfail
    ldr x2, [sp, #64]
    adr x3, .Ldup2_msg
    ldr x4, [x3]
    cmp x2, x4
    b.ne .Lfail
    mov x0, #2
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    add x1, sp, #64
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    mov x0, #1
    mov x1, #2
    mov x8, #SYS_DUP2
    svc #0
    cmp x0, #2
    b.ne .Lfail
    mov x0, #1
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_pwrite
    mov x1, #1
    mov x8, #SYS_CREATE
    svc #0
    cmp x0, #1
    b.ne .Lfail
    mov x0, #1
    adr x1, .Lpwrite_img
    mov x2, #(.Lpwrite_end - .Lpwrite_img)
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #(.Lpwrite_end - .Lpwrite_img)
    b.ne .Lfail
    mov x0, #1
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_pwrite
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    mov x0, #2
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    str xzr, [sp, #64]
    mov x0, #0
    add x1, sp, #64
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cmp x0, #8
    b.ne .Lfail
    ldr x2, [sp, #64]
    adr x3, .Lpwrite_expected
    ldr x4, [x3]
    cmp x2, x4
    b.ne .Lfail
    mov x0, #0
    add x1, sp, #80
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    add x1, sp, #96
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    ldr x2, [sp, #96]
    cbnz x2, .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_pwrite
    mov x8, #SYS_UNLINK
    svc #0
    cbnz x0, .Lfail

    mov x20, #31
    mov x8, #SYS_GETPID
    svc #0
    mov x21, x0
    mov x1, #0
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    mov x1, #SIGTERM
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x22, #1
.Lkill_kern_loop:
    mov x0, x22
    mov x1, #SIGTERM
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail
    add x22, x22, #1
    cmp x22, #6
    b.lo .Lkill_kern_loop
    mov x0, #8
    mov x1, #SIGTERM
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, #-1
    mov x1, #SIGTERM
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x21
    mov x1, #1
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x21
    mov x1, #64
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x21
    mov x1, #-1
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail

    mov x20, #32
    adr x0, .Lspinner
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    mov x1, #0
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    mov x1, #1
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x21
    mov x1, #SIGTERM
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    add x1, sp, #64
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    ldr x2, [sp, #64]
    cmp x2, #143
    b.ne .Lfail
    mov x0, x21
    mov x1, #0
    mov x8, #SYS_KILL
    svc #0
    cmn x0, #1
    b.ne .Lfail

    adr x0, .Ldisk_spin
    mov x1, #1
    mov x8, #SYS_CREATE
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    adr x1, .Lspin_img
    mov x2, #(.Lspin_end - .Lspin_img)
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #(.Lspin_end - .Lspin_img)
    b.ne .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_spin
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    mov x0, #1
    mov x8, #SYS_SLEEP
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    mov x1, #SIGKILL
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    add x1, sp, #64
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    ldr x2, [sp, #64]
    cmp x2, #137
    b.ne .Lfail
    adr x0, .Ldisk_spin
    mov x8, #SYS_UNLINK
    svc #0
    cbnz x0, .Lfail

    mov x22, #4
.Lkill_cycle_loop:
    adr x0, .Lspinner
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    mov x1, #SIGKILL
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    add x1, sp, #64
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    ldr x2, [sp, #64]
    cmp x2, #137
    b.ne .Lfail
    subs x22, x22, #1
    b.ne .Lkill_cycle_loop

    mov x20, #33
    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    ldp x21, x22, [sp]
    adr x0, .Lspinner
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x23, x0
    mov x0, x22
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x23
    mov x1, #SIGKILL
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, x23
    add x1, sp, #64
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x23
    b.ne .Lfail
    ldr x2, [sp, #64]
    cmp x2, #137
    b.ne .Lfail
    mov x0, x21
    add x1, sp, #80
    mov x2, #16
    mov x8, #SYS_READ
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    ldp x21, x22, [sp]
    adr x0, .Lspinner
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x23, x0
    mov x0, x21
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    mov x0, x23
    mov x1, #SIGKILL
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, x23
    add x1, sp, #64
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x23
    b.ne .Lfail
    ldr x2, [sp, #64]
    cmp x2, #137
    b.ne .Lfail
    mov x0, x22
    add x1, sp, #80
    mov x2, #4
    mov x8, #SYS_FD_WRITE
    svc #0
    cmn x0, #1
    b.ne .Lfail
    mov x0, x22
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail

    mov x23, #5
.Lpipe_reclaim_loop:
    mov x0, sp
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    add x0, sp, #16
    mov x8, #SYS_PIPE
    svc #0
    cbnz x0, .Lfail
    mov x19, #0
.Lpipe_reclaim_close:
    mov x0, x19
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    add x19, x19, #1
    cmp x19, #4
    b.lo .Lpipe_reclaim_close
    subs x23, x23, #1
    b.ne .Lpipe_reclaim_loop

    mov x20, #34
    adr x0, .Ldisk_slp21
    mov x1, #1
    mov x8, #SYS_CREATE
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    adr x1, .Lslp21_img
    mov x2, #(.Lslp21_end - .Lslp21_img)
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #(.Lslp21_end - .Lslp21_img)
    b.ne .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_slp21
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    mov x0, x21
    add x1, sp, #64
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    ldr x2, [sp, #64]
    cbnz x2, .Lfail
    adr x0, .Ldisk_slp21
    mov x8, #SYS_UNLINK
    svc #0
    cbnz x0, .Lfail

    mov x20, #35
    adr x0, .Ldisk_slpsig
    mov x1, #1
    mov x8, #SYS_CREATE
    svc #0
    cbnz x0, .Lfail
    mov x0, #0
    adr x1, .Lslpsig_img
    mov x2, #(.Lslpsig_end - .Lslpsig_img)
    mov x8, #SYS_FD_WRITE
    svc #0
    cmp x0, #(.Lslpsig_end - .Lslpsig_img)
    b.ne .Lfail
    mov x0, #0
    mov x8, #SYS_CLOSE
    svc #0
    cbnz x0, .Lfail
    adr x0, .Ldisk_slpsig
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lfail
    mov x21, x0
    mov x0, #5
    mov x8, #SYS_SLEEP
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    mov x1, #0
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x8, #SYS_GETTICKS
    svc #0
    mov x22, x0
    mov x0, x21
    mov x1, #SIGINT
    mov x8, #SYS_KILL
    svc #0
    cbnz x0, .Lfail
    mov x0, x21
    add x1, sp, #64
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lfail
    ldr x2, [sp, #64]
    cmp x2, #130
    b.ne .Lfail
    mov x8, #SYS_GETTICKS
    svc #0
    sub x0, x0, x22
    cmp x0, #50
    b.hs .Lfail
    adr x0, .Ldisk_slpsig
    mov x8, #SYS_UNLINK
    svc #0
    cbnz x0, .Lfail

    adr x0, .Lpass_msg
    mov x1, #(.Lpass_end - .Lpass_msg)
    mov x8, #SYS_WRITE
    svc #0
    add sp, sp, #512
    mov x0, #0
    mov x8, #SYS_EXIT
    svc #0

.Lfail:
    adr x0, .Lfail_msg
    mov x1, #(.Lfail_end - .Lfail_msg)
    mov x8, #SYS_WRITE
    svc #0
    add sp, sp, #512
    mov x0, x20
    mov x8, #SYS_EXIT
    svc #0
.size _start, . - _start

.section .text, "ax"
.balign 8
.Lbigbss_img:
    .byte 0x7f, 'E', 'L', 'F', 2, 1, 1, 0
    .quad 0
    .hword 2
    .hword 183
    .word 1
    .quad 0x40200080
    .quad 64
    .quad 0
    .word 0
    .hword 64
    .hword 56
    .hword 1
    .hword 0, 0, 0
    .word 1
    .word 7
    .quad 0
    .quad 0x40200000
    .quad 0x40200000
    .quad (.Lbigbss_end - .Lbigbss_img)
    .quad 0x81000
    .quad 0x1000
    .quad 0
.Lbigbss_code:
    sub sp, sp, #16
    movz x19, #0x4028, lsl #16
    ldr x0, [x19]
    cbnz x0, .Lbigbss_fail
    movz x20, #0x1337
    movk x20, #0xcafe, lsl #16
    str x20, [x19]
    adr x0, .Lbigbss_child
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lbigbss_fail
    mov x21, x0
    mov x1, sp
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x21
    b.ne .Lbigbss_fail
    ldr x0, [sp]
    cbnz x0, .Lbigbss_fail
    ldr x0, [x19]
    cmp x0, x20
    b.ne .Lbigbss_fail
    adr x0, .Lbigbss_ok_msg
    mov x1, #(.Lbigbss_ok_end - .Lbigbss_ok_msg)
    mov x8, #SYS_WRITE
    svc #0
    add sp, sp, #16
    mov x0, #0
    mov x8, #SYS_EXIT
    svc #0
.Lbigbss_fail:
    add sp, sp, #16
    mov x0, #77
    mov x8, #SYS_EXIT
    svc #0
.Lbigbss_child:
    .asciz "hello.bin"
.Lbigbss_ok_msg:
    .ascii "bigbss.elf: Slot 1 .bss intact across SYS_SPAWN!\n"
.Lbigbss_ok_end:
.balign 8
.Lbigbss_end:

.balign 4
.Lpwrite_img:
    mov x0, #2
    adr x1, .Lpwrite_data
    mov x2, #8
    mov x8, #SYS_FD_WRITE
    svc #0
    mov x0, #0
    mov x8, #SYS_EXIT
    svc #0
.Lpwrite_data:
    .ascii "PIPE-IPC"
.Lpwrite_end:

.balign 4
.Lspin_img:
    b .
.Lspin_end:

.balign 4
.Lslp21_img:
    sub sp, sp, #16
    adr x0, .Lslp21_child
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lslp21_fail
    mov x19, x0
    mov x8, #SYS_GETTICKS
    svc #0
    mov x20, x0
    mov x0, #20
    mov x8, #SYS_SLEEP
    svc #0
    cbnz x0, .Lslp21_fail
    mov x8, #SYS_GETTICKS
    svc #0
    sub x21, x0, x20
    mov x0, x19
    mov x1, sp
    mov x8, #SYS_WAIT
    svc #0
    cmp x0, x19
    b.ne .Lslp21_fail
    ldr x0, [sp]
    cbnz x0, .Lslp21_fail
    cmp x21, #20
    b.lo .Lslp21_fail
    add sp, sp, #16
    mov x0, #0
    mov x8, #SYS_EXIT
    svc #0
.Lslp21_fail:
    add sp, sp, #16
    mov x0, #1
    mov x8, #SYS_EXIT
    svc #0
.Lslp21_child:
    .asciz "hello.bin"
.balign 4
.Lslp21_end:

.balign 4
.Lslpsig_img:
    adr x0, .Lslpsig_child
    mov x8, #SYS_SPAWN
    svc #0
    cmp x0, #4
    b.lt .Lslpsig_fail
    mov x0, #500
    mov x8, #SYS_SLEEP
    svc #0
.Lslpsig_fail:
    mov x0, #42
    mov x8, #SYS_EXIT
    svc #0
.Lslpsig_child:
    .asciz "hello.bin"
.balign 4
.Lslpsig_end:

.section .bss, "aw", @nobits
.balign 8
selftest_bss_guard:
    .quad 0

.section .rodata, "a"
.balign 8
.Lmotd_slice:
    .ascii " TalosFS "
.balign 8
.Ldisk_expected:
    .ascii "TalosDisk-RW-OK!"
.balign 8
.Lpersist_data:
    .ascii "EL0-PERSIST-V110\n"
.balign 8
.Lu_b_data:
    .ascii "SECRET_B_DATA_12345"
.Lu_a_data:
    .ascii "AAAA_ORIGINAL"
.Lu_hack:
    .ascii "HACKED"
.Lu_trunc:
    .ascii "NEW_DATA"
.Ldisk_part1:
    .ascii "TalosDisk"
.Ldisk_part2:
    .ascii "-RW-OK!"
.Lmotd:
    .asciz "motd.txt"
.Labout:
    .asciz "about.txt"
.Lreader:
    .asciz "reader.bin"
.Lhello:
    .asciz "hello.bin"
.Lfault:
    .asciz "fault.bin"
.Lmissing:
    .asciz "missing.txt"
.Ldisk_empty:
    .asciz "/disk/"
.Ldisk_missing:
    .asciz "/disk/nofile.txt"
.Ldisk_self:
    .asciz "/disk/self.txt"
.Ldisk_boot:
    .asciz "/disk/el0boot.txt"
.Ldisk_u_a:
    .asciz "/disk/u_a.txt"
.Ldisk_u_b:
    .asciz "/disk/u_b.txt"
.Ldisk_bigbss:
    .asciz "/disk/bigbss.elf"
.Ldisk_pwrite:
    .asciz "/disk/pwrite.bin"
.Ldisk_spin:
    .asciz "/disk/spin.bin"
.Ldisk_slp21:
    .asciz "/disk/slp21.bin"
.Ldisk_slpsig:
    .asciz "/disk/slpsig.bin"
.Lspinner:
    .asciz "spinner.bin"
.balign 8
.Ldup2_msg:
    .ascii "DUP2-OK!"
.balign 8
.Lpwrite_expected:
    .ascii "PIPE-IPC"
.Lpass_msg:
    .ascii "selftest.elf: 35/35 adversarial ABI checks passed!\n"
.Lpass_end:
.Lfail_msg:
    .ascii "selftest.elf: FAILED check\n"
.Lfail_end:
