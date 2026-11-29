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
.Lpass_msg:
    .ascii "selftest.elf: 24/24 adversarial ABI checks passed!\n"
.Lpass_end:
.Lfail_msg:
    .ascii "selftest.elf: FAILED check\n"
.Lfail_end:
