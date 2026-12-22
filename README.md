# Pentium LLVM / musl toolchain

Pinned, attested and self-contained **C/C++ cross toolchain** for the legacy
gen2/gen3 analyser hardware: AMD Geode LX800 (no SSE, no SSE2) and old Celeron
(no SSE2). It combines **clang + lld 23.1.8, musl 1.2.6, libc++, compiler-rt and
the Linux 6.18 UAPI headers** and produces `i586-unknown-linux-musl` programs:
static, 32-bit x86, **with no SSE, SSE2 or CMOV instruction**.

It is the C/C++ companion of the pure-Rust bundle
[`pentium-rust-linux-musl-toolchain`](https://github.com/sctg-development/pentium-rust-linux-musl-toolchain):
use both together to build Rust crates that contain C code.

Every developer, every CI job and every maintenance laptop builds with
**exactly the same compiler and libc**, downloaded as one archive that:

- works offline once extracted, from any directory, with no other compiler;
- lists the version, origin and sha256 of every component (`MANIFEST.json`) and
  of every file (`SHA256SUMS`);
- carries a signed SLSA build-provenance attestation that ties it to the GitHub
  Actions run and the commit of this repository;
- ships **byte-identical target libraries** (musl, libc++, compiler-rt) in the
  archives of all five hosts, which the release pipeline verifies;
- is **proven on every release** to emit no SSE/SSE2/CMOV instruction, in the test
  programs *and* in the shipped libraries (see
  [Instruction-set guarantee](#instruction-set-guarantee)).

## Contents

| Component | Version | Notes |
|-----------|---------|-------|
| LLVM: clang, clang++, lld, llvm-ar/nm/objdump/objcopy/strip/readelf/size | 23.1.8 | Built from source on each host (LLVM has no macOS/Windows x64 binaries) |
| musl libc | 1.2.6 | Static only; source verified by sha256 **and** the PGP signature of its author |
| libc++, libc++abi, libunwind | 23.1.8 | Static, exceptions and RTTI enabled, from the same source as the compiler |
| compiler-rt builtins and crt | 23.1.8 | Replaces libgcc; SSE2 assembly helpers removed (see design notes) |
| Linux UAPI headers | 6.18.70 (longterm) | `linux/input.h`, `linux/watchdog.h`, `linux/i2c-dev.h`... |

All pins live in [`toolchain/versions.env`](toolchain/versions.env).

## Supported hosts

| Host | Triple | CI runner | Archive |
|------|--------|-----------|---------|
| macOS Intel | `x86_64-apple-darwin` | `macos-15-intel` | `.tar.xz` |
| macOS Apple silicon | `aarch64-apple-darwin` | `macos-latest` | `.tar.xz` |
| Windows x64 | `x86_64-pc-windows-msvc` | `windows-latest` | `.zip` |
| Linux x64 (Ubuntu 26.04 LTS) | `x86_64-unknown-linux-gnu` | `ubuntu-26.04` | `.tar.xz` |
| Linux arm64 (Ubuntu 26.04 LTS) | `aarch64-unknown-linux-gnu` | `ubuntu-26.04-arm` | `.tar.xz` |
| Docker linux/amd64 + linux/arm64 | (Linux triples above) | `ubuntu-26.04`, `ubuntu-26.04-arm` | `sctg/pentium-llvm-linux-musl-toolchain` |

Archive names: `pentium-llvm-linux-musl-toolchain-<version>-<triple>.{tar.xz,zip}`,
each with a `.sha256` file; the release also has a combined `SHA256SUMS`. Whatever
the host, the **output is always the same**: an i586 Linux binary. The only host
prerequisite is none: clang and lld are inside the bundle.

## Install

Download the archive for your host from the
[releases](https://github.com/sctg-development/pentium-llvm-linux-musl-toolchain/releases),
verify it (next section), extract it anywhere, then activate it.

```sh
# macOS / Linux
V=0.1.0
T=aarch64-apple-darwin        # see the table above
gh release download "v$V" -R sctg-development/pentium-llvm-linux-musl-toolchain \
  -p "pentium-llvm-linux-musl-toolchain-$V-$T.tar.xz*"
mkdir -p ~/opt && tar -xJf "pentium-llvm-linux-musl-toolchain-$V-$T.tar.xz" -C ~/opt
. ~/opt/pentium-llvm-linux-musl-toolchain-$V-$T/env.sh
i586-unknown-linux-musl-clang --version
```

```powershell
# Windows (PowerShell), after extracting the zip to C:\tools
. C:\tools\pentium-llvm-linux-musl-toolchain-0.1.0-x86_64-pc-windows-msvc\env.ps1
# cmd.exe: call C:\tools\...\env.cmd
```

macOS: the binaries are not notarised. After a *browser* download, run
`xattr -dr com.apple.quarantine <extracted dir>`.

## Verify

```sh
# 1. Provenance: the archive was built by this repository's CI.
gh attestation verify pentium-llvm-linux-musl-toolchain-0.1.0-aarch64-apple-darwin.tar.xz \
  --repo sctg-development/pentium-llvm-linux-musl-toolchain

# 2. Integrity of the download (Linux: sha256sum, macOS: shasum -a 256).
sha256sum -c pentium-llvm-linux-musl-toolchain-0.1.0-aarch64-apple-darwin.tar.xz.sha256

# 3. Integrity of every extracted file.
cd ~/opt/pentium-llvm-linux-musl-toolchain-0.1.0-aarch64-apple-darwin && sha256sum -c --quiet SHA256SUMS

# Docker image (multi-platform manifest digest).
gh attestation verify oci://index.docker.io/sctg/pentium-llvm-linux-musl-toolchain:0.1.0 \
  --repo sctg-development/pentium-llvm-linux-musl-toolchain
```

## Use

No `--target`, `--sysroot`, `-march` or `-static` flag is ever needed: each
wrapper loads the `.cfg` file next to it (clang selects it from its own name).

```sh
i586-unknown-linux-musl-clang   -O2 -o prog prog.c -lm
i586-unknown-linux-musl-clang++ -O2 -std=c++20 -o prog prog.cpp
```

**CMake**: `cmake -DCMAKE_TOOLCHAIN_FILE="$PENTIUM_CMAKE_TOOLCHAIN_FILE" ...`
(use `-G Ninja` on Windows, where CMake would otherwise pick Visual Studio).

**Autotools**: `./configure --host=i586-unknown-linux-musl` (the `-ar`, `-ranlib`,
`-nm`, `-strip`... wrappers exist under the usual triple-prefixed names).

**Rust** (with the
[Rust bundle](https://github.com/sctg-development/pentium-rust-linux-musl-toolchain)),
for example spotsulf with C dependencies:

```sh
. /path/to/pentium-rust-linux-musl-toolchain-<v>-<host>/env.sh   # rustc, cargo
. /path/to/pentium-llvm-linux-musl-toolchain-<v>-<host>/env.sh   # clang; wins the linker setting
cargo build --release --target i586-unknown-linux-musl
```

`cc-rs` compiles C code with `CC_i586_unknown_linux_musl`, and cargo links through
the clang wrapper, so Rust and C share this musl. The order matters: the second
`env.sh` overrides the Rust bundle's `rust-lld` linker.

## Docker

```sh
docker run --rm -v "$PWD":/work sctg/pentium-llvm-linux-musl-toolchain:0.1.0 \
  i586-unknown-linux-musl-clang -O2 -o prog prog.c
```

Tags: `X.Y.Z` and `latest`. The image is Ubuntu 26.04 containing the release
archive of its architecture (verified against the digest computed by the release
run), with `make`, `cmake`, `ninja` and `git`. The environment variables of
`env.sh` are preset. The image architecture only decides which machine compiles;
the output is the same i586 binary.

## Instruction-set guarantee

This is checked rather than assumed, because two defaults silently produce SSE:

- for a 32-bit Linux triple **clang ignores the `i586`** and defaults to
  `-march=pentium4`; the wrappers, musl and the runtimes therefore pass
  `-march=pentium` explicitly;
- **compiler-rt ships SSE2 assembly** for int64 to float conversions on i386; the
  build removes those files so the portable C versions are used.

`scripts/build-sysroot.sh` disassembles every library it builds, and
[`scripts/smoke-test.sh`](scripts/smoke-test.sh) builds C and C++ programs with the
**extracted archive** on each host and fails when:

- the result is not a static 32-bit x86 ELF;
- `llvm-objdump` finds an `xmm`/`ymm` register, an SSE move, `cmov`, `fcmov`,
  `fxsave` or a fence in the programs, in `libc.a`, `libc++.a`, `libunwind.a` or
  compiler-rt;
- or the *positive control* fails: the same program built with
  `-march=pentium4` **must** be flagged, otherwise the audit itself is broken.

The test programs are also executed on the Linux x64 runner (exceptions, threads,
64-bit atomics, iostreams and the kernel headers included).

## Limits

- **Static programs only**: musl is built without a dynamic loader.
- **No libstdc++, libgcc, libatomic or sanitizers**: libc++, compiler-rt and
  libunwind replace them; 64-bit atomics use `cmpxchg8b`, which every Pentium has.
- **Do not raise the CPU baseline** (`-march`, `-msse*`): the audit flags any
  instruction the device cannot run, including SSE2 reached only through runtime
  detection in a dependency; review such a case instead of silencing the audit.
- The i586 binaries cannot run on macOS, Windows or arm64 Linux hosts: test them
  on the device, on x86_64 Linux, or in an emulator.

## Versioning

The bundle follows [Semantic Versioning](https://semver.org), independently of
the LLVM version (which `MANIFEST.json` records):

- **MAJOR**: a change that can break a build (compiler, libc or target layout
  changed, a tool removed or renamed);
- **MINOR**: a component upgraded or added (new LLVM, musl, kernel headers...);
- **PATCH**: packaging or CI fixes with identical component versions.

CI builds of non-tag commits are versioned `X.Y.Z-dev.<short sha>` and kept as
workflow artifacts only (they are attested too, except for pull requests).

## How to release

1. Bump the pins in `toolchain/versions.env`, update `VERSION` and add a
   `## [X.Y.Z] - YYYY-MM-DD` section to `CHANGELOG.md`.
2. Commit, push to `main` and wait for the CI to be green on the five hosts.
3. Tag and push:
   ```sh
   git tag -a vX.Y.Z -m "Pentium LLVM Linux musl toolchain X.Y.Z"
   git push origin vX.Y.Z
   ```
4. The tag pipeline rebuilds everything **without the build cache**, checks that
   the five archives share the same target files, attests every archive, creates
   the GitHub release (notes from `CHANGELOG.md`) and then builds, pushes and
   attests the Docker image. It refuses to run if the tag, `VERSION` and
   `CHANGELOG.md` disagree.

Requirements: the organisation secrets `DOCKER_USERNAME` and `DOCKER_PAT`
(Docker Hub token with read/write access to `sctg/pentium-llvm-linux-musl-toolchain`).

## Build locally

```sh
scripts/build-llvm.sh     --prefix "$PWD/llvm" --work "$PWD/work"            # 1-3 h
scripts/build-sysroot.sh  --llvm "$PWD/llvm" --out "$PWD/sysroot" --work "$PWD/work2" \
                          [--kernel-headers-dir DIR]                        # Linux, ~15 min
scripts/assemble-bundle.sh --llvm "$PWD/llvm" --sysroot "$PWD/sysroot" --prefix "$PWD/bundle"
scripts/package.sh "$PWD/bundle" dist
scripts/smoke-test.sh "$PWD/bundle"
```

Prerequisites: cmake, ninja, make, a C++ compiler (Xcode CLT, gcc, or Visual
Studio through `scripts/with-msvc.cmd`), curl, Python 3.11+, about 15 GB of disk.
The sysroot step needs Linux for the kernel headers (`rsync`, `build-essential`);
on macOS or Windows, pass `--kernel-headers-dir` with headers produced on Linux.

## CI actions (versions looked up on 2026-12-21)

Every action is pinned to a full commit SHA; Dependabot proposes updates.

| Action | Version | Commit |
|--------|---------|--------|
| actions/checkout | v7.0.1 | `3d3c42e5aac5ba805825da76410c181273ba90b1` |
| actions/cache | v6.1.0 | `55cc8345863c7cc4c66a329aec7e433d2d1c52a9` |
| actions/upload-artifact | v7.0.2 | `cf430e030ddbb5b0abf93d22962f4752f3646cd9` |
| actions/download-artifact | v8.0.2 | `9000827ccba6bdab643e8b6fd33ac0654aef8333` |
| actions/attest-build-provenance | v4.2.2 | `4d101475d8b20a2381f78447822ac1eab6504dd8` |
| docker/login-action | v4.8.0 | `8aa5831fb8d48d8f76594c7ddde61ae58019f550` |
| sctg-development/build-multi-arch-docker-action (reusable workflow) | v2 | `23672aaf1d55a3e02da758eeac1cdd0a59f65da8` |

The GitHub release is created with the preinstalled `gh` CLI rather than a
third-party release action.

## Repository layout

| Path | Role |
|------|------|
| `toolchain/versions.env` | every pinned version, checksum and the CPU baseline |
| `scripts/build-llvm.sh` | builds clang/lld/llvm-* for the current host |
| `scripts/build-sysroot.sh` | builds musl, kernel headers and the runtimes once |
| `scripts/assemble-bundle.sh` | merges host tools and sysroot, creates the wrappers |
| `scripts/write_manifest.py` | writes `MANIFEST.json` and `SHA256SUMS` |
| `scripts/package.sh` | creates the archive and its `.sha256` |
| `scripts/smoke-test.sh` | tests an extracted bundle, including the SSE audit |
| `scripts/check-pins.sh` | fast consistency gate (pins, tag, VERSION, CHANGELOG) |
| `scripts/with-msvc.cmd` | runs a command inside the Visual Studio environment |
| `bundle-files/` | `.cfg` files and CMake toolchain file copied into the bundle |
| `env/` | activation scripts copied into each bundle |
| `smoke-test/` | C and C++ programs built by the smoke test |
| `Dockerfile` | multi-platform image built from the release archives |
| `.github/workflows/ci.yml` | build, test, attest, release, Docker |
| `docs/` | design notes ([index](docs/README.md)) |

## License

Apache License 2.0, see [LICENSE](LICENSE). The bundles redistribute LLVM
(Apache-2.0 with LLVM exceptions), musl (MIT) and the Linux UAPI headers
(GPL-2.0 with the Linux syscall note, which permits their use in any program);
their licence texts are in `licenses/`.
