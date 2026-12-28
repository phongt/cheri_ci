#!/bin/sh
# Run a command in the build image as the runner's user, toolchain mounted at /cheri.
set -e
CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache-cheri}"
mkdir -p "$CCACHE_DIR"
exec docker run --rm --user "$(id -u):$(id -g)" \
  -e HOME=/tmp -e USER=builder -e CHERI_ROOT=/cheri \
  -e CCACHE_DIR=/ccache -e CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-4G}" \
  -v "$CHERI_ROOT:/cheri" -v "$PWD:/work" -v "$CCACHE_DIR:/ccache" -w /work cheri-build "$@"
