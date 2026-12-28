# Defaults match ci/env.sh layout. CI overrides these via ci/smoke.sh (from env.sh).
CHERI_ROOT             ?= $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../cheri-root)
SDK_BIN                ?= $(CHERI_ROOT)/output/morello-sdk/bin
CHERI_ALLIANCE_SDK_BIN ?= $(CHERI_ROOT)/output/cheri-alliance-sdk/bin
SYSROOT                ?= $(CHERI_ROOT)/output/cheri-alliance-sdk/linux/linux-morello-purecap
TARGET                 := aarch64-linux-musl

KERNEL      ?= $(SYSROOT)/boot/Image
BASE_INITRD ?= $(SYSROOT)/boot/initramfs.cpio.gz
QEMU        ?= $(firstword $(wildcard $(CHERI_ALLIANCE_SDK_BIN)/qemu-system-morello $(SDK_BIN)/qemu-system-morello) $(shell command -v qemu-system-morello 2>/dev/null))

CC          := $(SDK_BIN)/clang
CXX         := $(SDK_BIN)/clang++
READELF     := $(SDK_BIN)/llvm-readelf

ARCH_FLAGS  := -target $(TARGET) -mcpu=rainier -march=morello -mabi=purecap --sysroot=$(SYSROOT)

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
BUILD_DIR   := build_tests
OVERLAY_DIR := $(BUILD_DIR)/rootfs_overlay
OVERLAY_CPI := $(BUILD_DIR)/overlay.cpio.gz
TEST_INITRD := $(BUILD_DIR)/test-initramfs.cpio.gz
QEMU_LOG    := $(BUILD_DIR)/qemu.log

TARGETS     := $(BUILD_DIR)/smoke_c $(BUILD_DIR)/smoke_cxx

.PHONY: all clean verify rootfs test

all: $(TARGETS)

$(BUILD_DIR)/smoke_c: $(SRC_DIR)/cheri_smoke.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) $< $(LDFLAGS) $(C_LIBS) -o $@

$(BUILD_DIR)/smoke_cxx: $(SRC_DIR)/cheri_smoke.cpp | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) $< $(LDFLAGS) $(CXX_LIBS) -o $@

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

verify: all
	@echo "=== Checking ELF Headers (expect AArch64 + purecap Flags: 0x10000) ==="
	@$(READELF) -h $(TARGETS) | grep -E "File:|Machine:|Flags:"
	@echo "=== Checking Dynamic Dependencies (expect only musl/purecap libs) ==="
	@$(READELF) -d $(TARGETS) | grep -E "File:|NEEDED" || true

rootfs: $(TEST_INITRD)

$(TEST_INITRD): $(TARGETS) $(BASE_INITRD) $(lastword $(MAKEFILE_LIST))
	@rm -rf $(OVERLAY_DIR)
	@mkdir -p $(OVERLAY_DIR)/usr/bin $(OVERLAY_DIR)/lib
	ln -sfn lib $(OVERLAY_DIR)/lib64c
	cp $(BUILD_DIR)/smoke_c $(BUILD_DIR)/smoke_cxx $(OVERLAY_DIR)/usr/bin/
	chmod +x $(OVERLAY_DIR)/usr/bin/smoke_c $(OVERLAY_DIR)/usr/bin/smoke_cxx
	cp -a $(SYSROOT)/lib/ld-musl-*.so* $(OVERLAY_DIR)/lib/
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
		'        *"FAIL: write was not stopped"*) bad=1 ;;' \
		'    esac' \
		'    if [ "$$rc" -gt 128 ] && [ "$$bad" -eq 0 ]; then' \
		'        echo "oob $$app: PASS (crashed, status $$rc)"' \
		'        return 0' \
		'    fi' \
		'    echo "oob $$app: FAIL (status $$rc, expected capability bounds fault)"' \
		'    return 1' \
		'}' \
		'if /usr/bin/smoke_c && /usr/bin/smoke_cxx && check_oob /usr/bin/smoke_c && check_oob /usr/bin/smoke_cxx; then' \
		'    echo "CHERI_SMOKE_PASS"' \
		'else' \
		'    echo "CHERI_SMOKE_FAIL"' \
		'fi' \
		'poweroff -f' > $(OVERLAY_DIR)/init
	chmod +x $(OVERLAY_DIR)/init
	(cd $(OVERLAY_DIR) && find . -print0 | cpio --null -o --format=newc --owner=0:0 | gzip -9 > $(abspath $(OVERLAY_CPI)))
	cat $(BASE_INITRD) $(OVERLAY_CPI) > $@

test: rootfs
	@if [ -z "$(QEMU)" ]; then \
		echo "Error: qemu-system-morello not found. Run with: make -f $(lastword $(MAKEFILE_LIST)) test QEMU=/path/to/qemu-system-morello"; \
		exit 1; \
	fi
	@echo "=== Booting Morello Linux under $(QEMU) ==="
	$(QEMU) \
		-machine virt,gic-version=3 \
		-cpu morello \
		-smp 2 -m 1G \
		-nographic \
		-kernel $(KERNEL) \
		-initrd $(TEST_INITRD) \
		-append "console=ttyAMA0 rdinit=/init hash_pointers=always" | tee $(QEMU_LOG)
	@grep -q "CHERI_SMOKE_PASS" $(QEMU_LOG)
	@echo "=== All CHERI purecap smoke tests passed ==="

clean:
	rm -rf $(BUILD_DIR)
