.equ USER_CODE_MAX,    0x00100000
.equ TCB_ID,           16
.equ TCB_USER_RET_SP,  64
.equ TCB_EXIT_CODE,    72
.equ TCB_ARENA_BASE,   80
.equ TCB_ARENA_END,    88
.equ TCB_IS_USER,      96
.equ TCB_FD_TABLE,     112
.equ TCB_ARENA_MASK,   208
.equ TCB_SIG_PENDING,  216
.equ TCB_SIG_MASK,     220
.equ SIG_FATAL_MASK,   0xa204 // SIGINT(2), SIGKILL(9), SIGPIPE(13), SIGTERM(15)
.equ SYS_EXIT,         0
.equ SYS_WRITE,        1
.equ SYS_GETTICKS,     2
.equ SYS_YIELD,        3
.equ SYS_OPEN,         4
.equ SYS_READ,         5
.equ SYS_CLOSE,        6
.equ SYS_CPU_ID,       7
.equ SYS_SLEEP,        8
.equ SYS_BLK_READ,     9
.equ SYS_BLK_WRITE,    10
.equ SYS_GETC,         11
.equ SYS_CREATE,       12
.equ SYS_FD_WRITE,     13
.equ SYS_UNLINK,       14
.equ SYS_GETPID,       15
.equ SYS_SPAWN,        16
.equ SYS_WAIT,         17
.equ SYS_PIPE,         18
.equ SYS_DUP2,         19
.equ SYS_KILL,         20
.equ SYS_WRITE_MAX,    256
.equ SYS_OPEN_MAX_LEN, 64
.equ SYS_READ_MAX,     4096
.equ FD_MAX,           4
.equ FD_ENTRY_SIZE,    24
.equ FD_RAMFS,         1
.equ FD_DISK_RO,       2
.equ FD_DISK_RW,       3
.equ FD_PIPE_RD,       4
.equ FD_PIPE_WR,       5

.section .text, "ax"
.global user_exec
.type user_exec, %function

// ABI: Entry PC in x0, user SP in x1; returns exit code in x0. Preserves x19–x30 and DAIF.
user_exec:
    sub sp, sp, #112
    stp x19, x20, [sp, #0]
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #80]
    mrs x2, daif
    str x2, [sp, #96]
    msr daifset, #2
    isb

    mrs x3, tpidr_el1
    mov x2, sp
    str x2, [x3, #TCB_USER_RET_SP]
    str xzr, [x3, #TCB_EXIT_CODE]
    mov x2, #1
    str x2, [x3, #TCB_IS_USER]
    ldr x4, [x3, #TCB_ARENA_BASE]
    cbnz x4, .Lexec_arena_set
    movz x4, #0x4020, lsl #16
    movz x5, #0x4040, lsl #16
    stp x4, x5, [x3, #TCB_ARENA_BASE]
.Lexec_arena_set:

    add x2, x3, #TCB_FD_TABLE
    mov x4, #FD_MAX
.Lzero_fds:
    ldr x5, [x2, #0]
    cmp x5, #FD_PIPE_RD
    b.eq .Lkeep_fd
    cmp x5, #FD_PIPE_WR
    b.eq .Lkeep_fd
    str xzr, [x2, #0]
    stp xzr, xzr, [x2, #8]
.Lkeep_fd:
    add x2, x2, #FD_ENTRY_SIZE
    subs x4, x4, #1
    b.ne .Lzero_fds

    mov x19, x0
    mov x20, x1
    bl sched_check_pending_signal
    cbz x0, .Lexec_enter_el0
    add x0, x0, #128
    b user_exit_to_kernel
.Lexec_enter_el0:
    msr sp_el0, x20
    msr elr_el1, x19
    msr spsr_el1, xzr // EL0t, DAIF unmasked

    mov x0, xzr
    mov x1, xzr
    mov x2, xzr
    mov x3, xzr
    mov x4, xzr
    mov x5, xzr
    mov x6, xzr
    mov x7, xzr
    mov x8, xzr
    mov x9, xzr
    mov x10, xzr
    mov x11, xzr
    mov x12, xzr
    mov x13, xzr
    mov x14, xzr
    mov x15, xzr
    mov x16, xzr
    mov x17, xzr
    mov x18, xzr
    mov x19, xzr
    mov x20, xzr
    mov x21, xzr
    mov x22, xzr
    mov x23, xzr
    mov x24, xzr
    mov x25, xzr
    mov x26, xzr
    mov x27, xzr
    mov x28, xzr
    mov x29, xzr
    mov x30, xzr
    eret
.size user_exec, . - user_exec

.global user_exit_to_kernel
.type user_exit_to_kernel, %function

// ABI: Exit code in x0. Restores user_exec frame on current TCB and returns to user_exec caller.
user_exit_to_kernel:
    msr daifset, #2
    isb
    mrs x1, tpidr_el1
    str x0, [x1, #TCB_EXIT_CODE]
    str xzr, [x1, #TCB_IS_USER]
    stp wzr, wzr, [x1, #TCB_SIG_PENDING]
    ldr x2, [x1, #TCB_USER_RET_SP]
    mov sp, x2
    mov x19, x0
    mov x20, x1
    mov x0, x20
    bl sched_close_tcb_fds
    mov x0, x20
    bl sched_detach_el0_children
    mov x0, x20
    bl sched_free_tcb_arena
    mov x0, x19
    ldr x2, [sp, #96]
    ldp x19, x20, [sp, #0]
    ldp x21, x22, [sp, #16]
    ldp x23, x24, [sp, #32]
    ldp x25, x26, [sp, #48]
    ldp x27, x28, [sp, #64]
    ldp x29, x30, [sp, #80]
    add sp, sp, #112
    msr daif, x2
    isb
    ret
.size user_exit_to_kernel, . - user_exit_to_kernel

.global syscall_dispatch
.type syscall_dispatch, %function

// ABI: Trap frame pointer in x0. Clobbers caller-saved registers and NZCV.
syscall_dispatch:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0
    mrs x22, tpidr_el1
    ldp x23, x24, [x22, #TCB_ARENA_BASE]

    ldr x8, [x19, #64]
    cmp x8, #SYS_EXIT
    b.eq .Lsys_exit
    cmp x8, #SYS_WRITE
    b.eq .Lsys_write
    cmp x8, #SYS_GETTICKS
    b.eq .Lsys_getticks
    cmp x8, #SYS_YIELD
    b.eq .Lsys_yield
    cmp x8, #SYS_OPEN
    b.eq .Lsys_open
    cmp x8, #SYS_READ
    b.eq .Lsys_read
    cmp x8, #SYS_CLOSE
    b.eq .Lsys_close
    cmp x8, #SYS_CPU_ID
    b.eq .Lsys_cpu_id
    cmp x8, #SYS_SLEEP
    b.eq .Lsys_sleep
    cmp x8, #SYS_BLK_READ
    b.eq .Lsys_blk
    cmp x8, #SYS_BLK_WRITE
    b.eq .Lsys_blk
    cmp x8, #SYS_GETC
    b.eq .Lsys_getc
    cmp x8, #SYS_CREATE
    b.eq .Lsys_create
    cmp x8, #SYS_FD_WRITE
    b.eq .Lsys_fd_write
    cmp x8, #SYS_UNLINK
    b.eq .Lsys_unlink
    cmp x8, #SYS_GETPID
    b.eq .Lsys_getpid
    cmp x8, #SYS_SPAWN
    b.eq .Lsys_spawn
    cmp x8, #SYS_WAIT
    b.eq .Lsys_wait
    cmp x8, #SYS_PIPE
    b.eq .Lsys_pipe
    cmp x8, #SYS_DUP2
    b.eq .Lsys_dup2
    cmp x8, #SYS_KILL
    b.eq .Lsys_kill

.Lsys_invalid:
    mov x0, #-1
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_exit:
    ldr x0, [x19, #0]
    b user_exit_to_kernel

.Lsys_write:
    ldp x20, x21, [x19, #0]
    cmp x20, x23
    b.lo .Lsys_invalid
    cmp x20, x24
    b.hs .Lsys_invalid
    cmp x21, #SYS_WRITE_MAX
    b.hi .Lsys_invalid
    adds x3, x20, x21
    b.cs .Lsys_invalid
    cmp x3, x24
    b.hi .Lsys_invalid

    mov x0, x20
    mov x1, x21
    bl uart_write
    str x21, [x19, #0]
    b .Lsys_done

.Lsys_getc:
    adrp x0, io_getc_hook
    ldr x0, [x0, :lo12:io_getc_hook]
    cbz x0, .Lsys_getc_hw
    adrp x1, io_hook_tcb
    ldr x1, [x1, :lo12:io_hook_tcb]
    cmp x1, x22
    b.ne .Lsys_getc_hw
    bl irq_enable
    bl uart_getc
    mov w20, w0
    bl irq_disable
    str x20, [x19, #0]
    b .Lsys_done
.Lsys_getc_hw:
    bl irq_enable
.Lsys_getc_poll:
    bl uart_try_getc
    tbz x0, #63, .Lsys_getc_got
    ldr w1, [x22, #TCB_SIG_PENDING]
    movz w2, #SIG_FATAL_MASK
    tst w1, w2
    b.ne .Lsys_getc_intr
    wfi
    b .Lsys_getc_poll
.Lsys_getc_got:
    mov w20, w0
    bl irq_disable
    str x20, [x19, #0]
    b .Lsys_done
.Lsys_getc_intr:
    bl irq_disable
    b .Lsys_invalid

.Lsys_getticks:
    bl timer_get_ticks
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_yield:
    bl sched_yield
    str xzr, [x19, #0]
    b .Lsys_done

.Lsys_cpu_id:
    mrs x1, mpidr_el1
    and x1, x1, #0xff
    str x1, [x19]
    b .Lsys_done

.Lsys_sleep:
    ldr x0, [x19]
    bl sched_sleep
    str xzr, [x19]
    b .Lsys_done

.Lsys_blk:
    ldp x0, x1, [x19]
    cmp x1, x23
    b.lo .Lsys_invalid
    sub x2, x24, #512
    cmp x1, x2
    b.hi .Lsys_invalid
    cmp x8, #SYS_BLK_READ
    b.ne .Lsys_blk_write
    bl blk_read_sector
    b .Lsys_blk_done
.Lsys_blk_write:
    bl blk_write_sector
.Lsys_blk_done:
    str x0, [x19]
    b .Lsys_done

.Lsys_open:
    ldr x20, [x19, #0]
    mov x0, x20
    bl .Lvalidate_user_path
    cbnz x0, .Lsys_invalid

    mov x0, x22
    bl .Lfind_free_fd
    tbnz x0, #63, .Lsys_invalid
    mov x21, x0

    mov x0, x20
    bl .Lparse_disk_prefix
    cbnz x0, .Lopen_disk

    mov x0, x20
    bl ramfs_lookup
    cbz x0, .Lsys_invalid
    mov x2, #FD_RAMFS
    b .Lopen_commit

.Lopen_disk:
    bl diskfs_lookup
    tbnz x0, #63, .Lsys_invalid
    mov x2, #FD_DISK_RO

.Lopen_commit:
    add x3, x21, x21, lsl #1
    lsl x3, x3, #3
    add x1, x22, #TCB_FD_TABLE
    add x1, x1, x3
    str x2, [x1, #0]
    str x0, [x1, #8]
    str xzr, [x1, #16]
    str x21, [x19, #0]
    b .Lsys_done

.Lsys_create:
    ldp x20, x21, [x19, #0]
    mov x0, x20
    bl .Lvalidate_user_path
    cbnz x0, .Lsys_invalid
    mov x0, x20
    bl .Lparse_disk_prefix
    cbz x0, .Lsys_invalid
    mov x20, x0

    mov x0, x22
    bl .Lfind_free_fd
    tbnz x0, #63, .Lsys_invalid
    mov x23, x0

    mov x0, x20
    mov x1, x21
    bl diskfs_create
    tbnz x0, #63, .Lsys_invalid

    add x3, x23, x23, lsl #1
    lsl x3, x3, #3
    add x1, x22, #TCB_FD_TABLE
    add x1, x1, x3
    mov x2, #FD_DISK_RW
    str x2, [x1, #0]
    str x0, [x1, #8]
    str xzr, [x1, #16]
    str x23, [x19, #0]
    b .Lsys_done

.Lsys_fd_write:
    ldp x0, x1, [x19, #0]
    ldr x2, [x19, #16]
    cmp x0, #FD_MAX
    b.hs .Lsys_invalid
    add x3, x0, x0, lsl #1
    lsl x3, x3, #3
    add x20, x22, #TCB_FD_TABLE
    add x20, x20, x3
    ldr x5, [x20, #0]
    cmp x5, #FD_DISK_RW
    b.eq .Lfd_write_bounds
    cmp x5, #FD_PIPE_WR
    b.ne .Lsys_invalid

.Lfd_write_bounds:
    cmp x1, x23
    b.lo .Lsys_invalid
    cmp x1, x24
    b.hs .Lsys_invalid
    cmp x2, #SYS_READ_MAX
    b.hi .Lsys_invalid
    adds x6, x1, x2
    b.cs .Lsys_invalid
    cmp x6, x24
    b.hi .Lsys_invalid

    cmp x5, #FD_PIPE_WR
    b.eq .Lfd_write_pipe

    mov x3, x2
    mov x2, x1
    ldp x0, x1, [x20, #8]
    bl diskfs_write
    tbnz x0, #63, .Lsys_invalid
    ldr x1, [x20, #16]
    add x1, x1, x0
    str x1, [x20, #16]
    str x0, [x19, #0]
    b .Lsys_done

.Lfd_write_pipe:
    ldr x0, [x20, #8]
    bl pipe_write
    tbnz x0, #63, .Lsys_invalid
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_unlink:
    ldr x20, [x19, #0]
    mov x0, x20
    bl .Lvalidate_user_path
    cbnz x0, .Lsys_invalid
    mov x0, x20
    bl .Lparse_disk_prefix
    cbz x0, .Lsys_invalid
    bl diskfs_unlink
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_read:
    ldp x0, x1, [x19, #0]
    ldr x2, [x19, #16]
    cmp x0, #FD_MAX
    b.hs .Lsys_invalid
    add x3, x0, x0, lsl #1
    lsl x3, x3, #3 // fd * 24
    add x20, x22, #TCB_FD_TABLE
    add x20, x20, x3
    ldr x5, [x20, #0]
    cbz x5, .Lsys_invalid

    cmp x1, x23
    b.lo .Lsys_invalid
    cmp x1, x24
    b.hs .Lsys_invalid
    cmp x2, #SYS_READ_MAX
    b.hi .Lsys_invalid
    adds x6, x1, x2
    b.cs .Lsys_invalid
    cmp x6, x24
    b.hi .Lsys_invalid

    cmp x5, #FD_PIPE_WR
    b.eq .Lsys_invalid
    cmp x5, #FD_PIPE_RD
    b.eq .Lread_pipe
    cmp x5, #FD_RAMFS
    b.ne .Lread_disk

    ldr x5, [x20, #8]  // entry_ptr
    ldr x6, [x20, #16] // offset
    ldr x7, [x5, #16]  // entry->size
    cmp x6, x7
    b.hs .Lread_eof
    sub x7, x7, x6
    cmp x2, x7
    csel x0, x2, x7, lo
    ldr x5, [x5, #8]   // entry->data_ptr
    add x5, x5, x6
    mov x7, x0
.Lread_copy:
    cbz x7, .Lread_done
    ldrb w3, [x5], #1
    strb w3, [x1], #1
    sub x7, x7, #1
    b .Lread_copy
.Lread_done:
    add x6, x6, x0
    str x6, [x20, #16]
    str x0, [x19, #0]
    b .Lsys_done
.Lread_eof:
    str xzr, [x19, #0]
    b .Lsys_done

.Lread_pipe:
    ldr x0, [x20, #8]
    bl pipe_read
    tbnz x0, #63, .Lsys_invalid
    str x0, [x19, #0]
    b .Lsys_done

.Lread_disk:
    mov x3, x2
    mov x2, x1
    ldp x0, x1, [x20, #8]
    bl diskfs_read
    tbnz x0, #63, .Lsys_invalid
    ldr x1, [x20, #16]
    add x1, x1, x0
    str x1, [x20, #16]
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_close:
    ldr x0, [x19, #0]
    cmp x0, #FD_MAX
    b.hs .Lsys_invalid
    add x1, x0, x0, lsl #1
    lsl x1, x1, #3 // fd * 24
    add x2, x22, #TCB_FD_TABLE
    add x2, x2, x1
    ldp x3, x0, [x2, #0]
    cbz x3, .Lsys_invalid
    str xzr, [x2, #0]
    stp xzr, xzr, [x2, #8]
    cmp x3, #FD_PIPE_RD
    b.eq .Lclose_pipe_rd
    cmp x3, #FD_PIPE_WR
    b.ne .Lclose_done
    mov w1, #1
    bl pipe_close_end
    b .Lclose_done
.Lclose_pipe_rd:
    mov w1, #0
    bl pipe_close_end
.Lclose_done:
    str xzr, [x19, #0]
    b .Lsys_done

.Lsys_getpid:
    ldr x0, [x22, #TCB_ID]
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_spawn:
    ldr x20, [x19, #0]
    mov x0, x20
    bl .Lvalidate_user_path
    cbnz x0, .Lsys_invalid
    mov x0, x20
    bl .Lparse_disk_prefix
    cbnz x0, .Lspawn_disk
    mov x0, x20
    bl ramfs_lookup
    cbz x0, .Lsys_invalid
    ldr x1, [x0, #24]
    cmp x1, #1
    b.ne .Lsys_invalid
    ldp x1, x2, [x0, #8]
    mov x0, x20
    mov w3, #3
    bl user_spawn_image
    str x0, [x19, #0]
    b .Lsys_done
.Lspawn_disk:
    mov w1, #1
    mov w2, #3
    bl user_exec_disk
    tbnz x0, #63, .Lsys_invalid
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_wait:
    ldp x20, x21, [x19, #0]
    cbz x21, .Lwait_do
    tst x21, #7
    b.ne .Lsys_invalid
    cmp x21, x23
    b.lo .Lsys_invalid
    sub x2, x24, #8
    cmp x21, x2
    b.hi .Lsys_invalid
.Lwait_do:
    sub sp, sp, #16
    mov x0, x20
    mov x1, sp
    mov w2, #2
    bl sched_wait
    ldr x2, [sp], #16
    tbnz x0, #63, .Lsys_invalid
    cbz x21, .Lwait_store_pid
    str x2, [x21]
.Lwait_store_pid:
    str x0, [x19, #0]
    b .Lsys_done

.Lsys_pipe:
    ldr x20, [x19, #0]
    tst x20, #7
    b.ne .Lsys_invalid
    cmp x20, x23
    b.lo .Lsys_invalid
    sub x2, x24, #16
    cmp x20, x2
    b.hi .Lsys_invalid

    add x1, x22, #TCB_FD_TABLE
    mov x2, #0
    mov x21, #-1
    mov x23, #-1
.Lpipe_find_fds:
    ldr x3, [x1, #0]
    cbnz x3, .Lpipe_next_fd
    tbnz x21, #63, .Lpipe_set_rd
    mov x23, x2
    b .Lpipe_have_fds
.Lpipe_set_rd:
    mov x21, x2
.Lpipe_next_fd:
    add x1, x1, #FD_ENTRY_SIZE
    add x2, x2, #1
    cmp x2, #FD_MAX
    b.lo .Lpipe_find_fds
    b .Lsys_invalid

.Lpipe_have_fds:
    bl pipe_create
    tbnz x0, #63, .Lsys_invalid

    add x3, x21, x21, lsl #1
    lsl x3, x3, #3
    add x1, x22, #TCB_FD_TABLE
    add x1, x1, x3
    mov x2, #FD_PIPE_RD
    str x2, [x1, #0]
    str x0, [x1, #8]
    str xzr, [x1, #16]

    add x3, x23, x23, lsl #1
    lsl x3, x3, #3
    add x1, x22, #TCB_FD_TABLE
    add x1, x1, x3
    mov x2, #FD_PIPE_WR
    str x2, [x1, #0]
    str x0, [x1, #8]
    str xzr, [x1, #16]

    stp x21, x23, [x20, #0]
    str xzr, [x19, #0]
    b .Lsys_done

.Lsys_dup2:
    ldp x20, x21, [x19, #0]
    cmp x20, #FD_MAX
    b.hs .Lsys_invalid
    cmp x21, #FD_MAX
    b.hs .Lsys_invalid

    add x3, x20, x20, lsl #1
    lsl x3, x3, #3
    add x23, x22, #TCB_FD_TABLE
    add x23, x23, x3
    ldr x4, [x23, #0]
    cbz x4, .Lsys_invalid

    cmp x20, x21
    b.eq .Ldup2_ret

    cmp x4, #FD_PIPE_RD
    b.eq .Ldup2_inc_rd
    cmp x4, #FD_PIPE_WR
    b.ne .Ldup2_copy
    ldr x0, [x23, #8]
    mov w1, #1
    bl pipe_ref_inc
    tbnz x0, #63, .Lsys_invalid
    b .Ldup2_copy
.Ldup2_inc_rd:
    ldr x0, [x23, #8]
    mov w1, #0
    bl pipe_ref_inc
    tbnz x0, #63, .Lsys_invalid

.Ldup2_copy:
    add x3, x21, x21, lsl #1
    lsl x3, x3, #3
    add x24, x22, #TCB_FD_TABLE
    add x24, x24, x3
    ldp x20, x0, [x24, #0]

    ldp x1, x2, [x23, #0]
    ldr x3, [x23, #16]
    stp x1, x2, [x24, #0]
    str x3, [x24, #16]

    cmp x20, #FD_PIPE_RD
    b.eq .Ldup2_close_rd
    cmp x20, #FD_PIPE_WR
    b.ne .Ldup2_ret
    mov w1, #1
    bl pipe_close_end
    b .Ldup2_ret
.Ldup2_close_rd:
    mov w1, #0
    bl pipe_close_end
.Ldup2_ret:
    str x21, [x19, #0]
    b .Lsys_done

.Lsys_kill:
    ldp x0, x1, [x19, #0]
    cmp x0, #4
    b.hs .Lkill_do
    cbnz x1, .Lsys_invalid
    ldr x2, [x22, #TCB_ID]
    cmp x0, x2
    b.ne .Lsys_invalid
.Lkill_do:
    bl sched_send_signal
    str x0, [x19, #0]

.Lsys_done:
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.size syscall_dispatch, . - syscall_dispatch

// ABI: Path pointer in x0, bounds in x23..x24. Returns 0 on valid NUL-terminated path or -1 in x0. Clobbers x0–x2 and NZCV.
.Lvalidate_user_path:
    cmp x0, x23
    b.lo .Lpath_bad
    cmp x0, x24
    b.hs .Lpath_bad
    mov x1, #0
.Lpath_scan:
    cmp x0, x24
    b.hs .Lpath_bad
    ldrb w2, [x0], #1
    cbz w2, .Lpath_ok
    add x1, x1, #1
    cmp x1, #SYS_OPEN_MAX_LEN
    b.lo .Lpath_scan
.Lpath_bad:
    mov x0, #-1
    ret
.Lpath_ok:
    mov x0, #0
    ret

// ABI: TCB pointer in x0. Returns lowest free FD index (0..3) or -1 in x0. Clobbers x1–x2 and NZCV.
.Lfind_free_fd:
    add x1, x0, #TCB_FD_TABLE
    mov x0, #0
.Lffd_loop:
    ldr x2, [x1, #0]
    cbz x2, .Lffd_ok
    add x1, x1, #FD_ENTRY_SIZE
    add x0, x0, #1
    cmp x0, #FD_MAX
    b.lo .Lffd_loop
    mov x0, #-1
.Lffd_ok:
    ret

// ABI: NUL-terminated path in x0. Returns pointer past "/disk/" in x0 or 0 if unprefixed. Clobbers x1 and NZCV.
.Lparse_disk_prefix:
    ldrb w1, [x0, #0]
    cmp w1, #'/'
    b.ne .Lnot_disk
    ldrb w1, [x0, #1]
    cmp w1, #'d'
    b.ne .Lnot_disk
    ldrb w1, [x0, #2]
    cmp w1, #'i'
    b.ne .Lnot_disk
    ldrb w1, [x0, #3]
    cmp w1, #'s'
    b.ne .Lnot_disk
    ldrb w1, [x0, #4]
    cmp w1, #'k'
    b.ne .Lnot_disk
    ldrb w1, [x0, #5]
    cmp w1, #'/'
    b.ne .Lnot_disk
    add x0, x0, #6
    ret
.Lnot_disk:
    mov x0, #0
    ret

// ABI: Image at x0, size in x1, arena_base in x2, arena_end in x3, allow_elf in w4. Returns entry VA (or 0) in x0 and highest loaded VA (or 0) in x1. Clobbers x0–x16 and NZCV.
.Lload_into_arena:
    cbz x0, .Lload_arena_fail
    cbz x1, .Lload_arena_fail
    sub x5, x3, #0x10, lsl #12
    cmp x2, x5
    b.hs .Lload_arena_fail
    cbz w4, .Lload_flat_blob
    cmp x1, #4
    b.lo .Lload_flat_blob
    ldr w6, [x0]
    movz w7, #0x457f
    movk w7, #0x464c, lsl #16
    cmp w6, w7
    b.ne .Lload_flat_blob
    mov x3, x5
    b elf64_load_in_arena

.Lload_flat_blob:
    sub x6, x5, x2
    mov x7, #USER_CODE_MAX
    cmp x6, x7
    csel x6, x6, x7, lo
    cmp x1, x6
    b.hi .Lload_arena_fail

    mov x6, x2
    add x7, x2, x1
.Lcopy_blob_loop:
    ldrb w8, [x0], #1
    strb w8, [x6], #1
    cmp x6, x7
    b.lo .Lcopy_blob_loop

    mrs x8, ctr_el0
    ubfx x9, x8, #16, #4 // DminLine
    and x8, x8, #15      // IminLine
    mov x10, #4
    lsl x9, x10, x9
    lsl x8, x10, x8
    mov x6, x2
.Lblob_dc_clean:
    dc cvau, x6
    add x6, x6, x9
    cmp x6, x7
    b.lo .Lblob_dc_clean
    dsb ish
    mov x6, x2
.Lblob_ic_inval:
    ic ivau, x6
    add x6, x6, x8
    cmp x6, x7
    b.lo .Lblob_ic_inval
    dsb ish
    isb
    mov x0, x2
    mov x1, x7
    ret
.Lload_arena_fail:
    mov x0, #0
    mov x1, #0
    ret

// ABI: Arena mask in w0, highest loaded VA in x1. Releases unused middle slots when mask == 0x0f; returns retained mask in w0. Clobbers x0–x3 and NZCV.
.Ltrim_fg_arena:
    cmp w0, #0x0f
    b.ne .Ltrim_fg_ret
    mov w2, #0
    movz x3, #0x4028, lsl #16
    cmp x1, x3
    b.hi .Ltrim_check_slot2
    orr w2, w2, #0x02
.Ltrim_check_slot2:
    movz x3, #0x4030, lsl #16
    cmp x1, x3
    b.hi .Ltrim_do_free
    orr w2, w2, #0x04
.Ltrim_do_free:
    cbz w2, .Ltrim_fg_ret
    stp x19, x30, [sp, #-16]!
    bic w19, w0, w2
    mov w0, w2
    bl sched_free_arena_mask
    mov w0, w19
    ldp x19, x30, [sp], #16
.Ltrim_fg_ret:
    ret

.global user_exec_image
.type user_exec_image, %function

// ABI: Image at x0 of size x1. Returns exit code or -1 in x0. Clobbers caller-saved registers and NZCV.
user_exec_image:
    mov w2, #1
    b .Luser_exec_fg
.size user_exec_image, . - user_exec_image

.global user_exec_blob
.type user_exec_blob, %function

// ABI: Code pointer in x0, size in x1; returns exit code in x0 or -1. Clobbers caller-saved registers and NZCV.
user_exec_blob:
    mov w2, #0
.Luser_exec_fg:
    cbz x0, .Lfg_invalid
    cbz x1, .Lfg_invalid
    stp x19, x20, [sp, #-64]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    str x30, [sp, #48]
    mov x19, x0
    mov x20, x1
    mov w21, w2
    mov w0, #0
    bl sched_alloc_arena
    cbz x0, .Lfg_fail_pop
    mov x22, x0
    mov x23, x1
    mov w24, w2
    mov x0, x19
    mov x1, x20
    mov x2, x22
    mov x3, x23
    mov w4, w21
    bl .Lload_into_arena
    cbz x0, .Lfg_free_fail
    mov x19, x0
    mov w0, w24
    bl .Ltrim_fg_arena
    mov w24, w0
    mrs x3, tpidr_el1
    stp x22, x23, [x3, #TCB_ARENA_BASE]
    str w24, [x3, #TCB_ARENA_MASK]
    mov x0, x19
    sub x1, x23, #0x1, lsl #12
    bl user_exec
    b .Lfg_ret
.Lfg_free_fail:
    mov w0, w24
    bl sched_free_arena_mask
.Lfg_fail_pop:
    mov x0, #-1
.Lfg_ret:
    ldr x30, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #64
    ret
.Lfg_invalid:
    mov x0, #-1
    ret
.size user_exec_blob, . - user_exec_blob

.global user_spawn_image
.type user_spawn_image, %function

// ABI: Name in x0, image at x1, size in x2, spawn_flags in w3. Returns task ID (4..7) or -1 in x0. Preserves DAIF and callee-saved registers.
user_spawn_image:
    cbz x0, .Lbg_invalid
    cbz x1, .Lbg_invalid
    cbz x2, .Lbg_invalid
    stp x19, x20, [sp, #-64]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x30, [sp, #48]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov w22, w3
    mov w0, #1
    bl sched_alloc_arena
    cbz x0, .Lbg_fail
    mov x23, x0
    mov x24, x1
    mov w25, w2
    mov x0, x20
    mov x1, x21
    mov x2, x23
    mov x3, x24
    mov w4, #1
    bl .Lload_into_arena
    cbz x0, .Lbg_free_arena
    mov x2, x0
    mov x0, x19
    adr x1, .Luser_bg_entry
    mov x3, x23
    mov x4, x24
    mov w5, w25
    mrs x6, tpidr_el1
    mov w7, w22
    bl sched_spawn_user
    tbnz x0, #63, .Lbg_free_arena
    b .Lbg_ret
.Lbg_free_arena:
    mov w0, w25
    bl sched_free_arena_mask
.Lbg_fail:
    mov x0, #-1
.Lbg_ret:
    ldp x25, x30, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #64
    ret
.Lbg_invalid:
    mov x0, #-1
    ret
.size user_spawn_image, . - user_spawn_image

.type .Luser_bg_entry, %function

// ABI: Entry VA in x0. Runs EL0t image on current background TCB and returns exit code in x0.
.Luser_bg_entry:
    mrs x2, tpidr_el1
    ldr x1, [x2, #TCB_ARENA_END]
    sub x1, x1, #0x1, lsl #12
    b user_exec
.size .Luser_bg_entry, . - .Luser_bg_entry

.global user_exec_disk
.type user_exec_disk, %function

// ABI: Disk filename in x0, bg_mode in w1, spawn_flags in w2. Returns exit code / PID, -1 on missing/err, or -2 on non-exec.
user_exec_disk:
    stp x19, x20, [sp, #-144]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x30, [sp, #64]
    mov x19, x0
    mov w20, w1
    mov w21, w2

    bl diskfs_lookup
    tbnz x0, #63, .Led_err
    mov x22, x0
    add x1, sp, #80
    bl diskfs_get_entry
    cmp x0, #1
    b.ne .Led_err
    ldr w3, [sp, #112]
    tbz w3, #1, .Led_not_exec
    ldr w23, [sp, #124]
    cbz w23, .Led_not_exec
    movz x3, #2, lsl #16
    cmp x23, x3
    b.hi .Led_not_exec

    mov w0, w20
    bl sched_alloc_arena
    cbz x0, .Led_err
    mov x24, x0
    mov x25, x1
    mov w26, w2

    sub x27, x25, #0x30, lsl #12
    mov x0, x22
    mov x1, #0
    mov x2, x27
    mov x3, x23
    bl diskfs_read
    cmp x0, x23
    b.ne .Led_free_err

    mov x0, x27
    mov x1, x23
    mov x2, x24
    sub x3, x25, #0x20, lsl #12
    mov w4, #1
    bl .Lload_into_arena
    mov x22, x0
    str x1, [sp, #80]

    add x1, x23, #63
    bic x1, x1, #63
    add x1, x27, x1
    mov x2, x27
.Led_wipe_stage:
    stp xzr, xzr, [x2, #0]
    stp xzr, xzr, [x2, #16]
    stp xzr, xzr, [x2, #32]
    stp xzr, xzr, [x2, #48]
    add x2, x2, #64
    cmp x2, x1
    b.lo .Led_wipe_stage
    mrs x3, ctr_el0
    ubfx x3, x3, #16, #4
    mov x4, #4
    lsl x3, x4, x3
    mov x2, x27
.Led_wipe_dc:
    dc cvau, x2
    add x2, x2, x3
    cmp x2, x1
    b.lo .Led_wipe_dc
    dsb ish

    cbz x22, .Led_free_not_exec
    cbnz w20, .Led_spawn_bg
    mov w0, w26
    ldr x1, [sp, #80]
    bl .Ltrim_fg_arena
    mov w26, w0
    mrs x3, tpidr_el1
    stp x24, x25, [x3, #TCB_ARENA_BASE]
    str w26, [x3, #TCB_ARENA_MASK]
    mov x0, x22
    sub x1, x25, #0x1, lsl #12
    bl user_exec
    b .Led_ret

.Led_spawn_bg:
    mov x0, x19
    adr x1, .Luser_bg_entry
    mov x2, x22
    mov x3, x24
    mov x4, x25
    mov w5, w26
    mrs x6, tpidr_el1
    mov w7, w21
    bl sched_spawn_user
    tbnz x0, #63, .Led_free_err
    b .Led_ret

.Led_free_not_exec:
    mov w0, w26
    bl sched_free_arena_mask
.Led_not_exec:
    mov x0, #-2
    b .Led_ret
.Led_free_err:
    mov w0, w26
    bl sched_free_arena_mask
.Led_err:
    mov x0, #-1
.Led_ret:
    ldp x27, x30, [sp, #64]
    ldp x25, x26, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #144
    ret
.size user_exec_disk, . - user_exec_disk

.global user_run_demo
.type user_run_demo, %function

// ABI: Mode in x0 (0 = hello.bin, 1 = fault.bin); returns exit code in x0. Clobbers caller-saved registers and NZCV.
user_run_demo:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cbnz x0, .Lselect_fault
    adrp x0, .Ldemo_hello_name
    add x0, x0, :lo12:.Ldemo_hello_name
    b .Ldemo_lookup
.Lselect_fault:
    adrp x0, .Ldemo_fault_name
    add x0, x0, :lo12:.Ldemo_fault_name
.Ldemo_lookup:
    bl ramfs_lookup
    cbz x0, .Ldemo_missing
    ldp x0, x1, [x0, #8]
    bl user_exec_blob
    ldp x29, x30, [sp], #16
    ret
.Ldemo_missing:
    mov x0, #-1
    ldp x29, x30, [sp], #16
    ret
.size user_run_demo, . - user_run_demo

.section .rodata, "a"
.Ldemo_hello_name:
    .asciz "hello.bin"
.Ldemo_fault_name:
    .asciz "fault.bin"
