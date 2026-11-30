LLVM_PREFIX := $(shell brew --prefix llvm 2>/dev/null)
LLD_PREFIX := $(shell brew --prefix lld 2>/dev/null)
CLANG := $(or $(wildcard $(LLVM_PREFIX)/bin/clang),$(shell command -v clang))
LLD := $(or $(wildcard $(LLVM_PREFIX)/bin/ld.lld),$(wildcard $(LLD_PREFIX)/bin/ld.lld),$(shell command -v ld.lld))
LLVM_OBJCOPY := $(or $(wildcard $(LLVM_PREFIX)/bin/llvm-objcopy),$(shell command -v llvm-objcopy))

BUILD := build
ELF := $(BUILD)/talos.elf
BIN := $(BUILD)/talos.bin
DISK := $(BUILD)/disk.img
SRCS := src/boot.S src/uart.S src/main.S src/vectors.S src/exceptions.S src/gic.S src/timer.S src/string.S src/shell.S src/mmu.S src/sched.S src/syscall.S src/elf.S src/ramfs.S src/spinlock.S src/smp.S src/virtio_blk.S src/diskfs.S src/pipe.S
OBJECTS := $(patsubst src/%.S,$(BUILD)/%.o,$(SRCS))
USER_ELFS := $(BUILD)/user/echo.elf $(BUILD)/user/sysinfo.elf $(BUILD)/user/selftest.elf
QEMU ?= qemu-system-aarch64
QEMU_FLAGS ?= -M virt -cpu cortex-a72 -smp 4 -m 128M -nographic -serial mon:stdio -drive file=$(DISK),format=raw,if=none,id=hd0 -device virtio-blk-device,drive=hd0

ifneq ($(and $(CLANG),$(LLD),$(LLVM_OBJCOPY)),)
TARGET := --target=aarch64-unknown-none-elf
ASSEMBLE = "$(CLANG)" $(TARGET) -ffreestanding -Wall -Wextra -Werror -Wa,--fatal-warnings -c
LINK = "$(CLANG)" $(TARGET) -nostdlib -ffreestanding -fuse-ld=lld --ld-path="$(LLD)" -Wl,--fatal-warnings
USER_LDFLAGS := -Wl,-T,user/user.ld,--build-id=none
KERNEL_LDFLAGS := -Wl,-T,linker.ld
OBJCOPY = "$(LLVM_OBJCOPY)"
else
AS = aarch64-elf-as
LD = aarch64-elf-ld
OBJCOPY = aarch64-elf-objcopy
ASSEMBLE = $(AS) --fatal-warnings
LINK = $(LD) --fatal-warnings
USER_LDFLAGS := -T user/user.ld --build-id=none
KERNEL_LDFLAGS := -T linker.ld
endif

.PHONY: all run test clean

all: $(ELF) $(BIN)

$(BUILD) $(BUILD)/user:
	mkdir -p $@

$(BUILD)/%.o: src/%.S | $(BUILD)
	$(ASSEMBLE) $< -o $@

$(BUILD)/user/%.o: user/%.S | $(BUILD)/user
	$(ASSEMBLE) $< -o $@

$(BUILD)/user/%.elf: $(BUILD)/user/%.o user/user.ld
	$(LINK) $(USER_LDFLAGS) $< -o $@

$(BUILD)/ramfs.o: src/ramfs.S $(USER_ELFS) | $(BUILD)
	$(ASSEMBLE) -I$(BUILD) $< -o $@

$(ELF): linker.ld $(OBJECTS)
	$(LINK) $(KERNEL_LDFLAGS) $(OBJECTS) -o $@

$(BIN): $(ELF)
	$(OBJCOPY) -O binary $< $@

$(DISK): | $(BUILD)
	test -e $@ || dd if=/dev/zero of=$@ bs=512 count=128 2>/dev/null

run: all $(DISK)
	$(QEMU) $(QEMU_FLAGS) -kernel $(ELF)

test: all $(DISK)
	@status=0; \
		: >$(BUILD)/test.log; \
		( tries=0; until grep -q '^talos> ' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 100 || exit 1; sleep 0.05; \
		  done; sleep 0.15; printf 'ticks\n\033[A\nuptime\nuser\nuser fault\n'; \
		  tries=0; until grep -q 'EL0t fault isolated; returned to shell\.' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'help\nversion\ninfo\ncpuinfo\nmmu\nblkinfo\nblkwrite 0 TalosDiskOK\nblkread 0\nls /disk\nexec blktest.bin\nexec hello.bin > sector:2\nblkread 2\nls\ncat motd.txt\nexec sysinfo.elf\nexec echo.elf\nhello-stdin\nexec echo.elf < motd.txt\n'; \
		  tries=0; until test "$$(grep -Fc 'echo.elf: line echoed, exiting!' $(BUILD)/test.log)" -ge 2; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'mkfs\nwrite /disk/note.txt PersistShellOK\ncat motd.txt > /disk/motd.copy\nls /disk\ncat /disk/note.txt\ncat /disk/motd.copy\nexec reader.bin &\nexec hello.bin &\nwait\nexec selftest.elf\n'; \
		  tries=0; until grep -Fq 'selftest.elf: 35/35 adversarial ABI checks passed!' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'exec /disk/bigbss.elf\nrm /disk/bigbss.elf\nboguscmd > /disk/note.txt\ncat missing.txt > /disk/note.txt\nexec motd.txt > /disk/note.txt\ncat /disk/note.txt\nexec fault.bin > /disk/fault.out\ncat /disk/fault.out\nrm /disk/fault.out\n'; \
		  tries=0; until grep -Fq 'Removed /disk/fault.out.' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'exec reader.bin\nexec hello.bin\nexec fault.bin\nexec spinner.bin &\njobs\nkill 0\nkill 4\nkill 6\nwait 6\nexec spinner.bin &\nkill 6 KILL\nwait 6\nexec spinner.bin &\nfg 6\n'; \
		  tries=0; until grep -q '^talos> fg 6' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; sleep 0.1; printf '\003'; \
		  tries=0; until grep -Fq 'Task 6 exited with code: 130' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'exec spinner.bin\n'; \
		  tries=0; until grep -Eq '^talos> exec spinner\.bin[[:space:]]*$$' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; sleep 0.05; i=0; while test $$i -lt 18; do printf 'AAAAAAAAAAAAAAAA'; sleep 0.015; i=$$((i + 1)); done; printf '\003'; \
		  tries=0; until grep -Fq 'Exited with code: 130' $(BUILD)/test.log; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'exec echo.elf\n'; \
		  tries=0; until test "$$(grep -Fc 'echo.elf: ready for stdin' $(BUILD)/test.log)" -ge 3; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'x'; sleep 0.02; printf '\003'; \
		  tries=0; until test "$$(grep -Fc 'Exited with code: 130' $(BUILD)/test.log)" -ge 2; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'exec echo.elf &\nfg 6\n'; \
		  tries=0; until test "$$(grep -Fc 'echo.elf: ready for stdin' $(BUILD)/test.log)" -ge 4; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; sleep 0.05; printf 'x\003'; \
		  tries=0; until test "$$(grep -Fc 'Task 6 exited with code: 130' $(BUILD)/test.log)" -ge 2; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; printf 'top\nqyield\ntasks\npeek 0x40080000\nreboot\n'; \
		  tries=0; until test "$$(grep -Fc "Type 'help' for available commands." $(BUILD)/test.log)" -ge 2 && tail -n 1 $(BUILD)/test.log | grep -q '^talos> '; do \
			tries=$$((tries + 1)); test $$tries -lt 150 || exit 1; sleep 0.05; \
		  done; sleep 0.05; printf 'diskls\ncat /disk/el0boot.txt\ncat /disk/note.txt\nrm /disk/el0boot.txt\ncat /disk/el0boot.txt\nhalt\n' ) | \
		perl -e 'alarm 20; exec @ARGV' $(QEMU) $(QEMU_FLAGS) -kernel $(ELF) >$(BUILD)/test.log 2>&1 || status=$$?; \
		cat $(BUILD)/test.log; \
		test "$$status" -eq 0 && \
		grep -Fq "Talos v1.2.1 (aarch64-virt)" $(BUILD)/test.log && \
		grep -Fq "Talos v1.2.1 (aarch64-virt) - Pure AArch64 Assembly Microkernel" $(BUILD)/test.log && \
		grep -Fq "ABI: v1.2 (21 syscalls, EL1 MMU 4KiB/39-bit, GICv2, 4-core SMP, VirtIO-Blk, TalosDiskFS, ELF64, Pipes, Signals)" $(BUILD)/test.log && \
		grep -q "^talos> help" $(BUILD)/test.log && \
		grep -q "^Commands: .*version.*cpuinfo.*top.*jobs.*fg \[id\].*kill <pid> \[sig\].*ls.*cat <file>.*mkfs.*exec <file>.*user \[fault\]" $(BUILD)/test.log && \
		test "$$(grep -c '^talos> ticks[[:space:]]*$$' $(BUILD)/test.log)" -ge 2 && \
		grep -q "^CurrentEL: 1" $(BUILD)/test.log && \
		grep -q "^Online CPUs: 4 / 4" $(BUILD)/test.log && \
		grep -Fq "CPU  MPIDR               STATE    IRQ_TICKS  SGI_IPI" $(BUILD)/test.log && \
		for cpu in 0 1 2 3; do \
			sgi=0; test "$$cpu" -eq 0 || sgi='[1-9][0-9]*'; \
			grep -Eq "^$$cpu +0x000000008000000$$cpu +ONLINE +[1-9][0-9]* +$$sgi[[:space:]]*$$" $(BUILD)/test.log || exit 1; \
		done && \
		grep -Eq "^SCTLR_EL1: 0x[[:xdigit:]]{16}" $(BUILD)/test.log && \
		grep -Eq "^TTBR0_EL1: 0x[[:xdigit:]]{13}000" $(BUILD)/test.log && \
		grep -Eq "^TCR_EL1  : 0x0000000[0-5]00803519" $(BUILD)/test.log && \
		grep -q "^MAIR_EL1 : 0x000000000000FF00" $(BUILD)/test.log && \
		grep -Fq "MMU State: ENABLED (4KiB granule, 39-bit VA, 2MiB blocks)" $(BUILD)/test.log && \
		grep -q "^Ticks: [0-9]" $(BUILD)/test.log && \
		grep -q "^Uptime: [0-9]" $(BUILD)/test.log && \
		grep -Fq "TYPE  SIZE      NAME" $(BUILD)/test.log && \
		grep -q "motd.txt" $(BUILD)/test.log && \
		grep -q "Welcome to TalosFS" $(BUILD)/test.log && \
		test "$$(grep -Fc 'Welcome to TalosFS' $(BUILD)/test.log)" -ge 5 && \
		grep -q '^sysinfo\.elf: ELF64 PT_LOAD + \.bss zeroing verified!' $(BUILD)/test.log && \
		test "$$(grep -Fc 'echo.elf: line echoed, exiting!' $(BUILD)/test.log)" -eq 2 && \
		grep -q '^hello-stdin[[:space:]]*$$' $(BUILD)/test.log && \
		grep -Fq "selftest.elf: 35/35 adversarial ABI checks passed!" $(BUILD)/test.log && \
		grep -Fq "bigbss.elf: Slot 1 .bss intact across SYS_SPAWN!" $(BUILD)/test.log && \
		awk '/^talos> exec (sysinfo|echo|selftest|\/disk\/bigbss)\.elf[[:space:]]*$$/ { pending = 1; next } \
			/^talos> / { pending = 0 } pending && /^Exited with code: 0[[:space:]]*$$/ { ok++; pending = 0 } \
			END { exit (ok != 4) }' $(BUILD)/test.log && \
		grep -Fq "Unknown command: boguscmd (type 'help')" $(BUILD)/test.log && \
		grep -Fq "exec: not an executable" $(BUILD)/test.log && \
		awk '{ sub(/\r$$/, "") } \
			/^talos> exec fault\.bin > \/disk\/fault\.out$$/ { in_redir = 1; next } \
			in_redir && /^\[EL0 fault\] ESR_EL1=0x000000009[23][[:xdigit:]]{6} / { seen_console = 1 } \
			in_redir && /^Exited with code: -1$$/ { in_redir = 0 } \
			/^talos> cat \/disk\/fault\.out$$/ { in_cat = 1; next } \
			in_cat && /^talos> / { in_cat = 0 } \
			in_cat && /\[EL0 fault\]/ { leaked = 1 } \
			END { exit !(seen_console && !leaked) }' $(BUILD)/test.log && \
		grep -q "hello.bin: running in EL0t via exec!" $(BUILD)/test.log && \
		grep -Fq "Spawned background task: 6" $(BUILD)/test.log && \
		grep -Fq "Spawned background task: 7" $(BUILD)/test.log && \
		grep -Fq "Task 6 exited with code: 0" $(BUILD)/test.log && \
		grep -Fq "Task 7 exited with code: 0" $(BUILD)/test.log && \
		grep -Fq "PID  STATE     ARENA       NAME" $(BUILD)/test.log && \
		grep -Eq "^6 +(READY|RUNNING|SLEEPING) +0x40280000 +spinner\.bin[[:space:]]*$$" $(BUILD)/test.log && \
		test "$$(grep -Fc 'kill: invalid pid or signal' $(BUILD)/test.log)" -ge 2 && \
		grep -Fq "Sent signal 15 to task 6." $(BUILD)/test.log && \
		grep -Fq "Task 6 exited with code: 143" $(BUILD)/test.log && \
		grep -Fq "Sent signal 9 to task 6." $(BUILD)/test.log && \
		grep -Fq "Task 6 exited with code: 137" $(BUILD)/test.log && \
		test "$$(grep -Fc 'Task 6 exited with code: 130' $(BUILD)/test.log)" -ge 2 && \
		test "$$(grep -Fc 'Exited with code: 130' $(BUILD)/test.log)" -ge 2 && \
		grep -Fq "Exited with code: 0" $(BUILD)/test.log && \
		grep -Fq "Exited with code: -1" $(BUILD)/test.log && \
		grep -Fq "EL0t user process exited with code: 0" $(BUILD)/test.log && \
		grep -Eq "^\[EL0 fault\] ESR_EL1=0x000000009[23][[:xdigit:]]{6} ELR_EL1=0x0000000040200004 FAR_EL1=0x0000000040080000" $(BUILD)/test.log && \
		grep -q "EL0t fault isolated; returned to shell." $(BUILD)/test.log && \
		grep -Fq "Talos v1.2.1 top - uptime " $(BUILD)/test.log && \
		grep -Fq "EL0t Arena: " $(BUILD)/test.log && \
		grep -Fq "DiskFS: MOUNTED (" $(BUILD)/test.log && \
		grep -Fq "Yielded CPU to scheduler." $(BUILD)/test.log && \
		grep -Fq "ID  STATE     CPU  AFF   SWITCHES  TICKS     NAME" $(BUILD)/test.log && \
		grep -Eq "^0 +RUNNING +0 +0 +[1-9][0-9]* +[1-9][0-9]* +shell[[:space:]]*$$" $(BUILD)/test.log && \
		for cpu in 1 2 3; do \
			grep -Eq "^$$cpu +(READY|RUNNING) +$$cpu +$$cpu +[1-9][0-9]* +[0-9]+ +idle-$$cpu[[:space:]]*$$" $(BUILD)/test.log || exit 1; \
		done && \
		for worker in a b; do \
			slot=4; test "$$worker" = a || slot=5; \
			grep -Eq "^$$slot +(READY|RUNNING|SLEEPING) +[0-3] +ANY +[1-9][0-9]* +[0-9]+ +worker-$$worker[[:space:]]*$$" $(BUILD)/test.log || exit 1; \
			awk -v name="worker-$$worker" '{ sub(/\r$$/, "") } $$1 == name && NF == 5 { \
				cpus = 0; for (i = 2; i <= 5; i++) if ($$i + 0 > 0) cpus++; \
				if (cpus >= 2) migrated = 1; \
			} END { exit !migrated }' $(BUILD)/test.log || exit 1; \
		done && \
		grep -Eq "^0x0000000040080000: 0x[[:xdigit:]]{16}" $(BUILD)/test.log && \
		grep -q "^VirtIO-Blk MMIO" $(BUILD)/test.log && \
		grep -Fq "128 sectors (64 KiB)  Mode: RW" $(BUILD)/test.log && \
		grep -Fq "TalosDiskOK" $(BUILD)/test.log && \
		grep -Fq "Wrote sector 0." $(BUILD)/test.log && \
		grep -q "^0x00: 0x736944736F6C6154" $(BUILD)/test.log && \
		grep -q "^0x08: 0x00000000004B4F6B" $(BUILD)/test.log && \
		grep -q "^0x00: 0x69622E6F6C6C6568" $(BUILD)/test.log && \
		grep -Fq "diskfs: not formatted" $(BUILD)/test.log && \
		grep -Fq "Formatted TalosDiskFS v1" $(BUILD)/test.log && \
		grep -Fq "blktest.bin: VirtIO-Blk EL0 read/write verified!" $(BUILD)/test.log && \
		grep -Fq "Rebooting via PSCI SYSTEM_RESET..." $(BUILD)/test.log && \
		awk '{ sub(/\r$$/, "") } \
			/^Rebooting via PSCI SYSTEM_RESET/ { rebooted = 1; next } \
			rebooted && /^EL0-PERSIST-V110$$/ { p1 = 1 } \
			rebooted && /^PersistShellOK$$/ { p2 = 1 } \
			rebooted && /^Removed \/disk\/el0boot\.txt\.$$/ { rm = 1 } \
			rebooted && rm && /^cat: file not found$$/ { gone = 1 } \
			END { exit !(rebooted && p1 && p2 && rm && gone) }' $(BUILD)/test.log && \
		grep -q "Halting via PSCI SYSTEM_OFF" $(BUILD)/test.log

clean:
	rm -rf $(BUILD)
