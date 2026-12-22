# Design notes

Index of the design documentation of the Pentium LLVM/musl toolchain.

| Document | Content |
|----------|---------|
| [bundle-layout.md](bundle-layout.md) | Bundle layout, why LLVM is built from source, why the target side is built once, the two pitfalls that would silently produce SSE code (clang's default CPU, compiler-rt's SSE2 assembly), host-specific notes |
| [bundle-readme.md](bundle-readme.md) | The quick start copied into every bundle as `README.md` |

The user-facing documentation (install, verify, usage, release process) is the
[top-level README](../README.md). The documentation is in English, like the
scripts it describes.
