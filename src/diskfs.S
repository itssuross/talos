.equ DISKFS_VERSION,     1
.equ DISKFS_DIR_START,   1
.equ DISKFS_DIR_SECTORS, 2
.equ DISKFS_DATA_START,  3
.equ DISKFS_MAX_FILES,   16
.equ DISKFS_MAX_SECTORS, 256
.equ DISKFS_NAME_MAX,    31
.equ SB_VERSION,         0x08
.equ SB_TOTAL_SECTORS,   0x0c
.equ SB_DIR_START,       0x10
.equ SB_DIR_SECTORS,     0x14
.equ SB_DATA_START,      0x18
.equ SB_MAX_FILES,       0x1c
.equ SB_BITMAP,          0x20
.equ DE_SIZE_STRIDE,     64
.equ DE_FLAGS,           0x20
.equ DE_START,           0x24
.equ DE_COUNT,           0x28
.equ DE_BYTES,           0x2c

.section .bss, "aw", @nobits
.balign 4
diskfs_lock:
    .word 0
diskfs_mounted:
    .word 0
.balign 4
diskfs_slot_gen:
    .skip (DISKFS_MAX_FILES * 4)
.balign 16
diskfs_sb_buf:
    .skip 512
.balign 16
diskfs_dir_buf:
    .skip 512
.balign 16
diskfs_io_buf:
    .skip 512

.section .text, "ax"

// ABI: Clears 512 bytes at 16-byte-aligned x0. Clobbers x1–x2 and NZCV.
.Lzero_sector:
    mov x1, x0
    add x2, x0, #512
.Lzero_sec_loop:
    stp xzr, xzr, [x1], #16
    cmp x1, x2
    b.lo .Lzero_sec_loop
    ret

// ABI: Filename in x0. Returns 0 if valid (1..31 printable non-'/' chars) or -1 in x0. Clobbers x1–x3 and NZCV.
.Lvalidate_filename:
    cbz x0, .Lbad_name
    mov x1, x0
    mov w2, #0
.Lname_loop:
    ldrb w3, [x1], #1
    cbz w3, .Lname_end
    cmp w3, #'/'
    b.eq .Lbad_name
    cmp w3, #0x20
    b.lo .Lbad_name
    cmp w3, #0x7e
    b.hi .Lbad_name
    add w2, w2, #1
    cmp w2, #DISKFS_NAME_MAX
    b.ls .Lname_loop
.Lbad_name:
    mov x0, #-1
    ret
.Lname_end:
    cbz w2, .Lbad_name
    mov x0, #0
    ret

// ABI: diskfs_lock held, require_rw in w0. Loads and validates Sector 0 into diskfs_sb_buf. Returns total_sectors (>0) or -1 in x0. Clobbers caller-saved registers and NZCV.
.Lload_superblock:
    stp x19, x20, [sp, #-48]!
    str x30, [sp, #16]
    mov w19, w0
    add x0, sp, #24
    bl blk_get_info
    cbz w0, .Lsb_invalid
    ldr x20, [sp, #32] // sectors
    cmp x20, #4
    b.lo .Lsb_invalid
    cbz w19, .Lsb_read
    ldr w1, [sp, #44]  // readonly
    cbnz w1, .Lsb_invalid
.Lsb_read:
    mov x0, #0
    adr x1, diskfs_sb_buf
    bl blk_read_sector
    cbnz x0, .Lsb_invalid
    adr x1, diskfs_sb_buf
    ldr x2, [x1]
    movz x3, #0x4654
    movk x3, #0x3153, lsl #16 // "TFS1\0\0\0\0"
    cmp x2, x3
    b.ne .Lsb_invalid
    ldp w2, w3, [x1, #SB_VERSION]
    cmp w2, #DISKFS_VERSION
    b.ne .Lsb_invalid
    cmp w3, #4
    b.lo .Lsb_invalid
    cmp w3, #DISKFS_MAX_SECTORS
    b.hi .Lsb_invalid
    uxtw x4, w3
    cmp x4, x20
    b.hi .Lsb_invalid
    ldp w5, w6, [x1, #SB_DIR_START]
    cmp w5, #DISKFS_DIR_START
    b.ne .Lsb_invalid
    cmp w6, #DISKFS_DIR_SECTORS
    b.ne .Lsb_invalid
    ldp w5, w6, [x1, #SB_DATA_START]
    cmp w5, #DISKFS_DATA_START
    b.ne .Lsb_invalid
    cmp w6, #DISKFS_MAX_FILES
    b.ne .Lsb_invalid
    adr x2, diskfs_mounted
    mov w5, #1
    str w5, [x2]
    mov x0, x4
    b .Lsb_done
.Lsb_invalid:
    adr x2, diskfs_mounted
    str wzr, [x2]
    mov x0, #-1
.Lsb_done:
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #48
    ret

// ABI: Sector index in w0. Returns bit (0 or 1) in w0. Clobbers x1–x3.
.Lbitmap_test:
    adr x1, diskfs_sb_buf
    add x1, x1, #SB_BITMAP
    lsr w2, w0, #3
    and w3, w0, #7
    ldrb w2, [x1, x2]
    lsr w0, w2, w3
    and w0, w0, #1
    ret

// ABI: Start sector in w0, count in w1, set_flag in w2 (0 = clear, 1 = set). Clobbers x0–x6 and NZCV.
.Lbitmap_modify:
    cbz w1, .Lbm_done
    adr x3, diskfs_sb_buf
    add x3, x3, #SB_BITMAP
.Lbm_loop:
    cmp w0, #DISKFS_DATA_START
    b.lo .Lbm_next
    cmp w0, #DISKFS_MAX_SECTORS
    b.hs .Lbm_next
    lsr w4, w0, #3
    and w5, w0, #7
    mov w6, #1
    lsl w6, w6, w5
    ldrb w5, [x3, x4]
    bic w5, w5, w6
    cbz w2, .Lbm_store
    orr w5, w5, w6
.Lbm_store:
    strb w5, [x3, x4]
.Lbm_next:
    add w0, w0, #1
    subs w1, w1, #1
    b.ne .Lbm_loop
.Lbm_done:
    ret

// ABI: Needed sectors in w0, total_sectors in w1. Returns start_sector (>=3) or 0 in w0. Clobbers x1–x7 and NZCV.
.Lbitmap_find_run:
    cbz w0, .Lrun_zero
    mov w4, w0
    mov w5, w1
    mov w6, #DISKFS_DATA_START
.Lrun_outer:
    add w7, w6, w4
    cmp w7, w5
    b.hi .Lrun_zero
    mov w7, #0
.Lrun_inner:
    add w0, w6, w7
    adr x1, diskfs_sb_buf
    add x1, x1, #SB_BITMAP
    lsr w2, w0, #3
    and w3, w0, #7
    ldrb w2, [x1, x2]
    lsr w2, w2, w3
    tbnz w2, #0, .Lrun_busy
    add w7, w7, #1
    cmp w7, w4
    b.lo .Lrun_inner
    mov w0, w6
    ret
.Lrun_busy:
    add w6, w6, w7
    add w6, w6, #1
    b .Lrun_outer
.Lrun_zero:
    mov w0, #0
    ret

// ABI: diskfs_lock held, superblock valid, valid name in x0. Returns slot (0..15) or -1 in x0; leaves matching sector in diskfs_dir_buf. Clobbers caller-saved registers and NZCV.
.Llookup_locked:
    stp x19, x20, [sp, #-32]!
    stp x21, x30, [sp, #16]
    mov x19, x0
    mov w20, #0
.Ldir_sec_loop:
    add w0, w20, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_read_sector
    cbnz x0, .Llookup_fail
    mov w21, #0
.Ldir_ent_loop:
    adr x1, diskfs_dir_buf
    add x1, x1, x21, lsl #6
    ldr w2, [x1, #DE_FLAGS]
    tbz w2, #0, .Ldir_ent_next
    mov x0, x19
    bl strcmp
    cbz w0, .Llookup_found
.Ldir_ent_next:
    add w21, w21, #1
    cmp w21, #8
    b.lo .Ldir_ent_loop
    add w20, w20, #1
    cmp w20, #DISKFS_DIR_SECTORS
    b.lo .Ldir_sec_loop
.Llookup_fail:
    mov x0, #-1
    b .Llookup_ret
.Llookup_found:
    lsl w0, w20, #3
    add w0, w0, w21
.Llookup_ret:
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret

// ABI: Slot (0..15) in w0, diskfs_lock held. Increments diskfs_slot_gen[slot] (1..0x7fffffff) and returns new gen in w0. Clobbers x1–x2 and NZCV.
.Lbump_slot_gen:
    adr x1, diskfs_slot_gen
    ldr w2, [x1, w0, uxtw #2]
    add w2, w2, #1
    bic w2, w2, #0x80000000
    cmp w2, #0
    cinc w2, w2, eq
    str w2, [x1, w0, uxtw #2]
    mov w0, w2
    ret

.global diskfs_init
.type diskfs_init, %function

// ABI: Probes VirtIO-Blk Sector 0 for TalosDiskFS v1. Returns 1 if formatted or 0 in x0. Preserves DAIF and callee-saved registers.
diskfs_init:
    stp x19, x30, [sp, #-16]!
    mrs x19, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #0
    bl .Lload_superblock
    cmn x0, #1
    cset x1, ne
    mov x0, x1
    mov x1, x19
    mov x19, x0
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x1
    isb
    mov x0, x19
    ldp x19, x30, [sp], #16
    ret
.size diskfs_init, . - diskfs_init

.global diskfs_mount
.type diskfs_mount, %function

// ABI: Validates TalosDiskFS superblock on Sector 0. Returns 0 on success or -1 in x0. Preserves DAIF and callee-saved registers.
diskfs_mount:
    stp x29, x30, [sp, #-16]!
    bl diskfs_init
    cmp x0, #0
    csetm x0, eq
    ldp x29, x30, [sp], #16
    ret
.size diskfs_mount, . - diskfs_mount

.global diskfs_format
.type diskfs_format, %function

// ABI: Formats attached RW VirtIO-Blk disk with TalosDiskFS v1. Returns 0 or -1 in x0. Preserves DAIF and callee-saved registers.
diskfs_format:
    stp x19, x20, [sp, #-48]!
    str x30, [sp, #16]
    mrs x19, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock

    add x0, sp, #24
    bl blk_get_info
    cbz w0, .Lfmt_fail
    ldr w1, [sp, #44] // readonly
    cbnz w1, .Lfmt_fail
    ldr x20, [sp, #32] // sectors
    cmp x20, #4
    b.lo .Lfmt_fail
    mov x1, #DISKFS_MAX_SECTORS
    cmp x20, x1
    csel x20, x20, x1, lo

    adr x0, diskfs_dir_buf
    bl .Lzero_sector
    mov x0, #1
    adr x1, diskfs_dir_buf
    bl blk_write_sector
    cbnz x0, .Lfmt_fail
    mov x0, #2
    adr x1, diskfs_dir_buf
    bl blk_write_sector
    cbnz x0, .Lfmt_fail

    adr x0, diskfs_sb_buf
    bl .Lzero_sector
    adr x1, diskfs_sb_buf
    movz x2, #0x4654
    movk x2, #0x3153, lsl #16 // "TFS1\0\0\0\0"
    str x2, [x1]
    mov w2, #DISKFS_VERSION
    stp w2, w20, [x1, #SB_VERSION]
    mov w2, #DISKFS_DIR_START
    mov w3, #DISKFS_DIR_SECTORS
    stp w2, w3, [x1, #SB_DIR_START]
    mov w2, #DISKFS_DATA_START
    mov w3, #DISKFS_MAX_FILES
    stp w2, w3, [x1, #SB_DATA_START]
    mov w2, #0x07 // sectors 0, 1, 2 reserved
    strb w2, [x1, #SB_BITMAP]

    mov x0, #0
    adr x1, diskfs_sb_buf
    bl blk_write_sector
    cbnz x0, .Lfmt_fail
    adr x1, diskfs_mounted
    mov w2, #1
    str w2, [x1]
    mov w20, #0
.Lfmt_bump_gen:
    mov w0, w20
    bl .Lbump_slot_gen
    add w20, w20, #1
    cmp w20, #DISKFS_MAX_FILES
    b.lo .Lfmt_bump_gen
    mov x20, #0
    b .Lfmt_unlock
.Lfmt_fail:
    mov x20, #-1
.Lfmt_unlock:
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x19
    isb
    mov x0, x20
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.size diskfs_format, . - diskfs_format

.global diskfs_lookup
.global diskfs_open
.type diskfs_lookup, %function
.type diskfs_open, %function

// ABI: Filename in x0. Returns packed handle ((gen << 32) | slot) or -1 in x0. Preserves DAIF and callee-saved registers.
diskfs_lookup:
diskfs_open:
    stp x19, x20, [sp, #-32]!
    str x30, [sp, #16]
    mov x19, x0
    bl .Lvalidate_filename
    cbnz x0, .Lopen_bad
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #0
    bl .Lload_superblock
    tbnz x0, #63, .Lopen_unlock_err
    mov x0, x19
    bl .Llookup_locked
    tbnz x0, #63, .Lopen_unlock_err
    adr x1, diskfs_slot_gen
    ldr w2, [x1, w0, uxtw #2]
    cbnz w2, .Lopen_pack
    mov w2, #1
    str w2, [x1, w0, uxtw #2]
.Lopen_pack:
    orr x19, x0, x2, lsl #32
    b .Lopen_unlock
.Lopen_unlock_err:
    mov x19, #-1
.Lopen_unlock:
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x20
    isb
    mov x0, x19
    b .Lopen_ret
.Lopen_bad:
    mov x0, #-1
.Lopen_ret:
    ldr x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.size diskfs_lookup, . - diskfs_lookup

.global diskfs_create
.type diskfs_create, %function

// ABI: Filename in x0, flags in x1 (non-zero marks EXEC). Creates or truncates entry; returns packed handle ((gen << 32) | slot) or -1 in x0. Preserves DAIF and callee-saved registers.
diskfs_create:
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov x19, x0
    cmp x1, #0
    mov w20, #1
    mov w2, #3
    csel w20, w2, w20, ne
    bl .Lvalidate_filename
    cbnz x0, .Lcreate_bad

    mrs x21, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #1
    bl .Lload_superblock
    tbnz x0, #63, .Lcreate_err

    mov x0, x19
    bl .Llookup_locked
    tbnz x0, #63, .Lcreate_new
    mov x22, x0
    and x1, x22, #7
    adr x2, diskfs_dir_buf
    add x2, x2, x1, lsl #6
    ldp w0, w1, [x2, #DE_START]
    str w20, [x2, #DE_FLAGS]
    stp wzr, wzr, [x2, #DE_START]
    str wzr, [x2, #DE_BYTES]
    mov w23, w1
    mov w2, #0
    bl .Lbitmap_modify
    lsr x0, x22, #3
    add x0, x0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_write_sector
    cbnz x0, .Lcreate_err
    mov w0, w22
    bl .Lbump_slot_gen
    mov w20, w0
    cbz w23, .Lcreate_ok_pack
    mov x0, #0
    adr x1, diskfs_sb_buf
    bl blk_write_sector
    cbnz x0, .Lcreate_err
    b .Lcreate_ok_pack

.Lcreate_new:
    mov w22, #0
.Lcreate_sec_scan:
    lsr w0, w22, #3
    add w0, w0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_read_sector
    cbnz x0, .Lcreate_err
    mov w23, #0
.Lcreate_ent_scan:
    adr x1, diskfs_dir_buf
    add x1, x1, x23, lsl #6
    ldr w2, [x1, #DE_FLAGS]
    tbz w2, #0, .Lcreate_init_slot
    add w23, w23, #1
    cmp w23, #8
    b.lo .Lcreate_ent_scan
    add w22, w22, #8
    cmp w22, #DISKFS_MAX_FILES
    b.lo .Lcreate_sec_scan
    b .Lcreate_err

.Lcreate_init_slot:
    add w22, w22, w23
    stp xzr, xzr, [x1, #0]
    stp xzr, xzr, [x1, #16]
    stp xzr, xzr, [x1, #32]
    stp xzr, xzr, [x1, #48]
    mov x2, x1
    mov x3, x19
.Lcreate_copy_name:
    ldrb w4, [x3], #1
    strb w4, [x2], #1
    cbnz w4, .Lcreate_copy_name
    str w20, [x1, #DE_FLAGS]
    lsr x0, x22, #3
    add x0, x0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_write_sector
    cbnz x0, .Lcreate_err
    mov w0, w22
    bl .Lbump_slot_gen
    mov w20, w0
.Lcreate_ok_pack:
    uxtw x22, w22
    orr x0, x22, x20, lsl #32
    b .Lcreate_unlock
.Lcreate_err:
    mov x0, #-1
.Lcreate_unlock:
    mov x19, x0
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x21
    isb
    mov x0, x19
    b .Lcreate_ret
.Lcreate_bad:
    mov x0, #-1
.Lcreate_ret:
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.size diskfs_create, . - diskfs_create

.global diskfs_read
.type diskfs_read, %function

// ABI: Handle ((gen << 32) | slot) in x0, offset in x1, dest buf in x2, len in x3. Returns bytes read (0 at EOF) or -1 in x0. Preserves DAIF and callee-saved registers.
diskfs_read:
    uxtw x4, w0
    cmp x4, #DISKFS_MAX_FILES
    b.hs .Lread_bad
    lsr x5, x0, #32
    cbz x5, .Lread_bad
    cbnz x2, .Lread_enter
    cbnz x3, .Lread_bad
.Lread_enter:
    stp x19, x20, [sp, #-64]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x30, [sp, #48]
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mrs x23, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #0
    bl .Lload_superblock
    tbnz x0, #63, .Lread_err
    lsr x1, x19, #32
    uxtw x19, w19
    adr x2, diskfs_slot_gen
    ldr w3, [x2, x19, lsl #2]
    cmp x1, x3
    b.ne .Lread_err

    lsr x0, x19, #3
    add x0, x0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_read_sector
    cbnz x0, .Lread_err
    and x1, x19, #7
    adr x2, diskfs_dir_buf
    add x2, x2, x1, lsl #6
    ldr w3, [x2, #DE_FLAGS]
    tbz w3, #0, .Lread_err
    ldr w24, [x2, #DE_START]
    ldr w4, [x2, #DE_BYTES]
    cmp x20, x4
    b.hs .Lread_zero
    cbz x22, .Lread_zero
    sub x4, x4, x20
    cmp x22, x4
    csel x22, x22, x4, lo
    mov x25, x22

.Lread_sec_loop:
    cbz x25, .Lread_done
    lsr x0, x20, #9
    add x0, x0, x24
    adr x1, diskfs_io_buf
    bl blk_read_sector
    cbnz x0, .Lread_err
    and x1, x20, #511
    mov x2, #512
    sub x2, x2, x1
    cmp x25, x2
    csel x2, x25, x2, lo
    adr x3, diskfs_io_buf
    add x3, x3, x1
    add x20, x20, x2
    sub x25, x25, x2
.Lread_byte_copy:
    ldrb w4, [x3], #1
    strb w4, [x21], #1
    subs x2, x2, #1
    b.ne .Lread_byte_copy
    b .Lread_sec_loop

.Lread_zero:
    mov x22, #0
.Lread_done:
    mov x0, x22
    b .Lread_unlock
.Lread_err:
    mov x0, #-1
.Lread_unlock:
    mov x19, x0
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x23
    isb
    mov x0, x19
    ldp x25, x30, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #64
    ret
.Lread_bad:
    mov x0, #-1
    ret
.size diskfs_read, . - diskfs_read

.global diskfs_write
.type diskfs_write, %function

// ABI: Handle ((gen << 32) | slot) in x0, offset in x1, src buf in x2, len in x3. Returns bytes written or -1 in x0. Preserves DAIF and callee-saved registers.
diskfs_write:
    uxtw x4, w0
    cmp x4, #DISKFS_MAX_FILES
    b.hs .Lwrite_bad
    lsr x5, x0, #32
    cbz x5, .Lwrite_bad
    cbnz x2, .Lwrite_enter
    cbnz x3, .Lwrite_bad
.Lwrite_enter:
    stp x19, x20, [sp, #-80]!
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x3
    mrs x23, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #1
    bl .Lload_superblock
    tbnz x0, #63, .Lwrite_err
    mov x24, x0 // total_sectors
    lsr x1, x19, #32
    uxtw x19, w19
    adr x2, diskfs_slot_gen
    ldr w3, [x2, x19, lsl #2]
    cmp x1, x3
    b.ne .Lwrite_err

    lsr x0, x19, #3
    add x0, x0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_read_sector
    cbnz x0, .Lwrite_err
    and x1, x19, #7
    adr x2, diskfs_dir_buf
    add x2, x2, x1, lsl #6
    ldr w3, [x2, #DE_FLAGS]
    tbz w3, #0, .Lwrite_err
    cbz x22, .Lwrite_done_ok

    adds x25, x20, x22 // end_pos
    b.cs .Lwrite_err
    sub x4, x24, #DISKFS_DATA_START
    lsl x4, x4, #9
    cmp x25, x4
    b.hi .Lwrite_err
    add x26, x25, #511
    lsr x26, x26, #9 // needed_sectors

    ldp w27, w28, [x2, #DE_START] // w27 = old_start, w28 = old_count
    cmp w26, w28
    b.hi .Lwrite_realloc
    mov w26, w28
    b .Lwrite_payload

.Lwrite_realloc:
    mov w0, w27
    mov w1, w28
    mov w2, #0
    bl .Lbitmap_modify
    mov w0, w26
    mov w1, w24
    bl .Lbitmap_find_run
    cbz w0, .Lwrite_err
    mov w4, w0 // new_start
    mov w1, w26
    mov w2, #1
    stp x4, xzr, [sp, #-16]!
    bl .Lbitmap_modify
    ldr x4, [sp], #16

    cbz w28, .Lwrite_zero_new
    cmp w4, w27
    b.eq .Lwrite_zero_new
    mov w5, #0
.Lwrite_reloc_copy:
    stp x4, x5, [sp, #-16]!
    add w0, w27, w5
    adr x1, diskfs_io_buf
    bl blk_read_sector
    ldp x4, x5, [sp], #16
    cbnz x0, .Lwrite_err
    stp x4, x5, [sp, #-16]!
    add w0, w4, w5
    adr x1, diskfs_io_buf
    bl blk_write_sector
    ldp x4, x5, [sp], #16
    cbnz x0, .Lwrite_err
    add w5, w5, #1
    cmp w5, w28
    b.lo .Lwrite_reloc_copy

.Lwrite_zero_new:
    stp x4, xzr, [sp, #-16]!
    adr x0, diskfs_io_buf
    bl .Lzero_sector
    ldr x4, [sp], #16
    mov w5, w28
.Lwrite_zero_loop:
    cmp w5, w26
    b.hs .Lwrite_reloc_done
    stp x4, x5, [sp, #-16]!
    add w0, w4, w5
    adr x1, diskfs_io_buf
    bl blk_write_sector
    ldp x4, x5, [sp], #16
    cbnz x0, .Lwrite_err
    add w5, w5, #1
    b .Lwrite_zero_loop
.Lwrite_reloc_done:
    mov w27, w4 // active start_sector = new_start
    mov w28, #1 // flag: sb bitmap modified
    b .Lwrite_payload_go

.Lwrite_payload:
    mov w28, #0
.Lwrite_payload_go:
    mov x4, x22 // remaining
.Lwrite_sec_loop:
    cbz x4, .Lwrite_commit
    and x5, x20, #511
    mov x6, #512
    sub x6, x6, x5
    cmp x4, x6
    csel x6, x4, x6, lo
    lsr x7, x20, #9
    add x7, x7, x27
    cmp x6, #512
    b.eq .Lwrite_full_sec
    stp x4, x5, [sp, #-32]!
    stp x6, x7, [sp, #16]
    mov x0, x7
    adr x1, diskfs_io_buf
    bl blk_read_sector
    ldp x6, x7, [sp, #16]
    ldp x4, x5, [sp], #32
    cbnz x0, .Lwrite_err
.Lwrite_full_sec:
    adr x8, diskfs_io_buf
    add x8, x8, x5
    mov x9, x6
.Lwrite_copy_bytes:
    ldrb w10, [x21], #1
    strb w10, [x8], #1
    subs x9, x9, #1
    b.ne .Lwrite_copy_bytes
    sub x4, x4, x6
    add x20, x20, x6
    stp x4, xzr, [sp, #-16]!
    mov x0, x7
    adr x1, diskfs_io_buf
    bl blk_write_sector
    ldr x4, [sp], #16
    cbnz x0, .Lwrite_err
    b .Lwrite_sec_loop

.Lwrite_commit:
    and x1, x19, #7
    adr x2, diskfs_dir_buf
    add x2, x2, x1, lsl #6
    stp w27, w26, [x2, #DE_START]
    ldr w3, [x2, #DE_BYTES]
    cmp w25, w3
    csel w3, w25, w3, hi
    str w3, [x2, #DE_BYTES]
    lsr x0, x19, #3
    add x0, x0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_write_sector
    cbnz x0, .Lwrite_err
    cbz w28, .Lwrite_done_ok
    mov x0, #0
    adr x1, diskfs_sb_buf
    bl blk_write_sector
    cbnz x0, .Lwrite_err

.Lwrite_done_ok:
    mov x0, x22
    b .Lwrite_unlock
.Lwrite_err:
    mov x0, #-1
.Lwrite_unlock:
    mov x19, x0
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x23
    isb
    mov x0, x19
    ldp x29, x30, [sp], #16
    ldp x27, x28, [sp, #64]
    ldp x25, x26, [sp, #48]
    ldp x23, x24, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #80
    ret
.Lwrite_bad:
    mov x0, #-1
    ret
.size diskfs_write, . - diskfs_write

.global diskfs_unlink
.type diskfs_unlink, %function

// ABI: Filename in x0. Frees directory entry and extent sectors; returns 0 or -1 in x0. Preserves DAIF and callee-saved registers.
diskfs_unlink:
    stp x19, x20, [sp, #-32]!
    stp x21, x30, [sp, #16]
    mov x19, x0
    bl .Lvalidate_filename
    cbnz x0, .Lunlink_bad
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #1
    bl .Lload_superblock
    tbnz x0, #63, .Lunlink_err
    mov x0, x19
    bl .Llookup_locked
    tbnz x0, #63, .Lunlink_err
    mov x21, x0
    and x1, x21, #7
    adr x2, diskfs_dir_buf
    add x2, x2, x1, lsl #6
    ldp w0, w1, [x2, #DE_START]
    stp xzr, xzr, [x2, #0]
    stp xzr, xzr, [x2, #16]
    stp xzr, xzr, [x2, #32]
    stp xzr, xzr, [x2, #48]
    mov w19, w1
    mov w2, #0
    bl .Lbitmap_modify
    lsr x0, x21, #3
    add x0, x0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_write_sector
    cbnz x0, .Lunlink_err
    mov w0, w21
    bl .Lbump_slot_gen
    cbz w19, .Lunlink_ok
    mov x0, #0
    adr x1, diskfs_sb_buf
    bl blk_write_sector
    cbnz x0, .Lunlink_err
.Lunlink_ok:
    mov x0, #0
    b .Lunlink_unlock
.Lunlink_err:
    mov x0, #-1
.Lunlink_unlock:
    mov x19, x0
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x20
    isb
    mov x0, x19
    b .Lunlink_ret
.Lunlink_bad:
    mov x0, #-1
.Lunlink_ret:
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.size diskfs_unlink, . - diskfs_unlink

.global diskfs_get_entry
.type diskfs_get_entry, %function

// ABI: Raw slot (0..15) or handle ((gen << 32) | slot) in x0, 64-byte output buffer in x1. Returns 1 if in use, 0 if empty, or -1 on error/unformatted/stale. Preserves DAIF and callee-saved registers.
diskfs_get_entry:
    uxtw x4, w0
    cmp x4, #DISKFS_MAX_FILES
    b.hs .Lgent_bad
    cbz x1, .Lgent_bad
    stp x19, x20, [sp, #-32]!
    stp x21, x30, [sp, #16]
    mov x19, x0
    mov x20, x1
    mrs x21, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #0
    bl .Lload_superblock
    tbnz x0, #63, .Lgent_err
    lsr x1, x19, #32
    uxtw x19, w19
    cbz x1, .Lgent_read
    adr x2, diskfs_slot_gen
    ldr w3, [x2, x19, lsl #2]
    cmp x1, x3
    b.ne .Lgent_err
.Lgent_read:
    lsr x0, x19, #3
    add x0, x0, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_read_sector
    cbnz x0, .Lgent_err
    and x1, x19, #7
    adr x2, diskfs_dir_buf
    add x2, x2, x1, lsl #6
    ldr w3, [x2, #DE_FLAGS]
    tbz w3, #0, .Lgent_empty
    ldp x4, x5, [x2, #0]
    stp x4, x5, [x20, #0]
    ldp x4, x5, [x2, #16]
    stp x4, x5, [x20, #16]
    ldp x4, x5, [x2, #32]
    stp x4, x5, [x20, #32]
    ldp x4, x5, [x2, #48]
    stp x4, x5, [x20, #48]
    mov x0, #1
    b .Lgent_unlock
.Lgent_empty:
    mov x0, #0
    b .Lgent_unlock
.Lgent_err:
    mov x0, #-1
.Lgent_unlock:
    mov x19, x0
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x21
    isb
    mov x0, x19
    ldp x21, x30, [sp, #16]
    ldp x19, x20, [sp], #32
    ret
.Lgent_bad:
    mov x0, #-1
    ret
.size diskfs_get_entry, . - diskfs_get_entry

.global diskfs_list
.type diskfs_list, %function

// ABI: Optional 24-byte stats buffer in x0 (total_sectors, used_sectors, file_count). Returns file_count (0..16) or -1 if unformatted. Preserves DAIF and callee-saved registers.
diskfs_list:
    stp x19, x20, [sp, #-48]!
    stp x21, x22, [sp, #16]
    stp x23, x30, [sp, #32]
    mov x19, x0
    mrs x20, daif
    msr daifset, #2
    isb
    adr x0, diskfs_lock
    bl spin_lock
    mov w0, #0
    bl .Lload_superblock
    tbnz x0, #63, .Llist_err
    mov x21, x0 // total_sectors
    mov w22, #0 // used_sectors
    mov w0, #0
.Llist_bm_loop:
    cmp x0, x21
    b.hs .Llist_files
    mov w4, w0
    bl .Lbitmap_test
    add w22, w22, w0
    add w0, w4, #1
    b .Llist_bm_loop
.Llist_files:
    mov w23, #0
    mov w4, #0
.Llist_sec_loop:
    stp x4, xzr, [sp, #-16]!
    add w0, w4, #DISKFS_DIR_START
    adr x1, diskfs_dir_buf
    bl blk_read_sector
    ldr x4, [sp], #16
    cbnz x0, .Llist_err
    adr x1, diskfs_dir_buf
    mov w2, #8
.Llist_ent_loop:
    ldr w3, [x1, #DE_FLAGS]
    and w3, w3, #1
    add w23, w23, w3
    add x1, x1, #DE_SIZE_STRIDE
    subs w2, w2, #1
    b.ne .Llist_ent_loop
    add w4, w4, #1
    cmp w4, #DISKFS_DIR_SECTORS
    b.lo .Llist_sec_loop

    cbz x19, .Llist_ok
    stp x21, x22, [x19, #0]
    str x23, [x19, #16]
.Llist_ok:
    mov x0, x23
    b .Llist_unlock
.Llist_err:
    mov x0, #-1
.Llist_unlock:
    mov x19, x0
    adr x0, diskfs_lock
    bl spin_unlock
    msr daif, x20
    isb
    mov x0, x19
    ldp x23, x30, [sp, #32]
    ldp x21, x22, [sp, #16]
    ldp x19, x20, [sp], #48
    ret
.size diskfs_list, . - diskfs_list
