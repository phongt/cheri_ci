#!/bin/bash
# Build a plain AArch64 (no CHERI capabilities) musl + compiler-rt + C++ runtimes sysroot
# and a pure AArch64 busybox base initramfs, using the existing morello-sdk clang.
set -euo pipefail
. "$(dirname "$0")/env.sh"

PURECAP_SYSROOT="$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-purecap"
SYSROOT="$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-aarch64"
RESOURCE_DIR="$CHERI_ROOT/output/cheri-alliance-sdk/linux/aarch64-resource-dir"
TARGET="aarch64-linux-musl"
ARCH_FLAGS="-march=armv8-a"

BUILD_ROOT="$CHERI_ROOT/build/aarch64-sysroot"
MUSL_SRC="$CHERI_ROOT/muslc"
MUSL_BUILD="$BUILD_ROOT/musl"
CRT_SRC="$CHERI_ROOT/morello-llvm-project/compiler-rt/lib/builtins"
CRT_BUILD="$BUILD_ROOT/compiler-rt"
BB_SRC="$CHERI_ROOT/busybox"
BB_BUILD="$BUILD_ROOT/busybox"
ROOTFS="$BUILD_ROOT/rootfs"
JOBS="${JOBS:-$(nproc)}"

CCACHE_BIN=""
CMAKE_CCACHE_ARGS=()
if command -v ccache >/dev/null 2>&1; then
  CCACHE_BIN="ccache"
  CMAKE_CCACHE_ARGS=(
    -DCMAKE_C_COMPILER_LAUNCHER=ccache
    -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
    -DCMAKE_ASM_COMPILER_LAUNCHER=ccache
  )
fi

case "$SYSROOT" in
  */cheri-alliance-sdk/linux/linux-morello-aarch64) ;;
  *) echo "Refusing to clean unexpected SYSROOT: $SYSROOT" >&2; exit 1 ;;
esac

if [ ! -x "$SDK/clang" ]; then
  echo "Missing clang at $SDK/clang (build morello-llvm-native first)" >&2
  exit 1
fi
if [ ! -f "$CRT_SRC/CMakeLists.txt" ] || [ ! -d "$CHERI_ROOT/morello-llvm-project/runtimes" ]; then
  echo "Missing morello-llvm-project compiler-rt/runtimes sources under $CHERI_ROOT" >&2
  exit 1
fi

if [ ! -f "$MUSL_SRC/configure" ]; then
  git clone --depth 1 https://github.com/CHERI-Alliance/musl.git "$MUSL_SRC"
fi
if [ ! -f "$BB_SRC/configs/morello_busybox_defconfig" ]; then
  git clone --depth 1 https://github.com/CHERI-Alliance/busybox.git "$BB_SRC"
fi

rm -rf "$SYSROOT" "$RESOURCE_DIR" "$MUSL_BUILD" "$CRT_BUILD" "$BB_BUILD" "$ROOTFS"
mkdir -p "$SYSROOT/usr/include" "$MUSL_BUILD" "$CRT_BUILD" "$BB_BUILD" "$ROOTFS" \
         "$RESOURCE_DIR/lib"

# Kernel UAPI headers (same kernel source; exclude purecap C++ headers).
if [ -d "$PURECAP_SYSROOT/usr/include/linux" ]; then
  for entry in "$PURECAP_SYSROOT/usr/include"/*; do
    [ "$(basename "$entry")" = "c++" ] && continue
    cp -a "$entry" "$SYSROOT/usr/include/"
  done
else
  make -C "$CHERI_ROOT/linux-kernel" O="$CHERI_ROOT/build/linux-kernel-morello-purecap-build" \
    ARCH=arm64 headers_install INSTALL_HDR_PATH="$SYSROOT/usr"
fi

# Dedicated compiler resource dir for plain AArch64 builtins (relative symlinks so
# the directory stays valid inside the release tarball too).
RES_INC="$("$SDK/clang" -print-resource-dir)/include"
ln -sfn "$(realpath -m --relative-to="$RESOURCE_DIR" "$RES_INC")" "$RESOURCE_DIR/include"
ln -sfn "$(realpath -m --relative-to="$RESOURCE_DIR/lib" "$SYSROOT/lib/linux")" "$RESOURCE_DIR/lib/linux"

# 1. Plain AArch64 musl (configure WITHOUT --enable-morello).
COMMON_FLAGS="--target=$TARGET -B$SDK $ARCH_FLAGS -I$RES_INC -Wno-error=unused-command-line-argument --sysroot=$SYSROOT"
LDFLAGS_COMMON="-lclang_rt.builtins-aarch64 --target=$TARGET -B$SDK $ARCH_FLAGS -fuse-ld=lld --ld-path=$SDK/ld.lld -L$SYSROOT/lib -L$SYSROOT/lib/linux"

(
  cd "$MUSL_BUILD"
  CC="${CCACHE_BIN:+$CCACHE_BIN }$SDK/clang $COMMON_FLAGS" \
  CXX="${CCACHE_BIN:+$CCACHE_BIN }$SDK/clang++ $COMMON_FLAGS" \
  CFLAGS="$COMMON_FLAGS" \
  CXXFLAGS="$COMMON_FLAGS" \
  LDFLAGS="$LDFLAGS_COMMON" \
  CPP="${CCACHE_BIN:+$CCACHE_BIN }$SDK/clang-cpp $COMMON_FLAGS" \
  LD="$SDK/ld.lld" \
    "$MUSL_SRC/configure" --target="$TARGET" --prefix= --libdir=/lib --enable-shared
  make -j"$JOBS" DESTDIR="$SYSROOT" install-headers
)

# 2. compiler-rt builtins for aarch64-linux-musl.
cmake -G Ninja -S "$CRT_SRC" -B "$CRT_BUILD" \
  "${CMAKE_CCACHE_ARGS[@]}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="$SDK/clang" \
  -DCMAKE_CXX_COMPILER="$SDK/clang++" \
  -DCMAKE_ASM_COMPILER="$SDK/clang" \
  -DCMAKE_C_COMPILER_TARGET="$TARGET" \
  -DCMAKE_CXX_COMPILER_TARGET="$TARGET" \
  -DCMAKE_ASM_COMPILER_TARGET="$TARGET" \
  -DCMAKE_C_FLAGS="$ARCH_FLAGS --sysroot=$SYSROOT -ffreestanding" \
  -DCMAKE_CXX_FLAGS="$ARCH_FLAGS --sysroot=$SYSROOT -ffreestanding" \
  -DCMAKE_ASM_FLAGS="$ARCH_FLAGS --sysroot=$SYSROOT" \
  -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld --sysroot=$SYSROOT" \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DCMAKE_INSTALL_PREFIX="$SYSROOT" \
  -DCOMPILER_RT_DEFAULT_TARGET_ONLY=TRUE \
  -DLLVM_CONFIG_PATH=NOTFOUND -DCMAKE_DISABLE_FIND_PACKAGE_LLVM=TRUE \
  -DCOMPILER_RT_BAREMETAL_BUILD=OFF -DCOMPILER_RT_DEBUG=OFF
ninja -C "$CRT_BUILD" -j"$JOBS" crt builtins

mkdir -p "$SYSROOT/lib/linux"
cp -a "$CRT_BUILD/lib/linux/." "$SYSROOT/lib/linux/"
ln -sfn linux/libclang_rt.builtins-aarch64.a "$SYSROOT/lib/libclang_rt.builtins-aarch64.a"
ln -sfn linux/libclang_rt.builtins-aarch64.a "$SYSROOT/lib/libgcc.a"
ln -sfn linux/clang_rt.crtbegin-aarch64.o "$SYSROOT/lib/crtbeginT.o"
ln -sfn linux/clang_rt.crtbegin-aarch64.o "$SYSROOT/lib/crtbeginS.o"
ln -sfn linux/clang_rt.crtend-aarch64.o "$SYSROOT/lib/crtend.o"
ln -sfn linux/clang_rt.crtend-aarch64.o "$SYSROOT/lib/crtendS.o"

# Finish musl build and install into $SYSROOT.
make -C "$MUSL_BUILD" -j"$JOBS"
make -C "$MUSL_BUILD" DESTDIR="$SYSROOT" install
# musl's install target creates an absolute /lib/libc.so loader symlink; make it
# sysroot-relative before it is copied into the base rootfs/initramfs too.
"$(dirname "$0")/normalize-loader-symlinks.sh" "$SYSROOT"

# 3. C++ runtimes (libc++, libc++abi, libunwind) with plain AArch64 resource-dir.
CXX_SYSROOT="$SYSROOT" \
CXX_BUILD_DIR="$CHERI_ROOT/build/cxx-runtimes-linux-morello-aarch64" \
CXX_RESOURCE_DIR="$RESOURCE_DIR" \
CXX_ARCH_FLAGS="$ARCH_FLAGS" \
CXX_TRIPLE="$TARGET" \
  "$(dirname "$0")/build-cxx-runtimes.sh"

# 4. Static plain AArch64 busybox and pure AArch64 base initramfs.
BB_CC="${CCACHE_BIN:+$CCACHE_BIN }$SDK/clang --target=$TARGET -B$SDK $ARCH_FLAGS -resource-dir=$RESOURCE_DIR --sysroot=$SYSROOT -fuse-ld=lld -rtlib=compiler-rt --unwindlib=none -L$SYSROOT/lib -L$SYSROOT/lib/linux -L$SYSROOT/usr/lib"
BB_MAKE=(make -C "$BB_SRC" O="$BB_BUILD" ARCH=arm64 CROSS_COMPILE="" CC="$BB_CC" HOSTCC=cc)

"${BB_MAKE[@]}" morello_busybox_defconfig
sed -i \
  -e 's/^CONFIG_STATIC_LIBGCC=y/CONFIG_STATIC_LIBGCC=n/' \
  -e 's/^CONFIG_TC=y/# CONFIG_TC is not set/' \
  -e 's|^CONFIG_EXTRA_LDLIBS=.*|CONFIG_EXTRA_LDLIBS="-L'"$SYSROOT"'/lib/linux -lclang_rt.builtins-aarch64"|' \
  "$BB_BUILD/.config"
"${BB_MAKE[@]}" oldconfig < /dev/null
"${BB_MAKE[@]}" -j"$JOBS" busybox
"${BB_MAKE[@]}" CONFIG_PREFIX="$ROOTFS" install

mkdir -p "$ROOTFS/lib" "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/tmp"
cp -a "$SYSROOT/lib/libc.so" "$SYSROOT/lib/ld-musl-aarch64.so.1" "$ROOTFS/lib/"
cp -a "$SYSROOT/usr/lib/libc++.so"* "$SYSROOT/usr/lib/libc++abi.so"* "$SYSROOT/usr/lib/libunwind.so"* "$ROOTFS/lib/"

# Minimal fallback /init so the base rootfs is bootable on its own (tests overlay their own).
cat > "$ROOTFS/init" <<'EOF'
#!/bin/sh
mount -t devtmpfs none /dev 2>/dev/null || true
mkdir -p /proc /sys /tmp
mount -t proc none /proc 2>/dev/null || true
mount -t sysfs none /sys 2>/dev/null || true
mount -t tmpfs none /tmp 2>/dev/null || true
echo "Morello plain AArch64 rootfs"
export PS1='morello-aarch64# '
exec /bin/sh
EOF
chmod +x "$ROOTFS/init"

mkdir -p "$SYSROOT/boot"
(
  cd "$ROOTFS"
  find . -print0 | cpio --null -o --format=newc --owner=0:0 2>/dev/null | gzip -9 > "$SYSROOT/boot/initramfs.cpio.gz"
)

echo "=== Plain AArch64 sysroot summary ==="
"$SDK/llvm-readelf" -h "$SYSROOT/lib/libc.so" | grep -E "Class:|Machine:|Flags:"
ls -la "$SYSROOT/lib/ld-musl-aarch64.so.1" "$SYSROOT/boot/initramfs.cpio.gz"
