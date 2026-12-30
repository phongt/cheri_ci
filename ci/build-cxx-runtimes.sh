#!/bin/bash
set -euo pipefail
. "$(dirname "$0")/env.sh"
SRC="$CHERI_ROOT/morello-llvm-project/runtimes"
BUILD="${CXX_BUILD_DIR:-$CHERI_ROOT/build/cxx-runtimes-morello-purecap}"
CXX_SYSROOT="${CXX_SYSROOT:-$SYSROOT}"
CXX_TRIPLE="${CXX_TRIPLE:-$TRIPLE}"
CXX_ARCH_FLAGS="${CXX_ARCH_FLAGS:-$ARCH_FLAGS}"

# Ensure Clang's resource-dir finds compiler-rt builtins.
# When CXX_RESOURCE_DIR is set (e.g. non-purecap AArch64), use a dedicated
# resource-dir so the shared morello-sdk symlink stays on purecap.
if [ -n "${CXX_RESOURCE_DIR:-}" ]; then
  mkdir -p "$CXX_RESOURCE_DIR/lib"
  RES_INC="$("$SDK/clang" -print-resource-dir)/include"
  # Relative symlinks stay valid both under $CHERI_ROOT/output in CI and in the
  # extracted release tarball (where morello-sdk and cheri-alliance-sdk are siblings).
  ln -sfn "$(realpath -m --relative-to="$CXX_RESOURCE_DIR" "$RES_INC")" "$CXX_RESOURCE_DIR/include"
  ln -sfn "$(realpath -m --relative-to="$CXX_RESOURCE_DIR/lib" "$CXX_SYSROOT/lib/linux")" "$CXX_RESOURCE_DIR/lib/linux"
  CXX_ARCH_FLAGS="$CXX_ARCH_FLAGS -resource-dir=$CXX_RESOURCE_DIR"
else
  PURECAP_CRT_DIR="$CHERI_ROOT/output/morello-sdk/lib/clang/17/lib"
  mkdir -p "$PURECAP_CRT_DIR"
  ln -sfn "$(realpath -m --relative-to="$PURECAP_CRT_DIR" "$CXX_SYSROOT/lib/linux")" "$PURECAP_CRT_DIR/linux"
fi

CCACHE_ARGS=()
if command -v ccache >/dev/null 2>&1; then
  CCACHE_ARGS=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache -DCMAKE_ASM_COMPILER_LAUNCHER=ccache)
fi

LINKER_FLAGS="-fuse-ld=lld -L$CXX_SYSROOT/lib -L$CXX_SYSROOT/lib/linux -L$CXX_SYSROOT/usr/lib"

cmake -G Ninja -S "$SRC" -B "$BUILD" \
  "${CCACHE_ARGS[@]}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
  -DCMAKE_SYSROOT="$CXX_SYSROOT" -DCMAKE_INSTALL_PREFIX="$CXX_SYSROOT/usr" \
  -DCMAKE_C_COMPILER="$SDK/clang" -DCMAKE_CXX_COMPILER="$SDK/clang++" \
  -DCMAKE_ASM_COMPILER="$SDK/clang" \
  -DCMAKE_C_COMPILER_TARGET="$CXX_TRIPLE" -DCMAKE_CXX_COMPILER_TARGET="$CXX_TRIPLE" \
  -DCMAKE_ASM_COMPILER_TARGET="$CXX_TRIPLE" \
  -DCMAKE_C_FLAGS="$CXX_ARCH_FLAGS" -DCMAKE_CXX_FLAGS="$CXX_ARCH_FLAGS" \
  -DCMAKE_ASM_FLAGS="$CXX_ARCH_FLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$LINKER_FLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$LINKER_FLAGS" \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DLLVM_ENABLE_RUNTIMES="libunwind;libcxxabi;libcxx" \
  -DLIBUNWIND_ENABLE_SHARED=ON -DLIBUNWIND_ENABLE_STATIC=ON \
  -DLIBCXXABI_ENABLE_SHARED=ON -DLIBCXXABI_ENABLE_STATIC=ON \
  -DLIBCXX_ENABLE_SHARED=ON -DLIBCXX_ENABLE_STATIC=ON \
  -DLIBCXX_HAS_MUSL_LIBC=ON \
  -DLIBCXXABI_HAS_CXA_THREAD_ATEXIT_IMPL=OFF \
  -DLIBCXX_HAS_ATOMIC_LIB=OFF \
  -DLIBUNWIND_USE_COMPILER_RT=ON -DLIBCXXABI_USE_COMPILER_RT=ON \
  -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
  -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_INCLUDE_TESTS=OFF

ninja -C "$BUILD" unwind cxxabi cxx
ninja -C "$BUILD" install-unwind install-cxxabi install-cxx
