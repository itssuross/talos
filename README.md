# Talos

**Talos** (`itssuross/talos`) is a bare-metal AArch64 microkernel written **100% in pure ARM64 assembly (`.S`)** with zero C, zero Rust, and zero external libraries. Targeting QEMU's 4-core Cortex-A72 `virt` platform, it boots from `EL2` into `EL1h`, brings up stage-1 virtual memory, symmetric 4-core SMP scheduling, concurrent `EL0t` user processes, SMP-safe kernel ring-buffer pipes, asynchronous software signals, persistent `TalosDiskFS` storage over VirtIO-Blk, an embedded `TalosFS` RAMFS, and a 29-command interactive shell with job control (`jobs`, `fg`, `kill`, `Ctrl+C`), `<`/`>` redirection, and live `top`—all licensed under the **MIT License**.

### Highlights

- **100% Pure AArch64 Assembly:** Every kernel subsystem and standalone user binary is hand-written `.S`, built cleanly with zero warnings on both Clang/LLD and GNU `aarch64-elf-*` binutils under strict [`AGENTS.md`](AGENTS.md) 1-file-per-commit and dual-toolchain verification rules.
- **Kernel Pipes & Asynchronous Signals (`v1.2.0`):** SMP-safe `4 × 512`-byte kernel ring-buffer pipes (`src/pipe.S`, `SYS_PIPE = 18`, `SYS_DUP2 = 19`) with reference-counted EOF/`EPIPE` handling and pipe inheritance across `SYS_SPAWN`, plus per-TCB software signals (`SIGINT`, `SIGKILL`, `SIGPIPE`, `SIGTERM`, `SIGCHLD`, `SYS_KILL = 20`) delivered cleanly at `EL0t` return boundaries with `128 + sig` exit codes.
- **Concurrent `EL0t` Processes & 4-Core SMP:** PSCI `CPU_ON` bring-up, per-core banked GICv2 interfaces, 100 Hz ARM Generic Timers (`PPI 30`), `SGI 0` reschedule IPIs, IRQ-masked exclusive-monitor spinlocks, 8 × 256-byte TCBs (`TPIDR_EL1`), private per-process `fd_table`s, and 4-slot `EL0t` arena partitioning (`exec <file> &`, `wait`, `SYS_SPAWN`, `SYS_WAIT`).
- **`TalosDiskFS` Persistent Filesystem:** Contiguous-extent read-write filesystem (`src/diskfs.S`) over Modern (`v2`) and Legacy (`v1`) VirtIO-Blk split virtqueue DMA (`mkfs`, `write`, `diskls`, `rm`, `SYS_CREATE`, `SYS_FD_WRITE`, `SYS_UNLINK`) with warm-reboot persistence across PSCI `SYSTEM_RESET`.
- **Stage-1 EL1 MMU & v1.2 Syscall ABI:** 4 KiB granule, 39-bit identity-mapped VA space (`T0SZ = 25`), hardware-isolated `EL0t` user arena (`0x4020_0000`–`0x403F_FFFF`, `PXN = 1`, `UXN = 0`), bounds-checked `ELF64` loader, 21 `SVC #0` syscalls (`0`–`11` frozen `v1.0` + `12`–`17` `v1.1` + `18`–`20` `v1.2`), and a 35-check adversarial self-test suite (`selftest.elf`).
- **Interactive Shell Ergonomics & Job Control:** ANSI `Up`/`Down` arrow-key command history (16-entry ring buffer), interactive job control (`jobs`, `fg [id]`, `kill <pid> [sig]`, and `Ctrl+C` foreground `SIGINT` delivery), `<` and `>` I/O redirection across `TalosFS`, `TalosDiskFS`, and raw VirtIO-Blk sectors, and a live-refreshing `top` monitor.

---

## 30-Second Quick Start

### Boot a Prebuilt Release Binary

Download `talos.elf` from [GitHub Releases](https://github.com/itssuross/talos/releases) and boot in QEMU:

```sh
qemu-img create -f raw disk.img 64K
qemu-system-aarch64 \
  -M virt -cpu cortex-a72 -smp 4 -m 128M \
  -nographic -serial mon:stdio \
  -drive file=disk.img,format=raw,if=none,id=hd0 \
  -device virtio-blk-device,drive=hd0 \
  -kernel talos.elf
```

Type `help`, `mkfs`, `exec selftest.elf`, `top`, or `halt` at the `talos> ` prompt (or press `Ctrl+A` then `X` to exit QEMU).

### Build & Verify from Source

```sh
git clone https://github.com/itssuross/talos.git
cd talos
make -B test   # Zero-warning build + full QEMU smoke & 35/35 ABI regression test
make run       # Interactive PL011 UART0 shell with persistent build/disk.img
```

For full installation instructions on **Windows**, **macOS**, **Linux**, and **BSD**, see [`docs/SETUP.md`](docs/SETUP.md).

---

## Documentation Index

| Guide | Audience & Contents |
| --- | --- |
| [**Setup & Cross-Platform Guide**](docs/SETUP.md) | Prebuilt QEMU quick start; installation and build guides for **Windows** (PowerShell + WSL2), **macOS**, **Linux** (Debian/Ubuntu, Fedora/RHEL, Arch), and **BSD** (`FreeBSD`, `OpenBSD`, `NetBSD`); `Makefile` variables; and a 29-command shell, job control (`jobs`/`fg`/`kill`/`Ctrl+C`), `TalosDiskFS`, `<`/`>` redirection, and `top` walkthrough. |
| [**Kernel Architecture**](docs/ARCHITECTURE.md) | Under-the-hood internals: `EL2`->`EL1h` boot flow, `SP_EL0`-preserving `VBAR_EL1` vectors, stage-1 L1/L2 page tables, 256-byte TCBs & `TPIDR_EL1`, kernel ring-buffer pipes, `EL0t` signal delivery, 4-slot `EL0t` arena partitioning, `TalosDiskFS` contiguous extents, TCB-scoped UART I/O hooks, and the module dependency map. |
| [**v1.2.1 Kernel & Userspace ABI**](docs/ABI.md) | Authoritative hardware memory map, `EL0t` arena slot rules, all 21 `SVC #0` syscalls (`0`–`11` frozen `v1.0` + `12`–`17` `v1.1` + `18`–`20` `v1.2`), software signal numbers & exit codes, ELF64/flat-binary loader contracts, `TalosFS`, and `TalosDiskFS` v1 on-disk layout. |
| [**Development, Debugging & Forking**](docs/DEVELOPMENT.md) | QEMU + GDB/LLDB multi-core debugging, writing standalone `EL0t` assembly programs (`user/*.S`), forking Talos as a base kernel, [`AGENTS.md`](AGENTS.md) atomic commit & dual-toolchain conventions, and the 35-check `selftest.elf` suite. |

---

## Target Hardware & Build Targets

Target machine: `qemu-system-aarch64 -M virt -cpu cortex-a72 -smp 4 -m 128M`

| Component | Address / Interface |
| --- | --- |
| EL1 kernel load address | `0x4008_0000` (128 MiB DRAM: `0x4000_0000`–`0x47FF_FFFF`) |
| `EL0t` user arena | `0x4020_0000`–`0x403F_FFFF` (2 MiB total; 4 × 512 KiB concurrency slots) |
| VirtIO-MMIO bus | `0x0A00_0000`–`0x0A00_3E00` (32 slots, `0x200` stride) |
| PL011 UART0 | `0x0900_0000` (`115200 8N1`) |
| GICv2 Distributor / CPU Interface | `0x0800_0000` / `0x0801_0000` (`PPI 30`, `SGI 0`) |
| ARM Generic Timer & PSCI | `CNTP` at `100 Hz` per core; PSCI `hvc #0` (`CPU_ON`, `SYSTEM_OFF`, `SYSTEM_RESET`) |

| Make Command | Result |
| --- | --- |
| `make` / `make -B` | Builds `build/talos.elf`, `build/talos.bin`, and embedded `build/user/*.elf` binaries (Clang/LLD) |
| `make run` | Boots Talos in QEMU with serial console and persistent 64 KiB `build/disk.img` |
| `make test` | Runs automated QEMU smoke suite + `35/35` `selftest.elf` checks + job control (`jobs`/`fg`/`kill`/`Ctrl+C`) + concurrent `EL0t` + `TalosDiskFS` warm `reboot` persistence test |
| `make -B LLD= BUILD=/tmp/talos-gnu test` | Verifies zero-warning build and full smoke test with GNU `aarch64-elf-*` binutils |
| `make clean` | Removes `build/` |

---

## Architecture Overview (`v1.2.1`)

| File | Responsibility |
| --- | --- |
| `AGENTS.md` | Engineering workflow: AAPCS64 contracts, atomic 1-file-per-commit discipline, and dual-toolchain verification |
| `linker.ld` | Kernel linker script (`0x4008_0000`, 16 KiB boot `.stack`, `.bss` bounds) |
| `src/boot.S` | `EL2`->`EL1h` drop, `.bss` zeroing, FP/SIMD enable, `secondary_entry` (`secondary_stacks`) |
| `src/main.S` | Boot initialization pipeline (`diskfs_init`, `pipe_init`), SMP background workers (`worker-a`, `worker-b`), `v1.2.1` banner |
| `src/vectors.S` | 16-entry, 2048-byte aligned `VBAR_EL1` vector table, `SP_EL0`-preserving 272-byte trap frames, and `EL0t` signal return delivery |
| `src/exceptions.S` | IRQ / `EL0` sync dispatch, Core 0 `Ctrl+C` foreground `SIGINT` hook, EL1 register dump panic handler, PSCI `SYSTEM_OFF` / `SYSTEM_RESET` |
| `src/mmu.S` | Stage-1 EL1 identity page tables (`mmu_l1`, `mmu_l2_dev`, `mmu_l2_ram`) and `EL0t` isolation |
| `src/gic.S` | GICv2 distributor, per-core CPU interfaces, `PPI 30` routing, and `SGI 0` IPIs |
| `src/timer.S` | Per-core 100 Hz ARM Generic Timer (`CNTP`) driver and monotonic `core_ticks[0..3]` |
| `src/spinlock.S` | Pre-MMU-safe ARMv8 exclusive-monitor (`ldaxr`/`stxr`/`stlr`) spinlocks |
| `src/smp.S` | 4-core Cortex-A72 bring-up via PSCI `CPU_ON`, online tracking, and SGI counters |
| `src/sched.S` | 8 × 256-byte TCB SMP scheduler, `TPIDR_EL1` tracking, per-TCB signal masks (`sched_send_signal`), pipe FD teardown/inheritance, 4-slot `EL0t` arena allocator, and `ZOMBIE` reaping |
| `src/pipe.S` | SMP-safe `4 × 512`-byte kernel ring-buffer pipe pool (`pipe_create`, `pipe_read`, `pipe_write`, `pipe_ref_inc`, `pipe_close_end`) |
| `src/syscall.S` | `EL0t` trampoline, 21 `SVC #0` syscalls (`SYS_PIPE`, `SYS_DUP2`, `SYS_KILL`), per-TCB 4-slot FD routing (`TalosFS` + `TalosDiskFS` + pipes), and `SYS_SPAWN`/`SYS_WAIT` |
| `src/elf.S` | Bounds-checked ELF64 `ET_EXEC` loader with per-slot bounds and background slot relocation |
| `src/ramfs.S` | Read-only in-memory `TalosFS` (`ramfs_table`, text files, flat `.bin` including `spinner.bin`, `.incbin` ELF64 images) |
| `src/diskfs.S` | Persistent `TalosDiskFS` v1 contiguous-extent read-write filesystem over VirtIO-Blk |
| `src/virtio_blk.S` | Modern v2 and Legacy v1 VirtIO-MMIO block driver with IRQ-masked split virtqueue DMA |
| `src/uart.S` | IRQ-masked PL011 UART0 TX/RX, 256-byte IRQ-safe RX ring buffer (`uart_poll_ctrl_c`), atomic `uart_write`, and TCB-scoped I/O hooks |
| `src/string.S` | String comparison, whitespace skipping, and decimal/hex `u64` parsers |
| `src/shell.S` | Interactive UART0 line editor (16-slot history), job control (`jobs`, `fg`, `kill`, `shell_fg_pid`), `<`/`>` redirection, live `top`, and 29 built-in commands |
| `user/user.ld` | Standalone `EL0t` ELF64 linker script (`0x4020_0000`) |
| `user/echo.S` | Interactive `EL0t` stdin echo ELF64 binary (`SYS_GETC`, `SYS_WRITE`, `SYS_EXIT`) |
| `user/sysinfo.S` | `EL0t` ELF64 `.bss` zeroing, `SYS_CPU_ID`, and `SYS_GETTICKS` verification binary |
| `user/selftest.S` | 35-check adversarial `EL0t` ABI, bounds, pipes, `SYS_DUP2`, `SYS_KILL`, `SYS_SLEEP` deadline, multi-core FD isolation, and `TalosDiskFS` regression suite |

---

## Milestones & Roadmap

- [x] **v0.1.0 – v0.4.0** — `EL2`->`EL1h` boot, PL011 UART0, 2048-byte `VBAR_EL1` vectors, GICv2 + 100 Hz Generic Timer (`PPI 30`), PSCI power control, and interactive kernel shell.
- [x] **v0.5.0 – v0.8.0** — Stage-1 EL1 MMU (4 KiB granule, 39-bit VA, 2 MiB blocks), preemptive scheduler, hardware-isolated `EL0t` user arena, `SVC #0` syscalls, and `TalosFS` RAMFS.
- [x] **v0.9.0 – v0.12.0** — 4-core Cortex-A72 SMP with `SGI 0` IPIs and symmetric scheduling, Modern/Legacy VirtIO-Blk split virtqueue DMA, bounds-checked ELF64 `ET_EXEC` loader, and blocking `SYS_GETC`.
- [x] **v1.0.0** — Frozen ABI specification ([`docs/ABI.md`](docs/ABI.md)), `selftest.elf` adversarial ABI suite, `version` command, warm `reboot` persistence verification, and dual-toolchain Clang/LLD + GNU binutils builds.
- [x] **v1.0.1** — MIT license ([`LICENSE`](LICENSE)), security & ABI hardening fixes (`sched_sleep` 64-bit wrap-around protection, `elf64_load` `PF_X` entry containment and non-overlapping segments, full 2 MiB arena zeroing before `exec`, and zero-length `0x4040_0000` rejection), and 18/18 `selftest.elf` checks.
- [x] **v1.0.2** — Publication-grade documentation suite: cross-platform setup guide ([`docs/SETUP.md`](docs/SETUP.md)), kernel architecture reference ([`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)), developer/GDB/forking guide ([`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md)), and revamped front page.
- [x] **v1.1.0** — Concurrent multi-core `EL0t` processes with per-TCB `fd_table`s (`SYS_GETPID`, `SYS_SPAWN`, `SYS_WAIT`), persistent `TalosDiskFS` read-write extent filesystem (`SYS_CREATE`, `SYS_FD_WRITE`, `SYS_UNLINK`), shell arrow-key history, `<`/`>` I/O redirection, live `top` monitor, 24/24 `selftest.elf` checks, and upgraded [`AGENTS.md`](AGENTS.md) workflow.
- [x] **v1.1.1** — Security & reliability hardening: per-slot generation-tagged `TalosDiskFS` handles preventing open-FD unlink aliasing (`#9`), footprint-aware foreground `EL0t` arena slot retention across `SYS_SPAWN` (`#10`), UART0 console bypass for `EL1` panics and `[EL0 fault]` diagnostics plus non-truncating shell redirection error handling (`#11`), and `27/27` `selftest.elf` checks.
- [x] **v1.2.0** — SMP-safe kernel ring-buffer pipes (`src/pipe.S`, `SYS_PIPE = 18`, `SYS_DUP2 = 19`, pipe inheritance across `SYS_SPAWN`, automatic teardown on exit/kill, `#12`), asynchronous per-TCB software signals (`SIGINT`, `SIGKILL`, `SIGPIPE`, `SIGTERM`, `SIGCHLD`, `SYS_KILL = 20`) delivered at `EL0t` return boundaries (`#13`), interactive shell job control (`jobs`, `fg`, `kill`, and `Ctrl+C` foreground `SIGINT` delivery, `#14`), and `33/33` `selftest.elf` adversarial checks (`#15`).
- [x] **v1.2.1** — Signal & PL011 RX hardening: `Ctrl+C` (`0x03`) foreground `SIGINT` interception inside `uart_try_getc` (`SYS_GETC`, `#19`), continuous PL011 RX FIFO draining across full 256-byte RX ring buffers in `uart_poll_ctrl_c` (`#20`), strict `wake_tick` deadline enforcement across non-fatal `SIGCHLD` wakeups in `sched_sleep` (`#21`), and `35/35` `selftest.elf` checks plus PL011 RX flood/`SYS_GETC` `Ctrl+C` QEMU smoke tests.
- [ ] **v2.0.0 (Planned)** — Dynamic 4 KiB physical page-frame allocator and per-process 3-level `TTBR0_EL1` address spaces with hardware `ASID` tagging and strict `W^X` enforcement.

---

## License

Talos is licensed under the **MIT License**. See [`LICENSE`](LICENSE) for details.
