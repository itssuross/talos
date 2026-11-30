# Talos Setup & Cross-Platform Guide

This guide covers running prebuilt Talos binaries in QEMU, installing toolchains and building from source on **Windows**, **macOS**, **Linux**, and **BSD** (`FreeBSD`, `OpenBSD`, `NetBSD`), and navigating the interactive PL011 UART0 kernel shell.

---

## 1. Quick Start (Run Prebuilt Release Binaries Without Building)

You only need `qemu-system-aarch64` (and `qemu-img` if you want persistent VirtIO-Blk storage) to boot Talos.

1. Download `talos.elf` (or raw `talos.bin`) from the [GitHub Releases](https://github.com/itssuross/talos/releases) page.
2. Create a 64 KiB (128 × 512-byte sectors) raw disk image:

   ```sh
   qemu-img create -f raw disk.img 64K
   ```

3. Boot Talos on a 4-core Cortex-A72 `virt` machine with VirtIO-Blk attached:

   ```sh
   qemu-system-aarch64 \
     -M virt -cpu cortex-a72 -smp 4 -m 128M \
     -nographic -serial mon:stdio \
     -drive file=disk.img,format=raw,if=none,id=hd0 \
     -device virtio-blk-device,drive=hd0 \
     -kernel talos.elf
   ```

   > **Tip (`talos.bin`):** `talos.elf` is the recommended boot artifact because QEMU reads its entry point (`0x4008_0000`) directly from the ELF header. You can also pass `-kernel talos.bin` on `qemu-system-aarch64 -M virt`, which loads raw images at `0x4008_0000`.

4. **Booting without a disk attached:** Omit the `-drive` and `-device` flags. Talos boots normally into the interactive shell, and `blkinfo` reports `VirtIO-Blk: not attached`:

   ```sh
   qemu-system-aarch64 -M virt -cpu cortex-a72 -smp 4 -m 128M -nographic -serial mon:stdio -kernel talos.elf
   ```

5. **Exiting QEMU cleanly:**
   - Inside the Talos shell, type `halt` to power off via PSCI `SYSTEM_OFF` (`0x8400_0008`).
   - From anywhere (including if a program is waiting on input), press **`Ctrl+A`** then **`X`** to terminate QEMU immediately.

---

## 2. Platform-by-Platform Installation & Build Instructions

Talos compiles with **zero C, zero Rust, and zero external libraries**. The `Makefile` auto-detects `clang`, `ld.lld`, and `llvm-objcopy` (targeting `--target=aarch64-unknown-none-elf`), and falls back to GNU binutils (`aarch64-elf-as`, `aarch64-elf-ld`, `aarch64-elf-objcopy`) when `LLD=` is passed.

> **Note on `make test`:** The automated smoke test (`make test`) uses `perl`, `awk`, `grep`, and `dd` in addition to `qemu-system-aarch64`.

### Windows (x86_64 & ARM64)

#### Option A: Run Prebuilt `talos.elf` Natively in PowerShell

1. Install QEMU via WinGet:

   ```powershell
   winget install -e --id SoftwareFreedomConservancy.QEMU
   ```

2. Open a new PowerShell window (or refresh `PATH` in your current session so `C:\Program Files\qemu` is visible):

   ```powershell
   $env:Path += ";C:\Program Files\qemu"
   ```

3. Create a 64 KiB raw disk image and boot `talos.elf`:

   ```powershell
   qemu-img create -f raw disk.img 64K
   qemu-system-aarch64 -M virt -cpu cortex-a72 -smp 4 -m 128M `
     -nographic -serial mon:stdio `
     -drive file=disk.img,format=raw,if=none,id=hd0 `
     -device virtio-blk-device,drive=hd0 `
     -kernel talos.elf
   ```

#### Option B: Build & Test from Source via WSL2 Ubuntu

The `Makefile` relies on a POSIX shell, GNU Make, and Perl, so WSL2 Ubuntu is the recommended Windows development environment.

1. Inside WSL2 Ubuntu, install the Clang/LLD toolchain and QEMU:

   ```sh
   sudo apt update && sudo apt install -y git make clang lld llvm qemu-system-arm perl
   ```

   *(Optional)* Install GNU AArch64 binutils if you also want to verify GNU assembler/linker builds:

   ```sh
   sudo apt install -y binutils-aarch64-linux-gnu
   ```

2. Clone, build, test, and run:

   ```sh
   git clone https://github.com/itssuross/talos.git
   cd talos
   make -B test
   make run
   ```

   To build and test with GNU `aarch64-linux-gnu-*` binutils in WSL2:

   ```sh
   make -B LLD= AS=aarch64-linux-gnu-as LD=aarch64-linux-gnu-ld OBJCOPY=aarch64-linux-gnu-objcopy BUILD=/tmp/talos-gnu test
   ```

---

### macOS (Apple Silicon & Intel)

1. Install LLVM, LLD, and QEMU via [Homebrew](https://brew.sh/):

   ```sh
   brew install llvm lld qemu
   ```

   *(Optional)* Install bare-metal GNU AArch64 binutils for dual-toolchain verification:

   ```sh
   brew install aarch64-elf-binutils
   ```

2. Homebrew installs `llvm` keg-only. The `Makefile` automatically discovers `$(brew --prefix llvm)/bin` and `$(brew --prefix lld)/bin`, or you can expose LLVM tools directly in your shell:

   ```sh
   export PATH="$(brew --prefix llvm)/bin:$PATH"
   ```

3. Clone, verify, and boot:

   ```sh
   git clone https://github.com/itssuross/talos.git
   cd talos
   make -B test
   make run
   ```

4. *(Optional)* Verify the GNU `aarch64-elf-*` build in a separate build directory:

   ```sh
   make -B LLD= BUILD=/tmp/talos-gnu test
   ```

---

### Linux (Debian/Ubuntu, Fedora/RHEL, Arch Linux)

#### Debian / Ubuntu

```sh
sudo apt update && sudo apt install -y git make clang lld llvm qemu-system-arm perl
# Optional GNU AArch64 binutils:
sudo apt install -y binutils-aarch64-linux-gnu
```

#### Fedora / RHEL

```sh
sudo dnf install -y git make clang lld llvm qemu-system-aarch64 perl
# Optional GNU AArch64 binutils:
sudo dnf install -y binutils-aarch64-linux-gnu
```

#### Arch Linux

```sh
sudo pacman -S --needed git make clang lld llvm qemu-system-aarch64 perl
# Optional GNU AArch64 binutils:
sudo pacman -S --needed aarch64-linux-gnu-binutils
```

#### Build, Test, and Run (Linux)

```sh
git clone https://github.com/itssuross/talos.git
cd talos

# Clang / LLD build and smoke test
make -B test

# Interactive session
make run
```

To build with GNU binutils on Linux (passing `aarch64-linux-gnu-*` if `aarch64-elf-*` is not installed):

```sh
# If aarch64-elf-{as,ld,objcopy} is on PATH:
make -B LLD= BUILD=/tmp/talos-gnu test

# If using distro binutils-aarch64-linux-gnu:
make -B LLD= AS=aarch64-linux-gnu-as LD=aarch64-linux-gnu-ld OBJCOPY=aarch64-linux-gnu-objcopy BUILD=/tmp/talos-gnu test
```

---

### BSD (`FreeBSD`, `OpenBSD`, `NetBSD`)

The Talos `Makefile` uses GNU Make syntax (`$(or ...)`, `$(and ...)`, `:=`, and order-only prerequisites), so use **`gmake`** instead of the base BSD `make`.

#### FreeBSD

```sh
sudo pkg install -y git gmake llvm20 qemu perl5
```

FreeBSD installs versioned LLVM binaries (`clang20`, `ld.lld20`, `llvm-objcopy20`) under `/usr/local/bin` (and unversioned wrappers in `/usr/local/llvm20/bin`). Add `/usr/local/llvm20/bin` to `PATH` before invoking `gmake`:

```sh
export PATH="/usr/local/llvm20/bin:$PATH"
git clone https://github.com/itssuross/talos.git
cd talos
gmake -B test
gmake run
```

#### OpenBSD

```sh
doas pkg_add git gmake llvm qemu
```

Ensure `/usr/local/bin` precedes `/usr/bin` if needed so `clang`, `ld.lld`, and `llvm-objcopy` from ports are selected, then build with `gmake`:

```sh
export PATH="/usr/local/bin:$PATH"
git clone https://github.com/itssuross/talos.git
cd talos
gmake -B test
gmake run
```

#### NetBSD

Configure `PKG_PATH` (or `pkgin`) for your NetBSD release and architecture if not already set, for example:

```sh
export PKG_PATH="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$(uname -m)/$(uname -r | cut -d_ -f1)/All"
```

Install dependencies with `pkgin` and build with `gmake`:

```sh
sudo pkgin -y install git gmake clang lld qemu perl
git clone https://github.com/itssuross/talos.git
cd talos
gmake -B test
gmake run
```

---

## 3. Useful `Makefile` Variables

| Variable | Default | Purpose |
| --- | --- | --- |
| `BUILD` | `build` | Output directory for objects, `talos.elf`, `talos.bin`, `disk.img`, and `test.log` |
| `DISK` | `$(BUILD)/disk.img` | Path to the 64 KiB raw VirtIO-Blk disk image (auto-created if missing) |
| `QEMU` | `qemu-system-aarch64` | QEMU binary path |
| `QEMU_FLAGS` | `-M virt -cpu cortex-a72 -smp 4 -m 128M -nographic -serial mon:stdio -drive file=$(DISK),format=raw,if=none,id=hd0 -device virtio-blk-device,drive=hd0` | Flags passed to QEMU for `run` and `test` |
| `LLD` | Auto-detected `ld.lld` | Pass `LLD=` to force the GNU binutils toolchain fallback |
| `AS`, `LD`, `OBJCOPY` | `aarch64-elf-{as,ld,objcopy}` (when `LLD=`) | Override GNU tool names (e.g., `aarch64-linux-gnu-*`) |

---

## 4. Interactive Shell Walkthrough

Talos boots into a PL011 UART0 shell (`talos> `) on Core `0`. The line editor accepts up to **543 characters** (544-byte buffer including NUL terminator), supports `Backspace`/`Delete` to erase, **ANSI `Up` (`\x1b[A`) / `Down` (`\x1b[B`) arrow keys** to browse the 16-command history ring buffer, **`<` and `>` I/O redirection** across `TalosFS`, `TalosDiskFS` (`/disk/<file>`), and raw VirtIO-Blk sectors (`sector:<N>`), `Enter` to execute, and `Ctrl+C` to cancel the current line at the prompt or send `SIGINT` (`130`) to an active foreground `EL0t` process.

### Built-In Command Reference (29 Commands)

| Command | Description |
| --- | --- |
| `help` | Lists all 29 built-in shell commands and redirection support. |
| `version` | Prints the `Talos v1.2.0 (aarch64-virt)` release banner and ABI v1.2 subsystem summary. |
| `info` | Displays `CurrentEL`, `MPIDR_EL1`, `VBAR_EL1`, `CNTFRQ_EL0` (Hz), and `DAIF` interrupt masks. |
| `cpuinfo` | Displays online CPU count (`4 / 4`) and per-core `MPIDR`, online state, timer `IRQ_TICKS`, and `SGI_IPI` count. |
| `mmu` | Prints `SCTLR_EL1`, `TTBR0_EL1`, `TCR_EL1`, `MAIR_EL1`, and the stage-1 MMU state. |
| `ticks` | Prints Core `0` monotonic 100 Hz timer ticks since boot. |
| `uptime` | Prints formatted uptime in seconds (`SS.CCs`) and tick count. |
| `tasks` | Lists all active/zombie scheduler TCB slots (`ID`, `STATE`, `CPU`, `AFF`, `SWITCHES`, `TICKS`, `NAME`) plus per-CPU `worker-a` and `worker-b` execution counts. |
| `top` | Live 0.5 s (`50`-tick) monitor showing per-core ticks/sec, active `EL0t` arena slots, `TalosDiskFS` usage, and `EL1h`/`EL0t` task activity; exit cleanly with `q` or `Ctrl+C`. |
| `yield` | Voluntarily yields Core `0` to the scheduler (`sched_yield`) and reports when the shell resumes. |
| `wait [id]` | Waits for background `EL0t` task `<id>` (or all active background shell jobs) to finish, reaps `ZOMBIE` TCBs, and prints exit codes. |
| `jobs` | Lists active and zombie shell-owned background `EL0t` jobs (`PID`, `STATE`, `ARENA`, `NAME`, and exit status for zombies). |
| `fg [id]` | Attaches background `EL0t` job `<id>` (or the most recent shell job) to the foreground and waits for completion or `Ctrl+C` (`SIGINT` -> exit `130`). |
| `kill <pid> [sig]` | Sends a software signal (`SIGTERM = 15` default, or `2`/`9`/`13`/`15` or `INT`/`KILL`/`PIPE`/`TERM`) to a dynamic `EL0t` task (`4..7`), rejecting kernel tasks and workers cleanly. |
| `ls [/disk]` | Lists files in embedded `TalosFS` (no args) or persistent `TalosDiskFS` (`ls /disk`). |
| `diskls` | Shorthand alias for `ls /disk` (`diskfs: not formatted` when Sector `0` lacks `TFS1` magic). |
| `cat <file>` | Prints the raw contents of `<file>` from `TalosFS` or `/disk/<file>` on `TalosDiskFS`. |
| `write /disk/<file> <text>` | Creates/truncates `/disk/<file>` on `TalosDiskFS` and writes `<text>`. |
| `rm /disk/<file>` | Unlinks `/disk/<file>` from `TalosDiskFS` and frees its contiguous sector extent. |
| `mkfs` | Formats the attached RW VirtIO-Blk disk with `TalosDiskFS` v1 (`16` max files). |
| `exec <file> [&]` | Loads an `EXEC` image (ELF64 or flat `.bin` from `TalosFS` or `/disk/<file>`) into a zeroed `EL0t` arena slot; append `&` to run asynchronously across cores `0..3`. |
| `user [fault]` | Runs `hello.bin` (no argument) or `fault.bin` (`user fault`, which attempts to read kernel memory at `0x4008_0000` and demonstrates isolated `EL0` fault recovery). |
| `blkinfo` | Prints the VirtIO-Blk MMIO base address, transport version (`1` or `2`), capacity in sectors/KiB, and `RW`/`RO` mode. |
| `blkread <sec>` | Reads a 512-byte sector (decimal or `0x`-prefixed hex) and dumps its first 64 bytes as eight 64-bit little-endian hex words. |
| `blkwrite <sec> <text>` | Writes up to 511 ASCII bytes into `<sec>`, zero-filling the remainder of the 512-byte sector. |
| `peek <hex_addr>` | Reads and prints the 64-bit little-endian word at an 8-byte-aligned hexadecimal address (e.g., `peek 0x40080000`). |
| `brk` | Executes `BRK #0x42` at `EL1h` to test the kernel exception dumper and halts via PSCI `SYSTEM_OFF`. |
| `reboot` | Warm-reboots QEMU via PSCI `SYSTEM_RESET` (`0x8400_0009`). `TalosDiskFS` files and raw VirtIO-Blk sectors persist across reboot. |
| `halt` | Cleanly shuts down QEMU via PSCI `SYSTEM_OFF` (`0x8400_0008`). |

### `<` and `>` I/O Redirection & `TalosDiskFS` Examples

```text
# Format VirtIO-Blk with TalosDiskFS v1 and persist files
talos> mkfs
Formatted TalosDiskFS v1 (16 max files).
talos> write /disk/note.txt PersistShellOK
Wrote 14 bytes to /disk/note.txt.
talos> cat motd.txt > /disk/motd.copy
talos> diskls
TYPE  SIZE      NAME
FILE  14        note.txt
FILE  46        motd.copy

# Feed a file as stdin to echo.elf (<) or capture EL0t stdout to a raw sector (>)
talos> exec echo.elf < /disk/note.txt
echo.elf: ready for stdin
PersistShellOK
echo.elf: line echoed, exiting!
Exited with code: 0
talos> exec hello.bin > sector:2
Exited with code: 0
talos> blkread 2
0x00: 0x69622E6F6C6C6568
...

# Spawn concurrent background EL0t processes across cores 0..3 and reap them
talos> exec reader.bin &
Spawned background task: 6
talos> exec hello.bin &
Spawned background task: 7
talos> wait
Task 6 exited with code: 0
Task 7 exited with code: 0

# Job control: inspect background jobs, signal with kill, attach with fg, and interrupt with Ctrl+C
talos> exec spinner.bin &
Spawned background task: 6
talos> jobs
PID  STATE     ARENA       NAME
6   SLEEPING  0x40280000  spinner.bin
talos> kill 6
Sent signal 15 to task 6.
talos> wait 6
Task 6 exited with code: 143
talos> exec spinner.bin &
Spawned background task: 6
talos> fg 6
# Press Ctrl+C -> delivers SIGINT (128 + 2 = 130)
Task 6 exited with code: 130
talos> exec spinner.bin
# Press Ctrl+C -> interrupts foreground EL0t and restores talos>
Exited with code: 130

# Run the full 33-check adversarial ABI, pipe, signal & concurrency self-test (with formatted DiskFS)
talos> exec selftest.elf
selftest.elf: 33/33 adversarial ABI checks passed!
Exited with code: 0

# Inspect live per-core ticks/sec, arena slots, and DiskFS status (press 'q' to quit)
talos> top
Talos v1.2.0 top - uptime 3s - online CPUs 4/4 (press 'q' to quit)
CPU  MPIDR               STATE    IRQ_TICKS  TICKS/S    SGI_IPI
0    0x0000000080000000  ONLINE   312        100        0
1    0x0000000080000001  ONLINE   312        100        5
2    0x0000000080000002  ONLINE   312        100        5
3    0x0000000080000003  ONLINE   312        100        5
EL0t Arena: 0/4 slots (512 KiB/slot)  |  DiskFS: MOUNTED (3/16 files, 6/128 sectors)
```
