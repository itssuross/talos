# Talos v1.1.1 Kernel & Userspace ABI

This document defines the **Talos v1.1.1** hardware interface, virtual memory map, `EL0t` syscall ABI, executable loader rules, `TalosFS` RAMFS layout, and `TalosDiskFS` persistent on-disk format. All **v1.0** syscalls (`0`–`11`), register conventions, and `TalosFS` structures remain 100% backward-compatible.

## 1. Target Hardware & Physical Memory Map

Target platform:

```text
qemu-system-aarch64 -M virt -cpu cortex-a72 -smp 4 -m 128M
```

Talos runs at `EL1h` with stage-1 identity mapping enabled (`TTBR0_EL1`, 4 KiB granule, 39-bit virtual address space, `T0SZ = 25`, `EPD1 = 1`, 2 MiB L2 block descriptors). `MAIR_EL1 = 0x0000_0000_0000_FF00` configures `Attr0` as Device-nGnRnE (`0x00`) and `Attr1` as Normal Write-Back Write-Allocate Cacheable (`0xFF`, inner-shareable).

| Physical / Virtual Range | Mapping & Permissions | Purpose |
| --- | --- | --- |
| `0x0800_0000`–`0x0800_FFFF` | Device-nGnRnE, `AP[2:1] = 0b00`, `PXN = 1`, `UXN = 1` | GICv2 Distributor (`GICD`) |
| `0x0801_0000`–`0x0801_FFFF` | Device-nGnRnE, `AP[2:1] = 0b00`, `PXN = 1`, `UXN = 1` | GICv2 CPU Interface (`GICC`) |
| `0x0900_0000`–`0x0900_0FFF` | Device-nGnRnE, `AP[2:1] = 0b00`, `PXN = 1`, `UXN = 1` | PL011 UART0 (`115200 8N1`) |
| `0x0a00_0000`–`0x0a00_3FFF` | Device-nGnRnE, `AP[2:1] = 0b00`, `PXN = 1`, `UXN = 1` | VirtIO-MMIO Bus (32 slots × `0x200` stride) |
| `0x4000_0000`–`0x401F_FFFF` | Normal WB, `AP[2:1] = 0b00`, `UXN = 1` | Kernel image (`0x4008_0000`), `.bss`, page tables, and `SP_EL1` stacks |
| `0x4020_0000`–`0x403F_FFFF` | Normal WB, `AP[2:1] = 0b01`, `PXN = 1`, `UXN = 0` | `EL0t` User Arena (2 MiB total; 4 × 512 KiB concurrency slots) |
| `0x4040_0000`–`0x47FF_FFFF` | Normal WB, `AP[2:1] = 0b00`, `UXN = 1` | Kernel-only DRAM |
| `0x4800_0000+` | Unmapped (invalid L2/L1 entries) | Triggers EL1/EL0 Data or Instruction Abort |

### Hardware Interfaces

- **ARM Generic Timer:** EL1 non-secure physical timer (`CNTPCT_EL0`, `CNTP_CTL_EL0`, `CNTP_TVAL_EL0`), GICv2 PPI `30`, configured per online core at `100 Hz`.
- **SMP Inter-Processor Interrupts:** GICv2 SGI `0` via `GICD_SGIR` (`0x0800_0F00`) for reschedule wakeups across cores `0..3`.
- **PSCI Conduit:** `hvc #0` with `CPU_ON = 0xC400_0003`, `SYSTEM_OFF = 0x8400_0008`, and `SYSTEM_RESET = 0x8400_0009`.

### `EL0t` User Arena & Multi-Process Slot Partitioning (`0x4020_0000`–`0x403F_FFFF`)

The 2 MiB `EL0t` user block is tracked via a 4-bit scheduler slot bitmap (`4 × 512 KiB` slots), recording per-process bounds `[arena_base, arena_end)` inside each Task Control Block (`TCB`, addressed via `TPIDR_EL1`):

| Mode / Slot | Range (`[arena_base, arena_end)`) | Loadable Region | Stack Region & Initial `SP_EL0` |
| --- | --- | --- | --- |
| Foreground (idle arena) | `0x4020_0000`–`0x4040_0000` (`2 MiB`) | `0x4020_0000`–`0x403F_0000` (`1984 KiB`) | `0x403F_0000`–`0x403F_FFFF` (`SP_EL0 = 0x403FF000`) |
| Slot `0` (concurrent fg) | `0x4020_0000`–`0x4028_0000` (`512 KiB`) | `0x4020_0000`–`0x4027_0000` (`448 KiB`) | `0x4027_0000`–`0x4027_FFFF` (`SP_EL0 = 0x4027F000`) |
| Slot `1` (background) | `0x4028_0000`–`0x4030_0000` (`512 KiB`) | `0x4028_0000`–`0x402F_0000` (`448 KiB`) | `0x402F_0000`–`0x402F_FFFF` (`SP_EL0 = 0x402FF000`) |
| Slot `2` (background) | `0x4030_0000`–`0x4038_0000` (`512 KiB`) | `0x4030_0000`–`0x4037_0000` (`448 KiB`) | `0x4037_0000`–`0x4037_FFFF` (`SP_EL0 = 0x4037F000`) |
| Slot `3` (background) | `0x4038_0000`–`0x4040_0000` (`512 KiB`) | `0x4038_0000`–`0x403F_0000` (`448 KiB`) | `0x403F_0000`–`0x403F_FFFF` (`SP_EL0 = 0x403FF000`) |

- When no background `EL0t` slots are active, foreground `exec` reserves all 4 slots (`0x0f`), zeroes the entire 2 MiB arena (`0x4020_0000`–`0x403F_FFFF`), sets `[arena_base, arena_end) = [0x4020_0000, 0x4040_0000)` with `SP_EL0 = 0x403FF000`, and trims its `arena_bitmap` mask after loading based on the image's highest loaded VA (`max_end`): Slot `1` (`0x4028_0000`–`0x402F_FFFF`) is released for `SYS_SPAWN` only if `max_end <= 0x4028_0000`, and Slot `2` (`0x4030_0000`–`0x4037_FFFF`) is released only if `max_end <= 0x4030_0000`. Slots intersected by live parent `PT_LOAD`/`.bss` segments remain owned for the lifetime of the foreground process.
- When concurrent `EL0t` tasks are active, each task receives a dedicated 512 KiB slot zeroed and cache-synchronized before load, and all syscalls validate pointers strictly against `[tcb->arena_base, tcb->arena_end)`.
- On entry via `eret`, `SPSR_EL1 = 0` (`EL0t`, DAIF unmasked), `x0`–`x30 = 0`, and all 4 private per-TCB file descriptor slots (`0..3`) are reset to closed.
- Preemptive IRQs (`.Lirq_common`) save and restore `SP_EL0` per trap frame so multiple `EL0t` tasks can execute and migrate across all 4 Cortex-A72 cores without stack cross-talk.

## 2. `SVC #0` Syscall ABI (`v1.0` Frozen `0`–`11` + `v1.1` Additive `12`–`17`)

User programs invoke kernel services using `svc #0`:

- **Syscall number:** `x8`
- **Arguments:** `x0`–`x5`
- **Return value:** `x0` (`-1` / `0xFFFF_FFFF_FFFF_FFFF` on error or unknown syscall number)
- **Register preservation:** `x1`–`x30` and `SP_EL0` are preserved across `svc #0`; `x0` is overwritten with the syscall return value.
- **Per-process state:** Each TCB owns a private 4-entry `fd_table` (`0..3`), `user_return_sp`, `user_exit_code`, and `[arena_base, arena_end)` bounds.
- **Unified path namespace:** Paths prefixed with `/disk/<name>` (`1..31` printable non-`/` ASCII characters) route to `TalosDiskFS` on VirtIO-Blk; unprefixed paths resolve in embedded `TalosFS` (`.rodata`).
- **Fault isolation:** Non-`SVC` synchronous exceptions from `EL0` are trapped by `EL1`, logged (`ESR_EL1`, `ELR_EL1`, `FAR_EL1`) directly to PL011 UART0 (bypassing any active shell `io_putc_hook` redirection, just like `EL1` panic dumps), and unwound cleanly on the faulting task's TCB with exit code `-1`.

| `x8` | Name | Signature | Behavior & Bounds |
| --- | --- | --- | --- |
| `0` | `SYS_EXIT` | `(code)` -> `!` | Never returns; closes all open FDs on the calling TCB, releases its arena slot(s), detaches/reaps unawaited `EL0`-spawned children, and returns `code` to the kernel caller. |
| `1` | `SYS_WRITE` | `(buf, len)` -> `n \| -1` | Validates `buf` strictly within `[arena_base, arena_end - 1]` (even when `len == 0`, rejecting `arena_end`), `len <= 256`, and `[buf, buf + len)` within `[arena_base, arena_end)` without wrap-around; writes atomically to UART0; returns `len` or `-1`. |
| `2` | `SYS_GETTICKS` | `()` -> `ticks` | Returns Core 0 monotonic `100 Hz` timer tick count. |
| `3` | `SYS_YIELD` | `()` -> `0` | Cooperatively yields the CPU to the scheduler; returns `0`. |
| `4` | `SYS_OPEN` | `(path_ptr)` -> `fd \| -1` | Validates a NUL-terminated path of at most 64 bytes inside `[arena_base, arena_end)`, resolves `/disk/<name>` in `TalosDiskFS` (read-only FD) or `<name>` in `TalosFS`, allocates the lowest free per-TCB FD slot `0..3`, and returns `fd` or `-1` (`EMFILE` when all 4 slots are open). |
| `5` | `SYS_READ` | `(fd, buf, count)` -> `n \| -1` | Validates open `fd` in `0..3` (`TalosFS` or `TalosDiskFS`, including per-slot generation match), `buf` strictly within `[arena_base, arena_end - 1]` (even when `count == 0`), `count <= 4096`, and `[buf, buf + count)` within `[arena_base, arena_end)`; reads up to `min(count, remaining)` bytes, advances offset, and returns bytes read (`0` at EOF) or `-1`. |
| `6` | `SYS_CLOSE` | `(fd)` -> `0 \| -1` | Validates open `fd` in `0..3` on the calling TCB, marks the slot free, and returns `0` or `-1`. |
| `7` | `SYS_CPU_ID` | `()` -> `cpu` | Returns executing Cortex-A72 core ID (`MPIDR_EL1 & 0xFF`, `0..3`). |
| `8` | `SYS_SLEEP` | `(ticks)` -> `0` | Sleeps calling task for `ticks` Core 0 timer ticks (`0` yields immediately; durations above `INT64_MAX` are clamped to `INT64_MAX`); returns `0`. |
| `9` | `SYS_BLK_READ` | `(sector, buf)` -> `0 \| -1` | Validates `buf` in `[arena_base, arena_end - 512]` and `sector < capacity`; reads a 512-byte VirtIO-Blk sector into `buf`; returns `0` or `-1`. |
| `10` | `SYS_BLK_WRITE` | `(sector, buf)` -> `0 \| -1` | Validates `buf` in `[arena_base, arena_end - 512]`, writable media, and `sector < capacity`; writes a 512-byte VirtIO-Blk sector from `buf`; returns `0` or `-1`. |
| `11` | `SYS_GETC` | `()` -> `byte` | Blocks with local IRQs enabled until 1 byte arrives from PL011 UART0 (or redirected shell `<` input); returns `0..255`. |
| `12` | `SYS_CREATE` | `(path_ptr, flags)` -> `fd \| -1` | **(v1.1)** Validates `/disk/<name>` inside `[arena_base, arena_end)` and RW formatted `TalosDiskFS`; creates or truncates `<name>` (`flags != 0` sets `EXEC`), advances the slot's generation counter (invalidating pre-existing FDs to the truncated entry), allocates lowest free per-TCB FD `0..3` as writable, and returns `fd` or `-1`. |
| `13` | `SYS_FD_WRITE` | `(fd, buf, count)` -> `n \| -1` | **(v1.1)** Validates writable `TalosDiskFS` `fd` in `0..3` (opened via `SYS_CREATE`, with matching slot generation), `buf` in `[arena_base, arena_end - 1]` (even when `count == 0`), `count <= 4096`, and `[buf, buf + count)` within `[arena_base, arena_end)`; writes/extends contiguous disk extent, advances offset, and returns bytes written or `-1`. |
| `14` | `SYS_UNLINK` | `(path_ptr)` -> `0 \| -1` | **(v1.1)** Validates `/disk/<name>` inside `[arena_base, arena_end)`, frees the `TalosDiskFS` directory entry and extent bitmap bits, advances the slot's generation counter so any stale open FDs permanently return `-1` even if the slot is reused, and returns `0` or `-1`. |
| `15` | `SYS_GETPID` | `()` -> `pid` | **(v1.1)** Returns the calling process's scheduler TCB ID (`0..7`). |
| `16` | `SYS_SPAWN` | `(path_ptr)` -> `pid \| -1` | **(v1.1)** Validates executable path (`TalosFS` or `/disk/<name>` with `EXEC` flag) inside `[arena_base, arena_end)`, allocates a background 512 KiB arena slot and dynamic TCB (`4..7`, `ANY` CPU affinity), loads the ELF64 or flat `.bin` image, wakes secondary cores via `SGI 0`, and returns child `pid` (`4..7`) or `-1`. |
| `17` | `SYS_WAIT` | `(pid, status_ptr)` -> `pid \| -1` | **(v1.1)** Validates `pid` (`-1` for any child of calling TCB, or `4..7`) and optional 8-byte-aligned `status_ptr` (`0` or within `[arena_base, arena_end - 8]`); blocks until matching child exits, stores 64-bit exit code to `*status_ptr` when non-zero, reaps the `ZOMBIE` TCB, and returns reaped `pid` or `-1`. |

Any `x8` outside `0..17` returns `-1` (`0xFFFF_FFFF_FFFF_FFFF`).

## 3. Executable Formats

The kernel image loader (`user_exec_image`, `user_spawn_image`, `user_exec_disk`) zeroes and synchronizes the target task's assigned arena `[arena_base, arena_end)` before loading every image, reserving the top 64 KiB (`[load_limit, arena_end)` where `load_limit = arena_end - 0x10000`) for `SP_EL0`:

### ELF64 Loader (`src/elf.S`)

Triggered when image size `>= 4` and the first 4 bytes equal `\x7fELF`. `elf64_load_in_arena` validates all headers before writing to user RAM:

- **ELF64 header (`Elf64_Ehdr`, 64 bytes):**
  - `EI_CLASS = ELFCLASS64 (2)`, `EI_DATA = ELFDATA2LSB (1)`, `EI_VERSION = EV_CURRENT (1)`
  - `e_type = ET_EXEC (2)`, `e_machine = EM_AARCH64 (183)`, `e_version = 1`, `e_ehsize = 64`
  - `e_entry` is 4-byte aligned; if `arena_base > 0x4020_0000` and `e_entry` is linked for `0x4020_0000+`, a relocation bias `arena_base - 0x4020_0000` is applied uniformly to `e_entry` and all `PT_LOAD` `p_vaddr` ranges (allowing position-independent `ET_EXEC` binaries to run in background slots `1..3`)
  - `e_phentsize >= 56`, `1 <= e_phnum <= 16`, `e_phoff >= 64`, and program headers fit within the file
- **Program headers (`PT_LOAD = 1`):**
  - At least one executable (`PF_X`) `PT_LOAD` segment containing relocated `e_entry`
  - `p_filesz <= p_memsz` and `[p_offset, p_offset + p_filesz)` within file bounds
  - Relocated `[p_vaddr, p_vaddr + p_memsz)` lies strictly within `[arena_base, load_limit)` without segment overlap
- **Loading & cache coherency:**
  - Copies `p_filesz`, zero-fills `.bss` (`[p_vaddr + p_filesz, p_vaddr + p_memsz)`), cleans D-cache (`dc cvau`, `dsb ish`), and invalidates I-cache (`ic ivau`, `dsb ish`, `isb`).

### Flat Binary Fallback (`user_exec_blob`)

Any executable without the `\x7fELF` header (or shorter than 4 bytes) is treated as a raw AArch64 flat `.bin`:

- Size must satisfy `1 <= size <= min(0x0010_0000, load_limit - arena_base)`
- Copied to `arena_base`, synchronized with `dc cvau`, `ic ivau`, `dsb ish`, and `isb`, and entered at `ELR_EL1 = arena_base` with `SP_EL0 = arena_end - 0x1000`.

## 4. `TalosFS` On-Image Layout (`src/ramfs.S`)

`TalosFS` is an immutable in-memory filesystem embedded in kernel `.rodata` at symbol `ramfs_table`. It consists of a contiguous array of 32-byte descriptors terminated by a 32-byte all-zero sentinel (`{0, 0, 0, 0}`):

| Offset | Size | Field | Description |
| --- | --- | --- | --- |
| `+0x00` | 8 bytes | `name_ptr` | Pointer to NUL-terminated ASCII filename (`0` marks end-of-table sentinel) |
| `+0x08` | 8 bytes | `data_ptr` | Pointer to immutable file payload bytes |
| `+0x10` | 8 bytes | `size` | Payload length in bytes |
| `+0x18` | 8 bytes | `flags` | Entry type: `0` = regular file (`FILE`), `1` = executable (`EXEC`) |

## 5. `TalosDiskFS` v1 On-Disk Layout (`src/diskfs.S`)

`TalosDiskFS` is a persistent contiguous-extent read-write filesystem layered over 512-byte VirtIO-Blk sectors (up to `256` sectors / `128 KiB`, defaulting to `128` sectors / `64 KiB` in `build/disk.img`). Unformatted disks without the `"TFS1"` magic leave raw `SYS_BLK_READ` / `SYS_BLK_WRITE` sectors untouched.

### Sector `0` — Superblock (`512` bytes, little-endian)

| Offset | Size | Field | Description |
| --- | --- | --- | --- |
| `+0x00` | 8 bytes | `magic` | `"TFS1\0\0\0\0"` (`0x0000_0000_3153_4654`) |
| `+0x08` | 4 bytes | `version` | `1` |
| `+0x0C` | 4 bytes | `total_sectors` | Filesystem sector count (`4 <= total_sectors <= min(blk_capacity, 256)`) |
| `+0x10` | 4 bytes | `dir_start` | First directory sector (`1`) |
| `+0x14` | 4 bytes | `dir_sectors` | Directory sector count (`2`, holding `16` entries) |
| `+0x18` | 4 bytes | `data_start` | First allocatable data sector (`3`) |
| `+0x1C` | 4 bytes | `max_files` | Maximum directory entries (`16`) |
| `+0x20` | 32 bytes | `alloc_bitmap` | 256-bit sector allocation bitmap (bits `0..2` reserved for metadata) |
| `+0x40` | 448 bytes | `reserved` | Zero-filled |

### Sectors `1`–`2` — Directory & Extent Table (`16` entries × `64` bytes)

| Offset | Size | Field | Description |
| --- | --- | --- | --- |
| `+0x00` | 32 bytes | `name` | NUL-terminated printable ASCII filename (`1..31` bytes, no `'/'`) |
| `+0x20` | 4 bytes | `flags` | Bit `0` (`1`): `IN_USE`; Bit `1` (`2`): `EXEC` |
| `+0x24` | 4 bytes | `start_sector` | First contiguous data sector (`>= 3`, or `0` when empty) |
| `+0x28` | 4 bytes | `sector_count` | Allocated contiguous 512-byte sectors |
| `+0x2C` | 4 bytes | `size_bytes` | Logical file length in bytes (`<= sector_count * 512`) |
| `+0x30` | 16 bytes | `reserved` | Zero-filled |
