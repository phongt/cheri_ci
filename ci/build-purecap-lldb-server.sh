#!/bin/bash
# Cross-build LLDB's remote debug stub (lldb-server) for pure-capability
# Morello Linux (aarch64-linux-musl, purecap ABI) using the existing
# morello-sdk clang and the purecap sysroot, then install it in the sysroot so
# it is included in the rootfs/initramfs and release tarball.
set -euo pipefail
. "$(dirname "$0")/env.sh"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

SRC="${LLDB_SERVER_SRC:-$CHERI_ROOT/morello-llvm-project}"
BUILD="${LLDB_SERVER_BUILD_DIR:-$CHERI_ROOT/build/purecap-lldb-server-build}"
JOBS="${JOBS:-$(nproc)}"
SERVER="$SYSROOT/usr/bin/lldb-server"

if [ ! -f "$SRC/llvm/CMakeLists.txt" ] || [ ! -d "$SRC/lldb" ] || [ ! -d "$SRC/clang" ]; then
  echo "Missing Morello LLVM/Clang/LLDB sources under $SRC" >&2
  exit 1
fi
if [ ! -f "$SYSROOT/lib/libc.so" ] || [ ! -d "$SYSROOT/usr/include/c++/v1" ]; then
  echo "Purecap sysroot at $SYSROOT is incomplete (need musl and libc++ headers)" >&2
  exit 1
fi
if [ ! -x "$SDK/llvm-tblgen" ] || [ ! -x "$SDK/clang-tblgen" ] || [ ! -x "$SDK/lldb-tblgen" ]; then
  echo "Host llvm-tblgen/clang-tblgen/lldb-tblgen not found in $SDK" >&2
  exit 1
fi

# LLVM 17's BitVector DenseMapInfo uses uintptr_t (a capability type in purecap)
# where the ArrayRef element type is size_t; patch it before the cross build.
LLDB_PATCH="$SCRIPT_DIR/patches/morello-llvm-lldb-purecap.patch"
if [ -d "$SRC/.git" ]; then
  if ! git -C "$SRC" apply --reverse --check "$LLDB_PATCH" >/dev/null 2>&1; then
    git -C "$SRC" apply "$LLDB_PATCH"
  fi
elif ! grep -q "ArrayRef<size_t>" "$SRC/llvm/include/llvm/ADT/BitVector.h"; then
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
  -DCMAKE_SYSROOT="$SYSROOT" \
  -DCMAKE_C_COMPILER="$SDK/clang" -DCMAKE_CXX_COMPILER="$SDK/clang++" \
  -DCMAKE_C_COMPILER_TARGET="$TRIPLE" -DCMAKE_CXX_COMPILER_TARGET="$TRIPLE" \
  -DCMAKE_C_FLAGS="$ARCH_FLAGS -rtlib=compiler-rt" \
  -DCMAKE_CXX_FLAGS="$ARCH_FLAGS -rtlib=compiler-rt -stdlib=libc++ -unwindlib=libunwind -nostdinc++ -isystem $SYSROOT/usr/include/c++/v1" \
  -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld -L$SYSROOT/lib -L$SYSROOT/lib/linux -L$SYSROOT/usr/lib" \
  -DCMAKE_SHARED_LINKER_FLAGS="-fuse-ld=lld -L$SYSROOT/lib -L$SYSROOT/lib/linux -L$SYSROOT/usr/lib" \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DLLVM_ENABLE_LIBCXX=ON \
  -DLLVM_ENABLE_PROJECTS="llvm;clang;lldb" \
  -DLLVM_TARGETS_TO_BUILD=AArch64 \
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

mkdir -p "$SYSROOT/usr/bin"
install -m 0755 "$BUILD/bin/lldb-server" "$SERVER"
echo "Installed $SERVER"

# Refresh the base initramfs so the release rootfs also ships lldb-server.
# Mirrors cheribuild's BusyBox initramfs exclusions (headers, docs, static
# archives, boot images, build metadata).
if [ -x "$SYSROOT/bin/busybox" ] && [ -f "$SYSROOT/init" ] && [ -d "$SYSROOT/boot" ]; then
  (
    cd "$SYSROOT"
    find . \
      \( -path ./boot -o -path ./morello-soc -o \
         -name include -o -name pkgconfig -o -name cmake -o \
         -path ./usr/share/man -o -path ./usr/share/doc -o \
         -name '*.a' -o -name '*.la' -o -name '*.raw' -o -name '*.xz' \) -prune -o -print
  ) | (cd "$SYSROOT" && cpio --quiet -o --format=newc --owner=0:0 2>/dev/null | gzip -9) \
       > "$SYSROOT/boot/initramfs.cpio.gz"
  echo "Updated $SYSROOT/boot/initramfs.cpio.gz with lldb-server"
fi
