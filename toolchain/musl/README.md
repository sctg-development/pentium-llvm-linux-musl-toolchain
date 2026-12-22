# musl signature

Files used by `scripts/build-sysroot.sh` to check the musl source without
depending on musl.libc.org, a single server that does not always answer.

| File | Origin |
|---|---|
| `musl-<version>.tar.gz.asc` | `https://musl.libc.org/releases/`, detached signature of the release |
| `musl.pub` | `https://musl.libc.org/musl.pub`, public key of the author |

The key is trusted only through its fingerprint, `MUSL_SIGNING_KEY_FPR` in
`toolchain/versions.env`. When `MUSL_VERSION` changes, replace the signature file:
`scripts/check-pins.sh` fails if it is missing.
