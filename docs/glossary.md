# Glossary

Plain-language definitions for the ABI, platform, build, and CI terms used in this repository. See [`README.md`](../README.md) for the build and usage instructions.

## ABIs & CHERI

- **CHERI capability** — a pointer-like value that carries bounds and permissions enforced by hardware; dereferencing outside its bounds raises `SIGSEGV`.
- **Purecap (`ABI=purecap`)** — the pure-capability ABI where every pointer is a CHERI capability (`sizeof(void*) == 16`). Built with `-mcpu=rainier -march=morello -mabi=purecap` and ELF flags `0x10000`.
- **Plain AArch64 (`ABI=aarch64`)** — normal 64-bit AArch64 userland with integer pointers (`sizeof(void*) == 8`, ELF flags `0x0`, no CHERI capability bounds), built with `-march=armv8-a`. Earlier releases of this repo called this track **`nonpurecap`**; the new tag/asset names use `aarch64`.
- **Hybrid** — an ABI mixing ordinary AArch64 pointers with explicit `__capability` annotations (AAPCS + capabilities). Explicitly **not** built or supported here; it was dropped as too complicated, so plain AArch64 is not hybrid.
- **PCuABI** — the pure-capability ABI specification for Morello Linux (syscall and calling conventions) implemented by the CHERI-Alliance kernel and musl; selected here by `-mabi=purecap`.
- **PT_INTERP** — the ELF dynamic section field naming the dynamic loader. Purecap binaries use `/lib/ld-musl-aarch64_purecap.so.1`; plain AArch64 binaries use `/lib/ld-musl-aarch64.so.1`.
- **ELF flags (`0x10000` vs `0x0`)** — AArch64 ELF header `e_flags` used by the kernel to distinguish ABI variants: `0x10000` marks Morello purecap executables (capability-enabled), `0x0` marks standard AArch64 executables.

## Platform & firmware

- **Morello (rainier)** — Arm's CHERI research SoC and its reference board (`rainier`). `-mcpu=rainier -march=morello` targets its capability extensions for purecap builds.
- **`CONFIG_COMPAT64=y`** — kernel option allowing standard 64-bit AArch64 userland to run under the purecap Morello kernel. This is why both tracks boot the same `cheri-alliance-sdk/linux/linux-morello-purecap/boot/Image` in QEMU.
- **`qemu-system-morello` / `morello-softmmu`** — CHERI-Alliance QEMU built by `--cheri-alliance-qemu/targets=morello-softmmu` in `base`, used to boot the smoke test initramfs for both tracks.

## Build pieces

- **cheribuild** — external build driver pinned at `env.CHERIBUILD_REF` in `.github/workflows/cheri-dual-abi.yml`; produces LLVM, the kernel, QEMU, and purecap musl/BusyBox. `ci/patches/cheribuild-ccache.patch` locally enables its `use-ccache` option for kernel, QEMU, musl and BusyBox.
- **`morello-sdk`** — LLVM 17 toolchain (`clang`, `clang++`, `lld`, `llvm-readelf`, `lldb`, `liblldb`, `lldb-tblgen`) installed under `$CHERI_ROOT/output/morello-sdk/bin`/`lib`; one compiler builds both ABIs. Host `lldb` is built standalone against the installed SDK from the same pinned `morello-llvm-project` tree, so no extra LLVM source pin is needed.
- **`lldb-server`** — LLDB's remote debug stub, cross-built as a static plain AArch64 `aarch64-linux-musl` binary from the pinned Morello LLVM/Clang/LLDB sources and installed at `usr/bin/lldb-server` in each track's guest sysroot. The purecap kernel launches it through `CONFIG_COMPAT64=y`; Morello ptrace exposes purecap thread state to this tracer. One binary handles both ABIs: it inspects the traced executable's ELF flags to decide whether to treat the target as purecap. Host `lldb` connects to it over a TCP port forwarded by QEMU user-mode networking (`hostfwd`) to debug purecap or plain AArch64 userspace and, for purecap targets, inspect capability registers (`c0`..`c30`, `pcc`, `csp`, `ddc`).
- **`cheri-alliance-sdk`** — output tree under `$CHERI_ROOT/output/cheri-alliance-sdk` holding `qemu-system-morello`, `share/qemu`, the separate purecap and plain AArch64 sysroots (`linux/linux-morello-purecap`, `linux/linux-morello-aarch64`), and `aarch64-resource-dir`.
- **Sysroot vs rootfs vs initramfs** — the *sysroot* is the target headers/libraries used at compile and link time; the *rootfs* is the runtime directory tree (BusyBox plus C/C++ runtime libraries) that gets packed into the bootable *initramfs* (`boot/initramfs.cpio.gz`).
- **compiler-rt builtins** — low-level compiler support library (`libclang_rt.builtins-aarch64.a`) built from `morello-llvm-project/compiler-rt/lib/builtins` and installed in each sysroot's `lib/linux/`.
- **Clang resource-dir / `aarch64-resource-dir`** — where Clang looks for its internal headers and builtins. Plain AArch64 uses the dedicated `cheri-alliance-sdk/linux/aarch64-resource-dir` (passed via `-resource-dir=`) so its non-capability builtins do not collide with the purecap builtins in `morello-sdk/lib/clang/17/lib`.
- **ccache** — compiler cache mounted at `/ccache` by `ci/in-docker.sh` with `CCACHE_MAXSIZE=8G` and `CCACHE_COMPILERCHECK=content`; one cache per CI job (`.ccache-llvm`, `.ccache-purecap`, `.ccache-aarch64`).
- **musl (`--enable-morello` on/off)** — C library built from `CHERI-Alliance/musl`: purecap builds enable `--enable-morello`, while `ci/build-aarch64-sysroot.sh` configures plain AArch64 musl **without** it.

## CI terms

- **`base`, `purecap`, `aarch64` jobs** — `.github/workflows/cheri-dual-abi.yml` builds the shared LLVM/kernel/QEMU once in `base`, then `purecap` and `aarch64` run in parallel to build their own sysroot/rootfs, smoke test, and release tarball.
- **`BUILD_ID`** — single build identity string (`<UTC_YYYYMMDD>.r<run_number>.g<short_sha>`) computed in `base` and shared by both downstream jobs for release tags and asset names (`toolchain-purecap-<BUILD_ID>`, `toolchain-aarch64-<BUILD_ID>`).
- **Clean-room tarball verification** — before publishing, each job extracts its finished `.tar.gz` into a fresh temporary directory and re-runs `make -f tests/Makefile ... clean all verify test test-lldb` in QEMU against that extraction, so the published artifact is the exact thing tested.
