#!/bin/bash
# Build a capability-aware host LLDB (x86_64) from the pinned Morello LLVM
# source tree against the already-installed morello-sdk, and install the lldb
# driver, liblldb and lldb-tblgen into morello-sdk.  No LLVM/Clang rebuild is
# needed: the SDK ships the installed static libraries and CMake package configs.
set -euo pipefail
. "$(dirname "$0")/env.sh"

MORELLO_SDK="$CHERI_ROOT/output/morello-sdk"
LLDB_SRC="$CHERI_ROOT/morello-llvm-project/lldb"
LLDB_BUILD="${LLDB_BUILD_DIR:-$CHERI_ROOT/build/host-lldb-build}"
JOBS="${JOBS:-$(nproc)}"

if [ ! -f "$LLDB_SRC/CMakeLists.txt" ]; then
  echo "Missing Morello LLDB source at $LLDB_SRC" >&2
  exit 1
fi
LLVM_CMAKE_DIR="${LLDB_LLVM_CMAKE_DIR:-$MORELLO_SDK/lib/cmake/llvm}"
CLANG_CMAKE_DIR="${LLDB_CLANG_CMAKE_DIR:-$MORELLO_SDK/lib/cmake/clang}"
LLVM_BUILD_DIR=""
if [ ! -f "$LLVM_CMAKE_DIR/LLVMConfig.cmake" ] || \
   [ ! -f "$CLANG_CMAKE_DIR/ClangConfig.cmake" ]; then
  # A minimal Morello LLVM install only ships the compiler binaries and
  # resource headers, not the CMake package configs/static libraries.  Use the
  # matching Morello LLVM build tree produced by cheribuild when available.
  for cand in "$CHERI_ROOT"/build/*llvm*build; do
    if [ -f "$cand/lib/cmake/llvm/LLVMConfig.cmake" ] && \
       [ -f "$cand/lib/cmake/clang/ClangConfig.cmake" ]; then
      LLVM_CMAKE_DIR="$cand/lib/cmake/llvm"
      CLANG_CMAKE_DIR="$cand/lib/cmake/clang"
      LLVM_BUILD_DIR="$cand"
      break
    fi
  done
fi
if [ ! -f "$LLVM_CMAKE_DIR/LLVMConfig.cmake" ] || \
   [ ! -f "$CLANG_CMAKE_DIR/ClangConfig.cmake" ]; then
  echo "Missing LLVM/Clang CMake configs in $MORELLO_SDK and under $CHERI_ROOT/build" >&2
  exit 1
fi
if ! command -v clang >/dev/null 2>&1 || ! command -v clang++ >/dev/null 2>&1; then
  echo "Host clang/clang++ not found in PATH" >&2
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "Host python3 not found in PATH" >&2
  exit 1
fi

CCACHE_ARGS=()
if command -v ccache >/dev/null 2>&1; then
  CCACHE_ARGS=(
    -DCMAKE_C_COMPILER_LAUNCHER=ccache
    -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
  )
fi

rm -rf "$LLDB_BUILD"
cmake -G Ninja -S "$LLDB_SRC" -B "$LLDB_BUILD" \
  "${CCACHE_ARGS[@]}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=clang \
  -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_INSTALL_PREFIX="$MORELLO_SDK" \
  -DLLVM_DIR="$LLVM_CMAKE_DIR" \
  -DClang_DIR="$CLANG_CMAKE_DIR" \
  -DPython3_EXECUTABLE="$(command -v python3)" \
  -DLLVM_ENABLE_ASSERTIONS=ON \
  -DLLDB_INCLUDE_TESTS=OFF \
  -DLLDB_ENABLE_PYTHON=OFF \
  -DLLDB_ENABLE_LUA=OFF \
  -DLLDB_ENABLE_LIBEDIT=OFF \
  -DLLDB_ENABLE_CURSES=OFF \
  -DLLDB_ENABLE_LIBXML2=ON

ninja -C "$LLDB_BUILD" -j"$JOBS" lldb lldb-tblgen
ninja -C "$LLDB_BUILD" install-lldb install-liblldb

# The cross-built guest lldb-server uses the host lldb-tblgen instead of
# configuring a nested NATIVE LLVM build.
install -m 0755 "$LLDB_BUILD/bin/lldb-tblgen" "$MORELLO_SDK/bin/lldb-tblgen"

# A minimal Morello LLVM install does not necessarily ship llvm-tblgen or
# clang-tblgen, which the cross lldb-server build needs as host tools.
if [ -z "$LLVM_BUILD_DIR" ]; then
  for cand in "$CHERI_ROOT"/build/*llvm*build; do
    if [ -x "$cand/bin/llvm-tblgen" ] && [ -x "$cand/bin/clang-tblgen" ]; then
      LLVM_BUILD_DIR="$cand"
      break
    fi
  done
fi
if [ -n "$LLVM_BUILD_DIR" ]; then
  for tool in llvm-tblgen clang-tblgen; do
    if [ -x "$LLVM_BUILD_DIR/bin/$tool" ]; then
      install -m 0755 "$LLVM_BUILD_DIR/bin/$tool" "$MORELLO_SDK/bin/$tool"
    fi
  done
fi

for tool in lldb llvm-tblgen clang-tblgen lldb-tblgen; do
  if [ ! -x "$MORELLO_SDK/bin/$tool" ]; then
    echo "Host $tool was not installed into $MORELLO_SDK/bin" >&2
    exit 1
  fi
done
if [ ! -e "$MORELLO_SDK/lib/liblldb.so.17git" ] && [ ! -e "$MORELLO_SDK/lib/liblldb.so.17.0.0git" ]; then
  echo "Host liblldb was not installed into $MORELLO_SDK/lib" >&2
  exit 1
fi
"$MORELLO_SDK/bin/lldb" --version
