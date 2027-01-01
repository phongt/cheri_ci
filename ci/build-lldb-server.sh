#!/bin/bash
# Cross-build LLDB's remote debug stub (lldb-server) as a static plain AArch64
# (aarch64-linux-musl) binary using the existing morello-sdk clang, then
# install it in the requested guest sysroot as /usr/bin/lldb-server.
#
# Usage: build-lldb-server.sh [purecap|aarch64]
#
# The purecap Morello kernel boots plain AArch64 processes via CONFIG_COMPAT64=y,
# and the Morello kernel exposes purecap thread registers through ptrace to a
# plain AArch64 tracer.  The same plain AArch64 lldb-server binary inspects each
# traced executable's ELF flags to distinguish purecap from plain AArch64
# targets, so it can debug both guest ABIs.
set -euo pipefail
. "$(dirname "$0")/env.sh"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

ABI="${1:-purecap}"
case "$ABI" in
  purecap)
    INSTALL_SYSROOT="$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-purecap"
    ;;
  aarch64)
    INSTALL_SYSROOT="$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-aarch64"
    ;;
  *)
    echo "usage: $0 [purecap|aarch64]" >&2
    exit 2
    ;;
esac

SRC="${LLDB_SERVER_SRC:-$CHERI_ROOT/morello-llvm-project}"
BUILD="${LLDB_SERVER_BUILD_DIR:-$CHERI_ROOT/build/lldb-server-$ABI-build}"
JOBS="${JOBS:-$(nproc)}"
# lldb-server is always compiled as a plain AArch64 executable; the compiler
# sysroot is therefore always the plain AArch64 sysroot.
BUILD_SYSROOT="${LLDB_SERVER_SYSROOT:-$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-aarch64}"
RESOURCE_DIR="${LLDB_SERVER_RESOURCE_DIR:-$CHERI_ROOT/output/cheri-alliance-sdk/linux/aarch64-resource-dir}"
GUEST_SERVER="$INSTALL_SYSROOT/usr/bin/lldb-server"

if [ ! -f "$SRC/llvm/CMakeLists.txt" ] || [ ! -d "$SRC/lldb" ] || [ ! -d "$SRC/clang" ]; then
  echo "Missing Morello LLVM/Clang/LLDB sources under $SRC" >&2
  exit 1
fi
if [ ! -f "$BUILD_SYSROOT/lib/libc.so" ] || [ ! -d "$BUILD_SYSROOT/usr/include/c++/v1" ]; then
  echo "Plain AArch64 sysroot at $BUILD_SYSROOT is incomplete (need musl and libc++ headers)" >&2
  echo "Build it first with ci/build-aarch64-sysroot.sh" >&2
  exit 1
fi
if [ ! -x "$SDK/llvm-tblgen" ] || [ ! -x "$SDK/clang-tblgen" ] || [ ! -x "$SDK/lldb-tblgen" ]; then
  echo "Host llvm-tblgen/clang-tblgen/lldb-tblgen not found in $SDK" >&2
  exit 1
fi

# Apply Morello/purecap compatibility fixes to the pinned LLDB sources:
#  - newer Morello ptrace headers and musl ptrace prototype
#  - per-process purecap detection from the traced ELF
#  - purecap auxv normalization
#  - target triple reported by the cross-compiled guest server
LLDB_PATCH="$SCRIPT_DIR/patches/lldb-server-purecap-arch.patch"
if [ -d "$SRC/.git" ]; then
  if ! git -C "$SRC" apply --reverse --check "$LLDB_PATCH" >/dev/null 2>&1; then
    git -C "$SRC" apply "$LLDB_PATCH"
  fi
elif ! grep -q "IsMorelloPureCapProcess" "$SRC/lldb/source/Plugins/Process/Linux/NativeRegisterContextLinux_arm64.cpp"; then
  patch -d "$SRC" -p1 < "$LLDB_PATCH"
fi

CCACHE_ARGS=()
if command -v ccache >/dev/null 2>&1; then
  CCACHE_ARGS=(
    -DCMAKE_C_COMPILER_LAUNCHER=ccache
    -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
  )
fi

rm -rf "$BUILD"
cmake -G Ninja -S "$SRC/llvm" -B "$BUILD" \
  "${CCACHE_ARGS[@]}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
  -DCMAKE_SYSROOT="$BUILD_SYSROOT" \
  -DCMAKE_C_COMPILER="$SDK/clang" -DCMAKE_CXX_COMPILER="$SDK/clang++" \
  -DCMAKE_C_COMPILER_TARGET="$TRIPLE" -DCMAKE_CXX_COMPILER_TARGET="$TRIPLE" \
  -DCMAKE_C_FLAGS="-march=armv8-a -resource-dir=$RESOURCE_DIR -rtlib=compiler-rt -unwindlib=libunwind" \
  -DCMAKE_CXX_FLAGS="-march=armv8-a -resource-dir=$RESOURCE_DIR -rtlib=compiler-rt -unwindlib=libunwind -stdlib=libc++ -nostdinc++ -isystem $BUILD_SYSROOT/usr/include/c++/v1" \
  -DCMAKE_EXE_LINKER_FLAGS="-static -fuse-ld=lld --sysroot=$BUILD_SYSROOT -L$BUILD_SYSROOT/lib -L$BUILD_SYSROOT/lib/linux -L$BUILD_SYSROOT/usr/lib" \
  -DCMAKE_SHARED_LINKER_FLAGS="-fuse-ld=lld --sysroot=$BUILD_SYSROOT -L$BUILD_SYSROOT/lib -L$BUILD_SYSROOT/lib/linux -L$BUILD_SYSROOT/usr/lib" \
  -DCMAKE_CXX_STANDARD_LIBRARIES="-lc++ -lc++abi -lunwind" \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DLLVM_ENABLE_LIBCXX=ON \
  -DLLVM_ENABLE_PROJECTS="llvm;clang;lldb" \
  -DLLVM_TARGETS_TO_BUILD=AArch64 \
  -DLLVM_HOST_TRIPLE="$TRIPLE" \
  -DLLVM_DEFAULT_TARGET_TRIPLE="$TRIPLE" \
  -DLLVM_TABLEGEN="$SDK/llvm-tblgen" \
  -DCLANG_TABLEGEN="$SDK/clang-tblgen" \
  -DLLDB_TABLEGEN_EXE="$SDK/lldb-tblgen" \
  -DLLVM_NATIVE_TOOL_DIR="$SDK" \
  -DHAVE_LIBCOMPRESSION=OFF \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF \
  -DCLANG_INCLUDE_TESTS=OFF -DCLANG_INCLUDE_DOCS=OFF \
  -DLLDB_INCLUDE_TESTS=OFF \
  -DLLDB_ENABLE_PYTHON=OFF -DLLDB_ENABLE_LUA=OFF \
  -DLLDB_ENABLE_LIBEDIT=OFF -DLLDB_ENABLE_CURSES=OFF \
  -DLLDB_ENABLE_LIBXML2=OFF -DLLDB_ENABLE_LZMA=OFF \
  -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF \
  -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBXML2=OFF

ninja -C "$BUILD" -j"$JOBS" lldb-server

if [ ! -x "$BUILD/bin/lldb-server" ]; then
  echo "lldb-server was not produced at $BUILD/bin/lldb-server" >&2
  exit 1
fi
"$SDK/llvm-readelf" -h "$BUILD/bin/lldb-server" | sed -n '/File:/p;/Machine:/p;/Flags:/p'
if "$SDK/llvm-readelf" -l "$BUILD/bin/lldb-server" | grep -q 'Requesting program interpreter'; then
  echo "Expected a static lldb-server (found PT_INTERP)" >&2
  exit 1
fi

mkdir -p "$INSTALL_SYSROOT/usr/bin"
install -m 0755 "$BUILD/bin/lldb-server" "$GUEST_SERVER"
echo "Installed $GUEST_SERVER"

# Refresh the base initramfs so the release rootfs also ships lldb-server.
# Mirrors cheribuild's BusyBox initramfs exclusions (headers, docs, static
# archives, boot images, build metadata).
if [ -x "$INSTALL_SYSROOT/bin/busybox" ] && [ -f "$INSTALL_SYSROOT/init" ] && [ -d "$INSTALL_SYSROOT/boot" ]; then
  (
    cd "$INSTALL_SYSROOT"
    find . \
      \( -path ./boot -o -path ./morello-soc -o \
         -name include -o -name pkgconfig -o -name cmake -o \
         -path ./usr/share/man -o -path ./usr/share/doc -o \
         -name '*.a' -o -name '*.la' -o -name '*.raw' -o -name '*.xz' \) -prune -o -print
  ) | (cd "$INSTALL_SYSROOT" && cpio --quiet -o --format=newc --owner=0:0 2>/dev/null | gzip -9) \
       > "$INSTALL_SYSROOT/boot/initramfs.cpio.gz"
  echo "Updated $INSTALL_SYSROOT/boot/initramfs.cpio.gz with lldb-server"
fi
