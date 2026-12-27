#!/bin/sh
# Run a command in the build image as the runner's user, toolchain mounted at /cheri.
set -e
exec docker run --rm --user "$(id -u):$(id -g)" \
  -e HOME=/tmp -e USER=builder -e CHERI_ROOT=/cheri \
  -v "$CHERI_ROOT:/cheri" -v "$PWD:/work" -w /work cheri-build "$@"
