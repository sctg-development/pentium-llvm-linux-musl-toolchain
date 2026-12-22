# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/) (see "Versioning" in README.md).
The release workflow publishes the section whose heading matches the tag.

## [0.1.0] - 2026-12-21

### Added

- First C/C++ cross toolchain bundle for the legacy gen2/gen3 hardware
  (AMD Geode LX800, old Celeron): target `i586-unknown-linux-musl`, static
  32-bit x86 binaries without SSE, SSE2 or CMOV.
- LLVM 23.1.8 (clang, lld, llvm-* binutils replacements), compiled from source
  on each host because LLVM publishes no macOS or Windows x64 binaries.
- musl 1.2.6 (static libc, signature-checked), Linux 6.18.70 UAPI headers,
  and the LLVM runtimes compiler-rt, libunwind, libc++abi and libc++ built
  once and shared byte for byte by every host archive.
- Target-named wrappers (`i586-unknown-linux-musl-clang`, `-clang++`, `-ar`...)
  configured through `.cfg` files, a CMake toolchain file, and activation
  scripts that also export the variables read by cc-rs and Cargo.
- Smoke test that builds C and C++ programs with the extracted archive and fails
  on a non-static or non-x86 ELF or on any SSE/SSE2/CMOV instruction, in the
  programs and in the shipped libraries, with a Pentium 4 build as positive
  control.
- CI on macOS Intel and Apple silicon, Windows x64, Ubuntu 26.04 x64 and arm64,
  with build-provenance attestations, a check that the five archives share the
  same target files, and a multi-platform Docker image
  `sctg/pentium-llvm-linux-musl-toolchain` (linux/amd64, linux/arm64).

[0.1.0]: https://github.com/sctg-development/pentium-llvm-linux-musl-toolchain/releases/tag/v0.1.0
