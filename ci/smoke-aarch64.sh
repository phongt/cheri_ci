#!/bin/bash
set -euox pipefail
. "$(dirname "$0")/env.sh"

PURECAP_SYSROOT="$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-purecap"
AARCH64_SYSROOT="$CHERI_ROOT/output/cheri-alliance-sdk/linux/linux-morello-aarch64"
AARCH64_RESOURCE_DIR="$CHERI_ROOT/output/cheri-alliance-sdk/linux/aarch64-resource-dir"

MAKE_ARGS=(
  -f tests/Makefile
  "ABI=aarch64"
  "CHERI_ROOT=${CHERI_ROOT}"
  "SDK_BIN=${SDK}"
  "CHERI_ALLIANCE_SDK_BIN=${CHERI_ALLIANCE_SDK}"
  "SYSROOT=${AARCH64_SYSROOT}"
  "AARCH64_RESOURCE_DIR=${AARCH64_RESOURCE_DIR}"
  "KERNEL=${PURECAP_SYSROOT}/boot/Image"
)

make "${MAKE_ARGS[@]}" clean
make "${MAKE_ARGS[@]}"
make "${MAKE_ARGS[@]}" verify
make "${MAKE_ARGS[@]}" test
make "${MAKE_ARGS[@]}" test-lldb
