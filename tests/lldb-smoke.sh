#!/bin/bash
# Boot QEMU with an lldb-server inside the guest and drive it from a
# host lldb client over QEMU user-mode networking (hostfwd -> guest:1234).
# Supports both the purecap and plain AArch64 ABI tracks.
#
# Arguments:
#   $1 qemu-system-morello binary
#   $2 qemu data dir (may be empty)
#   $3 kernel Image
#   $4 initrd
#   $5 host lldb binary
#   $6 host-side path to the test binary (mounted at /usr/bin/smoke_c)
#   $7 host TCP port forwarded to guest port 1234
#   $8 timeout seconds
#   $9 QEMU serial log
#   $10 lldb client log
#   $11 ABI (purecap or aarch64)
set -euo pipefail

QEMU="$1"
QEMU_DATA_DIR="$2"
KERNEL="$3"
INITRD="$4"
LLDB="$5"
BINARY="$6"
HOST_PORT="$7"
TIMEOUT="${8:-300}"
QEMU_LOG="$9"
CLIENT_LOG="${10}"
ABI="${11:-purecap}"

case "$ABI" in
  purecap)
    REGISTER_ARGS="c0 pcc ddc"
    ;;
  aarch64)
    REGISTER_ARGS="x0 sp pc"
    ;;
  *)
    echo "Unsupported ABI '$ABI' (expected purecap or aarch64)" >&2
    exit 2
    ;;
esac

mkdir -p "$(dirname "$QEMU_LOG")" "$(dirname "$CLIENT_LOG")"
rm -f "$QEMU_LOG" "$CLIENT_LOG"

QEMU_ARGS=(
  -machine virt,gic-version=3
  -cpu morello
  -smp 2 -m 1G
  -no-reboot
  -display none
  -serial "file:$QEMU_LOG"
  -kernel "$KERNEL"
  -initrd "$INITRD"
  -append "console=ttyAMA0 rdinit=/init hash_pointers=always panic=-1"
  -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${HOST_PORT}-:1234"
  -device virtio-net-pci,netdev=net0
)
if [ -n "$QEMU_DATA_DIR" ]; then
  QEMU_ARGS=(-L "$QEMU_DATA_DIR" "${QEMU_ARGS[@]}")
fi

timeout "$TIMEOUT" "$QEMU" "${QEMU_ARGS[@]}" >/dev/null 2>&1 &
QEMU_PID=$!
cleanup() {
  kill "$QEMU_PID" 2>/dev/null || true
  wait "$QEMU_PID" 2>/dev/null || true
}
trap cleanup EXIT

deadline=$((SECONDS + TIMEOUT))
while [ "$SECONDS" -lt "$deadline" ]; do
  if grep -q "LLDB_SERVER_READY" "$QEMU_LOG" 2>/dev/null; then
    break
  fi
  if ! kill -0 "$QEMU_PID" 2>/dev/null; then
    echo "QEMU exited before lldb-server became ready" >&2
    [ -f "$QEMU_LOG" ] && cat "$QEMU_LOG" >&2
    exit 1
  fi
  sleep 1
done
if ! grep -q "LLDB_SERVER_READY" "$QEMU_LOG" 2>/dev/null; then
  echo "Timed out waiting for LLDB_SERVER_READY" >&2
  [ -f "$QEMU_LOG" ] && cat "$QEMU_LOG" >&2
  exit 1
fi
sleep 2

timeout 90 "$LLDB" --batch \
  -o "settings set target.capability-format cap-format-lldb-verbose" \
  -o "target create $BINARY" \
  -o "target modules search-paths add /usr/bin $(dirname "$BINARY")" \
  -o "gdb-remote 127.0.0.1:$HOST_PORT" \
  -o "breakpoint set --name main" \
  -o "continue" \
  -o "frame info" \
  -o "register read $REGISTER_ARGS" \
  -o "thread backtrace" \
  -o "process kill" >"$CLIENT_LOG" 2>&1 || true

cat "$CLIENT_LOG"
if ! grep -q "stop reason = breakpoint" "$CLIENT_LOG"; then
  echo "LLDB did not stop at the main breakpoint" >&2
  echo "--- QEMU serial log ---" >&2
  cat "$QEMU_LOG" >&2 || true
  exit 1
fi
if ! grep -qE 'cheri_smoke\.c:[0-9]+' "$CLIENT_LOG"; then
  echo "LLDB did not load DWARF source/line info (expected -g test binaries)" >&2
  exit 1
fi
if [ "$ABI" = "purecap" ]; then
  if ! grep -qE '^[[:space:]]*pcc =' "$CLIENT_LOG"; then
    echo "LLDB did not report the pcc capability register" >&2
    exit 1
  fi
  if ! grep -qE '^[[:space:]]*c0 =' "$CLIENT_LOG"; then
    echo "LLDB did not report the c0 capability register" >&2
    exit 1
  fi
else
  for reg in x0 sp pc; do
    if ! grep -qE "^[[:space:]]*${reg} =" "$CLIENT_LOG"; then
      echo "LLDB did not report the ${reg} register" >&2
      exit 1
    fi
  done
fi
echo "LLDB_SMOKE_PASS"
