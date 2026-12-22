# Pentium LLVM / musl toolchain

Self-contained C/C++ cross toolchain for the legacy gen2/gen3 analyser hardware
(AMD Geode LX800, old Celeron): clang + lld + musl libc + libc++ producing
**static 32-bit x86 Linux binaries with no SSE, no SSE2 and no CMOV**
(target `i586-unknown-linux-musl`). It needs no network access and no other
compiler once extracted. Exact versions and checksums: `MANIFEST.json`.

## Activate

| Shell              | Command                              |
|--------------------|--------------------------------------|
| bash / zsh         | `. /path/to/this/directory/env.sh`   |
| PowerShell         | `. C:\path\to\this\directory\env.ps1` |
| cmd.exe            | `call C:\path\to\this\directory\env.cmd` |

## Use

    i586-unknown-linux-musl-clang   -O2 -o prog prog.c -lm
    i586-unknown-linux-musl-clang++ -O2 -o prog prog.cpp

No `--target`, `--sysroot` or `-static` flag is needed: the wrappers read their
`.cfg` file from `bin/`. CMake: `-DCMAKE_TOOLCHAIN_FILE=share/toolchain.cmake`
(also in `$PENTIUM_CMAKE_TOOLCHAIN_FILE`). Autotools:
`./configure --host=i586-unknown-linux-musl` (`$T-ar`, `$T-ranlib`... exist).

Rust (`cargo build --target i586-unknown-linux-musl`): `env.sh` exports
`CC_i586_unknown_linux_musl` and the cargo linker, so crates that compile C code
build too, with this toolchain's musl.

## Contents

- `bin/`: clang, clang++, lld (`ld.lld`), `llvm-*` tools, and the
  `i586-unknown-linux-musl-{clang,clang++,ar,ranlib,nm,objcopy,objdump,strip,readelf,size,ld}`
  wrappers with their `.cfg` files.
- `sysroot/i586-unknown-linux-musl/`: musl headers and static `libc.a`, plus
  the Linux UAPI headers (`linux/input.h`, `linux/watchdog.h`, ...).
- `lib/clang/*/lib/i586-unknown-linux-musl/`: compiler-rt builtins and crt.
- `lib/i586-unknown-linux-musl/`, `include/c++/`: static libc++, libc++abi,
  libunwind and the libc++ headers.
- `licenses/`: licence texts. `MANIFEST.json`: versions, sources, digests.

## Limits

Programs are **static only** (musl is built without a dynamic loader).
Instructions: only the original Pentium set is ever emitted; check a binary with
`llvm-objdump -d prog | grep -E 'xmm|cmov'` (no output expected).

## Check the files

    sha256sum -c SHA256SUMS          # Linux, Git Bash
    shasum -a 256 -c SHA256SUMS      # macOS

Full documentation: https://github.com/sctg-development/pentium-llvm-linux-musl-toolchain
