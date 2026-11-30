# Talos v1.2.1 Kernel & Userspace ABI

This document defines the **Talos v1.2.1** hardware interface, virtual memory map, `EL0t` syscall ABI, kernel ring-buffer pipe & signal semantics, executable loader rules, `TalosFS` RAMFS layout, and `TalosDiskFS` persistent on-disk format. All **v1.0** (`0`–`11`) and **v1.1** (`12`–`17`) syscalls, register conventions, and filesystem structures remain 100% backward-compatible.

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
- On entry via `eret`, `SPSR_EL1 = 0` (`EL0t`, DAIF unmasked), `x0`–`x30 = 0`, and non-pipe per-TCB file descriptor slots (`0..3`) are reset to closed while inherited `FD_PIPE_RD`/`FD_PIPE_WR` slots from `SYS_SPAWN` are preserved.
- Preemptive IRQs (`.Lirq_common`) save and restore `SP_EL0` per trap frame so multiple `EL0t` tasks can execute and migrate across all 4 Cortex-A72 cores without stack cross-talk.

## 2. `SVC #0` Syscall ABI (`v1.0` Frozen `0`–`11` + `v1.1` `12`–`17` + `v1.2` `18`–`20`)

User programs invoke kernel services using `svc #0`:

- **Syscall number:** `x8`
- **Arguments:** `x0`–`x5`
- **Return value:** `x0` (`-1` / `0xFFFF_FFFF_FFFF_FFFF` on error or unknown syscall number)
- **Register preservation:** `x1`–`x30` and `SP_EL0` are preserved across `svc #0`; `x0` is overwritten with the syscall return value.
- **Per-process state:** Each 256-byte TCB owns a private 4-entry `fd_table` (`0..3`, supporting `FD_RAMFS = 1`, `FD_DISK_RO = 2`, `FD_DISK_RW = 3`, `FD_PIPE_RD = 4`, `FD_PIPE_WR = 5`), `sig_pending` / `sig_mask` (`+216..+223`), `user_return_sp`, `user_exit_code`, and `[arena_base, arena_end)` bounds.
- **Unified path namespace:** Paths prefixed with `/disk/<name>` (`1..31` printable non-`/` ASCII characters) route to `TalosDiskFS` on VirtIO-Blk; unprefixed paths resolve in embedded `TalosFS` (`.rodata`).
- **Fault isolation:** Non-`SVC` synchronous exceptions from `EL0` are trapped by `EL1`, logged (`ESR_EL1`, `ELR_EL1`, `FAR_EL1`) directly to PL011 UART0 (bypassing any active shell `io_putc_hook` redirection, just like `EL1` panic dumps), and unwound cleanly on the faulting task's TCB with exit code `-1`.

| `x8` | Name | Signature | Behavior & Bounds |
| --- | --- | --- | --- |
| `0` | `SYS_EXIT` | `(code)` -> `!` | Never returns; closes all open FDs (including pipe ends) on the calling TCB, releases its arena slot(s), detaches/reaps unawaited `EL0`-spawned children, and returns `code` to the kernel caller. |
| `1` | `SYS_WRITE` | `(buf, len)` -> `n \| -1` | Validates `buf` strictly within `[arena_base, arena_end - 1]` (even when `len == 0`, rejecting `arena_end`), `len <= 256`, and `[buf, buf + len)` within `[arena_base, arena_end)` without wrap-around; writes atomically to UART0; returns `len` or `-1`. |
| `2` | `SYS_GETTICKS` | `()` -> `ticks` | Returns Core 0 monotonic `100 Hz` timer tick count. |
| `3` | `SYS_YIELD` | `()` -> `0` | Cooperatively yields the CPU to the scheduler; returns `0`. |
| `4` | `SYS_OPEN` | `(path_ptr)` -> `fd \| -1` | Validates a NUL-terminated path of at most 64 bytes inside `[arena_base, arena_end)`, resolves `/disk/<name>` in `TalosDiskFS` (read-only FD) or `<name>` in `TalosFS`, allocates the lowest free per-TCB FD slot `0..3`, and returns `fd` or `-1` (`EMFILE` when all 4 slots are open). |
| `5` | `SYS_READ` | `(fd, buf, count)` -> `n \| -1` | Validates open `fd` in `0..3` (`TalosFS`, `TalosDiskFS` with generation match, or `FD_PIPE_RD`), `buf` strictly within `[arena_base, arena_end - 1]` (even when `count == 0`), `count <= 4096`, and `[buf, buf + count)` within `[arena_base, arena_end)`; rejects `FD_PIPE_WR`; on `FD_PIPE_RD` blocks until bytes arrive or all writers close (`0` EOF); returns bytes read or `-1`. |
| `6` | `SYS_CLOSE` | `(fd)` -> `0 \| -1` | Validates open `fd` in `0..3` on the calling TCB, decrements kernel pipe refcount if `FD_PIPE_RD`/`FD_PIPE_WR` (freeing the pipe when `readers == 0 && writers == 0`), marks the slot free, and returns `0` or `-1`. |
| `7` | `SYS_CPU_ID` | `()` -> `cpu` | Returns executing Cortex-A72 core ID (`MPIDR_EL1 & 0xFF`, `0..3`). |
| `8` | `SYS_SLEEP` | `(ticks)` -> `0` | Sleeps calling task for `ticks` Core 0 timer ticks (`0` yields immediately; durations above `INT64_MAX` are clamped to `INT64_MAX`; enforces `wake_tick` across non-fatal `SIGCHLD` wakeups while waking promptly on pending fatal signals); returns `0`. |
| `9` | `SYS_BLK_READ` | `(sector, buf)` -> `0 \| -1` | Validates `buf` in `[arena_base, arena_end - 512]` and `sector < capacity`; reads a 512-byte VirtIO-Blk sector into `buf`; returns `0` or `-1`. |
| `10` | `SYS_BLK_WRITE` | `(sector, buf)` -> `0 \| -1` | Validates `buf` in `[arena_base, arena_end - 512]`, writable media, and `sector < capacity`; writes a 512-byte VirtIO-Blk sector from `buf`; returns `0` or `-1`. |
| `11` | `SYS_GETC` | `()` -> `byte` | Blocks with local IRQs enabled until 1 byte arrives from PL011 UART0 (or redirected shell `<` input; intercepts `0x03` `Ctrl+C` as `SIGINT` when a foreground job is active and wakes cleanly on pending fatal signals); returns `0..255`. |
| `12` | `SYS_CREATE` | `(path_ptr, flags)` -> `fd \| -1` | **(v1.1)** Validates `/disk/<name>` inside `[arena_base, arena_end)` and RW formatted `TalosDiskFS`; creates or truncates `<name>` (`flags != 0` sets `EXEC`), advances the slot's generation counter (invalidating pre-existing FDs to the truncated entry), allocates lowest free per-TCB FD `0..3` as writable, and returns `fd` or `-1`. |
| `13` | `SYS_FD_WRITE` | `(fd, buf, count)` -> `n \| -1` | **(v1.1 / v1.2)** Validates writable `FD_DISK_RW` (matching slot generation) or `FD_PIPE_WR` `fd` in `0..3`, `buf` in `[arena_base, arena_end - 1]` (even when `count == 0`), `count <= 4096`, and `[buf, buf + count)` within `[arena_base, arena_end)`; on `FD_PIPE_WR` returns `-1` (`EPIPE`) when `readers == 0` or sleeps while full (`512` bytes); returns bytes written or `-1`. |
| `14` | `SYS_UNLINK` | `(path_ptr)` -> `0 \| -1` | **(v1.1)** Validates `/disk/<name>` inside `[arena_base, arena_end)`, frees the `TalosDiskFS` directory entry and extent bitmap bits, advances the slot's generation counter so any stale open FDs permanently return `-1` even if the slot is reused, and returns `0` or `-1`. |
| `15` | `SYS_GETPID` | `()` -> `pid` | **(v1.1)** Returns the calling process's scheduler TCB ID (`0..7`). |
| `16` | `SYS_SPAWN` | `(path_ptr)` -> `pid \| -1` | **(v1.1 / v1.2)** Validates executable path (`TalosFS` or `/disk/<name>` with `EXEC` flag) inside `[arena_base, arena_end)`, allocates a background 512 KiB arena slot and dynamic TCB (`4..7`, `ANY` CPU affinity), inherits parent's open `FD_PIPE_RD`/`FD_PIPE_WR` descriptors (incrementing pipe refcounts), loads the ELF64 or flat `.bin` image, wakes secondary cores via `SGI 0`, and returns child `pid` (`4..7`) or `-1`. |
| `17` | `SYS_WAIT` | `(pid, status_ptr)` -> `pid \| -1` | **(v1.1)** Validates `pid` (`-1` for any child of calling TCB, or `4..7`) and optional 8-byte-aligned `status_ptr` (`0` or within `[arena_base, arena_end - 8]`); blocks until matching child exits (woken promptly by `SIGCHLD`), stores 64-bit exit code to `*status_ptr` when non-zero, reaps the `ZOMBIE` TCB, and returns reaped `pid` or `-1`. |
| `18` | `SYS_PIPE` | `(fds_ptr)` -> `0 \| -1` | **(v1.2)** Validates `fds_ptr` is 8-byte aligned and `[fds_ptr, fds_ptr + 16)` lies within `[arena_base, arena_end)`. Requires at least 2 free per-TCB FD slots and 1 free kernel pipe (`PIPE_MAX = 4`, `512`-byte ring buffer); allocates lowest free `read_fd` (`FD_PIPE_RD`) and `write_fd` (`FD_PIPE_WR`), stores two `uint64_t` FDs at `[fds_ptr + 0]` and `[fds_ptr + 8]`, and returns `0` or `-1` without leaking resources. |
| `19` | `SYS_DUP2` | `(oldfd, newfd)` -> `newfd \| -1` | **(v1.2)** Validates open `oldfd` in `0..3` and `newfd` in `0..3`. If `oldfd == newfd`, returns `newfd` (no-op). Otherwise increments `oldfd` pipe refcount (if pipe), closes active `newfd` (if open), copies the 24-byte `fd_table` entry from `oldfd` to `newfd`, and returns `newfd` or `-1`. |
| `20` | `SYS_KILL` | `(pid, sig)` -> `0 \| -1` | **(v1.2)** Sends software signal `sig` (`0` = liveness probe, `SIGINT = 2`, `SIGKILL = 9`, `SIGPIPE = 13`, `SIGTERM = 15`, `SIGCHLD = 17`) to active `EL0t` task `pid`. Rejects kernel tasks (`0..3`, except `SYS_KILL(own_pid, 0)` liveness probe), kernel workers (`worker-a`/`worker-b`), free/zombie slots, and invalid signal numbers with `-1`. |

Any `x8` outside `0..20` returns `-1` (`0xFFFF_FFFF_FFFF_FFFF`).

### Software Signal Contract (`v1.2`)

| Signal | Number | Default Action | Exit Status (`SYS_WAIT` / Shell) |
| --- | --- | --- | --- |
| `SIGINT` | `2` | Terminate (also delivered by `Ctrl+C` to foreground `EL0t` job) | `130` (`128 + 2`) |
| `SIGKILL` | `9` | Terminate (unmaskable) | `137` (`128 + 9`) |
| `SIGPIPE` | `13` | Terminate (when explicitly signaled; `SYS_FD_WRITE` on a closed-reader pipe returns `-1` `EPIPE`) | `141` (`128 + 13`) |
| `SIGTERM` | `15` | Terminate (default signal for shell `kill <pid>`) | `143` (`128 + 15`) |
| `SIGCHLD` | `17` | Ignored; posted to `TCB_PARENT` on child exit to wake sleeping `SYS_WAIT` callers | N/A |

- Pending fatal signals are checked and delivered safely at `EL0t` return boundaries (`.Lel0_sync`, `.Lirq_common` when `SPSR_EL1[4:0] == 0`, and `user_exec` pre-`eret`), unwinding through `user_exit_to_kernel(128 + sig)` so open pipe FDs, arena slots, and child links are cleanly reclaimed with zero kernel lock corruption.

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
