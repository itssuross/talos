.section .bss, "aw", @nobits
.balign 4
uart_lock:
    .word 0
uart_rx_lock:
    .word 0
uart_rx_head:
    .word 0
uart_rx_tail:
    .word 0
uart_rx_count:
    .word 0
.balign 8
.global io_putc_hook
io_putc_hook:
    .quad 0
.global io_getc_hook
io_getc_hook:
    .quad 0
.global io_hook_tcb
io_hook_tcb:
    .quad 0
.balign 16
uart_rx_buf:
    .skip 256

.section .text, "ax"

.equ UART0_BASE,   0x09000000
.equ UART_DR,      0x00
.equ UART_FR,      0x18
.equ UART_IBRD,    0x24
.equ UART_FBRD,    0x28
.equ UART_LCR_H,   0x2c
.equ UART_CR,      0x30
.equ UART_IMSC,    0x38
.equ UART_RXFE,    4
.equ UART_TXFF,    5
.equ UART_RX_SIZE, 256
.equ UART_RX_MASK, 255

.global uart_init
.type uart_init, %function

// ABI: Clobbers x0 and x1.
uart_init:
    adrp x0, uart_rx_lock
    add x0, x0, :lo12:uart_rx_lock
    stp wzr, wzr, [x0, #0]
    stp wzr, wzr, [x0, #8]
    mov x0, #UART0_BASE
    str wzr, [x0, #UART_CR]
    str wzr, [x0, #UART_IMSC]
    mov w1, #13
    str w1, [x0, #UART_IBRD]
    mov w1, #1
    str w1, [x0, #UART_FBRD]
    mov w1, #0x70 // 8N1 with FIFOs enabled
    str w1, [x0, #UART_LCR_H]
    mov w1, #0x301 // UARTEN, TXE, RXE
    str w1, [x0, #UART_CR]
    ret
.size uart_init, . - uart_init

.global uart_putc
.type uart_putc, %function

// ABI: Byte in w0. Preserves DAIF; clobbers x0–x3 and NZCV.
uart_putc:
    adrp x1, io_putc_hook
    ldr x1, [x1, :lo12:io_putc_hook]
    cbz x1, .Luart_putc_hw
    adrp x2, io_hook_tcb
    ldr x2, [x2, :lo12:io_hook_tcb]
    mrs x3, tpidr_el1
    cmp x2, x3
    b.ne .Luart_putc_hw
    br x1
.Luart_putc_hw:
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mov w19, w0
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, uart_lock
    bl spin_lock
    mov w0, w19
    bl .Luart_putc_raw
    adr x0, uart_lock
    bl spin_unlock
    msr daif, x20
    isb
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.size uart_putc, . - uart_putc

// ABI: Byte in w0. Clobbers x0–x3 and NZCV.
.Luart_putc_raw:
    mov x1, #UART0_BASE
    and w0, w0, #0xff
    cmp w0, #10
    mov w2, #13
    csel w2, w2, w0, eq

.Ltx_wait:
    ldr w3, [x1, #UART_FR]
    tbnz w3, #UART_TXFF, .Ltx_wait
    str w2, [x1, #UART_DR]
    cmp w2, w0
    mov w2, w0
    b.ne .Ltx_wait
    ret

.global uart_getc
.type uart_getc, %function

// ABI: Returns a byte in w0. Clobbers x0–x3 and NZCV.
uart_getc:
    adrp x1, io_getc_hook
    ldr x1, [x1, :lo12:io_getc_hook]
    cbz x1, .Luart_getc_hw
    adrp x2, io_hook_tcb
    ldr x2, [x2, :lo12:io_hook_tcb]
    mrs x3, tpidr_el1
    cmp x2, x3
    b.ne .Luart_getc_hw
    br x1
.Luart_getc_hw:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
.Lrx_wait:
    bl uart_try_getc
    tbnz x0, #63, .Lrx_wait
    ldp x29, x30, [sp], #16
    ret
.size uart_getc, . - uart_getc

// ABI: Called with uart_rx_lock held and IRQs masked. Drains PL011 RX FIFO into uart_rx_buf (discarding overflow) and consumes 0x03 (clearing buffered bytes). Returns 1 if 0x03 seen, else 0 in x0. Clobbers x0–x7 and NZCV.
.Luart_drain_fg:
    mov x0, #0
    mov x1, #UART0_BASE
    adrp x2, uart_rx_count
    add x2, x2, :lo12:uart_rx_count
    adrp x3, uart_rx_tail
    add x3, x3, :lo12:uart_rx_tail
    adrp x4, uart_rx_buf
    add x4, x4, :lo12:uart_rx_buf
.Ldrain_fg_loop:
    ldr w5, [x1, #UART_FR]
    tbnz w5, #UART_RXFE, .Ldrain_fg_done
    ldr w5, [x1, #UART_DR]
    and w5, w5, #0xff
    cmp w5, #3
    b.eq .Ldrain_fg_hit
    ldr w6, [x2]
    cmp w6, #UART_RX_SIZE
    b.hs .Ldrain_fg_loop
    ldr w7, [x3]
    strb w5, [x4, w7, uxtw]
    add w7, w7, #1
    and w7, w7, #UART_RX_MASK
    str w7, [x3]
    add w6, w6, #1
    str w6, [x2]
    b .Ldrain_fg_loop
.Ldrain_fg_hit:
    adrp x5, uart_rx_head
    add x5, x5, :lo12:uart_rx_head
    str wzr, [x5]
    str wzr, [x3]
    str wzr, [x2]
    mov x0, #1
.Ldrain_fg_done:
    ret

.global uart_try_getc
.type uart_try_getc, %function

// ABI: Non-blocking RX poll; returns 0–255 in x0 or -1 when empty. Intercepts 0x03 (Ctrl+C) as SIGINT when shell_fg_pid >= 0. Preserves DAIF and callee-saved registers.
uart_try_getc:
    stp x19, x20, [sp, #-32]!
    stp x21, x30, [sp, #16]
    mrs x19, daif
    msr daifset, #2
    isb
    adrp x0, uart_rx_lock
    add x0, x0, :lo12:uart_rx_lock
    bl spin_lock

    adrp x0, shell_fg_pid
    add x0, x0, :lo12:shell_fg_pid
    ldar x21, [x0]
    tbnz x21, #63, .Ltry_pop_buf
    bl .Luart_drain_fg
    cbnz x0, .Ltry_ctrl_c

.Ltry_pop_buf:
    adrp x1, uart_rx_count
    add x1, x1, :lo12:uart_rx_count
    ldr w2, [x1]
    cbz w2, .Ltry_hw
    adrp x3, uart_rx_head
    add x3, x3, :lo12:uart_rx_head
    ldr w4, [x3]
    adrp x5, uart_rx_buf
    add x5, x5, :lo12:uart_rx_buf
    ldrb w20, [x5, w4, uxtw]
    add w4, w4, #1
    and w4, w4, #UART_RX_MASK
    str w4, [x3]
    sub w2, w2, #1
    str w2, [x1]
    b .Ltry_unlock

.Ltry_hw:
    tbz x21, #63, .Ltry_empty
    mov x1, #UART0_BASE
    ldr w0, [x1, #UART_FR]
    tbnz w0, #UART_RXFE, .Ltry_empty
    ldr w0, [x1, #UART_DR]
    and x20, x0, #0xff
    b .Ltry_unlock

.Ltry_ctrl_c:
    adrp x0, uart_rx_lock
    add x0, x0, :lo12:uart_rx_lock
    bl spin_unlock
    msr daif, x19
    isb
    mov x0, x21
    mov x1, #2 // SIGINT
    bl sched_send_signal
    mov x0, #-1
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret

.Ltry_empty:
    mov x20, #-1
.Ltry_unlock:
    adrp x0, uart_rx_lock
    add x0, x0, :lo12:uart_rx_lock
    bl spin_unlock
    msr daif, x19
    isb
    mov x0, x20
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.size uart_try_getc, . - uart_try_getc

.global uart_poll_ctrl_c
.type uart_poll_ctrl_c, %function

// ABI: IRQ-safe non-blocking PL011 RX poll; drains FIFO (discarding overflow) and consumes 0x03 (Ctrl+C). Returns 1 if Ctrl+C seen, else 0. Preserves DAIF and callee-saved registers.
uart_poll_ctrl_c:
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mrs x19, daif
    msr daifset, #2
    isb
    adrp x0, uart_rx_lock
    add x0, x0, :lo12:uart_rx_lock
    bl spin_lock
    bl .Luart_drain_fg
    mov x20, x0
    adrp x0, uart_rx_lock
    add x0, x0, :lo12:uart_rx_lock
    bl spin_unlock
    msr daif, x19
    isb
    mov x0, x20
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.size uart_poll_ctrl_c, . - uart_poll_ctrl_c

.global uart_puts
.type uart_puts, %function

// ABI: NUL-terminated string in x0. Preserves DAIF; clobbers x0–x3 and NZCV.
uart_puts:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    adrp x1, io_putc_hook
    ldr x1, [x1, :lo12:io_putc_hook]
    cbz x1, .Lputs_hw
    adrp x2, io_hook_tcb
    ldr x2, [x2, :lo12:io_hook_tcb]
    mrs x3, tpidr_el1
    cmp x2, x3
    b.ne .Lputs_hw
    mov x20, x1
.Lputs_hook_loop:
    ldrb w0, [x19], #1
    cbz w0, .Lputs_hook_done
    blr x20
    b .Lputs_hook_loop
.Lputs_hook_done:
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.Lputs_hw:
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, uart_lock
    bl spin_lock

.Lputs_next:
    ldrb w0, [x19], #1
    cbz w0, .Lputs_done
    bl .Luart_putc_raw
    b .Lputs_next

.Lputs_done:
    adr x0, uart_lock
    bl spin_unlock
    msr daif, x20
    isb
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.size uart_puts, . - uart_puts

.global uart_write
.type uart_write, %function

// ABI: Buffer in x0, byte length in x1. Preserves DAIF; clobbers x0–x3 and NZCV.
uart_write:
    cbz x1, .Luwrite_noop
    stp x29, x30, [sp, #-48]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    str x21, [sp, #32]
    mov x19, x0
    mov x20, x1
    adrp x1, io_putc_hook
    ldr x1, [x1, :lo12:io_putc_hook]
    cbz x1, .Luwrite_hw
    adrp x2, io_hook_tcb
    ldr x2, [x2, :lo12:io_hook_tcb]
    mrs x3, tpidr_el1
    cmp x2, x3
    b.ne .Luwrite_hw
    mov x21, x1
.Luwrite_hook:
    ldrb w0, [x19], #1
    blr x21
    subs x20, x20, #1
    b.ne .Luwrite_hook
    b .Luwrite_ret
.Luwrite_hw:
    mrs x21, daif
    msr daifset, #2
    isb
    adr x0, uart_lock
    bl spin_lock
.Luwrite_loop:
    ldrb w0, [x19], #1
    bl .Luart_putc_raw
    subs x20, x20, #1
    b.ne .Luwrite_loop
    adr x0, uart_lock
    bl spin_unlock
    msr daif, x21
    isb
.Luwrite_ret:
    ldr x21, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #48
.Luwrite_noop:
    ret
.size uart_write, . - uart_write

.global uart_puthex
.type uart_puthex, %function

// ABI: 64-bit value in x0. Clobbers x0–x3 and NZCV.
uart_puthex:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0
    mov w20, #16

    mov w0, #'0'
    bl uart_putc
    mov w0, #'x'
    bl uart_putc

.Lhex_next:
    lsr x0, x19, #60
    lsl x19, x19, #4
    add w1, w0, #('A' - 10)
    add w2, w0, #'0'
    cmp w0, #10
    csel w0, w2, w1, lo
    bl uart_putc
    subs w20, w20, #1
    b.ne .Lhex_next

    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
.size uart_puthex, . - uart_puthex

.global uart_putdec
.type uart_putdec, %function

// ABI: Unsigned 64-bit value in x0. Clobbers x0–x4 and NZCV.
uart_putdec:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #32
    add x1, sp, #31
    strb wzr, [x1]
    mov x2, #10

.Ldec_digit:
    udiv x3, x0, x2
    msub x4, x3, x2, x0
    add w4, w4, #'0'
    strb w4, [x1, #-1]!
    mov x0, x3
    cbnz x0, .Ldec_digit

    mov x0, x1
    bl uart_puts
    add sp, sp, #32
    ldp x29, x30, [sp], #16
    ret
.size uart_putdec, . - uart_putdec
