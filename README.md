# CHERI Morello dual-ABI CI

Builds a single Morello LLVM 17 toolchain and uses it to produce two separate Linux sysroots, rootfs images, QEMU boot tests, and release tarballs:

- **Purecap (`ABI=purecap`)** — CHERI capability pointers (`sizeof(void*) == 16`, ELF flags `0x10000`), interpreter `/lib/ld-musl-aarch64_purecap.so.1`, boots directly on the Morello purecap kernel.
- **Plain AArch64 (`ABI=aarch64`)** — normal 64-bit AArch64 pointers (`sizeof(void*) == 8`, ELF flags `0x0`), interpreter `/lib/ld-musl-aarch64.so.1`, boots on the shared purecap kernel (`CONFIG_COMPAT64=y`). Undefined behavior on out-of-bounds writes is expected here because purecap capability bounds are not enforced. (Earlier releases called this track `nonpurecap`; see the [glossary](docs/glossary.md).)

![Morello CHERI ABI setup](docs/cheri-abi-setup.svg)

Diagram source: [`docs/cheri-abi-setup.d2`](docs/cheri-abi-setup.d2) (rendered with [D2](https://d2lang.com/)). For terminology (purecap, plain AArch64, hybrid, PCuABI, sysroot vs rootfs, and more), see the [glossary](docs/glossary.md).

## CI workflow

The single active workflow is [`.github/workflows/cheri-dual-abi.yml`](.github/workflows/cheri-dual-abi.yml):

1. **`base`** — builds Morello LLVM 17 (`morello-sdk`), the purecap Linux kernel, CHERI Alliance QEMU (`qemu-system-morello`, `morello-softmmu` only), and a capability-aware host `lldb`/`liblldb` from the same pinned LLVM tree inside a Docker build image (`ci/Dockerfile`), then uploads a cached base toolchain artifact.
2. **`purecap`** and **`aarch64`** — run in parallel after `base`. Each restores the base toolchain into its own clean directory, builds its own sysroot/rootfs with separate ccache directories, builds and QEMU-boots the shared smoke sources (`tests/cheri_smoke.c`, `tests/cheri_smoke.cpp`), packages a standalone `.tar.gz`, and **re-verifies that tarball from a clean-room extraction in QEMU** before publishing. Both tracks additionally build a static plain AArch64 `lldb-server` (run by the purecap kernel via `CONFIG_COMPAT64=y`; a single binary detects purecap vs plain AArch64 targets from their ELF flags) and run a remote LLDB smoke test (`tests/lldb-smoke.sh`) over QEMU user-mode networking.

### Ccache

`ci/in-docker.sh` mounts `$CCACHE_DIR` into the build container at `/ccache` with `CCACHE_MAXSIZE=8G` and `CCACHE_COMPILERCHECK=content` (both overridable), and `actions/cache` restores/saves one ccache per job (`.ccache-llvm` for `base`, `.ccache-purecap` for `purecap`, `.ccache-aarch64` for `aarch64`). Using `CCACHE_COMPILERCHECK=content` keeps cached objects valid across jobs even though `base` rebuilds and reinstalls `morello-sdk/bin/clang` with a new timestamp on every run. Cache keys include `ci/**` and `.github/workflows/cheri-dual-abi.yml`.

All compiled components now go through ccache: LLVM, the purecap Linux kernel, CHERI Alliance QEMU, musl, compiler-rt builtins, C++ runtimes, and BusyBox (both purecap and plain AArch64). `ccache -s` is printed at the end of relevant build steps.

`ci/patches/cheribuild-ccache.patch` is a local patch against the pinned `CHERIBUILD_REF` that enables cheribuild's `<target>/use-ccache` option for the kernel, QEMU, musl and BusyBox targets. It is applied in `base` and `purecap` right after cloning cheribuild; once upstreamed, bump `CHERIBUILD_REF` and remove `ci/patches/` and the two apply steps.

To check ccache locally with a persistent cache directory:

```sh
export CCACHE_DIR="$PWD/.ccache-cheri"
export CHERI_ROOT="$PWD/cheri-root"
ci/in-docker.sh ccache -z
# Run cheribuild commands with --<target>/use-ccache (or ci/build-aarch64-sysroot.sh),
# optionally with -c to force a full recompile from cache:
ci/in-docker.sh ccache -s
```

### Triggers and permissions

- **Push to `main`**: full pipeline and release publishing.
- **Pull request to `main`**: full pipeline including clean-room tarball verification, but **no GitHub Release or git tag is created or modified** (`Publish release asset` and `Prune old prereleases` are skipped via `if: github.event_name != 'pull_request'`). Default token permission is `contents: read` (`base` is always read-only; `purecap`/`aarch64` declare `contents: write` for release publishing, which fork PRs also downgrade to read-only).
- **Manual (`workflow_dispatch`)**: full pipeline and release publishing.
- Changes limited to `docs/**`, `**.md`, `**.d2`, or `**.svg` do not trigger runs on push/PR.
- Concurrency group `${{ github.workflow }}-${{ github.ref }}` with `cancel-in-progress: true` cancels superseded runs on the same branch/PR ref.

### Release tags, artifacts, and retention

Each run computes one `BUILD_ID` in `base` and passes it to both downstream jobs:

```text
BUILD_ID=<UTC_YYYYMMDD>.r<github_run_number>.g<short_sha>
# example: 20261230.r204.g29fdd21
```

The ID is sortable and traceable (date + CI run + commit). The run attempt is not part of the public identity (reruns can overwrite the same release assets); full provenance (including `run_id`/`run_attempt` and all pinned refs) is recorded in `versions.txt` and `manifest.json`.

| Track | GitHub pre-release tag | Release asset |
|---|---|---|
| Purecap | `toolchain-purecap-<BUILD_ID>` | `cheri-morello-toolchain-purecap-<BUILD_ID>.tar.gz` |
| Plain AArch64 | `toolchain-aarch64-<BUILD_ID>` | `cheri-morello-aarch64-toolchain-<BUILD_ID>.tar.gz` |

Each release also carries `<asset>.sha256`, `versions.txt` (exact git SHAs of every source checkout), and `manifest.json` (machine-readable build metadata, `schema: 1`).

Retention rules:

- Actions `base-toolchain-*` artifact: **7 days**.
- Actions `cheri-morello-toolchain-*` artifacts: **14 days**.
- GitHub Releases do **not** expire on their own, so after publishing, each track prunes its own older pre-releases (including their git tags) and **keeps only the newest 5**. Purecap pruning matches `toolchain-purecap-*` (and legacy `toolchain-*` excluding `toolchain-aarch64-*`); aarch64 pruning matches `toolchain-aarch64-*`. Non-prerelease releases are never pruned.

## Pinned inputs

Builds are reproducible against exact commits rather than moving upstream branches (all pins match a verified green run):

| Input | Pin location | Current value |
|---|---|---|
| cheribuild | `env.CHERIBUILD_REF` in workflow | `c7cc57c3c40259d491c8682cc4f332762dcce164` |
| Morello LLVM (`morello-llvm-project`) | `env.LLVM_REF` (`--morello-llvm-native/git-revision`) | `02213118f10ac2adb30995888f2ae5a462dd647b` |
| Linux kernel (`CHERI-Alliance/linux`) | `env.KERNEL_REF` (`--linux-kernel-morello-purecap/git-revision`) | `60b67f481b673d3d96fd8cb1dd1b52f6c5b01e9e` |
| QEMU (`CHERI-Alliance/qemu`) | `env.QEMU_REF` (`--cheri-alliance-qemu/git-revision`) | `7cf5228f54b31fd33b0b4ed23a3af032022e27be` |
| musl (`CHERI-Alliance/musl`) | `env.MUSL_REF` (fetch + detach + `rev-parse` check) | `38bf75bb2efd4756d4c5295a98e62de0bd963390` |
| busybox (`CHERI-Alliance/busybox`) | `env.BUSYBOX_REF` (fetch + detach + `rev-parse` check) | `33383d196512cb40d8fe4a3bda8793651b5647dc` |
| Docker base image (`eclipse-score/devcontainer`) | `ARG BASE` tag + digest in `ci/Dockerfile` | `v1.16.0@sha256:d35b115d...` |

To bump a pin, edit the corresponding value and open a PR. The PR runs full CI against the new pins without publishing a release.

## Downloading and running release tarballs

Download the `.tar.gz` and `.sha256` from [GitHub Releases](https://github.com/phongt/cheri_ci/releases), or via `gh`:

```sh
gh release list --repo phongt/cheri_ci
TAG=toolchain-purecap-YYYYMMDD.rN.gXXXXXXX   # or toolchain-aarch64-YYYYMMDD.rN.gXXXXXXX
mkdir -p dl && cd dl
gh release download "$TAG" --repo phongt/cheri_ci
sha256sum -c ./*.sha256
```

### Archive layout

Both tarballs are created with `tar -C "$CHERI_ROOT/output" ...`, so their top-level entries are `morello-sdk/` and `cheri-alliance-sdk/`. Extract them into an `output/` directory inside a root folder of your choice (examples below use `./cheri-root`). Symlinks are sysroot-relative (in particular `lib/ld-musl-*.so* -> libc.so`), so the extracted sysroots work directly without being mounted at `/` — this is checked on every release tarball with `ci/check-symlinks.sh`:

```sh
mkdir -p cheri-root/output
tar -C cheri-root/output -xzf cheri-morello-toolchain-purecap-*.tar.gz
# For plain AArch64 use the aarch64 tarball instead:
# tar -C cheri-root/output -xzf cheri-morello-aarch64-toolchain-*.tar.gz
```

- **Purecap tarball** contains `morello-sdk` (clang/clang++ 17, `lld`, `llvm-readelf`, capability-aware `lldb` + `liblldb`, and `lldb-tblgen`), `qemu-system-morello`, `share/qemu`, and the full purecap `cheri-alliance-sdk` including `linux/linux-morello-purecap` (kernel `boot/Image`, `boot/initramfs.cpio.gz`, and `usr/bin/lldb-server`).
- **Plain AArch64 tarball** contains `morello-sdk` (including host `lldb` + `liblldb`), `qemu-system-morello`, `share/qemu`, `aarch64-resource-dir`, `linux-morello-aarch64` sysroot/rootfs (including `usr/bin/lldb-server`), and the purecap `boot/Image` so it boots standalone without needing the purecap sysroot.

### Host prerequisites for QEMU smoke tests

`tests/Makefile` builds static-overlay initramfs files on the host (not inside Docker) and boots `qemu-system-morello`:

- Tools: `make`, `cpio`, `gzip`, `coreutils` (`timeout`).
- QEMU runtime shared libraries (Debian/Ubuntu package names; on Ubuntu 24.04 some carry a `t64` suffix):
  - `libpixman-1-0`, `libpng16-16` (`libpng16-16t64`), `libglib2.0-0` (`libglib2.0-0t64`)
  - `libzstd1`, `libnettle8` (`libnettle8t64`), `libgmp10`, `libhogweed6` (`libhogweed6t64`), `libbz2-1.0`, `zlib1g`
- Host LLDB runtime shared libraries (for `test-lldb`): `libxml2`, `liblzma5`, `libicu*`, `libzstd1`, and `zlib1g` (or run inside the `cheri-build` container from `ci/Dockerfile`).

Check with `ldd cheri-root/output/cheri-alliance-sdk/bin/qemu-system-morello`.

### Run smoke tests directly on the host

From the repository checkout (so `tests/` is present), with the tarballs extracted into `./cheri-root/output`:

```sh
# Purecap
make -f tests/Makefile CHERI_ROOT="$PWD/cheri-root" clean all verify test

# Plain AArch64 (uses ABI=aarch64 flags and linux-morello-aarch64)
make -f tests/Makefile ABI=aarch64 CHERI_ROOT="$PWD/cheri-root" clean all verify test
```

Expected markers in QEMU console output (`test` greps for these and fails if absent):

- Purecap: `CHERI_SMOKE_PASS` — `oob` is trapped by capability bounds, `segv` prints `SIGSEGV si_code=` and exits `139`.
- Plain AArch64: `AARCH64_SMOKE_PASS` — `oob` prints `EXPECTED: OOB write not trapped ...` (undefined behavior without purecap bounds), `segv` prints `SIGSEGV si_code=` and exits `139`.

### Remote debugging userspace with LLDB

Both tarballs ship a capability-aware host `lldb` in `morello-sdk/bin/lldb`
and a static plain AArch64 guest stub in their sysroot at `usr/bin/lldb-server`
(`cheri-alliance-sdk/linux/linux-morello-purecap/usr/bin/lldb-server` or
`cheri-alliance-sdk/linux/linux-morello-aarch64/usr/bin/lldb-server`). The
stub runs under the purecap kernel (`CONFIG_COMPAT64=y`) and inspects each
traced executable's ELF flags to support both purecap and plain AArch64
userspace (including Morello capability registers for purecap targets).

`test-lldb` boots a guest with `lldb-server`, forwards guest TCP port 1234 to
host `127.0.0.1:12345` via QEMU user-mode networking, and drives the host
`lldb` batch client. The smoke binaries are compiled with `-g`, and the test
checks both symbol resolution and DWARF source-line information alongside the
architecture registers:

```sh
# Purecap
make -f tests/Makefile CHERI_ROOT="$PWD/cheri-root" test-lldb
# Plain AArch64
make -f tests/Makefile ABI=aarch64 CHERI_ROOT="$PWD/cheri-root" test-lldb
```

Expected marker: `LLDB_SMOKE_PASS`. The purecap test verifies a `main`
breakpoint and reads the Morello capability registers `c0`, `pcc`, and `ddc`;
the plain AArch64 test verifies a `main` breakpoint and reads `x0`, `sp`, and
`pc`. To debug a guest binary manually, start
`lldb-server gdbserver 0.0.0.0:1234 -- <program>` in the guest (with the same
QEMU `hostfwd` port forward), then on the host run `morello-sdk/bin/lldb` and
connect with `gdb-remote 127.0.0.1:<port>`. For purecap targets use
`settings set target.capability-format cap-format-lldb-verbose` to print full
capability metadata.

### Run smoke tests inside the `ci/Dockerfile` container (no host library setup)

If host libraries differ from the CI environment, build the build image once and mount both the extracted root and the repo:

```sh
docker build -t cheri-build ci/
# Purecap
docker run --rm -e HOME=/tmp -e CHERI_ROOT=/cheri \
  -v "$PWD/cheri-root:/cheri" -v "$PWD:/work" -w /work cheri-build \
  make -f tests/Makefile CHERI_ROOT=/cheri clean all verify test

# Plain AArch64
docker run --rm -e HOME=/tmp -e CHERI_ROOT=/cheri \
  -v "$PWD/cheri-root:/cheri" -v "$PWD:/work" -w /work cheri-build \
  make -f tests/Makefile ABI=aarch64 CHERI_ROOT=/cheri clean all verify test
```
