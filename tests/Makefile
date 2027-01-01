# Defaults match ci/env.sh layout (ABI=purecap). Pass ABI=aarch64 for plain AArch64
# tests against linux-morello-aarch64 on the shared purecap kernel.
ABI                     ?= purecap
CHERI_ROOT              ?= $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../cheri-root)
SDK_BIN                 ?= $(CHERI_ROOT)/output/morello-sdk/bin
CHERI_ALLIANCE_SDK_BIN  ?= $(CHERI_ROOT)/output/cheri-alliance-sdk/bin
PURECAP_SYSROOT         := $(CHERI_ROOT)/output/cheri-alliance-sdk/linux/linux-morello-purecap
AARCH64_SYSROOT         := $(CHERI_ROOT)/output/cheri-alliance-sdk/linux/linux-morello-aarch64
AARCH64_RESOURCE_DIR    ?= $(CHERI_ROOT)/output/cheri-alliance-sdk/linux/aarch64-resource-dir
TARGET                  := aarch64-linux-musl

ifeq ($(ABI),purecap)
SYSROOT         ?= $(PURECAP_SYSROOT)
ARCH_FLAGS      := -target $(TARGET) -mcpu=rainier -march=morello -mabi=purecap --sysroot=$(SYSROOT)
KERNEL          ?= $(SYSROOT)/boot/Image
BASE_INITRD     ?= $(SYSROOT)/boot/initramfs.cpio.gz
BUILD_DIR       := build_tests
EXPECTED_EFLAGS := 0x10000
EXPECTED_INTERP := /lib/ld-musl-aarch64_purecap.so.1
PASS_MARKER     := CHERI_SMOKE_PASS
else ifeq ($(ABI),aarch64)
SYSROOT         ?= $(AARCH64_SYSROOT)
ARCH_FLAGS      := -target $(TARGET) -march=armv8-a --sysroot=$(SYSROOT) -resource-dir=$(AARCH64_RESOURCE_DIR)
KERNEL          ?= $(PURECAP_SYSROOT)/boot/Image
BASE_INITRD     ?= $(SYSROOT)/boot/initramfs.cpio.gz
BUILD_DIR       := build_tests_aarch64
EXPECTED_EFLAGS := 0x0
EXPECTED_INTERP := /lib/ld-musl-aarch64.so.1
PASS_MARKER     := AARCH64_SMOKE_PASS
else
$(error Unsupported ABI '$(ABI)' (expected purecap or aarch64))
endif

QEMU        ?= $(firstword $(wildcard $(CHERI_ALLIANCE_SDK_BIN)/qemu-system-morello $(SDK_BIN)/qemu-system-morello) $(shell command -v qemu-system-morello 2>/dev/null))
QEMU_TIMEOUT ?= 300
# Bundled QEMU data dir (ROMs such as efi-virtio.rom) next to bin/qemu-system-morello.
QEMU_DATA_DIR := $(firstword $(wildcard $(dir $(QEMU))../share/qemu) $(wildcard $(CHERI_ALLIANCE_SDK_BIN)/../share/qemu))

CC          := $(SDK_BIN)/clang
CXX         := $(SDK_BIN)/clang++
READELF     := $(SDK_BIN)/llvm-readelf
LLDB        ?= $(SDK_BIN)/lldb
LLDB_SERVER ?= $(PURECAP_SYSROOT)/usr/bin/lldb-server
LLDB_HOST_PORT ?= 12345

C_INC       := -nostdinc \
               -isystem $(SDK_BIN)/../lib/clang/17/include \
               -isystem $(SYSROOT)/include \
               -isystem $(SYSROOT)/usr/include

CXX_INC     := -nostdinc++ \
               -isystem $(SYSROOT)/usr/include/c++/v1 \
               $(C_INC)

CFLAGS      := $(ARCH_FLAGS) $(C_INC) -std=c11 -O2 -Wall -Wextra
CXXFLAGS    := $(ARCH_FLAGS) $(CXX_INC) -std=c++17 -O2 -Wall -Wextra

LDFLAGS     := $(ARCH_FLAGS) -fuse-ld=lld -nodefaultlibs \
               -L$(SYSROOT)/lib \
               -L$(SYSROOT)/usr/lib

C_LIBS      := -lc -lclang_rt.builtins-aarch64
CXX_LIBS    := -lc++ -lc++abi -lunwind $(C_LIBS)

SRC_DIR     := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))
OVERLAY_DIR := $(BUILD_DIR)/rootfs_overlay
OVERLAY_CPI := $(BUILD_DIR)/overlay.cpio.gz
TEST_INITRD := $(BUILD_DIR)/test-initramfs.cpio.gz
QEMU_LOG    := $(BUILD_DIR)/qemu.log
LLDB_OVERLAY_DIR := $(BUILD_DIR)/lldb_overlay
LLDB_OVERLAY_CPI := $(BUILD_DIR)/lldb-overlay.cpio.gz
LLDB_INITRD := $(BUILD_DIR)/lldb-initramfs.cpio.gz
LLDB_QEMU_LOG := $(BUILD_DIR)/lldb-qemu.log
LLDB_CLIENT_LOG := $(BUILD_DIR)/lldb-client.log

TARGETS     := $(BUILD_DIR)/smoke_c $(BUILD_DIR)/smoke_cxx

.PHONY: all clean verify rootfs test lldb-rootfs test-lldb

all: $(TARGETS)

$(BUILD_DIR)/smoke_c: $(SRC_DIR)/cheri_smoke.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) $< $(LDFLAGS) $(C_LIBS) -o $@

$(BUILD_DIR)/smoke_cxx: $(SRC_DIR)/cheri_smoke.cpp | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) $< $(LDFLAGS) $(CXX_LIBS) -o $@

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

verify: all
	@echo "=== Checking ELF Headers ($(ABI), expect AArch64 Flags: $(EXPECTED_EFLAGS)) ==="
	@$(READELF) -h $(TARGETS) | grep -E "File:|Machine:|Flags:"
	@echo "=== Checking Dynamic Dependencies and Interpreter ==="
	@$(READELF) -d $(TARGETS) | grep -E "File:|NEEDED" || true
	@for bin in $(TARGETS); do \
		flags=$$($(READELF) -h "$$bin" | awk '/Flags:/ {gsub(",", "", $$2); print $$2}'); \
		if [ "$$flags" != "$(EXPECTED_EFLAGS)" ]; then \
			echo "Error: $$bin ELF Flags $$flags != $(EXPECTED_EFLAGS)"; exit 1; \
		fi; \
		interp=$$($(READELF) -l "$$bin" | sed -n 's/.*interpreter: \(.*\)\]/\1/p'); \
		if [ "$$interp" != "$(EXPECTED_INTERP)" ]; then \
			echo "Error: $$bin interpreter $$interp != $(EXPECTED_INTERP)"; exit 1; \
		fi; \
	done

rootfs: $(TEST_INITRD)

ifeq ($(ABI),purecap)
$(TEST_INITRD): $(TARGETS) $(BASE_INITRD) $(lastword $(MAKEFILE_LIST))
	@rm -rf $(OVERLAY_DIR)
	@mkdir -p $(OVERLAY_DIR)/usr/bin $(OVERLAY_DIR)/lib
	ln -sfn lib $(OVERLAY_DIR)/lib64c
	cp $(BUILD_DIR)/smoke_c $(BUILD_DIR)/smoke_cxx $(OVERLAY_DIR)/usr/bin/
	chmod +x $(OVERLAY_DIR)/usr/bin/smoke_c $(OVERLAY_DIR)/usr/bin/smoke_cxx
	cp -a $(SYSROOT)/lib/ld-musl-*.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/lib/libc.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libc.so* $(OVERLAY_DIR)/lib/ 2>/dev/null || true
	cp -a $(SYSROOT)/usr/lib/libc++.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libc++abi.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libunwind.so* $(OVERLAY_DIR)/lib/
	@printf '%s\n' \
		'#!/bin/sh' \
		'set -x' \
		'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' \
		'export PATH' \
		'mount -t devtmpfs none /dev' \
		'mkdir -p /proc /dev/pts /dev/mqueue /dev/shm /sys /sys/fs/cgroup /etc /tmp' \
		'ln -sf /proc/mounts /etc/mtab' \
		'mount -t proc none /proc' \
		'mount -t devpts none /dev/pts' \
		'mount -t mqueue none /dev/mqueue' \
		'mount -t tmpfs none /dev/shm' \
		'mount -t sysfs none /sys' \
		'mount -t tmpfs none /tmp' \
		'mknod -m 600 /dev/console c 5 1 2>/dev/null || true' \
		'mknod -m 666 /dev/null c 1 3 2>/dev/null || true' \
		'mknod -m 666 /dev/zero c 1 5 2>/dev/null || true' \
		'mknod -m 666 /dev/random c 1 8 2>/dev/null || true' \
		'mknod -m 666 /dev/urandom c 1 9 2>/dev/null || true' \
		'if [ -c /dev/console ]; then' \
		'    exec </dev/console >/dev/console 2>&1' \
		'fi' \
		'echo "=== Running CHERI Purecap Smoke Tests ==="' \
		'check_oob() {' \
		'    app="$$1"' \
		'    out=$$("$$app" oob 2>&1)' \
		'    rc=$$?' \
		'    printf "%s\n" "$$out"' \
		'    bad=0' \
		'    case "$$out" in' \
		'        *"FAIL"*) bad=1 ;;' \
		'    esac' \
		'    if [ "$$rc" -gt 128 ] && [ "$$bad" -eq 0 ]; then' \
		'        echo "oob $$app: PASS (crashed, status $$rc)"' \
		'        return 0' \
		'    fi' \
		'    echo "oob $$app: FAIL (status $$rc, expected capability bounds fault)"' \
		'    return 1' \
		'}' \
		'check_segv() {' \
		'    app="$$1"' \
		'    out=$$("$$app" segv 2>&1)' \
		'    rc=$$?' \
		'    printf "%s\n" "$$out"' \
		'    case "$$out" in' \
		'        *"SIGSEGV si_code="*) ;;' \
		'        *) echo "segv $$app: FAIL (missing SIGSEGV handler output)"; return 1 ;;' \
		'    esac' \
		'    if [ "$$rc" -eq 139 ]; then' \
		'        echo "segv $$app: PASS (status $$rc)"' \
		'        return 0' \
		'    fi' \
		'    echo "segv $$app: FAIL (status $$rc, expected 139)"' \
		'    return 1' \
		'}' \
		'if /usr/bin/smoke_c && /usr/bin/smoke_cxx && check_oob /usr/bin/smoke_c && check_oob /usr/bin/smoke_cxx && check_segv /usr/bin/smoke_c && check_segv /usr/bin/smoke_cxx; then' \
		'    echo "CHERI_SMOKE_PASS"' \
		'else' \
		'    echo "CHERI_SMOKE_FAIL"' \
		'fi' \
		'poweroff -f' > $(OVERLAY_DIR)/init
	chmod +x $(OVERLAY_DIR)/init
	(cd $(OVERLAY_DIR) && find . -print0 | cpio --null -o --format=newc --owner=0:0 | gzip -9 > $(abspath $(OVERLAY_CPI)))
	cat $(BASE_INITRD) $(OVERLAY_CPI) > $@

else

$(TEST_INITRD): $(TARGETS) $(BASE_INITRD) $(lastword $(MAKEFILE_LIST))
	@rm -rf $(OVERLAY_DIR)
	@mkdir -p $(OVERLAY_DIR)/usr/bin $(OVERLAY_DIR)/lib
	cp $(BUILD_DIR)/smoke_c $(BUILD_DIR)/smoke_cxx $(OVERLAY_DIR)/usr/bin/
	chmod +x $(OVERLAY_DIR)/usr/bin/smoke_c $(OVERLAY_DIR)/usr/bin/smoke_cxx
	cp -a $(SYSROOT)/lib/ld-musl-*.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/lib/libc.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libc.so* $(OVERLAY_DIR)/lib/ 2>/dev/null || true
	cp -a $(SYSROOT)/usr/lib/libc++.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libc++abi.so* $(OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libunwind.so* $(OVERLAY_DIR)/lib/
	@printf '%s\n' \
		'#!/bin/sh' \
		'set -x' \
		'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' \
		'export PATH' \
		'mount -t devtmpfs none /dev' \
		'mkdir -p /proc /dev/pts /dev/mqueue /dev/shm /sys /sys/fs/cgroup /etc /tmp' \
		'ln -sf /proc/mounts /etc/mtab' \
		'mount -t proc none /proc' \
		'mount -t devpts none /dev/pts' \
		'mount -t mqueue none /dev/mqueue' \
		'mount -t tmpfs none /dev/shm' \
		'mount -t sysfs none /sys' \
		'mount -t tmpfs none /tmp' \
		'mknod -m 600 /dev/console c 5 1 2>/dev/null || true' \
		'mknod -m 666 /dev/null c 1 3 2>/dev/null || true' \
		'mknod -m 666 /dev/zero c 1 5 2>/dev/null || true' \
		'mknod -m 666 /dev/random c 1 8 2>/dev/null || true' \
		'mknod -m 666 /dev/urandom c 1 9 2>/dev/null || true' \
		'if [ -c /dev/console ]; then' \
		'    exec </dev/console >/dev/console 2>&1' \
		'fi' \
		'echo "=== Running Plain AArch64 Smoke Tests ==="' \
		'check_oob() {' \
		'    app="$$1"' \
		'    out=$$("$$app" oob 2>&1)' \
		'    rc=$$?' \
		'    printf "%s\n" "$$out"' \
		'    good=0' \
		'    case "$$out" in' \
		'        *"EXPECTED: OOB write not trapped"*) good=1 ;;' \
		'    esac' \
		'    case "$$out" in' \
		'        *"FAIL"*) good=0 ;;' \
		'    esac' \
		'    if [ "$$rc" -eq 0 ] && [ "$$good" -eq 1 ]; then' \
		'        echo "oob $$app: PASS (not trapped as expected on plain AArch64, status $$rc)"' \
		'        return 0' \
		'    fi' \
		'    echo "oob $$app: FAIL (status $$rc, expected untrapped OOB write on plain AArch64)"' \
		'    return 1' \
		'}' \
		'check_segv() {' \
		'    app="$$1"' \
		'    out=$$("$$app" segv 2>&1)' \
		'    rc=$$?' \
		'    printf "%s\n" "$$out"' \
		'    case "$$out" in' \
		'        *"SIGSEGV si_code="*) ;;' \
		'        *) echo "segv $$app: FAIL (missing SIGSEGV handler output)"; return 1 ;;' \
		'    esac' \
		'    if [ "$$rc" -eq 139 ]; then' \
		'        echo "segv $$app: PASS (status $$rc)"' \
		'        return 0' \
		'    fi' \
		'    echo "segv $$app: FAIL (status $$rc, expected 139)"' \
		'    return 1' \
		'}' \
		'if /usr/bin/smoke_c && /usr/bin/smoke_cxx && check_oob /usr/bin/smoke_c && check_oob /usr/bin/smoke_cxx && check_segv /usr/bin/smoke_c && check_segv /usr/bin/smoke_cxx; then' \
		'    echo "AARCH64_SMOKE_PASS"' \
		'else' \
		'    echo "AARCH64_SMOKE_FAIL"' \
		'fi' \
		'poweroff -f' > $(OVERLAY_DIR)/init
	chmod +x $(OVERLAY_DIR)/init
	(cd $(OVERLAY_DIR) && find . -print0 | cpio --null -o --format=newc --owner=0:0 | gzip -9 > $(abspath $(OVERLAY_CPI)))
	cat $(BASE_INITRD) $(OVERLAY_CPI) > $@
endif

test: rootfs
	@if [ -z "$(QEMU)" ]; then \
		echo "Error: qemu-system-morello not found. Run with: make -f $(lastword $(MAKEFILE_LIST)) test QEMU=/path/to/qemu-system-morello"; \
		exit 1; \
	fi
	@echo "=== Booting Morello Linux under $(QEMU) (ABI=$(ABI), timeout $(QEMU_TIMEOUT)s) ==="
	timeout $(QEMU_TIMEOUT) $(QEMU) \
		$(if $(QEMU_DATA_DIR),-L $(QEMU_DATA_DIR)) \
		-machine virt,gic-version=3 \
		-cpu morello \
		-smp 2 -m 1G \
		-no-reboot \
		-nographic \
		-kernel $(KERNEL) \
		-initrd $(TEST_INITRD) \
		-append "console=ttyAMA0 rdinit=/init hash_pointers=always panic=-1" | tee $(QEMU_LOG)
	@grep -q "$(PASS_MARKER)" $(QEMU_LOG)
	@echo "=== All $(ABI) smoke tests passed ==="

lldb-rootfs: all $(lastword $(MAKEFILE_LIST))
	@if [ "$(ABI)" != "purecap" ]; then \
		echo "Error: lldb-rootfs is only supported for ABI=purecap" >&2; exit 1; \
	fi
	@if [ ! -x "$(LLDB_SERVER)" ]; then \
		echo "Error: lldb-server not found at $(LLDB_SERVER)" >&2; exit 1; \
	fi
	@rm -rf $(LLDB_OVERLAY_DIR)
	@mkdir -p $(LLDB_OVERLAY_DIR)/usr/bin $(LLDB_OVERLAY_DIR)/lib
	cp $(BUILD_DIR)/smoke_c $(LLDB_OVERLAY_DIR)/usr/bin/smoke_c
	cp $(LLDB_SERVER) $(LLDB_OVERLAY_DIR)/usr/bin/lldb-server
	chmod +x $(LLDB_OVERLAY_DIR)/usr/bin/smoke_c $(LLDB_OVERLAY_DIR)/usr/bin/lldb-server
	cp -a $(SYSROOT)/lib/ld-musl-*.so* $(LLDB_OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/lib/libc.so* $(LLDB_OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libc.so* $(LLDB_OVERLAY_DIR)/lib/ 2>/dev/null || true
	cp -a $(SYSROOT)/usr/lib/libc++.so* $(LLDB_OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libc++abi.so* $(LLDB_OVERLAY_DIR)/lib/
	cp -a $(SYSROOT)/usr/lib/libunwind.so* $(LLDB_OVERLAY_DIR)/lib/
	cp $(SRC_DIR)/lldb-init.sh $(LLDB_OVERLAY_DIR)/init
	chmod +x $(LLDB_OVERLAY_DIR)/init
	(cd $(LLDB_OVERLAY_DIR) && find . -print0 | cpio --null -o --format=newc --owner=0:0 | gzip -9 > $(abspath $(LLDB_OVERLAY_CPI)))
	cat $(BASE_INITRD) $(LLDB_OVERLAY_CPI) > $(LLDB_INITRD)

test-lldb: lldb-rootfs
	@if [ ! -x "$(LLDB)" ]; then \
		echo "Error: lldb not found at $(LLDB)" >&2; exit 1; \
	fi
	@if [ -z "$(QEMU)" ]; then \
		echo "Error: qemu-system-morello not found. Run with: make -f $(lastword $(MAKEFILE_LIST)) test-lldb QEMU=/path/to/qemu-system-morello"; \
		exit 1; \
	fi
	@echo "=== Running purecap remote LLDB smoke test ==="
	$(SRC_DIR)/lldb-smoke.sh "$(QEMU)" "$(QEMU_DATA_DIR)" "$(KERNEL)" "$(LLDB_INITRD)" \
		"$(LLDB)" "$(BUILD_DIR)/smoke_c" "$(LLDB_HOST_PORT)" "$(QEMU_TIMEOUT)" \
		"$(LLDB_QEMU_LOG)" "$(LLDB_CLIENT_LOG)"

clean:
	rm -rf $(BUILD_DIR)
