# Multi-platform (linux/amd64, linux/arm64) image of the Pentium LLVM/musl
# toolchain: sctg/pentium-llvm-linux-musl-toolchain.
#
# The image does NOT rebuild LLVM (1-3 hours per architecture). It installs the
# Linux archive of the GitHub release published just before by the same CI
# run, for the architecture being built, and refuses it unless its sha256
# equals the digest the workflow computed (build arguments below). It
# therefore contains byte for byte the files users download, with the same
# attestation lineage, and runs natively on amd64 and arm64.
#
# Note that the image runs on x86_64/arm64 but its compilers PRODUCE 32-bit x86
# code (i586-unknown-linux-musl, no SSE): the target is independent of the arch
# the container runs on.
#
# The base image is pinned by digest so that a rebuild of the same commit starts
# from the same Ubuntu 26.04 LTS layers. It is written literally in the FROM
# line (not through an ARG) because Dependabot only updates literal FROM
# references.
FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd

# Set by BuildKit for the platform being built (amd64 or arm64).
ARG TARGETARCH
# Supplied by the workflow: the release version and the sha256 of each archive.
ARG BUNDLE_VERSION
ARG SHA256_AMD64
ARG SHA256_ARM64

LABEL org.opencontainers.image.title="Pentium LLVM Linux musl toolchain" \
      org.opencontainers.image.description="Pinned clang/lld, musl, libc++ and compiler-rt for i586-unknown-linux-musl (no SSE/SSE2), to build C/C++ and Rust for the legacy gen2/gen3 hardware" \
      org.opencontainers.image.source="https://github.com/sctg-development/pentium-llvm-linux-musl-toolchain" \
      org.opencontainers.image.licenses="Apache-2.0 WITH LLVM-exception AND MIT AND GPL-2.0 WITH Linux-syscall-note" \
      org.opencontainers.image.version="${BUNDLE_VERSION}"

# Build tools a project typically needs around the cross compiler: make, cmake
# and ninja drive the builds, git fetches dependencies, ca-certificates and
# curl serve HTTPS. No gcc: the bundle compiles and links by itself.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates cmake curl git make ninja-build xz-utils \
 && rm -rf /var/lib/apt/lists/*

# Download, verify, unpack and delete the archive in ONE layer so that the
# 200+ MB tarball never ends up in the image history.
RUN set -eu; \
    case "${TARGETARCH}" in \
      amd64) triple=x86_64-unknown-linux-gnu; sha="${SHA256_AMD64}" ;; \
      arm64) triple=aarch64-unknown-linux-gnu; sha="${SHA256_ARM64}" ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    [ -n "${BUNDLE_VERSION}" ] && [ -n "${sha}" ] || { echo "missing build arguments" >&2; exit 1; }; \
    name="pentium-llvm-linux-musl-toolchain-${BUNDLE_VERSION}-${triple}"; \
    curl --proto '=https' --tlsv1.2 -fsSL --retry 5 -o /tmp/bundle.tar.xz \
      "https://github.com/sctg-development/pentium-llvm-linux-musl-toolchain/releases/download/v${BUNDLE_VERSION}/${name}.tar.xz"; \
    echo "${sha}  /tmp/bundle.tar.xz" | sha256sum -c -; \
    tar -xJf /tmp/bundle.tar.xz -C /opt; \
    mv "/opt/${name}" /opt/pentium-llvm-linux-musl-toolchain; \
    rm /tmp/bundle.tar.xz; \
    (cd /opt/pentium-llvm-linux-musl-toolchain && sha256sum -c --quiet SHA256SUMS)

# Equivalent of `. env.sh`, which a non-interactive `docker run` would skip.
# CC/CXX/AR/linker are what cc-rs and Cargo read, so `cargo build --target
# i586-unknown-linux-musl` compiles and links C/C++ dependencies with this
# toolchain without any project-side configuration.
ENV PENTIUM_LLVM_ROOT=/opt/pentium-llvm-linux-musl-toolchain \
    PENTIUM_LLVM_VERSION=${BUNDLE_VERSION} \
    PENTIUM_TARGET=i586-unknown-linux-musl \
    PENTIUM_CMAKE_TOOLCHAIN_FILE=/opt/pentium-llvm-linux-musl-toolchain/share/toolchain.cmake \
    CC_i586_unknown_linux_musl=i586-unknown-linux-musl-clang \
    CXX_i586_unknown_linux_musl=i586-unknown-linux-musl-clang++ \
    AR_i586_unknown_linux_musl=i586-unknown-linux-musl-ar \
    CARGO_TARGET_I586_UNKNOWN_LINUX_MUSL_LINKER=i586-unknown-linux-musl-clang \
    PATH=/opt/pentium-llvm-linux-musl-toolchain/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

WORKDIR /work
CMD ["bash"]
