#!/bin/bash
set -euox pipefail
. "$(dirname "$0")/env.sh"

MAKE_ARGS=(
  -f tests/Makefile
  "CHERI_ROOT=${CHERI_ROOT}"
  "SDK_BIN=${SDK}"
  "CHERI_ALLIANCE_SDK_BIN=${CHERI_ALLIANCE_SDK}"
  "SYSROOT=${SYSROOT}"
)

make "${MAKE_ARGS[@]}" clean
make "${MAKE_ARGS[@]}"
make "${MAKE_ARGS[@]}" verify
make "${MAKE_ARGS[@]}" test
make "${MAKE_ARGS[@]}" test-lldb
