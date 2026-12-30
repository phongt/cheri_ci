#!/bin/bash
# Fail if any symlink under <root> escapes <root> or dangles.
# Relative symlinks with ".." are fine as long as they stay inside <root>
# (e.g. morello-sdk/lib/clang/17/lib/linux -> ../../../../../cheri-alliance-sdk/...).
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <root>" >&2
  exit 2
fi

ROOT="$(realpath -m -- "$1")"
FAIL=0
while IFS= read -r -d '' link; do
  target="$(readlink -- "$link")"
  resolved="$(realpath -m -- "$link")"
  case "$resolved" in
    "$ROOT"/*) ;;
    *)
      echo "symlink escapes root: ${link#"$ROOT"/} -> $target" >&2
      FAIL=1
      ;;
  esac
  if [ ! -e "$link" ]; then
    echo "dangling symlink: ${link#"$ROOT"/} -> $target" >&2
    FAIL=1
  fi
done < <(find "$ROOT" -type l -print0)

if [ "$FAIL" -ne 0 ]; then
  echo "Symlink check failed under $ROOT" >&2
  exit 1
fi
echo "Symlink check OK: all symlinks under $ROOT are in-tree and resolve"
