.equ SHELL_CAPACITY,  544
.equ HISTORY_SLOTS,   16
.equ HISTORY_STRIDE,  128
.equ REDIR_BUF_MAX,   4096
.equ TCB_EXIT_CODE,   72
.equ TCB_ARENA_BASE,  80
.equ TCB_IS_USER,     96
.equ TCB_PARENT,      104
.equ TCB_SPAWN_FLAGS, 212

.section .data, "aw"
.balign 8
.global shell_fg_pid
shell_fg_pid:
    .quad -1

.section .bss, "aw", @nobits
.balign 8
shell_buf:
    .skip SHELL_CAPACITY
.balign 8
history_head:
    .quad 0
history_count:
    .quad 0
redir_in_pos:
    .quad 0
redir_in_len:
    .quad 0
redir_out_len:
    .quad 0
redir_out_sec:
    .quad 0
redir_out_name:
    .quad 0
redir_out_mode:
    .word 0
.balign 16
history_ring:
    .skip (HISTORY_SLOTS * HISTORY_STRIDE)
.balign 16
shell_sector_buf:
    .skip 512
.balign 16
shell_redir_in_buf:
    .skip REDIR_BUF_MAX
.balign 16
shell_redir_out_buf:
    .skip REDIR_BUF_MAX
.balign 8
top_prev_ticks:
    .quad 0, 0, 0, 0

.section .text, "ax"

.macro puts_label label
    adrp x0, \label
    add x0, x0, :lo12:\label
    bl uart_puts
.endm

.global shell_readline
.type shell_readline, %function

// ABI: Buffer in x0, capacity in x1; returns length in x0. Clobbers x0–x5 and NZCV.
shell_readline:
    cbnz x1, .Lread_start
    mov x0, #0
    ret
.Lread_start:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    mov x19, x0
    sub x20, x1, #1
    mov x21, #0
    mov w22, #0
    adrp x2, history_count
    ldr x23, [x2, :lo12:history_count]

.Lread_byte:
    bl uart_getc
    cbz w22, .Lread_normal
    cmp w22, #1
    b.eq .Lread_esc
    cmp w0, #'A'
    b.eq .Lhist_up
    cmp w0, #'B'
    b.eq .Lhist_down
    cmp w0, #0x40
    b.lo .Lread_byte
    mov w22, #0
    b .Lread_byte

.Lread_esc:
    cmp w0, #'['
    b.eq .Lread_csi
    cmp w0, #'O'
    b.eq .Lread_csi
    mov w22, #0
    b .Lread_byte
.Lread_csi:
    mov w22, #2
    b .Lread_byte

.Lhist_up:
    mov w22, #0
    cbz x23, .Lread_byte
    sub x23, x23, #1
    b .Lhist_load

.Lhist_down:
    mov w22, #0
    adrp x2, history_count
    ldr x2, [x2, :lo12:history_count]
    cmp x23, x2
    b.hs .Lread_byte
    add x23, x23, #1
    cmp x23, x2
    b.lo .Lhist_load
    bl .Lerase_current_line
    b .Lread_byte

.Lhist_load:
    bl .Lerase_current_line
    adrp x2, history_head
    ldr x3, [x2, :lo12:history_head]
    adrp x2, history_count
    ldr x4, [x2, :lo12:history_count]
    sub x3, x3, x4
    add x3, x3, x23
    and x3, x3, #(HISTORY_SLOTS - 1)
    adrp x24, history_ring
    add x24, x24, :lo12:history_ring
    add x24, x24, x3, lsl #7
.Lhist_copy_echo:
    cmp x21, x20
    b.hs .Lread_byte
    ldrb w0, [x24, x21]
    cbz w0, .Lread_byte
    strb w0, [x19, x21]
    add x21, x21, #1
    bl uart_putc
    b .Lhist_copy_echo

.Lread_normal:
    cmp w0, #0x1b
    b.ne .Lnot_esc
    mov w22, #1
    b .Lread_byte
.Lnot_esc:
    cmp w0, #13
    b.eq .Lread_enter
    cmp w0, #10
    b.eq .Lread_enter
    cmp w0, #8
    b.eq .Lread_erase
    cmp w0, #0x7f
    b.eq .Lread_erase
    cmp w0, #3
    b.eq .Lread_cancel
    cmp w0, #9
    b.eq .Lread_append
    cmp w0, #0x20
    b.lo .Lread_byte
    cmp w0, #0x7e
    b.hi .Lread_byte
.Lread_append:
    cmp x21, x20
    b.hs .Lread_byte
    strb w0, [x19, x21]
    add x21, x21, #1
    bl uart_putc
    b .Lread_byte
.Lread_erase:
    cbz x21, .Lread_byte
    sub x21, x21, #1
    puts_label .Lerase
    b .Lread_byte
.Lread_cancel:
    puts_label .Lcancel
    mov x21, #0
    b .Lread_done
.Lread_enter:
    mov w0, #10
    bl uart_putc
    strb wzr, [x19, x21]
    mov x0, x19
    bl .Lhistory_record
.Lread_done:
    strb wzr, [x19, x21]
    mov x0, x21
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #64
    ret
.size shell_readline, . - shell_readline

// ABI: Erases x21 echoed bytes on UART and resets x21 to 0. Clobbers x0–x3 and NZCV.
.Lerase_current_line:
    stp x29, x30, [sp, #-16]!
.Lerase_loop:
    cbz x21, .Lerase_done
    sub x21, x21, #1
    puts_label .Lerase
    b .Lerase_loop
.Lerase_done:
    strb wzr, [x19]
    ldp x29, x30, [sp], #16
    ret

// ABI: NUL-terminated line in x0. Appends non-empty non-duplicate entry to history_ring. Clobbers x0–x6 and NZCV.
.Lhistory_record:
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    bl skip_spaces
    ldrb w1, [x0]
    cbz w1, .Lhist_rec_done
    mov x19, x0

    adrp x1, history_head
    ldr x20, [x1, :lo12:history_head]
    adrp x1, history_count
    ldr x2, [x1, :lo12:history_count]
    cbz x2, .Lhist_store

    sub x3, x20, #1
    and x3, x3, #(HISTORY_SLOTS - 1)
    adrp x4, history_ring
    add x4, x4, :lo12:history_ring
    add x1, x4, x3, lsl #7
    mov x0, x19
    mov w5, #(HISTORY_STRIDE - 1)
.Lhist_dup_cmp:
    ldrb w2, [x0], #1
    ldrb w3, [x1], #1
    cmp w2, w3
    b.ne .Lhist_store
    cbz w2, .Lhist_rec_done
    subs w5, w5, #1
    b.ne .Lhist_dup_cmp
    ldrb w3, [x1]
    cbz w3, .Lhist_rec_done

.Lhist_store:
    adrp x4, history_ring
    add x4, x4, :lo12:history_ring
    add x4, x4, x20, lsl #7
    mov x0, x19
    mov w5, #(HISTORY_STRIDE - 1)
.Lhist_copy_in:
    ldrb w2, [x0], #1
    cbz w2, .Lhist_nul
    strb w2, [x4], #1
    subs w5, w5, #1
    b.ne .Lhist_copy_in
.Lhist_nul:
    strb wzr, [x4]
    add x20, x20, #1
    and x20, x20, #(HISTORY_SLOTS - 1)
    adrp x1, history_head
    str x20, [x1, :lo12:history_head]
    adrp x1, history_count
    ldr x2, [x1, :lo12:history_count]
    cmp x2, #HISTORY_SLOTS
    b.hs .Lhist_rec_done
    add x2, x2, #1
    str x2, [x1, :lo12:history_count]
.Lhist_rec_done:
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret

// ABI: Byte in w0. Captures redirected stdout into shell_redir_out_buf. Clobbers x0–x3 and NZCV.
.Lshell_putc_hook:
    adrp x1, redir_out_len
    add x1, x1, :lo12:redir_out_len
    ldr x2, [x1]
    cmp x2, #REDIR_BUF_MAX
    b.hs .Lputc_hook_done
    adrp x3, shell_redir_out_buf
    add x3, x3, :lo12:shell_redir_out_buf
    and w0, w0, #0xff
    strb w0, [x3, x2]
    add x2, x2, #1
    str x2, [x1]
.Lputc_hook_done:
    ret

// ABI: Returns redirected stdin byte in w0 (or '\n' at EOF). Clobbers x0–x3 and NZCV.
.Lshell_getc_hook:
    adrp x1, redir_in_pos
    add x1, x1, :lo12:redir_in_pos
    ldp x2, x3, [x1]
    cmp x2, x3
    b.hs .Lgetc_hook_eof
    adrp x0, shell_redir_in_buf
    add x0, x0, :lo12:shell_redir_in_buf
    ldrb w0, [x0, x2]
    add x2, x2, #1
    str x2, [x1]
    ret
.Lgetc_hook_eof:
    mov w0, #10
    ret

// ABI: Resets UART I/O hooks and discards any pending '>' capture without flushing. Clobbers x0.
.Lredir_abort:
    adrp x0, io_putc_hook
    str xzr, [x0, :lo12:io_putc_hook]
    adrp x0, io_getc_hook
    str xzr, [x0, :lo12:io_getc_hook]
    adrp x0, io_hook_tcb
    str xzr, [x0, :lo12:io_hook_tcb]
    adrp x0, redir_out_mode
    str wzr, [x0, :lo12:redir_out_mode]
    adrp x0, redir_out_len
    str xzr, [x0, :lo12:redir_out_len]
    ret

// ABI: Resets UART I/O hooks and flushes pending '>' capture if active. Clobbers caller-saved registers and NZCV.
.Lredir_finish:
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    adrp x0, io_putc_hook
    str xzr, [x0, :lo12:io_putc_hook]
    adrp x0, io_getc_hook
    str xzr, [x0, :lo12:io_getc_hook]
    adrp x0, io_hook_tcb
    str xzr, [x0, :lo12:io_hook_tcb]
    adrp x0, redir_out_mode
    add x0, x0, :lo12:redir_out_mode
    ldr w19, [x0]
    str wzr, [x0]
    cbz w19, .Lredir_fin_done

    adrp x0, redir_out_len
    ldr x20, [x0, :lo12:redir_out_len]
    cmp w19, #1
    b.ne .Lredir_flush_disk

    adrp x1, shell_sector_buf
    add x1, x1, :lo12:shell_sector_buf
    mov x2, x1
    add x3, x1, #512
.Lredir_zero_sec:
    stp xzr, xzr, [x2], #16
    cmp x2, x3
    b.lo .Lredir_zero_sec
    mov x2, #512
    cmp x20, x2
    csel x2, x20, x2, lo
    adrp x3, shell_redir_out_buf
    add x3, x3, :lo12:shell_redir_out_buf
    mov x4, x1
.Lredir_copy_sec:
    cbz x2, .Lredir_write_sec
    ldrb w5, [x3], #1
    strb w5, [x4], #1
    sub x2, x2, #1
    b .Lredir_copy_sec
.Lredir_write_sec:
    adrp x0, redir_out_sec
    ldr x0, [x0, :lo12:redir_out_sec]
    bl blk_write_sector
    cbz x0, .Lredir_fin_done
    puts_label .Lredir_write_err
    b .Lredir_fin_done

.Lredir_flush_disk:
    adrp x0, redir_out_name
    ldr x0, [x0, :lo12:redir_out_name]
    mov x1, #0
    bl diskfs_create
    tbnz x0, #63, .Lredir_disk_err
    cbz x20, .Lredir_fin_done
    mov x1, #0
    adrp x2, shell_redir_out_buf
    add x2, x2, :lo12:shell_redir_out_buf
    mov x3, x20
    bl diskfs_write
    tbnz x0, #63, .Lredir_disk_err
    b .Lredir_fin_done
.Lredir_disk_err:
    puts_label .Lredir_write_err
.Lredir_fin_done:
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret

// ABI: String in x0. Checks "sector:" prefix; returns pointer after "sector:" or 0. Clobbers x1 and NZCV.
.Lmatch_sector_prefix:
    ldrb w1, [x0, #0]
    cmp w1, #'s'
    b.ne .Lno_sec_pfx
    ldrb w1, [x0, #1]
    cmp w1, #'e'
    b.ne .Lno_sec_pfx
    ldrb w1, [x0, #2]
    cmp w1, #'c'
    b.ne .Lno_sec_pfx
    ldrb w1, [x0, #3]
    cmp w1, #'t'
    b.ne .Lno_sec_pfx
    ldrb w1, [x0, #4]
    cmp w1, #'o'
    b.ne .Lno_sec_pfx
    ldrb w1, [x0, #5]
    cmp w1, #'r'
    b.ne .Lno_sec_pfx
    ldrb w1, [x0, #6]
    cmp w1, #':'
    b.ne .Lno_sec_pfx
    add x0, x0, #7
    ret
.Lno_sec_pfx:
    mov x0, #0
    ret

// ABI: String in x0. Checks "/disk/" prefix; returns pointer after "/disk/" or 0. Clobbers x1 and NZCV.
.Lmatch_disk_prefix:
    ldrb w1, [x0, #0]
    cmp w1, #'/'
    b.ne .Lno_dsk_pfx
    ldrb w1, [x0, #1]
    cmp w1, #'d'
    b.ne .Lno_dsk_pfx
    ldrb w1, [x0, #2]
    cmp w1, #'i'
    b.ne .Lno_dsk_pfx
    ldrb w1, [x0, #3]
    cmp w1, #'s'
    b.ne .Lno_dsk_pfx
    ldrb w1, [x0, #4]
    cmp w1, #'k'
    b.ne .Lno_dsk_pfx
    ldrb w1, [x0, #5]
    cmp w1, #'/'
    b.ne .Lno_dsk_pfx
    add x0, x0, #6
    ret
.Lno_dsk_pfx:
    mov x0, #0
    ret

// ABI: Parses '<' and '>' redirections in shell_buf (x0), activates hooks. Returns 0 on success or -1 on error (already printed). Clobbers caller-saved registers and NZCV.
.Lsetup_redirections:
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov x19, x0
    mov x20, #0 // in_target
    mov x21, #0 // out_target
    mov x22, x0

.Lredir_scan:
    ldrb w1, [x22]
    cbz w1, .Lredir_trim_cmd
    cmp w1, #'<'
    b.eq .Lredir_found_op
    cmp w1, #'>'
    b.eq .Lredir_found_op
    add x22, x22, #1
    b .Lredir_scan

.Lredir_found_op:
    mov w23, w1
    strb wzr, [x22], #1
.Lredir_parse_target:
    mov x0, x22
    bl skip_spaces
    mov x22, x0
    ldrb w1, [x22]
    cbz w1, .Lredir_syntax_err
    cmp w1, #'<'
    b.eq .Lredir_syntax_err
    cmp w1, #'>'
    b.eq .Lredir_syntax_err
    mov x2, x22
.Lredir_tok_end:
    ldrb w1, [x2]
    cbz w1, .Lredir_tok_done
    cmp w1, #' '
    b.eq .Lredir_tok_done
    cmp w1, #9
    b.eq .Lredir_tok_done
    cmp w1, #'<'
    b.eq .Lredir_tok_done
    cmp w1, #'>'
    b.eq .Lredir_tok_done
    add x2, x2, #1
    b .Lredir_tok_end
.Lredir_tok_done:
    cmp w23, #'<'
    csel x20, x22, x20, eq
    csel x21, x22, x21, ne
    cbz w1, .Lredir_trim_cmd
    strb wzr, [x2], #1
    cmp w1, #'<'
    b.eq .Lredir_chained_op
    cmp w1, #'>'
    b.eq .Lredir_chained_op
    mov x22, x2
    b .Lredir_scan
.Lredir_chained_op:
    mov w23, w1
    mov x22, x2
    b .Lredir_parse_target

.Lredir_trim_cmd:
    mov x0, x19
    mov x1, x19
.Ltrim_find_end:
    ldrb w2, [x1]
    cbz w2, .Ltrim_back
    add x1, x1, #1
    b .Ltrim_find_end
.Ltrim_back:
    cmp x1, x0
    b.ls .Lredir_apply_in
    sub x2, x1, #1
    ldrb w3, [x2]
    cmp w3, #' '
    b.eq .Ltrim_chop
    cmp w3, #9
    b.ne .Lredir_apply_in
.Ltrim_chop:
    strb wzr, [x2]
    mov x1, x2
    b .Ltrim_back

.Lredir_apply_in:
    cbz x20, .Lredir_apply_out
    mov x0, x20
    bl .Lmatch_sector_prefix
    cbnz x0, .Lredir_in_sec
    mov x0, x20
    bl .Lmatch_disk_prefix
    cbnz x0, .Lredir_in_disk

    mov x0, x20
    bl ramfs_lookup
    cbz x0, .Lredir_in_missing
    ldp x1, x2, [x0, #8]
    mov x3, #REDIR_BUF_MAX
    cmp x2, x3
    csel x2, x2, x3, lo
    adrp x3, shell_redir_in_buf
    add x3, x3, :lo12:shell_redir_in_buf
    mov x4, x2
.Lredir_in_ramfs_cp:
    cbz x4, .Lredir_in_activate
    ldrb w5, [x1], #1
    strb w5, [x3], #1
    sub x4, x4, #1
    b .Lredir_in_ramfs_cp

.Lredir_in_sec:
    bl parse_u64
    cbz x1, .Lredir_syntax_err
    adrp x1, shell_redir_in_buf
    add x1, x1, :lo12:shell_redir_in_buf
    bl blk_read_sector
    cbnz x0, .Lredir_in_io_err
    adrp x1, shell_redir_in_buf
    add x1, x1, :lo12:shell_redir_in_buf
    mov x2, #0
.Lredir_sec_len:
    cmp x2, #512
    b.hs .Lredir_in_activate
    ldrb w3, [x1, x2]
    cbz w3, .Lredir_in_activate
    add x2, x2, #1
    b .Lredir_sec_len

.Lredir_in_disk:
    bl diskfs_lookup
    tbnz x0, #63, .Lredir_in_missing
    mov x1, #0
    adrp x2, shell_redir_in_buf
    add x2, x2, :lo12:shell_redir_in_buf
    mov x3, #REDIR_BUF_MAX
    bl diskfs_read
    tbnz x0, #63, .Lredir_in_io_err
    mov x2, x0

.Lredir_in_activate:
    adrp x0, redir_in_pos
    add x0, x0, :lo12:redir_in_pos
    stp xzr, x2, [x0]
    mrs x1, tpidr_el1
    adrp x0, io_hook_tcb
    str x1, [x0, :lo12:io_hook_tcb]
    adrp x1, .Lshell_getc_hook
    add x1, x1, :lo12:.Lshell_getc_hook
    adrp x0, io_getc_hook
    str x1, [x0, :lo12:io_getc_hook]

.Lredir_apply_out:
    cbz x21, .Lredir_setup_ok
    mov x0, x21
    bl .Lmatch_sector_prefix
    cbnz x0, .Lredir_out_sec
    mov x0, x21
    bl .Lmatch_disk_prefix
    cbz x0, .Lredir_syntax_err
    ldrb w1, [x0]
    cbz w1, .Lredir_syntax_err
    adrp x1, redir_out_name
    str x0, [x1, :lo12:redir_out_name]
    mov w2, #2
    b .Lredir_out_activate

.Lredir_out_sec:
    bl parse_u64
    cbz x1, .Lredir_syntax_err
    adrp x1, redir_out_sec
    str x0, [x1, :lo12:redir_out_sec]
    mov w2, #1

.Lredir_out_activate:
    adrp x0, redir_out_mode
    str w2, [x0, :lo12:redir_out_mode]
    adrp x0, redir_out_len
    str xzr, [x0, :lo12:redir_out_len]
    mrs x1, tpidr_el1
    adrp x0, io_hook_tcb
    str x1, [x0, :lo12:io_hook_tcb]
    adrp x1, .Lshell_putc_hook
    add x1, x1, :lo12:.Lshell_putc_hook
    adrp x0, io_putc_hook
    str x1, [x0, :lo12:io_putc_hook]

.Lredir_setup_ok:
    mov x0, #0
    b .Lredir_setup_ret

.Lredir_syntax_err:
    bl .Lredir_abort
    puts_label .Lredir_usage_err
    b .Lredir_setup_fail
.Lredir_in_missing:
    puts_label .Lredir_missing_err
    b .Lredir_setup_fail
.Lredir_in_io_err:
    puts_label .Lredir_read_err
.Lredir_setup_fail:
    mov x0, #-1
.Lredir_setup_ret:
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret

.macro match_command name
    mov x0, x19
    adrp x1, .Lname_\name
    add x1, x1, :lo12:.Lname_\name
    bl strcmp
    cbz w0, .Lcmd_\name
.endm

.global shell_run
.type shell_run, %function

// ABI: Takes no arguments and never returns.
shell_run:
    mov x0, #-1
    adrp x1, shell_fg_pid
    add x1, x1, :lo12:shell_fg_pid
    stlr x0, [x1]
.Lprompt:
    puts_label .Lprompt_text
    adrp x0, shell_buf
    add x0, x0, :lo12:shell_buf
    mov x1, #SHELL_CAPACITY
    bl shell_readline
    adrp x0, shell_buf
    add x0, x0, :lo12:shell_buf
    bl skip_spaces
    ldrb w1, [x0]
    cbz w1, .Lprompt

    adrp x0, shell_buf
    add x0, x0, :lo12:shell_buf
    bl .Lsetup_redirections
    cbnz x0, .Lprompt

    adrp x0, shell_buf
    add x0, x0, :lo12:shell_buf
    bl skip_spaces
    mov x19, x0
    ldrb w1, [x0]
    cbz w1, .Lcmd_done
.Lscan_token:
    cmp w1, #' '
    b.eq .Lsplit_token
    cmp w1, #9
    b.eq .Lsplit_token
    ldrb w1, [x0, #1]!
    cbnz w1, .Lscan_token
    b .Ldispatch
.Lsplit_token:
    strb wzr, [x0], #1
    bl skip_spaces
.Ldispatch:
    mov x20, x0
    match_command help
    match_command version
    match_command info
    match_command cpuinfo
    match_command mmu
    match_command ticks
    match_command uptime
    match_command tasks
    match_command top
    match_command yield
    match_command wait
    match_command jobs
    match_command fg
    match_command kill
    match_command ls
    match_command diskls
    match_command cat
    match_command write
    match_command rm
    match_command mkfs
    match_command exec
    match_command user
    match_command blkinfo
    match_command blkread
    match_command blkwrite
    match_command peek
    match_command brk
    match_command reboot
    match_command halt

    bl .Lredir_abort
    puts_label .Lunknown
    mov x0, x19
    bl uart_puts
    puts_label .Lhint
    b .Lprompt

.Lcmd_done:
    bl .Lredir_finish
    b .Lprompt

.Lcmd_help:
    puts_label .Lhelp_text
    b .Lcmd_done

.Lcmd_version:
    puts_label .Lversion_text
    b .Lcmd_done

.Lcmd_info:
    puts_label .Linfo_el
    mrs x0, CurrentEL
    lsr x0, x0, #2
    bl uart_putdec
    puts_label .Lmpidr
    mrs x0, mpidr_el1
    bl uart_puthex
    puts_label .Lvbar
    mrs x0, vbar_el1
    bl uart_puthex
    puts_label .Lcntfrq
    mrs x0, cntfrq_el0
    bl uart_putdec
    puts_label .Lhz_daif
    mrs x0, daif
    bl uart_puthex
    b .Lnewline

.Lcmd_cpuinfo:
    bl .Lprint_cpuinfo
    b .Lcmd_done

.Lcmd_mmu:
    puts_label .Lsctlr
    mrs x19, sctlr_el1
    mov x0, x19
    bl uart_puthex
    puts_label .Lttbr0
    mrs x0, ttbr0_el1
    bl uart_puthex
    puts_label .Ltcr
    mrs x0, tcr_el1
    bl uart_puthex
    puts_label .Lmair
    mrs x0, mair_el1
    bl uart_puthex
    tst x19, #1
    adrp x0, .Lmmu_enabled
    add x0, x0, :lo12:.Lmmu_enabled
    adrp x1, .Lmmu_disabled
    add x1, x1, :lo12:.Lmmu_disabled
    csel x0, x0, x1, ne
    bl uart_puts
    b .Lcmd_done

.Lcmd_ticks:
    puts_label .Lticks_text
    bl timer_get_ticks
    bl uart_putdec
    b .Lnewline

.Lcmd_uptime:
    puts_label .Luptime_text
    bl timer_get_ticks
    mov x19, x0
    mov x1, #100
    udiv x0, x19, x1
    msub x20, x0, x1, x19
    bl uart_putdec
    mov w0, #'.'
    bl uart_putc
    cmp x20, #10
    b.hs .Lcentis
    mov w0, #'0'
    bl uart_putc
.Lcentis:
    mov x0, x20
    bl uart_putdec
    puts_label .Lseconds_suffix
    mov x0, x19
    bl uart_putdec
    puts_label .Lticks_suffix
    b .Lcmd_done

.Lcmd_yield:
    bl sched_yield
    puts_label .Lyield_text
    b .Lcmd_done

.Lcmd_mkfs:
    bl diskfs_format
    cbnz x0, .Lmkfs_err
    puts_label .Lmkfs_ok
    b .Lcmd_done
.Lmkfs_err:
    bl .Lredir_abort
    puts_label .Lmkfs_fail
    b .Lcmd_done

.Lcmd_ls:
    ldrb w0, [x20]
    cbz w0, .Lls_ramfs
    mov x0, x20
    adrp x1, .Larg_disk
    add x1, x1, :lo12:.Larg_disk
    bl strcmp
    cbz w0, .Lcmd_diskls
    mov x0, x20
    adrp x1, .Larg_disk_slash
    add x1, x1, :lo12:.Larg_disk_slash
    bl strcmp
    cbz w0, .Lcmd_diskls
    bl .Lredir_abort
    puts_label .Lls_not_found
    b .Lcmd_done

.Lls_ramfs:
    puts_label .Lls_header
    mov x19, #0
.Lls_row:
    mov x0, x19
    bl ramfs_get_entry
    cbz x0, .Lcmd_done
    mov x20, x0
    ldr x1, [x20, #24]
    cmp x1, #1
    adrp x0, .Ltype_exec
    add x0, x0, :lo12:.Ltype_exec
    adrp x2, .Ltype_file
    add x2, x2, :lo12:.Ltype_file
    csel x0, x0, x2, eq
    bl uart_puts
    ldr x0, [x20, #16]
    bl .Lput_task_number
    ldr x0, [x20, #0]
    bl uart_puts
    mov w0, #10
    bl uart_putc
    add x19, x19, #1
    b .Lls_row

.Lcmd_diskls:
    mov x0, #0
    bl diskfs_list
    tbnz x0, #63, .Ldisk_unfmt
    puts_label .Lls_header
    sub sp, sp, #64
    mov x19, #0
.Ldiskls_loop:
    mov x0, x19
    mov x1, sp
    bl diskfs_get_entry
    cmp x0, #1
    b.ne .Ldiskls_next
    ldr w1, [sp, #0x20]
    tst w1, #2
    adrp x0, .Ltype_exec
    add x0, x0, :lo12:.Ltype_exec
    adrp x2, .Ltype_file
    add x2, x2, :lo12:.Ltype_file
    csel x0, x0, x2, ne
    bl uart_puts
    ldr w0, [sp, #0x2c]
    bl .Lput_task_number
    mov x0, sp
    bl uart_puts
    mov w0, #10
    bl uart_putc
.Ldiskls_next:
    add x19, x19, #1
    cmp x19, #16
    b.lo .Ldiskls_loop
    add sp, sp, #64
    b .Lcmd_done

.Ldisk_unfmt:
    bl .Lredir_abort
    puts_label .Ldiskfs_unfmt_text
    b .Lcmd_done

.Lcmd_cat:
    ldrb w0, [x20]
    cbz w0, .Lcat_usage
    mov x0, x20
    bl .Lmatch_disk_prefix
    cbnz x0, .Lcat_disk
    mov x0, x20
    bl ramfs_lookup
    cbz x0, .Lcat_not_found
    ldp x19, x20, [x0, #8]
    mov w21, #10
.Lcat_loop:
    cbz x20, .Lcat_done
    ldrb w21, [x19], #1
    mov w0, w21
    bl uart_putc
    sub x20, x20, #1
    b .Lcat_loop
.Lcat_done:
    cmp w21, #10
    b.ne .Lnewline
    b .Lcmd_done

.Lcat_disk:
    mov x19, x0
    bl diskfs_init
    cbz x0, .Ldisk_unfmt
    mov x0, x19
    bl diskfs_lookup
    tbnz x0, #63, .Lcat_not_found
    mov x19, x0
    mov x20, #0
    mov w21, #10
.Lcat_disk_chunk:
    mov x0, x19
    mov x1, x20
    adrp x2, shell_sector_buf
    add x2, x2, :lo12:shell_sector_buf
    mov x3, #512
    bl diskfs_read
    tbnz x0, #63, .Lcat_not_found
    cbz x0, .Lcat_done
    add x20, x20, x0
    mov x22, x0
    adrp x23, shell_sector_buf
    add x23, x23, :lo12:shell_sector_buf
.Lcat_disk_emit:
    ldrb w21, [x23], #1
    mov w0, w21
    bl uart_putc
    subs x22, x22, #1
    b.ne .Lcat_disk_emit
    b .Lcat_disk_chunk

.Lcat_usage:
    bl .Lredir_abort
    puts_label .Lcat_usage_text
    b .Lcmd_done
.Lcat_not_found:
    bl .Lredir_abort
    puts_label .Lcat_not_found_text
    b .Lcmd_done

.Lcmd_write:
    ldrb w0, [x20]
    cbz w0, .Lwrite_usage
    mov x19, x20
.Lwrite_find_sep:
    ldrb w1, [x20]
    cbz w1, .Lwrite_usage
    cmp w1, #' '
    b.eq .Lwrite_split
    cmp w1, #9
    b.eq .Lwrite_split
    add x20, x20, #1
    b .Lwrite_find_sep
.Lwrite_split:
    strb wzr, [x20], #1
    mov x0, x20
    bl skip_spaces
    mov x20, x0
    ldrb w1, [x20]
    cbz w1, .Lwrite_usage
    mov x0, x19
    bl .Lmatch_disk_prefix
    cbz x0, .Lwrite_usage
    mov x21, x0
    bl diskfs_init
    cbz x0, .Ldisk_unfmt
    mov x0, x21
    mov x1, #0
    bl diskfs_create
    tbnz x0, #63, .Lwrite_err
    mov x21, x0
    mov x22, #0
.Lwrite_strlen:
    ldrb w1, [x20, x22]
    cbz w1, .Lwrite_do
    add x22, x22, #1
    b .Lwrite_strlen
.Lwrite_do:
    mov x0, x21
    mov x1, #0
    mov x2, x20
    mov x3, x22
    bl diskfs_write
    tbnz x0, #63, .Lwrite_err
    puts_label .Lwrite_ok_prefix
    mov x0, x22
    bl uart_putdec
    puts_label .Lwrite_ok_mid
    mov x0, x19
    bl uart_puts
    puts_label .Lblk_period
    b .Lcmd_done
.Lwrite_usage:
    bl .Lredir_abort
    puts_label .Lwrite_usage_text
    b .Lcmd_done
.Lwrite_err:
    bl .Lredir_abort
    puts_label .Lwrite_err_text
    b .Lcmd_done

.Lcmd_rm:
    ldrb w0, [x20]
    cbz w0, .Lrm_usage
    mov x0, x20
    bl .Lmatch_disk_prefix
    cbz x0, .Lrm_bad_path
    mov x19, x0
    bl diskfs_init
    cbz x0, .Ldisk_unfmt
    mov x0, x19
    bl diskfs_unlink
    tbnz x0, #63, .Lrm_missing
    puts_label .Lrm_ok_prefix
    mov x0, x20
    bl uart_puts
    puts_label .Lblk_period
    b .Lcmd_done
.Lrm_usage:
    bl .Lredir_abort
    puts_label .Lrm_usage_text
    b .Lcmd_done
.Lrm_bad_path:
    bl .Lredir_abort
    puts_label .Lrm_ro_text
    b .Lcmd_done
.Lrm_missing:
    bl .Lredir_abort
    puts_label .Lrm_not_found_text
    b .Lcmd_done

.Lcmd_exec:
    ldrb w0, [x20]
    cbz w0, .Lexec_usage
    mov x1, x20
.Lexec_end_scan:
    ldrb w2, [x1]
    cbz w2, .Lexec_check_amp
    add x1, x1, #1
    b .Lexec_end_scan
.Lexec_check_amp:
    mov w21, #0
    cmp x1, x20
    b.ls .Lexec_usage
    sub x2, x1, #1
    ldrb w3, [x2]
    cmp w3, #'&'
    b.ne .Lexec_trim_arg
    mov w21, #1
    strb wzr, [x2]
    mov x1, x2
.Lexec_trim_arg:
    cmp x1, x20
    b.ls .Lexec_check_empty
    sub x2, x1, #1
    ldrb w3, [x2]
    cmp w3, #' '
    b.eq .Lexec_chop_sp
    cmp w3, #9
    b.ne .Lexec_check_empty
.Lexec_chop_sp:
    strb wzr, [x2]
    mov x1, x2
    b .Lexec_trim_arg
.Lexec_check_empty:
    ldrb w0, [x20]
    cbz w0, .Lexec_usage

    mov x0, x20
    bl .Lmatch_disk_prefix
    cbnz x0, .Lexec_disk_path

    mov x0, x20
    bl ramfs_lookup
    cbz x0, .Lexec_not_found
    ldr x1, [x0, #24]
    cmp x1, #1
    b.ne .Lexec_not_exec
    cbnz w21, .Lexec_ramfs_bg
    ldp x0, x1, [x0, #8]
    adrp x2, shell_fg_pid
    add x2, x2, :lo12:shell_fg_pid
    stlr xzr, [x2]
    bl user_exec_image
    mov x19, x0
    mov x2, #-1
    adrp x3, shell_fg_pid
    add x3, x3, :lo12:shell_fg_pid
    stlr x2, [x3]
    bl .Lredir_finish
    b .Lexec_report_fg

.Lexec_ramfs_bg:
    ldp x1, x2, [x0, #8]
    mov x0, x20
    mov w3, #1
    bl user_spawn_image
    tbnz x0, #63, .Lexec_spawn_err
    mov x19, x0
    bl .Lredir_finish
    b .Lexec_report_bg

.Lexec_disk_path:
    cbnz w21, .Lexec_disk_call
    adrp x2, shell_fg_pid
    add x2, x2, :lo12:shell_fg_pid
    stlr xzr, [x2]
.Lexec_disk_call:
    mov w1, w21
    mov w2, #1
    bl user_exec_disk
    cbnz w21, .Lexec_disk_after
    mov x2, #-1
    adrp x3, shell_fg_pid
    add x3, x3, :lo12:shell_fg_pid
    stlr x2, [x3]
.Lexec_disk_after:
    cmn x0, #2
    b.eq .Lexec_not_exec
    cbnz w21, .Lexec_disk_bg_done
    mov x19, x0
    cmn x19, #1
    b.ne .Lexec_disk_fg_ok
    bl diskfs_init
    cbz x0, .Ldisk_unfmt
    mov x0, x20
    bl .Lmatch_disk_prefix
    bl diskfs_lookup
    tbnz x0, #63, .Lexec_not_found
.Lexec_disk_fg_ok:
    bl .Lredir_finish
    b .Lexec_report_fg
.Lexec_disk_bg_done:
    tbnz x0, #63, .Lexec_not_found
    mov x19, x0
    bl .Lredir_finish
.Lexec_report_bg:
    sub sp, sp, #32
    mov x0, sp
    adrp x1, .Lexec_bg_started
    add x1, x1, :lo12:.Lexec_bg_started
.Lcopy_bg_pfx:
    ldrb w2, [x1], #1
    cbz w2, .Lappend_bg_id
    strb w2, [x0], #1
    b .Lcopy_bg_pfx
.Lappend_bg_id:
    add w2, w19, #'0'
    strb w2, [x0], #1
    mov w2, #10
    strb w2, [x0], #1
    strb wzr, [x0]
    mov x0, sp
    bl uart_puts
    add sp, sp, #32
    b .Lcmd_done

.Lexec_report_fg:
    puts_label .Lexec_exited
    cmp x19, #0
    b.ge .Lexec_print_code
    mov w0, #'-'
    bl uart_putc
    neg x19, x19
.Lexec_print_code:
    mov x0, x19
    bl uart_putdec
    b .Lnewline
.Lexec_usage:
    bl .Lredir_abort
    puts_label .Lexec_usage_text
    b .Lcmd_done
.Lexec_not_found:
    bl .Lredir_abort
    puts_label .Lexec_not_found_text
    b .Lcmd_done
.Lexec_not_exec:
    bl .Lredir_abort
    puts_label .Lexec_not_exec_text
    b .Lcmd_done
.Lexec_spawn_err:
    bl .Lredir_abort
    puts_label .Lexec_spawn_fail_text
    b .Lcmd_done

.Lcmd_wait:
    sub sp, sp, #16
    ldrb w0, [x20]
    cbnz w0, .Lwait_specific
    mov w21, #0
.Lwait_all_loop:
    mov x0, #-1
    mov x1, sp
    mov w2, #0
    bl sched_wait
    tbnz x0, #63, .Lwait_all_done
    mov w21, #1
    mov x19, x0
    ldr x22, [sp]
    bl .Lprint_reaped_job
    b .Lwait_all_loop
.Lwait_all_done:
    add sp, sp, #16
    cbnz w21, .Lcmd_done
    puts_label .Lwait_none_text
    b .Lcmd_done

.Lwait_specific:
    mov x0, x20
    bl parse_u64
    cbz x1, .Lwait_bad_arg
    mov x1, sp
    mov w2, #0
    bl sched_wait
    tbnz x0, #63, .Lwait_bad_id
    mov x19, x0
    ldr x22, [sp]
    add sp, sp, #16
    bl .Lprint_reaped_job
    b .Lcmd_done
.Lwait_bad_arg:
    add sp, sp, #16
    bl .Lredir_abort
    puts_label .Lwait_usage_text
    b .Lcmd_done
.Lwait_bad_id:
    add sp, sp, #16
    bl .Lredir_abort
    puts_label .Lwait_none_text
    b .Lcmd_done

.Lcmd_jobs:
    mov x19, #4
    mov w25, #0
.Ljobs_loop:
    mov x0, x19
    bl sched_get_tcb
    mov x20, x0
    mrs x24, daif
    msr daifset, #2
    isb
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_lock
    ldr x21, [x20, #8]
    ldr x22, [x20, #40]
    ldr x23, [x20, #TCB_ARENA_BASE]
    ldr x1, [x20, #TCB_PARENT]
    ldr w2, [x20, #TCB_SPAWN_FLAGS]
    ldr x3, [x20, #TCB_EXIT_CODE]
    stp x1, x3, [sp, #-16]!
    str w2, [sp, #-16]!
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_unlock
    ldr w2, [sp], #16
    ldp x1, x26, [sp], #16
    msr daif, x24
    isb

    cbz x21, .Ljobs_next
    mrs x3, tpidr_el1
    cmp x1, x3
    b.ne .Ljobs_next
    and w2, w2, #3
    cmp w2, #1
    b.ne .Ljobs_next

    cbnz w25, .Ljobs_row
    mov w25, #1
    puts_label .Ljobs_header
.Ljobs_row:
    mov x0, x19
    bl uart_putdec
    cmp x21, #2
    adrp x0, .Ltask_running
    add x0, x0, :lo12:.Ltask_running
    adrp x1, .Ltask_ready
    add x1, x1, :lo12:.Ltask_ready
    csel x0, x0, x1, eq
    cmp x21, #3
    adrp x1, .Ltask_sleeping
    add x1, x1, :lo12:.Ltask_sleeping
    csel x0, x1, x0, eq
    cmp x21, #4
    adrp x1, .Ltask_zombie
    add x1, x1, :lo12:.Ltask_zombie
    csel x0, x1, x0, eq
    bl uart_puts
    mov x0, x23
    bl .Lput_hex32
    puts_label .Ljobs_gap
    mov x0, x22
    bl uart_puts
    cmp x21, #4
    b.ne .Ljobs_eol
    puts_label .Ljobs_exit_pfx
    mov x0, x26
    cmp x0, #0
    b.ge .Ljobs_exit_dec
    mov w0, #'-'
    bl uart_putc
    neg x0, x26
.Ljobs_exit_dec:
    bl uart_putdec
    mov w0, #')'
    bl uart_putc
.Ljobs_eol:
    mov w0, #10
    bl uart_putc
.Ljobs_next:
    add x19, x19, #1
    cmp x19, #8
    b.lo .Ljobs_loop
    cbnz w25, .Lcmd_done
    puts_label .Ljobs_none_text
    b .Lcmd_done

.Lcmd_fg:
    ldrb w0, [x20]
    cbz w0, .Lfg_find_recent
    mov x0, x20
    bl parse_u64
    cbz x1, .Lfg_usage
    cmp x0, #4
    b.lo .Lfg_usage
    cmp x0, #8
    b.hs .Lfg_usage
    mov x19, x0
    b .Lfg_verify

.Lfg_find_recent:
    mov x19, #7
.Lfg_scan:
    mov x0, x19
    bl sched_get_tcb
    mov x20, x0
    mrs x24, daif
    msr daifset, #2
    isb
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_lock
    ldr x1, [x20, #8]
    ldr x2, [x20, #TCB_PARENT]
    ldr w3, [x20, #TCB_SPAWN_FLAGS]
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_unlock
    msr daif, x24
    isb
    cbz x1, .Lfg_scan_next
    mrs x4, tpidr_el1
    cmp x2, x4
    b.ne .Lfg_scan_next
    and w3, w3, #3
    cmp w3, #1
    b.eq .Lfg_attach
.Lfg_scan_next:
    sub x19, x19, #1
    cmp x19, #4
    b.ge .Lfg_scan
    b .Lfg_none

.Lfg_verify:
    mov x0, x19
    bl sched_get_tcb
    mov x20, x0
    mrs x24, daif
    msr daifset, #2
    isb
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_lock
    ldr x1, [x20, #8]
    ldr x2, [x20, #TCB_PARENT]
    ldr w3, [x20, #TCB_SPAWN_FLAGS]
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_unlock
    msr daif, x24
    isb
    cbz x1, .Lfg_none
    mrs x4, tpidr_el1
    cmp x2, x4
    b.ne .Lfg_none
    and w3, w3, #3
    cmp w3, #1
    b.ne .Lfg_none

.Lfg_attach:
    adrp x0, shell_fg_pid
    add x0, x0, :lo12:shell_fg_pid
    stlr x19, [x0]
    sub sp, sp, #16
    mov x0, x19
    mov x1, sp
    mov w2, #0
    bl sched_wait
    mov x21, x0
    ldr x22, [sp], #16
    mov x2, #-1
    adrp x3, shell_fg_pid
    add x3, x3, :lo12:shell_fg_pid
    stlr x2, [x3]
    tbnz x21, #63, .Lfg_none
    mov x19, x21
    bl .Lprint_reaped_job
    b .Lcmd_done
.Lfg_usage:
    bl .Lredir_abort
    puts_label .Lfg_usage_text
    b .Lcmd_done
.Lfg_none:
    bl .Lredir_abort
    puts_label .Lfg_none_text
    b .Lcmd_done

.Lcmd_kill:
    ldrb w0, [x20]
    cbz w0, .Lkill_usage
    mov x0, x20
    bl parse_u64
    cbz x1, .Lkill_usage
    mov x19, x0
.Lkill_arg_scan:
    ldrb w1, [x20]
    cbz w1, .Lkill_default_sig
    cmp w1, #' '
    b.eq .Lkill_sig_tok
    cmp w1, #9
    b.eq .Lkill_sig_tok
    add x20, x20, #1
    b .Lkill_arg_scan
.Lkill_sig_tok:
    mov x0, x20
    bl skip_spaces
    mov x20, x0
    ldrb w1, [x20]
    cbz w1, .Lkill_default_sig
    mov x0, x20
    adrp x1, .Lsig_int_str
    add x1, x1, :lo12:.Lsig_int_str
    bl strcmp
    cbz w0, .Lkill_sig_int
    mov x0, x20
    adrp x1, .Lsig_sigint_str
    add x1, x1, :lo12:.Lsig_sigint_str
    bl strcmp
    cbz w0, .Lkill_sig_int
    mov x0, x20
    adrp x1, .Lsig_kill_str
    add x1, x1, :lo12:.Lsig_kill_str
    bl strcmp
    cbz w0, .Lkill_sig_kill
    mov x0, x20
    adrp x1, .Lsig_sigkill_str
    add x1, x1, :lo12:.Lsig_sigkill_str
    bl strcmp
    cbz w0, .Lkill_sig_kill
    mov x0, x20
    adrp x1, .Lsig_pipe_str
    add x1, x1, :lo12:.Lsig_pipe_str
    bl strcmp
    cbz w0, .Lkill_sig_pipe
    mov x0, x20
    adrp x1, .Lsig_sigpipe_str
    add x1, x1, :lo12:.Lsig_sigpipe_str
    bl strcmp
    cbz w0, .Lkill_sig_pipe
    mov x0, x20
    adrp x1, .Lsig_term_str
    add x1, x1, :lo12:.Lsig_term_str
    bl strcmp
    cbz w0, .Lkill_sig_term
    mov x0, x20
    adrp x1, .Lsig_sigterm_str
    add x1, x1, :lo12:.Lsig_sigterm_str
    bl strcmp
    cbz w0, .Lkill_sig_term
    mov x0, x20
    bl parse_u64
    cbz x1, .Lkill_err
    mov x21, x0
    b .Lkill_send
.Lkill_sig_int:
    mov x21, #2
    b .Lkill_send
.Lkill_sig_kill:
    mov x21, #9
    b .Lkill_send
.Lkill_sig_pipe:
    mov x21, #13
    b .Lkill_send
.Lkill_default_sig:
.Lkill_sig_term:
    mov x21, #15
.Lkill_send:
    cmp x19, #4
    b.lo .Lkill_err
    mov x0, x19
    mov x1, x21
    bl sched_send_signal
    tbnz x0, #63, .Lkill_err
    puts_label .Lkill_ok_pfx
    mov x0, x21
    bl uart_putdec
    puts_label .Lkill_ok_mid
    mov x0, x19
    bl uart_putdec
    puts_label .Lblk_period
    b .Lcmd_done
.Lkill_usage:
    bl .Lredir_abort
    puts_label .Lkill_usage_text
    b .Lcmd_done
.Lkill_err:
    bl .Lredir_abort
    puts_label .Lkill_err_text
    b .Lcmd_done

// ABI: Reaped ID in x19, signed exit status in x22. Clobbers caller-saved registers and NZCV.
.Lprint_reaped_job:
    stp x29, x30, [sp, #-16]!
    puts_label .Lwait_job_prefix
    mov x0, x19
    bl uart_putdec
    puts_label .Lwait_job_mid
    mov x0, x22
    cmp x0, #0
    b.ge .Lwait_job_dec
    mov w0, #'-'
    bl uart_putc
    neg x0, x22
.Lwait_job_dec:
    bl uart_putdec
    mov w0, #10
    bl uart_putc
    ldp x29, x30, [sp], #16
    ret

.Lcmd_user:
    ldrb w0, [x20]
    cbnz w0, .Luser_check_fault
    adrp x2, shell_fg_pid
    add x2, x2, :lo12:shell_fg_pid
    stlr xzr, [x2]
    mov x0, #0
    bl user_run_demo
    mov x19, x0
    mov x2, #-1
    adrp x3, shell_fg_pid
    add x3, x3, :lo12:shell_fg_pid
    stlr x2, [x3]
    puts_label .Luser_exited
    mov x0, x19
    bl uart_putdec
    b .Lnewline
.Luser_check_fault:
    mov x0, x20
    adrp x1, .Larg_fault
    add x1, x1, :lo12:.Larg_fault
    bl strcmp
    cbnz w0, .Luser_usage
    puts_label .Luser_fault_start
    mov x0, #1
    bl user_run_demo
    puts_label .Luser_fault_done
    b .Lcmd_done
.Luser_usage:
    bl .Lredir_abort
    puts_label .Luser_usage_text
    b .Lcmd_done

.Lcmd_tasks:
    bl .Lprint_tasks
    b .Lcmd_done

.Lcmd_top:
    mov x19, #0
    adrp x20, top_prev_ticks
    add x20, x20, :lo12:top_prev_ticks
.Ltop_seed:
    mov x0, x19
    bl timer_get_core_ticks
    str x0, [x20, x19, lsl #3]
    add x19, x19, #1
    cmp x19, #4
    b.lo .Ltop_seed

.Ltop_frame:
    puts_label .Ltop_clear
    puts_label .Ltop_hdr_prefix
    bl timer_get_ticks
    mov x1, #100
    udiv x0, x0, x1
    bl uart_putdec
    puts_label .Ltop_hdr_mid
    bl smp_online_count
    bl uart_putdec
    puts_label .Ltop_hdr_suffix

    puts_label .Ltop_cpu_hdr
    mov x19, #0
    adrp x20, top_prev_ticks
    add x20, x20, :lo12:top_prev_ticks
.Ltop_cpu_row:
    mov x0, x19
    bl uart_putdec
    puts_label .Lcpu_gap
    orr x0, x19, #0x80000000
    bl uart_puthex
    mov x0, x19
    bl smp_is_online
    cbz w0, .Ltop_cpu_off
    puts_label .Lcpu_online_text
    b .Ltop_cpu_nums
.Ltop_cpu_off:
    puts_label .Lcpu_offline_text
.Ltop_cpu_nums:
    mov x0, x19
    bl timer_get_core_ticks
    mov x21, x0
    ldr x22, [x20, x19, lsl #3]
    str x21, [x20, x19, lsl #3]
    bl .Lput_task_number
    subs x0, x21, x22
    csel x0, x0, xzr, hs
    lsl x0, x0, #1
    bl .Lput_task_number
    mov x0, x19
    bl smp_get_sgi_count
    bl uart_putdec
    mov w0, #10
    bl uart_putc
    add x19, x19, #1
    cmp x19, #4
    b.lo .Ltop_cpu_row

    puts_label .Ltop_arena_prefix
    bl sched_get_arena_mask
    mov w1, #0
    and w2, w0, #1
    add w1, w1, w2
    ubfx w2, w0, #1, #1
    add w1, w1, w2
    ubfx w2, w0, #2, #1
    add w1, w1, w2
    ubfx w2, w0, #3, #1
    add w0, w1, w2
    bl uart_putdec
    puts_label .Ltop_arena_mid

    sub sp, sp, #32
    mov x0, sp
    bl diskfs_list
    tbnz x0, #63, .Ltop_disk_unfmt
    puts_label .Ltop_disk_mounted
    ldr x0, [sp, #16]
    bl uart_putdec
    puts_label .Ltop_disk_files
    ldr x0, [sp, #8]
    bl uart_putdec
    mov w0, #'/'
    bl uart_putc
    ldr x0, [sp, #0]
    bl uart_putdec
    puts_label .Ltop_disk_secs
    add sp, sp, #32
    b .Ltop_tasks

.Ltop_disk_unfmt:
    mov x0, sp
    bl blk_get_info
    add sp, sp, #32
    cbz w0, .Ltop_disk_abs
    puts_label .Ltop_disk_raw
    b .Ltop_tasks
.Ltop_disk_abs:
    puts_label .Ltop_disk_none

.Ltop_tasks:
    bl .Lprint_top_tasks
    mov w19, #50
.Ltop_poll:
    bl uart_try_getc
    cmp x0, #'q'
    b.eq .Ltop_exit
    cmp x0, #'Q'
    b.eq .Ltop_exit
    cmp x0, #3
    b.eq .Ltop_exit
    mov x0, #1
    bl sched_sleep
    subs w19, w19, #1
    b.ne .Ltop_poll
    b .Ltop_frame

.Ltop_exit:
    mov w0, #10
    bl uart_putc
    b .Lcmd_done

.Lcmd_blkinfo:
    sub sp, sp, #32
    mov x0, sp
    bl blk_get_info
    ldp x19, x20, [sp]
    ldp w21, w22, [sp, #16]
    add sp, sp, #32
    cbz w0, .Lblk_absent
    puts_label .Lblk_mmio
    mov x0, x19
    bl uart_puthex
    puts_label .Lblk_version
    mov w0, w21
    bl uart_putdec
    puts_label .Lblk_capacity
    mov x0, x20
    bl uart_putdec
    puts_label .Lblk_sectors
    lsr x0, x20, #1
    bl uart_putdec
    puts_label .Lblk_kib
    adrp x0, .Lblk_rw
    add x0, x0, :lo12:.Lblk_rw
    adrp x1, .Lblk_ro
    add x1, x1, :lo12:.Lblk_ro
    cmp w22, #0
    csel x0, x0, x1, eq
    bl uart_puts
    b .Lcmd_done
.Lblk_absent:
    bl .Lredir_abort
    puts_label .Lblk_missing
    b .Lcmd_done

.Lcmd_blkread:
    mov w21, #0
    b .Lblk_args
.Lcmd_blkwrite:
    mov w21, #1
.Lblk_args:
    mov x0, x20
    bl parse_u64
    cbz x1, .Lblk_bad_args
    mov x19, x0
.Lblk_arg_end:
    ldrb w1, [x20]
    cbz w1, .Lblk_text
    cmp w1, #' '
    b.eq .Lblk_text
    cmp w1, #9
    b.eq .Lblk_text
    add x20, x20, #1
    b .Lblk_arg_end
.Lblk_text:
    mov x0, x20
    bl skip_spaces
    mov x20, x0
    ldrb w2, [x20]
    adrp x22, shell_sector_buf
    add x22, x22, :lo12:shell_sector_buf
    cbnz w21, .Lblk_write
    cbnz w2, .Lblk_bad_args
    mov x0, x19
    mov x1, x22
    bl blk_read_sector
    cbnz x0, .Lblk_read_error
    mov x19, #0
.Lblk_dump:
    puts_label .Lblk_hex_prefix
    lsr w0, w19, #4
    add w0, w0, #'0'
    bl uart_putc
    and w0, w19, #15
    add w0, w0, #'0'
    bl uart_putc
    puts_label .Lseparator
    ldr x0, [x22, x19]
    bl uart_puthex
    mov w0, #10
    bl uart_putc
    add x19, x19, #8
    cmp x19, #64
    b.lo .Lblk_dump
    b .Lcmd_done
.Lblk_write:
    cbz w2, .Lblk_bad_args
    mov x1, x22
    add x2, x22, #512
.Lblk_zero:
    stp xzr, xzr, [x1], #16
    cmp x1, x2
    b.lo .Lblk_zero
    mov x1, x22
    sub x2, x2, #1
.Lblk_copy:
    ldrb w3, [x20], #1
    cbz w3, .Lblk_submit
    strb w3, [x1], #1
    cmp x1, x2
    b.lo .Lblk_copy
.Lblk_submit:
    mov x0, x19
    mov x1, x22
    bl blk_write_sector
    cbnz x0, .Lblk_write_error
    puts_label .Lblk_wrote
    mov x0, x19
    bl uart_putdec
    puts_label .Lblk_period
    b .Lcmd_done
.Lblk_bad_args:
    bl .Lredir_abort
    adrp x0, .Lblk_read_usage
    add x0, x0, :lo12:.Lblk_read_usage
    adrp x1, .Lblk_write_usage
    add x1, x1, :lo12:.Lblk_write_usage
    cmp w21, #0
    csel x0, x0, x1, eq
    bl uart_puts
    b .Lcmd_done
.Lblk_read_error:
    bl .Lredir_abort
    puts_label .Lblk_read_failed
    b .Lcmd_done
.Lblk_write_error:
    bl .Lredir_abort
    puts_label .Lblk_write_failed
    b .Lcmd_done

.Lcmd_peek:
    mov x0, x20
    bl parse_hex64
    cbz x1, .Lpeek_usage
    tst x0, #7
    b.ne .Lpeek_usage
    ldr x1, [x0]
    mov x19, x1
    bl uart_puthex
    puts_label .Lseparator
    mov x0, x19
    bl uart_puthex
.Lnewline:
    mov w0, #10
    bl uart_putc
    b .Lcmd_done
.Lpeek_usage:
    bl .Lredir_abort
    puts_label .Lusage
    b .Lcmd_done

.Lcmd_brk:
    bl .Lredir_abort
    puts_label .Lbrk_text
    brk #0x42
    b .Lcmd_done
.Lcmd_reboot:
    bl .Lredir_abort
    puts_label .Lreboot_text
    b psci_system_reset
.Lcmd_halt:
    bl .Lredir_abort
    puts_label .Lhalt_text
    b psci_system_off
.size shell_run, . - shell_run

// ABI: Prints per-CPU status table. Clobbers caller-saved registers and NZCV; preserves x19–x28.
.Lprint_cpuinfo:
    stp x19, x30, [sp, #-16]!
    puts_label .Lonline_count
    bl smp_online_count
    bl uart_putdec
    puts_label .Lcpu_header
    mov x19, #0
.Lcpu_row:
    mov x0, x19
    bl uart_putdec
    puts_label .Lcpu_gap
    orr x0, x19, #0x80000000
    bl uart_puthex
    mov x0, x19
    bl smp_is_online
    cbz w0, .Lcpu_offline
    puts_label .Lcpu_online_text
    b .Lcpu_ticks
.Lcpu_offline:
    puts_label .Lcpu_offline_text
.Lcpu_ticks:
    mov x0, x19
    bl timer_get_core_ticks
    bl .Lput_task_number
    mov x0, x19
    bl smp_get_sgi_count
    bl uart_putdec
    mov w0, #10
    bl uart_putc
    add x19, x19, #1
    cmp x19, #4
    b.lo .Lcpu_row
    ldp x19, x30, [sp], #16
    ret

// ABI: Prints tasks table (with MODE column when w0 != 0). Clobbers caller-saved registers and NZCV.
.Lprint_top_tasks:
    mov w0, #1
    b .Lprint_tasks_common
.Lprint_tasks:
    mov w0, #0
.Lprint_tasks_common:
    stp x19, x20, [sp, #-80]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #-16]!
    mov w28, w0
    cbnz w28, .Lpt_top_hdr
    puts_label .Ltasks_header
    b .Lpt_start
.Lpt_top_hdr:
    puts_label .Ltop_tasks_header
.Lpt_start:
    mov x19, #0
.Ltask_row:
    mov x0, x19
    bl sched_get_tcb
    mov x20, x0
    mrs x27, daif
    msr daifset, #2
    isb
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_lock
    ldr x21, [x20, #8]
    ldp x22, x23, [x20, #24]
    ldr x24, [x20, #40]
    ldp w25, w26, [x20, #48]
    ldr x1, [x20, #TCB_IS_USER]
    ldr w2, [x20, #TCB_SPAWN_FLAGS]
    orr x1, x1, x2
    stp x1, xzr, [sp, #-16]!
    adrp x0, sched_lock
    add x0, x0, :lo12:sched_lock
    bl spin_unlock
    ldr x1, [sp], #16
    msr daif, x27
    isb
    cbz x21, .Lnext_task
    mov x27, x1
    mov x0, x19
    bl uart_putdec
    cbz w28, .Lpt_state
    cbnz x27, .Lpt_mode_el0
    puts_label .Lmode_el1
    b .Lpt_state
.Lpt_mode_el0:
    puts_label .Lmode_el0
.Lpt_state:
    cmp x21, #2
    adrp x0, .Ltask_running
    add x0, x0, :lo12:.Ltask_running
    adrp x1, .Ltask_ready
    add x1, x1, :lo12:.Ltask_ready
    csel x0, x0, x1, eq
    cmp x21, #3
    adrp x1, .Ltask_sleeping
    add x1, x1, :lo12:.Ltask_sleeping
    csel x0, x1, x0, eq
    cmp x21, #4
    adrp x1, .Ltask_zombie
    add x1, x1, :lo12:.Ltask_zombie
    csel x0, x1, x0, eq
    bl uart_puts
    mov w0, w26
    bl uart_putdec
    puts_label .Lcpu_gap
    tbnz w25, #31, .Lany_affinity
    mov w0, w25
    bl uart_putdec
    puts_label .Lpinned_gap
    b .Ltask_counts
.Lany_affinity:
    puts_label .Ltask_any
.Ltask_counts:
    mov x0, x22
    bl .Lput_task_number
    mov x0, x23
    bl .Lput_task_number
    mov x0, x24
    bl uart_puts
    mov w0, #10
    bl uart_putc
.Lnext_task:
    add x19, x19, #1
    cmp x19, #8
    b.lo .Ltask_row

    puts_label .Lhits_header
    puts_label .Lworker_a
    adrp x0, worker_a_cpu_hits
    add x0, x0, :lo12:worker_a_cpu_hits
    bl .Lput_cpu_hits
    puts_label .Lworker_b
    adrp x0, worker_b_cpu_hits
    add x0, x0, :lo12:worker_b_cpu_hits
    bl .Lput_cpu_hits
    ldp x29, x30, [sp], #16
    ldp x27, x28, [sp, #64]
    ldp x25, x26, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #80
    ret

// ABI: Four per-CPU counters at x0. Clobbers caller-saved registers and NZCV.
.Lput_cpu_hits:
    stp x19, x30, [sp, #-32]!
    str x20, [sp, #16]
    mov x19, x0
    add x20, x19, #32
.Lhit_count:
    ldr x0, [x19], #8
    bl .Lput_task_number
    cmp x19, x20
    b.lo .Lhit_count
    ldr x20, [sp, #16]
    ldp x19, x30, [sp], #32
    mov w0, #10
    b uart_putc

// ABI: 32-bit value in w0. Prints "0xXXXXXXXX". Clobbers x0–x3 and NZCV.
.Lput_hex32:
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mov w19, w0
    mov w20, #8
    mov w0, #'0'
    bl uart_putc
    mov w0, #'x'
    bl uart_putc
.Lhex32_next:
    lsr w0, w19, #28
    lsl w19, w19, #4
    add w1, w0, #('A' - 10)
    add w2, w0, #'0'
    cmp w0, #10
    csel w0, w2, w1, lo
    bl uart_putc
    subs w20, w20, #1
    b.ne .Lhex32_next
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret

// ABI: Decimal value in x0. Clobbers x0–x4 and NZCV.
.Lput_task_number:
    stp x19, x30, [sp, #-16]!
    mov x19, #10
    mov x1, x0
    mov x2, #10
.Lcount_digits:
    sub x19, x19, #1
    udiv x1, x1, x2
    cbz x1, .Lprint_number
    cmp x19, #1
    b.hi .Lcount_digits
.Lprint_number:
    bl uart_putdec
.Lpad_number:
    mov w0, #' '
    bl uart_putc
    subs x19, x19, #1
    b.ne .Lpad_number
    ldp x19, x30, [sp], #16
    ret

.section .rodata, "a"
.Lprompt_text:    .asciz "talos> "
.Lerase:          .asciz "\b \b"
.Lcancel:         .asciz "^C\n"
.Lunknown:        .asciz "Unknown command: "
.Lhint:           .asciz " (type 'help')\n"
.Lname_help:      .asciz "help"
.Lname_version:   .asciz "version"
.Lname_info:      .asciz "info"
.Lname_cpuinfo:   .asciz "cpuinfo"
.Lname_mmu:       .asciz "mmu"
.Lname_ticks:     .asciz "ticks"
.Lname_uptime:    .asciz "uptime"
.Lname_tasks:     .asciz "tasks"
.Lname_top:       .asciz "top"
.Lname_yield:     .asciz "yield"
.Lname_wait:      .asciz "wait"
.Lname_jobs:      .asciz "jobs"
.Lname_fg:        .asciz "fg"
.Lname_kill:      .asciz "kill"
.Lname_ls:        .asciz "ls"
.Lname_diskls:    .asciz "diskls"
.Lname_cat:       .asciz "cat"
.Lname_write:     .asciz "write"
.Lname_rm:        .asciz "rm"
.Lname_mkfs:      .asciz "mkfs"
.Lname_exec:      .asciz "exec"
.Lname_user:      .asciz "user"
.Larg_fault:      .asciz "fault"
.Larg_disk:       .asciz "/disk"
.Larg_disk_slash: .asciz "/disk/"
.Lname_blkinfo:   .asciz "blkinfo"
.Lname_blkread:   .asciz "blkread"
.Lname_blkwrite:  .asciz "blkwrite"
.Lname_peek:      .asciz "peek"
.Lname_brk:       .asciz "brk"
.Lname_reboot:    .asciz "reboot"
.Lname_halt:      .asciz "halt"
.Lhelp_text:      .asciz "Commands: help, version, info, cpuinfo, mmu, ticks, uptime, tasks, top, yield, wait [id], jobs, fg [id], kill <pid> [sig], ls [/disk], diskls, cat <file>, write /disk/<file> <text>, rm /disk/<file>, mkfs, exec <file> [&], user [fault], blkinfo, blkread <sec>, blkwrite <sec> <text>, peek <hex_addr>, brk, reboot, halt (supports < and > redirection)\n"
.Lversion_text:   .asciz "Talos v1.2.1 (aarch64-virt) - Pure AArch64 Assembly Microkernel\nABI: v1.2 (21 syscalls, EL1 MMU 4KiB/39-bit, GICv2, 4-core SMP, VirtIO-Blk, TalosDiskFS, ELF64, Pipes, Signals)\n"
.Linfo_el:        .asciz "Talos v1.2.1 (aarch64-virt)\nCurrentEL: "
.Lmpidr:          .asciz "\nMPIDR_EL1: "
.Lvbar:           .asciz "\nVBAR_EL1 : "
.Lcntfrq:         .asciz "\nCNTFRQ   : "
.Lhz_daif:        .asciz " Hz\nDAIF     : "
.Lonline_count:   .asciz "Online CPUs: "
.Lcpu_header:     .asciz " / 4\nCPU  MPIDR               STATE    IRQ_TICKS  SGI_IPI\n"
.Lcpu_gap:        .asciz "    "
.Lcpu_online_text:  .asciz "  ONLINE   "
.Lcpu_offline_text: .asciz "  OFFLINE  "
.Lsctlr:          .asciz "SCTLR_EL1: "
.Lttbr0:          .asciz "\nTTBR0_EL1: "
.Ltcr:            .asciz "\nTCR_EL1  : "
.Lmair:           .asciz "\nMAIR_EL1 : "
.Lmmu_enabled:    .asciz "\nMMU State: ENABLED (4KiB granule, 39-bit VA, 2MiB blocks)\n"
.Lmmu_disabled:   .asciz "\nMMU State: DISABLED\n"
.Lticks_text:     .asciz "Ticks: "
.Luptime_text:    .asciz "Uptime: "
.Lseconds_suffix: .asciz "s ("
.Lticks_suffix:   .asciz " ticks)\n"
.Lseparator:      .asciz ": "
.Ltasks_header:     .asciz "ID  STATE     CPU  AFF   SWITCHES  TICKS     NAME\n"
.Ltop_tasks_header: .asciz "ID  MODE  STATE     CPU  AFF   SWITCHES  TICKS     NAME\n"
.Lmode_el1:       .asciz "   EL1h"
.Lmode_el0:       .asciz "   EL0t"
.Ltask_ready:     .asciz "   READY     "
.Ltask_running:   .asciz "   RUNNING   "
.Ltask_sleeping:  .asciz "   SLEEPING  "
.Ltask_zombie:    .asciz "   ZOMBIE    "
.Lpinned_gap:     .asciz "     "
.Ltask_any:       .asciz "ANY   "
.Lyield_text:     .asciz "Yielded CPU to scheduler.\n"
.Lls_header:      .asciz "TYPE  SIZE      NAME\n"
.Ltype_file:      .asciz "FILE  "
.Ltype_exec:      .asciz "EXEC  "
.Lls_not_found:        .asciz "ls: path not found\n"
.Ldiskfs_unfmt_text:   .asciz "diskfs: not formatted\n"
.Lmkfs_ok:             .asciz "Formatted TalosDiskFS v1 (16 max files).\n"
.Lmkfs_fail:           .asciz "mkfs: format failed\n"
.Lcat_usage_text:      .asciz "Usage: cat <filename>\n"
.Lcat_not_found_text:  .asciz "cat: file not found\n"
.Lwrite_usage_text:    .asciz "Usage: write /disk/<file> <text>\n"
.Lwrite_ok_prefix:     .asciz "Wrote "
.Lwrite_ok_mid:        .asciz " bytes to "
.Lwrite_err_text:      .asciz "write: failed\n"
.Lrm_usage_text:       .asciz "Usage: rm /disk/<file>\n"
.Lrm_ro_text:          .asciz "rm: read-only or invalid path\n"
.Lrm_not_found_text:   .asciz "rm: file not found\n"
.Lrm_ok_prefix:        .asciz "Removed "
.Lexec_usage_text:     .asciz "Usage: exec <filename> [&]\n"
.Lexec_not_found_text: .asciz "exec: file not found\n"
.Lexec_not_exec_text:  .asciz "exec: not an executable\n"
.Lexec_spawn_fail_text:.asciz "exec: background spawn failed\n"
.Lexec_bg_started:     .asciz "Spawned background task: "
.Lexec_exited:         .asciz "Exited with code: "
.Lwait_usage_text:     .asciz "Usage: wait [id]\n"
.Lwait_none_text:      .asciz "wait: no background tasks\n"
.Lwait_job_prefix:     .asciz "Task "
.Lwait_job_mid:        .asciz " exited with code: "
.Ljobs_header:         .asciz "PID  STATE     ARENA       NAME\n"
.Ljobs_gap:            .asciz "  "
.Ljobs_exit_pfx:       .asciz " (exit "
.Ljobs_none_text:      .asciz "jobs: no background jobs\n"
.Lfg_usage_text:       .asciz "Usage: fg [id]\n"
.Lfg_none_text:        .asciz "fg: no background job\n"
.Lkill_usage_text:     .asciz "Usage: kill <pid> [sig]\n"
.Lkill_err_text:       .asciz "kill: invalid pid or signal\n"
.Lkill_ok_pfx:         .asciz "Sent signal "
.Lkill_ok_mid:         .asciz " to task "
.Lsig_int_str:         .asciz "INT"
.Lsig_sigint_str:      .asciz "SIGINT"
.Lsig_kill_str:        .asciz "KILL"
.Lsig_sigkill_str:     .asciz "SIGKILL"
.Lsig_pipe_str:        .asciz "PIPE"
.Lsig_sigpipe_str:     .asciz "SIGPIPE"
.Lsig_term_str:        .asciz "TERM"
.Lsig_sigterm_str:     .asciz "SIGTERM"
.Luser_exited:    .asciz "EL0t user process exited with code: "
.Luser_fault_start: .asciz "Launching EL0t fault probe (reading kernel 0x40080000)...\n"
.Luser_fault_done:  .asciz "EL0t fault isolated; returned to shell.\n"
.Luser_usage_text:  .asciz "Usage: user [fault]\n"
.Lhits_header:    .asciz "WORKER    CPU0      CPU1      CPU2      CPU3\n"
.Lworker_a:       .asciz "worker-a  "
.Lworker_b:       .asciz "worker-b  "
.Lusage:          .asciz "Usage: peek <8-byte-aligned-hex-addr>\n"
.Lbrk_text:       .asciz "Triggering BRK #0x42...\n"
.Lreboot_text:    .asciz "Rebooting via PSCI SYSTEM_RESET...\n"
.Lhalt_text:      .asciz "Halting via PSCI SYSTEM_OFF...\n"
.Lblk_mmio:         .asciz "VirtIO-Blk MMIO: "
.Lblk_version:      .asciz "  Version: "
.Lblk_capacity:     .asciz "\nCapacity: "
.Lblk_sectors:      .asciz " sectors ("
.Lblk_kib:          .asciz " KiB)  Mode: "
.Lblk_rw:           .asciz "RW\n"
.Lblk_ro:           .asciz "RO\n"
.Lblk_missing:      .asciz "VirtIO-Blk: not attached\n"
.Lblk_hex_prefix:   .asciz "0x"
.Lblk_wrote:        .asciz "Wrote sector "
.Lblk_period:       .asciz ".\n"
.Lblk_read_usage:   .asciz "Usage: blkread <sec>\n"
.Lblk_write_usage:  .asciz "Usage: blkwrite <sec> <text>\n"
.Lblk_read_failed:  .asciz "blkread: read failed\n"
.Lblk_write_failed: .asciz "blkwrite: write failed\n"
.Lredir_usage_err:  .asciz "redir: invalid redirection target\n"
.Lredir_missing_err:.asciz "redir: input file not found\n"
.Lredir_read_err:   .asciz "redir: input read failed\n"
.Lredir_write_err:  .asciz "redir: output write failed\n"
.Ltop_clear:        .asciz "\x1b[2J\x1b[H"
.Ltop_hdr_prefix:   .asciz "Talos v1.2.1 top - uptime "
.Ltop_hdr_mid:      .asciz "s - online CPUs "
.Ltop_hdr_suffix:   .asciz "/4 (press 'q' to quit)\n"
.Ltop_cpu_hdr:      .asciz "CPU  MPIDR               STATE    IRQ_TICKS  TICKS/S    SGI_IPI\n"
.Ltop_arena_prefix: .asciz "EL0t Arena: "
.Ltop_arena_mid:    .asciz "/4 slots (512 KiB/slot)  |  DiskFS: "
.Ltop_disk_mounted: .asciz "MOUNTED ("
.Ltop_disk_files:   .asciz "/16 files, "
.Ltop_disk_secs:    .asciz " sectors)\n"
.Ltop_disk_raw:     .asciz "UNFORMATTED\n"
.Ltop_disk_none:    .asciz "ABSENT\n"
