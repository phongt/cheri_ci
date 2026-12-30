#!/bin/bash
# Normalize musl dynamic-loader symlinks to be sysroot-relative (-> libc.so).
# musl's install target creates /lib/libc.so (absolute) and cheribuild leaves
# //lib/libc.so on a purecap alias. Both break once the sysroot is extracted
# under cheri-root/output/... instead of being mounted at / inside a guest.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <sysroot>" >&2
  exit 2
fi

SYSROOT="$1"
LIB_DIR="$SYSROOT/lib"
LOADER_TARGET="$LIB_DIR/libc.so"

if [ ! -f "$LOADER_TARGET" ]; then
  echo "Missing libc.so at $LOADER_TARGET" >&2
  exit 1
fi

shopt -s nullglob
for link in "$LIB_DIR"/ld-musl-*.so*; do
  [ -L "$link" ] || continue
  # Absolute source + dest makes `ln -r` emit "libc.so" regardless of CWD;
  # -n ensures an existing symlink is replaced rather than followed.
  ln -rsnf "$LOADER_TARGET" "$link"
  echo "normalized $(basename "$link") -> $(readlink "$link")"
done
