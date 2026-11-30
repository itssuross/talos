# Talos Kernel Architecture

This document explains how Talos (`v1.2.0`) operates internally across every subsystem—from cold reset on Core `0` to stage-1 MMU isolation, symmetric 4-core Cortex-A72 scheduling, concurrent `EL0t` processes, kernel ring-buffer pipes, asynchronous software signals, VirtIO-Blk split virtqueues, `TalosDiskFS` persistent extents, and interactive shell job control & I/O redirection. Every address, register value, and symbol name corresponds directly to the pure AArch64 assembly sources in `src/` and `user/`.

For the external ABI contract (syscall numbers, pointer-bounds rules, binary headers, and on-disk structures), see [`docs/ABI.md`](ABI.md).

---

## 1. Boot & Exception Level Transitions (`src/boot.S`, `src/vectors.S`, `src/exceptions.S`)

### Cold Reset on Core `0` (`_start`)

QEMU loads `talos.elf` at physical RAM address `0x4008_0000` (`linker.ld`) and enters `_start` in `.text.boot`:

1. **Interrupt masking & primary selection:** `_start` immediately masks all asynchronous exceptions (`msr daifset, #0xf`) and checks `MPIDR_EL1` affinity bits (`0x00FF_00FF_FFFF`). Any non-zero core that enters `_start` directly is parked in a low-power `.Lpark` (`wfe`) loop until Core `0` explicitly boots it via PSCI `CPU_ON`.
2. **`EL2` -> `EL1h` drop:** `_start` inspects `CurrentEL` (`cmp x0, #0x8`, i.e., `EL2`). If entered at `EL2`:
   - Writes `HCR_EL2 = (1 << 31)` (`RW = 1`) so `EL1` executes in AArch64 state.
   - Writes `SPSR_EL2 = 0x3c5` (`D`, `A`, `I`, `F` masked; `M[3:0] = 0b0101` = `EL1h`).
   - Sets `ELR_EL2 = .Lel1_entry` and executes `eret`.
3. **EL1 architectural setup (`.Lel1_entry`):**
   - Enables FP/SIMD access by setting `CPACR_EL1.FPEN = 0b11` (`#(3 << 20)`), followed by `isb`.
   - Selects `SP_EL1` (`msr spsel, #1; isb`) and initializes `sp` to `__stack_top` (the top of the 16 KiB `.stack` section in `linker.ld`).
   - Zeroes `[__bss_start, __bss_end)` in 16-byte `stp xzr, xzr` strides.
   - Clears `x29` and `x30` to terminate frame backtraces and branches to `kmain` (`src/main.S`).

### Kernel Initialization Pipeline (`src/main.S`)

`kmain` brings subsystems online in strict dependency order with IRQs masked on Core `0`:

```text
uart_init -> exceptions_init -> mmu_init -> blk_init -> diskfs_init -> pipe_init
  -> gic_init -> timer_init -> sched_init -> smp_init
  -> sched_spawn(worker-a, worker-b) -> await secondary worker hits (<= 125 ms)
  -> print v1.2.0 banner -> irq_enable -> shell_run
```

If `shell_run` ever returns, `kmain` branches to `psci_system_off`.

### Exception Vector Table (`src/vectors.S`)

`exceptions_init` loads `VBAR_EL1` with `vectors`, a 2048-byte aligned table containing 16 entries of 128 bytes each (`0x000`–`0x780`):

| Offset | Slot | Source & Exception Type | Handler Path |
| --- | --- | --- | --- |
| `0x000`–`0x180` | `0`–`3` | Current EL with `SP0` (`EL1t`) Sync / IRQ / FIQ / SError | `.Lexception_common` -> `panic_exception` |
| `0x200` | `4` | Current EL with `SPx` (`EL1h`) Synchronous | `.Lexception_common` -> `panic_exception` |
| `0x280` | `5` | Current EL with `SPx` (`EL1h`) IRQ | `.Lirq_common` -> `irq_dispatch` |
| `0x300`–`0x380` | `6`–`7` | Current EL with `SPx` (`EL1h`) FIQ / SError | `.Lexception_common` -> `panic_exception` |
| `0x400` | `8` | Lower EL (AArch64 / `EL0t`) Synchronous | `.Lel0_sync` -> `el0_sync_dispatch` |
| `0x480` | `9` | Lower EL (AArch64 / `EL0t`) IRQ | `.Lirq_common` -> `irq_dispatch` |
| `0x500`–`0x780` | `10`–`15` | Lower EL AArch64 FIQ/SError & Lower EL AArch32 | `.Lexception_common` -> `panic_exception` |

Every active stub allocates a **272-byte trap frame** on `SP_EL1`:

```text
+0x000 .. +0x0EF : x0  .. x29  (30 × 8 bytes)
+0x0F0           : x30 (LR)
+0x0F8           : original SP_EL1 (panic) or SP_EL0 (.Lel0_sync AND .Lirq_common)
+0x100           : ELR_EL1
+0x108           : SPSR_EL1
```

Both `.Lel0_sync` and `.Lirq_common` save and restore `SP_EL0` in `[sp, #248]` (`+0x0F8`) so preemptive timer/SGI context switches across concurrent `EL0t` tasks on the same core never cross-contaminate user stack pointers. Before executing `eret` back to `EL0t` (unconditionally in `.Lel0_sync`, and when `SPSR_EL1[4:0] == 0` in `.Lirq_common`), both paths invoke `sched_check_pending_signal`; if a fatal signal is pending, the vector stub branches directly to `user_exit_to_kernel(128 + sig)` to unwind cleanly without holding any kernel lock.

### Synchronous `ESR_EL1.EC` Decoding & Fault Isolation (`src/exceptions.S`)

- **Lower-EL Synchronous (`el0_sync_dispatch`):** Extracts `ESR_EL1.EC` (`ubfx x1, x20, #26, #6`).
  - `EC == 0x15` (`SVC` instruction from AArch64): routes to `syscall_dispatch` (`src/syscall.S`), which updates `[frame + 0]` (`x0`) with the return value and returns cleanly to `.Lel0_sync` -> `eret`.
  - Any other `EC`: prints `[EL0 fault] ESR_EL1=... ELR_EL1=... FAR_EL1=...` and unwinds the faulting task's TCB cleanly via `user_exit_to_kernel(-1)` without crashing the kernel or disturbing other cores.
- **EL1 Fatal Faults (`panic_exception`):** Dumps the vector name, `ESR_EL1`, `ELR_EL1`, `FAR_EL1`, `SPSR_EL1`, `SP`, and all 31 general-purpose registers `x00`–`x30`, then shuts down cleanly via `psci_system_off`.

---

## 2. Stage-1 EL1 MMU & User Arena Partitioning (`src/mmu.S`, `src/sched.S`)

Talos uses a 2-level identity-mapped stage-1 translation scheme rooted in `TTBR0_EL1`, with three 4 KiB-aligned tables allocated in `.bss`: `mmu_l1`, `mmu_l2_dev`, and `mmu_l2_ram`.

- **`MAIR_EL1 = 0x0000_0000_0000_FF00`:** `Attr0 = 0x00` (Device-nGnRnE), `Attr1 = 0xFF` (Normal WBWA Cacheable).
- **`TCR_EL1 = 0x0080_3519 | (IPS << 32)`:** `T0SZ = 25` (39-bit VA), `TG0 = 4 KiB` (2 MiB L2 blocks), `SH0 = Inner Shareable`, `EPD1 = 1`.
- **`L2[1]` (`0x4020_0000`–`0x403F_FFFF`):** Mapped with `AP[2:1] = 0b01` (`EL1/EL0 RW`), `PXN = 1`, `UXN = 0`, while all kernel DRAM (`L2[0]`, `L2[2..63]`) and MMIO (`L1[0]`) enforce `AP[2:1] = 0b00` (`EL1` only) and `UXN = 1`.

### 4-Slot `EL0t` Arena Allocator (`arena_bitmap` in `src/sched.S`)

To run multiple concurrent `EL0t` processes across all 4 Cortex-A72 cores prior to per-process `TTBR0_EL1` page tables (`v2.0.0`), `sched_alloc_arena` partitions `0x4020_0000`–`0x403F_FFFF` into four 512 KiB slots (`Slot s` = `0x4020_0000 + (s << 19)`):
- **Idle foreground fast path:** When `arena_bitmap == 0`, foreground `exec` zeroes the entire 2 MiB block, claims Slots `0` and `3` (`mask = 0b1001`, `[0x4020_0000, 0x4040_0000)`, `SP_EL0 = 0x403FF000`), and leaves middle Slots `1` (`0x4028_0000`–`0x4030_0000`) and `2` (`0x4030_0000`–`0x4038_0000`) free for children spawned via `SYS_SPAWN`.
- **Concurrent background/foreground slots:** Background spawns (`sched_alloc_arena(1)`) claim the first free slot in order `1, 2, 3, 0`; foreground `exec` while background slots are active claims Slot `0` (`[0x4020_0000, 0x4028_0000)`, `SP_EL0 = 0x4027F000`), zeroing only its own 512 KiB window and broadcasting `dc cvau` + `ic ialluis`.

---

## 3. Symmetric 4-Core SMP, Lock Ordering & 256-Byte TCBs (`src/smp.S`, `src/spinlock.S`, `src/sched.S`)

### Pre-MMU-Safe Spinlocks & Strict Lock Hierarchy

All kernel spinlocks mask local IRQs (`mrs xN, daif; msr daifset, #2; isb`) before `spin_lock` and restore `DAIF` after `spin_unlock`, preventing intra-core preemption deadlocks (for example, when an `EL0t` task enters `SVC #0` with `DAIF.I = 1` on a core whose preempted thread held `uart_lock` or `blk_lock`):

```text
sched_lock       (top-level scheduler, signals & arena bitmap; never acquires pipe_lock or lower locks)
pipe_lock        (kernel ring-buffer pipe pool; always released before calling sched_sleep)
diskfs_lock ───► blk_lock   (filesystem serializes Sector 0/1/2 + extent I/O over VirtIO-Blk)
uart_lock        (leaf lock; serializes PL011 TX lines and atomic uart_write buffers)
uart_rx_lock     (leaf lock; serializes IRQ-safe 256-byte PL011 RX ring buffer & Ctrl+C polling)
```

### 256-Byte Per-Task Control Blocks (`TCB_SHIFT = 8`) & `TPIDR_EL1`

`tcb_table` holds 8 × 256-byte TCBs (`2 KiB` in `.bss`), and every core maintains its active TCB pointer in `TPIDR_EL1` (updated in `sched_init`, `sched_register_idle`, and `.Lreschedule` right before `context_switch`), giving `syscall_dispatch` 1-cycle lock-free access to per-process state:

| Offset | Size | Field | Description |
| --- | --- | --- | --- |
| `+0x00` | 8 B | `sp` | Saved `SP_EL1` (`context_switch` 96-byte frame) |
| `+0x08` | 8 B | `TCB_STATE` | `0 = UNUSED`, `1 = READY`, `2 = RUNNING`, `3 = SLEEPING`, `4 = ZOMBIE` |
| `+0x10` | 8 B | `TCB_ID` | Slot index (`0`–`7`) |
| `+0x18`..`+0x3F` | 40 B | Scheduler stats | `switches`, `ticks`, `name` ptr, `affinity` (`0..3` or `-1`), `last_cpu`, `wake_tick` |
| `+0x40` | 8 B | `TCB_USER_RET_SP` | Saved `SP_EL1` frame pointer for `user_exec` -> `user_exit_to_kernel` |
| `+0x48` | 8 B | `TCB_EXIT_CODE` | Exit status recorded on `SYS_EXIT`, `EL0` fault (`-1`), or background return |
| `+0x50`..`+0x5F` | 16 B | `arena_base`, `arena_end` | Enforced user pointer bounds `[arena_base, arena_end)` |
| `+0x60`..`+0x6F` | 16 B | `is_user`, `parent_tcb` | Active `EL0t` flag and owning parent TCB pointer for `sched_wait` |
| `+0x70`..`+0xCF` | 96 B | `fd_table[4]` | 4 × 24-byte private FDs (`type`: `0` closed, `1` `TalosFS`, `2` `DiskFS` RO, `3` `DiskFS` RW, `4` `FD_PIPE_RD`, `5` `FD_PIPE_WR`) |
| `+0xD0`..`+0xD7` | 8 B | `arena_mask`, `spawn_flags` | Owned 4-bit arena mask and waitable ownership flags (`shell` vs `EL0`) |
| `+0xD8`..`+0xDF` | 8 B | `sig_pending`, `sig_mask` | Pending software signal bitmask (`+216`) and reserved signal mask (`+220`, `SIGKILL` unmaskable) |
| `+0xE8`..`+0xFF` | 24 B | `name_buf` | Inline NUL-terminated task name copy |

When a waitable background `EL0t` task exits, `task_trampoline` calls `sched_close_tcb_fds` before taking `sched_lock` (ensuring any unclosed pipe ends decrement refcounts and wake peer readers/writers), releases any remaining `arena_mask` bits, stores `TCB_EXIT_CODE`, posts `SIGCHLD` to `TCB_PARENT` (waking a sleeping parent in `SYS_WAIT`), and transitions `TCB_STATE` to `ZOMBIE` (`4`) until reaped by `sched_wait` (`wait`/`fg` in shell or `SYS_WAIT` in `EL0t`), or automatically detached/reaped by `sched_detach_el0_children` if its `EL0t` parent exits first.

### Kernel Ring-Buffer Pipes & Asynchronous Signals (`src/pipe.S`, `src/sched.S`, `src/vectors.S`)

- **SMP-safe pipe pool (`src/pipe.S`):** Allocates `PIPE_MAX = 4` pipes, each pairing a 32-byte descriptor (`head`, `tail`, `count`, `readers`, `writers`, `in_use`) with a 512-byte circular buffer (`2048` bytes total in `.bss`), guarded by `pipe_lock`. Blocking reads (`count == 0 && writers > 0`) and blocking writes (`count == 512 && readers > 0`) always release `pipe_lock` before checking `TCB_SIG_PENDING` and calling `sched_sleep(1)`, strictly preserving lock ordering. Across `SYS_SPAWN`, `sched_spawn_user` snapshots the parent's `FD_PIPE_RD`/`FD_PIPE_WR` entries and increments pipe refcounts *before* taking `sched_lock` (rolling back on spawn failure).
- **`EL0t` signal delivery (`src/sched.S`, `src/vectors.S`):** `sched_send_signal(pid, sig)` validates `TCB_IS_USER != 0` under `sched_lock`, sets `1 << sig` in `TCB_SIG_PENDING`, wakes `SLEEPING` targets on fatal signals (`SIGINT`, `SIGKILL`, `SIGPIPE`, `SIGTERM`), and broadcasts `SGI 0` to secondary cores (`0x0e`). At `.Lel0_sync`, `.Lirq_common` (`SPSR_EL1[4:0] == 0`), and `user_exec` pre-`eret`, `sched_check_pending_signal` extracts the lowest pending fatal signal via `rbit`+`clz` and branches to `user_exit_to_kernel(128 + sig)`.

---

## 4. Storage, `TalosDiskFS`, and Shell Redirection (`src/virtio_blk.S`, `src/diskfs.S`, `src/shell.S`)

### `TalosDiskFS` Contiguous Extent Filesystem (`src/diskfs.S`)

Layered over `blk_read_sector` and `blk_write_sector` under `diskfs_lock`:
- **Superblock probing (`diskfs_init` / `.Lload_superblock`):** Validates `"TFS1\0\0\0\0"` magic (`0x0000000031534654`), `version == 1`, `dir_start == 1`, `dir_sectors == 2`, `data_start == 3`, `max_files == 16`, and `4 <= total_sectors <= min(blk_capacity, 256)` on Sector `0`. Raw/unformatted disks return `-1` without modifying Sector `0`.
- **First-fit contiguous extent growth (`diskfs_write`):** When a write extends past `sector_count * 512`, `diskfs_write` clears the file's current extent bits in the in-memory superblock bitmap, finds the first contiguous run of `ceil(end_pos / 512)` free sectors in `[3, total_sectors)`, relocates existing sectors if `new_start != old_start`, zero-fills newly added sectors, writes payload sectors first, and finally commits the directory sector (`1` or `2`) followed by Sector `0`.

### Shell History, Job Control, TCB-Scoped `<` / `>` Redirection, and `top` (`src/shell.S`, `src/uart.S`, `src/exceptions.S`)

- **Command history:** `shell_readline` maintains a 16 × 128-byte ring buffer (`history_ring`) with a 3-state ANSI CSI parser (`\x1b[A` Up, `\x1b[B` Down, and clean suppression of other CSI sequences).
- **Interactive job control & `Ctrl+C` (`shell_fg_pid`, `uart_poll_ctrl_c`):** `shell.S` tracks the active foreground `EL0t` task in `shell_fg_pid` (`-1` at prompt, `0` during foreground `exec`/`user`, or `4..7` during `fg [id]`) and exposes `jobs`, `fg [id]`, and `kill <pid> [sig]`. On every Core `0` timer tick (`PPI 30`) while `shell_fg_pid >= 0`, `irq_dispatch` calls `uart_poll_ctrl_c` (`src/uart.S`), which drains PL011 RX under `uart_rx_lock` (never `uart_lock`), preserves normal bytes in a 256-byte software RX ring buffer (`uart_rx_buf`), and consumes `0x03` (`Ctrl+C`) to dispatch `sched_send_signal(shell_fg_pid, SIGINT)`.
- **Zero-ABI-change `<` / `>` redirection:** `src/uart.S` exposes `io_putc_hook`, `io_getc_hook`, and `io_hook_tcb`. When `shell_run` parses `< <source>` (`TalosFS`, `/disk/<file>`, or `sector:<N>`) or `> <target>` (`/disk/<file>` or `sector:<N>`), it sets `io_hook_tcb` to Core `0`'s `shell` TCB (`TPIDR_EL1`). Foreground built-in commands and foreground `EL0t` processes (`SYS_WRITE`, `SYS_GETC`) transparently stream through `shell_redir_in_buf` / `shell_redir_out_buf`, while concurrent background tasks on other TCBs continue writing directly to PL011 UART0. `.Lredir_finish` flushes output and resets hooks on every normal return and `EL0` fault unwind.
- **Live `top` monitor:** Renders ANSI-cleared 50-tick (`0.5 s`) snapshots of per-core `IRQ_TICKS`, `TICKS/S`, `SGI_IPI`, active `EL0t` arena slots, `TalosDiskFS` sector/file usage, and `EL1h`/`EL0t` TCB states, polling `uart_try_getc` every tick to exit immediately on `'q'` or `Ctrl+C`.

---

## 5. Module Dependency Map

```text
                       ┌──────────────────────────┐
                       │   src/boot.S (_start,    │
                       │    secondary_entry)      │
                       └──────┬────────────┬──────┘
                              │ Core 0     │ Cores 1..3
                              ▼            ▼
                       ┌────────────┐  ┌──────────────────┐
                       │ src/main.S │  │   src/smp.S      │
                       │  (kmain)   │◄─┤(smp_secondary_   │
                       └──┬──┬──┬───┘  │ main, CPU_ON)    │
                          │  │  │      └──┬───┬───┬───┬───┘
       ┌──────────────────┘  │  └─────────┼───┘   │   │
       ▼                     ▼            ▼       ▼   ▼
┌─────────────┐       ┌────────────┐ ┌────────┐ ┌────────┐ ┌───────────┐
│ src/shell.S │──────►│src/sched.S │ │src/    │ │src/    │ │src/       │
│(26 cmds, <>,│       │(8x256B TCB,│ │mmu.S   │ │gic.S   │ │timer.S    │
│ hist, top)  │       │TPIDR,arena)│ │(L1/L2) │ │(PPI30, │ │(100 Hz)   │
└──┬──┬───┬───┘       └─────┬──────┘ └────────┘ │ SGI0)  │ └─────┬─────┘
   │  │   │                 │                   └───▲────┘       │
   │  │   ▼                 ▼                       │            ▼
   │  │ ┌──────────────┐ ┌──────────────────┐   ┌───┴───────────────┐
   │  │ │src/syscall.S │ │  src/spinlock.S  │   │ src/vectors.S +   │
   │  │ │(18 SVCs,TCB) │ │(ldaxr/stxr/stlr) │   │ src/exceptions.S  │
   │  │ └──┬───┬───┬───┘ └────▲──────▲──────┘   └───────────────────┘
   │  │    │   │   │          │      │
   │  ▼    ▼   │   ▼          │      │
   │ ┌───────┐ │ ┌────────────┴─┐    │
   │ │src/   │ │ │ src/diskfs.S │────┤
   │ │elf.S  │ │ │ (TalosDiskFS)│    │
   │ └───────┘ │ └──────┬───────┘    │
   ▼           ▼        ▼            │
┌──────────────┐ ┌──────────────┐    │  ┌──────────────┐
│ src/ramfs.S  │ │src/          │────┘  │ src/uart.S + │
│ (TalosFS +   │ │virtio_blk.S  │       │ src/string.S │
│  user/*.elf) │ │(v1/v2 DMA)   │       │ (hooks, fmt) │
└──────────────┘ └──────────────┘       └──────────────┘
```

### File-by-File Breakdown

| File | Subsystem | Key Exported Symbols |
| --- | --- | --- |
| `linker.ld` | Kernel linker script | Maps kernel at `0x4008_0000`, defines `__bss_start`, `__bss_end`, `__stack_top` (16 KiB) |
| `src/boot.S` | Reset & EL drop | `_start`, `secondary_entry` (`secondary_stacks` 3 × 4 KiB) |
| `src/main.S` | Boot orchestrator | `kmain`, `worker_a_cpu_hits`, `worker_b_cpu_hits` |
| `src/vectors.S` | Exception table | `vectors` (2048-byte aligned, 16 slots × 128 B, `SP_EL0`-preserving 272 B trap frames) |
| `src/exceptions.S` | Trap & PSCI | `exceptions_init`, `irq_enable`, `irq_disable`, `irq_dispatch`, `el0_sync_dispatch`, `panic_exception`, `psci_system_off`, `psci_system_reset` |
| `src/mmu.S` | Stage-1 MMU | `mmu_init`, `mmu_init_secondary` (`mmu_l1`, `mmu_l2_dev`, `mmu_l2_ram`) |
| `src/gic.S` | GICv2 driver | `gic_init`, `gic_init_cpu`, `gic_enable_irq`, `gic_ack_irq`, `gic_eoi_irq`, `gic_send_sgi` |
| `src/timer.S` | Generic Timer | `timer_init`, `timer_init_cpu`, `timer_irq_handler`, `timer_get_ticks`, `timer_get_core_ticks` |
| `src/spinlock.S` | Synchronization | `spin_lock`, `spin_unlock` |
| `src/smp.S` | 4-core SMP | `smp_init`, `smp_secondary_main`, `smp_is_online`, `smp_online_count`, `smp_record_sgi`, `smp_get_sgi_count` |
| `src/sched.S` | Task, signal & arena sched | `sched_init`, `sched_spawn`, `sched_spawn_user`, `sched_wait`, `sched_close_tcb_fds`, `sched_send_signal`, `sched_check_pending_signal`, `sched_alloc_arena`, `sched_free_tcb_arena`, `sched_get_arena_mask`, `sched_get_tcb` |
| `src/pipe.S` | Kernel IPC pipes | `pipe_init`, `pipe_create`, `pipe_ref_inc`, `pipe_close_end`, `pipe_read`, `pipe_write` (4 × 512 B SMP ring buffers) |
| `src/syscall.S` | EL0t & 21 SVCs | `user_exec`, `user_exit_to_kernel`, `syscall_dispatch`, `user_exec_image`, `user_exec_blob`, `user_spawn_image`, `user_exec_disk`, `user_run_demo` |
| `src/elf.S` | ELF64 loader | `elf64_load`, `elf64_load_in_arena` |
| `src/ramfs.S` | Read-only FS | `ramfs_lookup`, `ramfs_get_entry`, `ramfs_table` (`spinner.bin`, `hello.bin`, `reader.bin`, `fault.bin`, `blktest.bin`, `user/*.elf`) |
| `src/diskfs.S` | Persistent FS | `diskfs_init`, `diskfs_mount`, `diskfs_format`, `diskfs_lookup`, `diskfs_open`, `diskfs_create`, `diskfs_read`, `diskfs_write`, `diskfs_unlink`, `diskfs_get_entry`, `diskfs_list` |
| `src/virtio_blk.S` | Block storage | `blk_init`, `blk_read_sector`, `blk_write_sector`, `blk_get_info` |
| `src/uart.S` | Serial, RX ring & hooks | `uart_init`, `uart_putc`, `uart_write`, `uart_getc`, `uart_try_getc`, `uart_poll_ctrl_c`, `uart_puts`, `uart_puthex`, `uart_putdec`, `io_putc_hook`, `io_getc_hook`, `io_hook_tcb` |
| `src/string.S` | Parsing utils | `strcmp`, `skip_spaces`, `parse_hex64`, `parse_u64` |
| `src/shell.S` | Interactive CLI | `shell_readline` (16-slot history), `shell_run` (29 commands, `jobs`/`fg`/`kill`, `shell_fg_pid`, `<`/`>` redirection, `top`) |
| `user/user.ld` | User linker script | Links standalone `EL0t` ELF64 programs at `0x4020_0000` |
| `user/echo.S` | User binary | `echo.elf` — interactive or `<`-redirected `SYS_GETC` / `SYS_WRITE` line echo |
| `user/sysinfo.S` | User binary | `sysinfo.elf` — `.bss` zeroing, `SYS_CPU_ID`, and `SYS_GETTICKS` check |
| `user/selftest.S` | Regression suite | `selftest.elf` — 33 adversarial `EL0t` ABI, bounds, pipes, `SYS_DUP2`, `SYS_KILL`, multi-core FD isolation, and `TalosDiskFS` checks |
