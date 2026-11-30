.equ MAX_TASKS,       8
.equ FIRST_DYNAMIC,   4
.equ TCB_SHIFT,       8
.equ TCB_SIZE,        256
.equ TCB_STATE,       8
.equ TCB_ID,          16
.equ TCB_SWITCHES,    24
.equ TCB_TICKS,       32
.equ TCB_NAME,        40
.equ TCB_AFFINITY,    48
.equ TCB_LAST_CPU,    52
.equ TCB_WAKE_TICK,   56
.equ TCB_USER_RET_SP, 64
.equ TCB_EXIT_CODE,   72
.equ TCB_ARENA_BASE,  80
.equ TCB_ARENA_END,   88
.equ TCB_IS_USER,     96
.equ TCB_PARENT,      104
.equ TCB_FD_TABLE,    112
.equ TCB_ARENA_MASK,  208
.equ TCB_SPAWN_FLAGS, 212
.equ TCB_SIG_PENDING, 216
.equ TCB_SIG_MASK,    220
.equ TCB_NAME_BUF,    232
.equ SIGINT,          2
.equ SIGKILL,         9
.equ SIGPIPE,         13
.equ SIGTERM,         15
.equ SIGCHLD,         17
.equ SIG_FATAL_MASK,  0xa204 // SIGINT(2), SIGKILL(9), SIGPIPE(13), SIGTERM(15)
.equ READY,           1
.equ RUNNING,         2
.equ SLEEPING,        3
.equ ZOMBIE,          4
.equ MAX_SLEEP_TICKS, 0x7fffffffffffffff
.equ USER_ARENA_BASE, 0x40200000
.equ USER_ARENA_END,  0x40400000
.equ ARENA_SLOT_SIZE, 0x00080000
.equ FD_MAX,          4
.equ FD_ENTRY_SIZE,   24
.equ FD_PIPE_RD,      4
.equ FD_PIPE_WR,      5

.section .bss, "aw", @nobits
.balign 4
.global sched_lock
sched_lock:
    .word 0
arena_bitmap:
    .word 0
.balign 8
sched_ready:
    .quad 0
current_task:
    .quad 0, 0, 0, 0
.balign 16
tcb_table:
    .skip 2048
.balign 16
task_stacks:
    .skip 16384

.section .rodata, "a"
.balign 8
.Lpinned_names:
    .quad .Lshell_name, .Lidle1, .Lidle2, .Lidle3
.Lshell_name: .asciz "shell"
.Lidle1:      .asciz "idle-1"
.Lidle2:      .asciz "idle-2"
.Lidle3:      .asciz "idle-3"

.section .text, "ax"
.global context_switch
.type context_switch, %function

// ABI: Previous SP field in x0, incoming SP in x1. Clobbers x2.
context_switch:
    sub sp, sp, #96
    stp x19, x20, [sp, #0]
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #80]
    mov x2, sp
    str x2, [x0]
    mov sp, x1
    ldp x19, x20, [sp, #0]
    ldp x21, x22, [sp, #16]
    ldp x23, x24, [sp, #32]
    ldp x25, x26, [sp, #48]
    ldp x27, x28, [sp, #64]
    ldp x29, x30, [sp, #80]
    add sp, sp, #96
    ret
.size context_switch, . - context_switch

.global sched_init
.type sched_init, %function

// ABI: Boot CPU, IRQs masked. Clobbers caller-saved registers and NZCV.
sched_init:
    stp x29, x30, [sp, #-16]!
    adr x0, sched_lock
    str wzr, [x0]
    adr x1, arena_bitmap
    str wzr, [x1]
    bl spin_lock
    adr x1, tcb_table
    mov x2, #(MAX_TASKS << TCB_SHIFT)
.Lclear_table:
    stp xzr, xzr, [x1], #16
    subs x2, x2, #16
    b.ne .Lclear_table

    adr x1, current_task
    mov x2, #1
    mov x3, #2
    mov x4, #3
    stp xzr, x2, [x1]
    stp x3, x4, [x1, #16]
    mov x0, #0
    bl .Linit_pinned
    adr x1, sched_ready
    mov x2, #1
    stlr x2, [x1]
    adr x0, sched_lock
    bl spin_unlock
    ldp x29, x30, [sp], #16
    ret
.size sched_init, . - sched_init

.global sched_register_idle
.type sched_register_idle, %function

// ABI: Secondary CPU ID in x0, IRQs masked. Clobbers caller-saved registers and NZCV.
sched_register_idle:
    stp x19, x30, [sp, #-16]!
    mov x19, x0
    adr x0, sched_lock
    bl spin_lock
    mov x0, x19
    bl .Linit_pinned
    adr x0, sched_lock
    bl spin_unlock
    ldp x19, x30, [sp], #16
    ret
.size sched_register_idle, . - sched_register_idle

// ABI: CPU ID in x0, sched_lock held. Clobbers x1–x4.
.Linit_pinned:
    adr x1, current_task
    str x0, [x1, x0, lsl #3]
    adr x1, tcb_table
    add x1, x1, x0, lsl #TCB_SHIFT
    msr tpidr_el1, x1
    mov x2, #RUNNING
    stp x2, x0, [x1, #TCB_STATE]
    mov x3, #1
    stp x3, xzr, [x1, #TCB_SWITCHES]
    adr x4, .Lpinned_names
    ldr x4, [x4, x0, lsl #3]
    str x4, [x1, #TCB_NAME]
    stp w0, w0, [x1, #TCB_AFFINITY]
    ret

.global sched_spawn
.type sched_spawn, %function

// ABI: Name, entry and argument in x0–x2. Returns ID or -1 in x0. Preserves DAIF and callee-saved registers.
sched_spawn:
    mov x3, #0
    mov x4, #0
    mov w5, #0
    mov x6, #0
    mov w7, #0
    b sched_spawn_user
.size sched_spawn, . - sched_spawn

.global sched_spawn_user
.type sched_spawn_user, %function

// ABI: Name in x0, entry in x1, arg in x2, arena_base in x3, arena_end in x4, arena_mask in w5, parent_tcb in x6, spawn_flags in w7. Returns ID or -1 in x0. Preserves DAIF and callee-saved registers.
sched_spawn_user:
    stp x19, x20, [sp, #-176]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x30, [sp, #64]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x24, x3
    mov x25, x4
    uxtw x26, w5
    bfi x26, x7, #32, #32
    mov x27, x6
    add x8, sp, #80
    mov x9, #6
.Lzero_inherit_fds:
    stp xzr, xzr, [x8], #16
    subs x9, x9, #1
    b.ne .Lzero_inherit_fds

    tbz w7, #1, .Linherit_done
    cbz x27, .Linherit_done
    mov x23, #0
.Linherit_scan:
    add x8, x23, x23, lsl #1
    lsl x8, x8, #3
    add x9, x27, #TCB_FD_TABLE
    add x9, x9, x8
    ldr x10, [x9, #0]
    cmp x10, #FD_PIPE_RD
    b.eq .Linherit_pipe
    cmp x10, #FD_PIPE_WR
    b.ne .Linherit_next
.Linherit_pipe:
    ldr x0, [x9, #8]
    cmp x10, #FD_PIPE_WR
    cset w1, eq
    bl pipe_ref_inc
    cbnz x0, .Linherit_next
    add x8, x23, x23, lsl #1
    lsl x8, x8, #3
    add x9, x27, #TCB_FD_TABLE
    add x9, x9, x8
    ldp x10, x11, [x9, #0]
    add x9, sp, #80
    add x9, x9, x8
    stp x10, x11, [x9, #0]
    str xzr, [x9, #16]
.Linherit_next:
    add x23, x23, #1
    cmp x23, #FD_MAX
    b.lo .Linherit_scan
.Linherit_done:
    mrs x22, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock
    adr x4, tcb_table
    mov x23, #FIRST_DYNAMIC
.Lfind_slot:
    add x6, x4, x23, lsl #TCB_SHIFT
    ldr x7, [x6, #TCB_STATE]
    cbz x7, .Lspawn_slot
    add x23, x23, #1
    cmp x23, #MAX_TASKS
    b.lo .Lfind_slot
    mov x23, #-1
    b .Lspawn_unlock
.Lspawn_slot:
    mov x7, x6
    mov x8, #TCB_SIZE
.Lzero_tcb:
    stp xzr, xzr, [x7], #16
    subs x8, x8, #16
    b.ne .Lzero_tcb

    add x7, sp, #80
    add x8, x6, #TCB_FD_TABLE
    mov x9, #6
.Lcopy_inherit_fds:
    ldp x10, x11, [x7], #16
    stp x10, x11, [x8], #16
    subs x9, x9, #1
    b.ne .Lcopy_inherit_fds

    add x9, x6, #TCB_NAME_BUF
    str x9, [x6, #TCB_NAME]
    cbz x19, .Lname_done
    mov x8, #23
    mov x10, x19
.Lcopy_tcb_name:
    ldrb w11, [x10], #1
    cbz w11, .Lname_nul
    strb w11, [x9], #1
    subs x8, x8, #1
    b.ne .Lcopy_tcb_name
.Lname_nul:
    strb wzr, [x9]
.Lname_done:

    sub x5, x23, #(FIRST_DYNAMIC - 1)
    adr x7, task_stacks
    add x7, x7, x5, lsl #12
    sub x7, x7, #96
    stp x21, x20, [x7]
    stp xzr, xzr, [x7, #16]
    stp xzr, xzr, [x7, #32]
    stp xzr, xzr, [x7, #48]
    stp xzr, xzr, [x7, #64]
    adr x8, task_trampoline
    stp xzr, x8, [x7, #80]

    mov x9, #READY
    stp x7, x9, [x6]
    stp x23, xzr, [x6, #TCB_ID]
    mov w9, #-1
    stp w9, wzr, [x6, #TCB_AFFINITY]
    stp x24, x25, [x6, #TCB_ARENA_BASE]
    str x27, [x6, #TCB_PARENT]
    lsr x8, x26, #32
    stp w26, w8, [x6, #TCB_ARENA_MASK]
    and x9, x8, #1
    str x9, [x6, #TCB_IS_USER]
.Lspawn_unlock:
    adr x0, sched_lock
    bl spin_unlock
    tbnz x23, #63, .Lspawn_rollback
    mov w0, #0
    mov w1, #0x0e
    bl gic_send_sgi
    b .Lspawn_done
.Lspawn_rollback:
    mov x19, #0
.Lrb_loop:
    add x8, x19, x19, lsl #1
    lsl x8, x8, #3
    add x9, sp, #80
    add x9, x9, x8
    ldp x10, x0, [x9, #0]
    cmp x10, #FD_PIPE_RD
    b.eq .Lrb_close_rd
    cmp x10, #FD_PIPE_WR
    b.ne .Lrb_next
    mov w1, #1
    bl pipe_close_end
    b .Lrb_next
.Lrb_close_rd:
    mov w1, #0
    bl pipe_close_end
.Lrb_next:
    add x19, x19, #1
    cmp x19, #FD_MAX
    b.lo .Lrb_loop
.Lspawn_done:
    msr daif, x22
    isb
    mov x0, x23
    ldp x27, x30, [sp, #64]
    ldp x25, x26, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #176
    ret
.size sched_spawn_user, . - sched_spawn_user

// ABI: CPU in w0, current TCB in x1, sched_lock held. Returns eligible TCB or zero in x0. Clobbers x2–x7 and NZCV.
.Lpick_next:
    adr x2, tcb_table
    ldr x3, [x1, #TCB_ID]
    mov w4, #MAX_TASKS
.Lscan_ready:
    add x3, x3, #1
    and x3, x3, #(MAX_TASKS - 1)
    add x5, x2, x3, lsl #TCB_SHIFT
    ldr x6, [x5, #TCB_STATE]
    cmp x6, #READY
    b.ne .Lskip_slot
    ldr w7, [x5, #TCB_AFFINITY]
    cmn w7, #1
    ccmp w7, w0, #4, ne
    b.eq .Lfound_ready
.Lskip_slot:
    subs w4, w4, #1
    b.ne .Lscan_ready
    mov x0, #0
    ret
.Lfound_ready:
    mov x0, x5
    ret

.macro sched_enter
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x29, x30, [sp, #32]
    mrs x21, daif
    msr daifset, #2
    isb
.endm

.macro lock_current
    mrs x19, mpidr_el1
    and x19, x19, #0xff
    adr x0, sched_lock
    bl spin_lock
    adr x1, current_task
    ldr x1, [x1, x19, lsl #3]
    adr x20, tcb_table
    add x20, x20, x1, lsl #TCB_SHIFT
.endm

.global sched_yield
.type sched_yield, %function

// ABI: Preserves DAIF and callee-saved registers. Clobbers caller-saved registers and NZCV.
sched_yield:
    sched_enter
    lock_current
    bl .Lreschedule
    b .Lsched_return
.size sched_yield, . - sched_yield

.global sched_sleep
.type sched_sleep, %function

// ABI: Duration in x0. Preserves DAIF and callee-saved registers. Clobbers caller-saved registers and NZCV.
sched_sleep:
    cbz x0, sched_yield
    movz w1, #SIG_FATAL_MASK
    b .Lsleep_common
.size sched_sleep, . - sched_sleep

// ABI: Duration in x0, wake signal mask in w1. Preserves DAIF and callee-saved registers. Clobbers caller-saved registers and NZCV.
.Lsleep_common:
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov w23, w1
    mrs x21, daif
    msr daifset, #2
    isb
    mov x22, #MAX_SLEEP_TICKS
    cmp x0, x22
    csel x22, x0, x22, ls
    bl timer_get_ticks
    add x22, x22, x0
.Lsleep_loop:
    lock_current
    ldr w0, [x20, #TCB_SIG_PENDING]
    tst w0, w23
    b.ne .Lsleep_unlock_ret
    bl timer_get_ticks
    sub x0, x0, x22
    cmp x0, #0
    b.ge .Lsleep_unlock_ret
    str x22, [x20, #TCB_WAKE_TICK]
    mov x0, #SLEEPING
    str x0, [x20, #TCB_STATE]
    bl .Lreschedule
    ldr w0, [x20, #TCB_AFFINITY]
    tbnz w0, #31, .Lsleep_loop
.Lfallback_wait:
    ldr w0, [x20, #TCB_SIG_PENDING]
    tst w0, w23
    b.ne .Lsleep_ret
    bl timer_get_ticks
    sub x0, x0, x22
    cmp x0, #0
    b.ge .Lsleep_ret
    wfi
    msr daifclr, #2
    isb
    msr daifset, #2
    isb
    b .Lfallback_wait
.Lsleep_unlock_ret:
    adr x0, sched_lock
    bl spin_unlock
.Lsleep_ret:
    msr daif, x21
    isb
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret

.global sched_on_tick
.type sched_on_tick, %function

// ABI: Called with IRQs masked. Clobbers caller-saved registers and NZCV.
sched_on_tick:
    adr x0, sched_ready
    ldar x0, [x0]
    cbnz x0, .Ltick_ready
    ret
.Ltick_ready:
    sched_enter
    lock_current
    cbnz x19, .Lcharge_tick
    bl timer_get_ticks
    adr x1, tcb_table
    mov x5, #MAX_TASKS
.Lwake_sleepers:
    ldr x3, [x1, #TCB_STATE]
    cmp x3, #SLEEPING
    b.ne .Lnext_sleeper
    ldr x2, [x1, #TCB_WAKE_TICK]
    sub x3, x0, x2
    cmp x3, #0
    b.lt .Lnext_sleeper
    mov x4, #READY
    str x4, [x1, #TCB_STATE]
.Lnext_sleeper:
    add x1, x1, #(1 << TCB_SHIFT)
    subs x5, x5, #1
    b.ne .Lwake_sleepers
.Lcharge_tick:
    ldr x0, [x20, #TCB_TICKS]
    add x0, x0, #1
    str x0, [x20, #TCB_TICKS]
    str w19, [x20, #TCB_LAST_CPU]
    bl .Lreschedule
.Lsched_return:
    msr daif, x21
    isb
    ldp x29, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.size sched_on_tick, . - sched_on_tick

// ABI: CPU in x19, current TCB in x20, IRQs masked and sched_lock held. Releases lock on the incoming stack.
.Lreschedule:
    stp x29, x30, [sp, #-16]!
    mov w0, w19
    mov x1, x20
    bl .Lpick_next
    ldr x2, [x20, #TCB_STATE]
    cmp x2, #RUNNING
    b.ne .Lblocked
    cbz x0, .Lunlock
    mov x2, #READY
    str x2, [x20, #TCB_STATE]
    b .Lswitch_in
.Lblocked:
    cbnz x0, .Lswitch_in
    adr x0, tcb_table
    add x0, x0, x19, lsl #TCB_SHIFT
.Lswitch_in:
    mov x2, #RUNNING
    str x2, [x0, #TCB_STATE]
    msr tpidr_el1, x0
    cmp x0, x20
    b.eq .Lunlock
    str w19, [x0, #TCB_LAST_CPU]
    ldr x2, [x0, #TCB_SWITCHES]
    add x2, x2, #1
    str x2, [x0, #TCB_SWITCHES]
    ldr x2, [x0, #TCB_ID]
    adr x3, current_task
    str x2, [x3, x19, lsl #3]
    ldr x1, [x0]
    mov x0, x20
    bl context_switch
.Lunlock:
    adr x0, sched_lock
    bl spin_unlock
    ldp x29, x30, [sp], #16
    ret

.global sched_get_tcb
.type sched_get_tcb, %function

// ABI: ID in x0, TCB pointer or zero in x0. Clobbers x1 and NZCV.
sched_get_tcb:
    adr x1, tcb_table
    cmp x0, #MAX_TASKS
    add x0, x1, x0, lsl #TCB_SHIFT
    csel x0, x0, xzr, lo
    ret
.size sched_get_tcb, . - sched_get_tcb

.type task_trampoline, %function

// ABI: Argument in x19, entry in x20, sched_lock held. Never returns.
task_trampoline:
    adr x0, sched_lock
    bl spin_unlock
    msr daifclr, #2
    isb
    mov x0, x19
    blr x20
    mov x21, x0
    msr daifset, #2
    isb
    mrs x0, tpidr_el1
    bl sched_close_tcb_fds
    lock_current
    str x21, [x20, #TCB_EXIT_CODE]
    str xzr, [x20, #TCB_IS_USER]
    ldr w1, [x20, #TCB_ARENA_MASK]
    cbz w1, .Ltramp_no_arena
    adr x2, arena_bitmap
    ldr w3, [x2]
    bic w3, w3, w1
    str w3, [x2]
    str wzr, [x20, #TCB_ARENA_MASK]
    stp xzr, xzr, [x20, #TCB_ARENA_BASE]
.Ltramp_no_arena:
    ldr w1, [x20, #TCB_SPAWN_FLAGS]
    tbz w1, #0, .Ltramp_free
    ldr x2, [x20, #TCB_PARENT]
    cbz x2, .Ltramp_free
    mov x3, #ZOMBIE
    str x3, [x20, #TCB_STATE]
    ldr w4, [x2, #TCB_SIG_PENDING]
    orr w4, w4, #(1 << SIGCHLD)
    str w4, [x2, #TCB_SIG_PENDING]
    ldr x5, [x2, #TCB_STATE]
    cmp x5, #SLEEPING
    b.ne .Ltramp_sched
    mov x5, #READY
    str x5, [x2, #TCB_STATE]
    b .Ltramp_sched
.Ltramp_free:
    str xzr, [x20, #TCB_STATE]
.Ltramp_sched:
    bl .Lreschedule
.Lexited:
    wfe
    b .Lexited
.size task_trampoline, . - task_trampoline

// ABI: Start in x0, end in x1 (64-byte aligned, start < end). Clobbers x2–x4 and NZCV.
.Lzero_arena_range:
    mov x2, x0
.Lzero_range_loop:
    stp xzr, xzr, [x2, #0]
    stp xzr, xzr, [x2, #16]
    stp xzr, xzr, [x2, #32]
    stp xzr, xzr, [x2, #48]
    add x2, x2, #64
    cmp x2, x1
    b.lo .Lzero_range_loop
    mrs x3, ctr_el0
    ubfx x3, x3, #16, #4 // DminLine
    mov x4, #4
    lsl x3, x4, x3
    mov x2, x0
.Lzero_range_dc:
    dc cvau, x2
    add x2, x2, x3
    cmp x2, x1
    b.lo .Lzero_range_dc
    dsb ish
    ic ialluis
    dsb ish
    isb
    ret

.global sched_alloc_arena
.type sched_alloc_arena, %function

// ABI: Mode in w0 (0 = foreground 0x40200000, 1 = background slot). Returns base in x0 (0 on failure), end in x1, mask in w2. Preserves DAIF and callee-saved registers.
sched_alloc_arena:
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov w19, w0
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock
    adr x1, arena_bitmap
    ldr w2, [x1]
    cbnz w19, .Lalloc_bg
    tbnz w2, #0, .Lalloc_fail
    cbnz w2, .Lalloc_fg_slot0
    mov w3, #0x0f
    str w3, [x1]
    adr x0, sched_lock
    bl spin_unlock
    mov x21, #USER_ARENA_BASE
    mov x22, #USER_ARENA_END
    mov w23, #0x0f
    b .Lalloc_zero_tail
.Lalloc_fg_slot0:
    orr w2, w2, #0x01
    str w2, [x1]
    adr x0, sched_lock
    bl spin_unlock
    mov x21, #USER_ARENA_BASE
    add x22, x21, #0x80, lsl #12
    mov w23, #0x01
    b .Lalloc_zero_tail
.Lalloc_bg:
    tbz w2, #1, .Lclaim_slot1
    tbz w2, #2, .Lclaim_slot2
    tbz w2, #3, .Lclaim_slot3
    tbz w2, #0, .Lclaim_slot0
    b .Lalloc_fail
.Lclaim_slot1:
    mov w3, #1
    b .Lclaim_slot
.Lclaim_slot2:
    mov w3, #2
    b .Lclaim_slot
.Lclaim_slot3:
    mov w3, #3
    b .Lclaim_slot
.Lclaim_slot0:
    mov w3, #0
.Lclaim_slot:
    mov w4, #1
    lsl w23, w4, w3
    orr w2, w2, w23
    str w2, [x1]
    mov x21, #USER_ARENA_BASE
    add x21, x21, x3, lsl #19
    add x22, x21, #0x80, lsl #12
    adr x0, sched_lock
    bl spin_unlock
.Lalloc_zero_tail:
    msr daif, x20
    isb
    mov x0, x21
    mov x1, x22
    bl .Lzero_arena_range
    b .Lalloc_done
.Lalloc_fail:
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x20
    isb
    mov x21, #0
    mov x22, #0
    mov w23, #0
.Lalloc_done:
    mov x0, x21
    mov x1, x22
    mov w2, w23
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.size sched_alloc_arena, . - sched_alloc_arena

.global sched_free_arena_mask
.type sched_free_arena_mask, %function

// ABI: Slot mask in w0. Preserves DAIF and callee-saved registers; clobbers x0–x3 and NZCV.
sched_free_arena_mask:
    cbz w0, .Lfree_mask_noop
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mov w19, w0
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock
    adr x1, arena_bitmap
    ldr w2, [x1]
    bic w2, w2, w19
    str w2, [x1]
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x20
    isb
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
.Lfree_mask_noop:
    ret
.size sched_free_arena_mask, . - sched_free_arena_mask

.global sched_free_tcb_arena
.type sched_free_tcb_arena, %function

// ABI: TCB pointer in x0. Releases owned arena slots and clears TCB arena bounds. Preserves DAIF and callee-saved registers.
sched_free_tcb_arena:
    cbz x0, .Lfree_tcb_noop
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mov x19, x0
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock
    ldr w1, [x19, #TCB_ARENA_MASK]
    str wzr, [x19, #TCB_ARENA_MASK]
    stp xzr, xzr, [x19, #TCB_ARENA_BASE]
    adr x2, arena_bitmap
    ldr w3, [x2]
    bic w3, w3, w1
    str w3, [x2]
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x20
    isb
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
.Lfree_tcb_noop:
    ret
.size sched_free_tcb_arena, . - sched_free_tcb_arena

.global sched_get_arena_mask
.type sched_get_arena_mask, %function

// ABI: Returns active 4-bit arena slot mask in w0. Clobbers x1.
sched_get_arena_mask:
    adr x1, arena_bitmap
    ldar w0, [x1]
    ret
.size sched_get_arena_mask, . - sched_get_arena_mask

.global sched_wait
.type sched_wait, %function

// ABI: Target ID in x0 (-1 for any, or 4..7), status out ptr in x1 (or 0), flag match in w2 (0 = shell, 2 = EL0). Returns reaped ID or -1 in x0. Preserves DAIF and callee-saved registers.
sched_wait:
    stp x19, x20, [sp, #-64]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x30, [sp, #48]
    mov x19, x0
    mov x20, x1
    orr w21, w2, #1
    cmn x19, #1
    b.eq .Lwait_loop
    cmp x19, #FIRST_DYNAMIC
    b.lo .Lwait_err
    cmp x19, #MAX_TASKS
    b.hs .Lwait_err

.Lwait_loop:
    mrs x22, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock
    mrs x23, tpidr_el1
    adr x1, tcb_table
    mov x2, #FIRST_DYNAMIC
    mov w24, #0
.Lwait_scan:
    cmn x19, #1
    b.eq .Lwait_check_slot
    cmp x2, x19
    b.ne .Lwait_next_slot
.Lwait_check_slot:
    add x3, x1, x2, lsl #TCB_SHIFT
    ldr x4, [x3, #TCB_STATE]
    cbz x4, .Lwait_next_slot
    ldr x5, [x3, #TCB_PARENT]
    cmp x5, x23
    b.ne .Lwait_next_slot
    ldr w6, [x3, #TCB_SPAWN_FLAGS]
    and w6, w6, #3
    cmp w6, w21
    b.ne .Lwait_next_slot
    cmp x4, #ZOMBIE
    b.eq .Lwait_reap
    mov w24, #1
.Lwait_next_slot:
    add x2, x2, #1
    cmp x2, #MAX_TASKS
    b.lo .Lwait_scan

    cbz w24, .Lwait_unlock_err
    ldr w4, [x23, #TCB_SIG_PENDING]
    bic w4, w4, #(1 << SIGCHLD)
    str w4, [x23, #TCB_SIG_PENDING]
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x22
    isb
    ldr w0, [x23, #TCB_SIG_PENDING]
    movz w1, #SIG_FATAL_MASK
    tst w0, w1
    b.ne .Lwait_err
    mov x0, #1
    movz w1, #SIG_FATAL_MASK
    movk w1, #0x0002, lsl #16 // bit 17 = SIGCHLD
    bl .Lsleep_common
    b .Lwait_loop
.Lwait_unlock_err:
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x22
    isb
    b .Lwait_err

.Lwait_reap:
    mov x24, x2
    ldr x25, [x3, #TCB_EXIT_CODE]
    str xzr, [x3, #TCB_STATE]
    str xzr, [x3, #TCB_PARENT]
    str wzr, [x3, #TCB_SPAWN_FLAGS]
    stp wzr, wzr, [x3, #TCB_SIG_PENDING]
    ldr w4, [x23, #TCB_SIG_PENDING]
    bic w4, w4, #(1 << SIGCHLD)
    str w4, [x23, #TCB_SIG_PENDING]
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x22
    isb
    cbz x20, .Lwait_ok
    str x25, [x20]
.Lwait_ok:
    mov x0, x24
    b .Lwait_ret
.Lwait_err:
    mov x0, #-1
.Lwait_ret:
    ldp x25, x30, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #64
    ret
.size sched_wait, . - sched_wait

.global sched_detach_el0_children
.type sched_detach_el0_children, %function

// ABI: Parent TCB pointer in x0. Reaps ZOMBIE and detaches live EL0-spawned children. Preserves DAIF and callee-saved registers.
sched_detach_el0_children:
    cbz x0, .Ldetach_noop
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mov x19, x0
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock
    adr x1, tcb_table
    mov x2, #FIRST_DYNAMIC
.Ldetach_scan:
    add x3, x1, x2, lsl #TCB_SHIFT
    ldr x4, [x3, #TCB_STATE]
    cbz x4, .Ldetach_next
    ldr x5, [x3, #TCB_PARENT]
    cmp x5, x19
    b.ne .Ldetach_next
    ldr w6, [x3, #TCB_SPAWN_FLAGS]
    and w6, w6, #3
    cmp w6, #3
    b.ne .Ldetach_next
    str xzr, [x3, #TCB_PARENT]
    str wzr, [x3, #TCB_SPAWN_FLAGS]
    cmp x4, #ZOMBIE
    b.ne .Ldetach_next
    str xzr, [x3, #TCB_STATE]
.Ldetach_next:
    add x2, x2, #1
    cmp x2, #MAX_TASKS
    b.lo .Ldetach_scan
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x20
    isb
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
.Ldetach_noop:
    ret
.size sched_detach_el0_children, . - sched_detach_el0_children

.global sched_close_tcb_fds
.type sched_close_tcb_fds, %function

// ABI: TCB pointer in x0 (sched_lock must NOT be held). Closes all open FD slots including pipe ends. Preserves DAIF and callee-saved registers.
sched_close_tcb_fds:
    cbz x0, .Lclose_fds_noop
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    add x19, x0, #TCB_FD_TABLE
    mov x20, #FD_MAX
.Lclose_fds_loop:
    ldp x1, x0, [x19, #0]
    str xzr, [x19, #0]
    stp xzr, xzr, [x19, #8]
    cmp x1, #FD_PIPE_RD
    b.eq .Lclose_fd_rd
    cmp x1, #FD_PIPE_WR
    b.ne .Lclose_fds_next
    mov w1, #1
    bl pipe_close_end
    b .Lclose_fds_next
.Lclose_fd_rd:
    mov w1, #0
    bl pipe_close_end
.Lclose_fds_next:
    add x19, x19, #FD_ENTRY_SIZE
    subs x20, x20, #1
    b.ne .Lclose_fds_loop
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
.Lclose_fds_noop:
    ret
.size sched_close_tcb_fds, . - sched_close_tcb_fds

.global sched_send_signal
.type sched_send_signal, %function

// ABI: Target PID in x0, signal in x1 (0 = probe, or SIGINT/SIGKILL/SIGPIPE/SIGTERM/SIGCHLD). Returns 0 or -1 in x0. Preserves DAIF and callee-saved registers.
sched_send_signal:
    cmp x0, #MAX_TASKS
    b.hs .Lsig_bad
    cbz x1, .Lsig_valid
    cmp x1, #31
    b.hi .Lsig_bad
    mov w2, #1
    lsl w2, w2, w1
    movz w3, #SIG_FATAL_MASK
    movk w3, #0x0002, lsl #16 // bit 17 = SIGCHLD
    tst w2, w3
    b.eq .Lsig_bad

.Lsig_valid:
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov x19, x0
    mov x20, x1
    mov w23, #0
    mrs x21, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock

    adr x1, tcb_table
    add x1, x1, x19, lsl #TCB_SHIFT
    ldr x2, [x1, #TCB_STATE]
    cbz x2, .Lsig_deny
    cmp x2, #ZOMBIE
    b.eq .Lsig_deny
    ldr x3, [x1, #TCB_IS_USER]
    cbz x3, .Lsig_deny

    cbz x20, .Lsig_ok
    mov w4, #1
    lsl w4, w4, w20
    ldr w5, [x1, #TCB_SIG_PENDING]
    orr w5, w5, w4
    str w5, [x1, #TCB_SIG_PENDING]

    movz w6, #SIG_FATAL_MASK
    tst w4, w6
    b.eq .Lsig_ok
    mov w23, #1
    cmp x2, #SLEEPING
    b.ne .Lsig_ok
    mov x5, #READY
    str x5, [x1, #TCB_STATE]
.Lsig_ok:
    mov x22, #0
    b .Lsig_unlock
.Lsig_deny:
    mov x22, #-1
.Lsig_unlock:
    adr x0, sched_lock
    bl spin_unlock
    cbz w23, .Lsig_done
    mov w0, #0
    mov w1, #0x0e
    bl gic_send_sgi
.Lsig_done:
    msr daif, x21
    isb
    mov x0, x22
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.Lsig_bad:
    mov x0, #-1
    ret
.size sched_send_signal, . - sched_send_signal

.global sched_check_pending_signal
.type sched_check_pending_signal, %function

// ABI: Checks and dequeues lowest pending fatal signal for current TCB. Returns signal number (2/9/13/15) or 0 in x0. Preserves DAIF and callee-saved registers.
sched_check_pending_signal:
    mrs x1, tpidr_el1
    ldr w2, [x1, #TCB_SIG_PENDING]
    movz w3, #SIG_FATAL_MASK
    tst w2, w3
    b.ne .Lchk_sig_slow
    mov x0, #0
    ret
.Lchk_sig_slow:
    stp x19, x20, [sp, #-32]!
    stp x21, x30, [sp, #16]
    mrs x19, tpidr_el1
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, sched_lock
    bl spin_lock

    ldr w2, [x19, #TCB_SIG_PENDING]
    ldr w3, [x19, #TCB_SIG_MASK]
    bic w3, w3, #(1 << SIGKILL)
    bic w4, w2, w3
    movz w5, #SIG_FATAL_MASK
    and w4, w4, w5
    cbz w4, .Lchk_sig_zero
    rbit w5, w4
    clz w21, w5
    mov w6, #1
    lsl w6, w6, w21
    bic w2, w2, w6
    str w2, [x19, #TCB_SIG_PENDING]
    b .Lchk_sig_unlock
.Lchk_sig_zero:
    mov w21, #0
.Lchk_sig_unlock:
    adr x0, sched_lock
    bl spin_unlock
    msr daif, x20
    isb
    uxtw x0, w21
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.size sched_check_pending_signal, . - sched_check_pending_signal
