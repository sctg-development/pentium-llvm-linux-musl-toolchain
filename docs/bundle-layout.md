# Bundle layout and design decisions

## Layout

```
pentium-llvm-linux-musl-toolchain-<version>-<host>/
├── env.sh  env.ps1  env.cmd   activation scripts (PATH, PENTIUM_*, CC/CXX/AR, cargo linker)
├── VERSION  MANIFEST.json  SHA256SUMS  README.md
├── bin/                       HOST tools: clang, clang++, ld.lld, llvm-{ar,nm,objdump,readelf,...}
│   ├── i586-unknown-linux-musl-{clang,clang++}        aliases of clang (symlinks; copies on Windows)
│   ├── i586-unknown-linux-musl-{clang,clang++}.cfg    target, sysroot, -march, runtimes, -static
│   └── i586-unknown-linux-musl-{ar,ranlib,nm,objcopy,objdump,strip,readelf,size,ld}
├── share/toolchain.cmake      CMake toolchain file
├── sysroot/i586-unknown-linux-musl/usr/{include,lib}   TARGET: musl + Linux UAPI headers
├── lib/clang/<major>/lib/i586-unknown-linux-musl/      TARGET: compiler-rt builtins, crtbegin/end
├── lib/i586-unknown-linux-musl/                        TARGET: libc++, libc++abi, libunwind
├── include/c++/v1             TARGET: libc++ headers
└── licenses/                  LLVM, musl and this repository
```

Everything under `bin/` (except the `.cfg` files) is host-specific. Everything
else is **target-side and identical on all five hosts**: `MANIFEST.json`
records one digest over those files (`target_files.digest_sha256`) and the
release job refuses to publish if the five archives disagree.

## Why LLVM is built from source on each host

LLVM 23 publishes binaries only for Linux x64/arm64 and Windows on ARM, as
1-2 GB archives with every development file. There is nothing for macOS or
Windows x64. `scripts/build-llvm.sh` therefore builds the pinned release
tarball natively: X86 back end only, clang + lld, no optional dependency
(zlib, zstd, xml, terminfo), static C++ runtime on Linux and static CRT on
Windows. The install tree is pruned of what a cross compiler does not need
(libclang, offload wrappers, REPL...), which brings it from ~680 MB to ~230 MB.

A cold build takes 1-3 hours per host. Branch builds restore an identical
earlier build from the Actions cache (the key hashes every input); **release
tags never use the cache**, so published archives are always compiled in their
own run.

## Why the target side is built once

musl, the kernel headers and the runtimes produce i586 object code and text
files: nothing in them depends on the host. `scripts/build-sysroot.sh` builds
them once, on Linux, with the Linux clang, and every host bundle copies the
result. This avoids running musl's `configure` under Windows and gives a
checkable guarantee (the digest above) that all archives ship the same libc.

Linux UAPI headers need a Linux host (Kbuild) and are mandatory: libc++ includes
`<linux/futex.h>`. `--kernel-headers-dir` lets a macOS/Windows developer reuse
headers generated elsewhere.

Eight netfilter headers differ from another header only in the case of their
name (`xt_CONNMARK.h` / `xt_connmark.h`...). macOS and Windows cannot hold both,
so the variant with capitals is removed from the sysroot of every host. Only
iptables front ends use them.

## Why static only

musl is built with `--disable-shared`: the devices run static binaries and a
static-only libc removes the one chicken-and-egg problem of building musl with
clang (a shared libc needs the compiler runtime, which needs libc headers).
libc.a only references helpers such as `__udivdi3`, resolved at the final link
by compiler-rt.

## The two pitfalls that produce SSE code silently

Both were found by the instruction audit of this repository, which is the reason
the audit exists and must never be removed.

1. **clang ignores `i586` in the triple.** For a 32-bit Linux triple the driver
   falls back to `-march=pentium4` (see `getX86TargetCPU`). Without an explicit
   `-march=pentium` the compiler emits SSE2 and CMOV. The flag is therefore in the
   `.cfg` files, in musl's `CC`, and in the CMake flags of the runtimes; it is a
   pin (`TARGET_MARCH`) checked by `scripts/check-pins.sh`.
2. **compiler-rt ships SSE2 assembly for i386.** `i386/float{,un}di{s,d,x}f.S`
   (int64 to float/double/long double conversions) are written with `xmm`
   instructions and replace the portable C versions, whatever `-march` says.
   `build-sysroot.sh` removes these six files from the i386 source list so that
   the generic C code is built for the Pentium. The patch is guarded (it fails
   if the layout changes) and idempotent.

`build-sysroot.sh` audits every library it produces, and `smoke-test.sh` audits
the test programs and the shipped libraries again on each host, with a Pentium 4
build as positive control so that a blind audit cannot pass unnoticed.

## Wrappers and configuration files

Clang loads `<executable name>.cfg` from the directory of the executable.
`i586-unknown-linux-musl-clang` is just clang under another name, so its `.cfg`
supplies `--target`, `-march`, `--sysroot` (relative, via `<CFGDIR>`),
`-rtlib=compiler-rt`, `-unwindlib=libunwind`, `-fuse-ld=lld` and `-static`. No
build system needs a flag, and the bundle is relocatable. `-Qunused-arguments`
is deliberate: the config applies to compile and link steps alike.

## Rust integration

`env.sh` exports `CC_i586_unknown_linux_musl`, `CXX_...`, `AR_...` (read by
`cc-rs`) and `CARGO_TARGET_I586_UNKNOWN_LINUX_MUSL_LINKER`. With the sibling
`pentium-rust-linux-musl-toolchain` bundle, `cargo build --target
i586-unknown-linux-musl` then compiles C dependencies with this clang and links
through it, lifting the "pure Rust only" limit of the Rust bundle. Source the Rust
bundle first, then this one, so that this linker setting wins.

## MANIFEST.json

| Key | Meaning |
|-----|---------|
| `target` | triple, CPU baseline and the instructions the bundle guarantees to avoid |
| `version`, `host` | bundle version and host triple |
| `build.*` | git commit, CI run and date (the signed attestation is authoritative) |
| `components.{llvm,musl,linux_uapi_headers}` | version, source URL, source sha256, licence |
| `target_files` | file count and digest of the host-independent files |
| `host_tools[]` | sha256 of every regular executable of `bin/` |

## Host-specific notes

- **Windows**: build tools are linked with a static CRT (no redistributable).
  Aliases are copies, not symlinks. Visual Studio is needed only to *build* the
  bundle, not to use it.
- **macOS**: binaries target macOS 11 or later. They are not notarised: remove
  the quarantine attribute after a browser download.
- **Linux**: built on Ubuntu 26.04, so linked against its glibc; libstdc++ and
  libgcc are linked statically. Use the Docker image on older distributions.
- **Running the result**: i586 binaries run natively on x86_64 Linux and on the
  device, not on macOS, Windows or arm64.
