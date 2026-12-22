#!/usr/bin/env bash
# Build the TARGET side of the toolchain: musl libc, Linux UAPI headers and the
# LLVM runtimes (compiler-rt builtins, libunwind, libc++abi, libc++) for
# i586-unknown-linux-musl, using the clang produced by build-llvm.sh.
#
# Usage:
#   scripts/build-sysroot.sh --llvm DIR --out DIR --work DIR [--jobs N]
#                            [--kernel-headers-dir DIR]
#
#   --llvm   Install tree of build-llvm.sh (any host: only its clang is run).
#   --out    Receives the target files, laid out like the final bundle root:
#              sysroot/<triple>/usr/{include,lib}   musl + kernel headers
#              lib/clang/<major>/lib/<triple>/      compiler-rt builtins, crt
#              lib/<triple>/                        libc++, libc++abi, libunwind
#              include/c++/v1, include/<triple>/c++/v1   libc++ headers
#            Must be absent or empty.
#   --work   Scratch directory (sources, build trees).
#   --kernel-headers-dir DIR  Use already installed Linux UAPI headers (DIR
#            contains usr/include/linux...) instead of building them. Kernel
#            headers can only be generated on Linux; this lets a macOS or
#            Windows developer reuse the ones produced by the CI sysroot job
#            or by a container. libc++ cannot be built without them.
#
# Design notes (the "why"):
# * The output is host independent: it contains i586 object code and text
#   files only. CI therefore builds it ONCE on Linux and every host bundle
#   reuses the very same bytes (its sha256 is recorded in each MANIFEST.json),
#   which also avoids running musl's configure/make under Windows.
# * musl is built static-only (--disable-shared): the analysers run static
#   binaries, and it removes the one chicken-and-egg problem of musl+clang
#   (libc.so needs the compiler runtime, which needs libc headers). A static
#   libc.a only references runtime helpers (__udivdi3...) that are resolved
#   at the final link by compiler-rt, built right after.
# * The runtimes come from the same llvm-project tarball as the compiler, so
#   compiler, compiler-rt and libc++ are always the exact same LLVM version.
# * libc++ headers and libraries are installed next to the compiler (not in
#   the sysroot) because that is where clang's driver looks for them
#   (<root>/include/c++/v1 and <root>/lib/<triple>), which keeps the bundle
#   relocatable with no absolute path anywhere.

set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
load_versions

LLVM=""
OUT=""
WORK=""
JOBS="$(cpu_count)"
KERNEL_HEADERS_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --llvm) LLVM="$2"; shift 2 ;;
    --out)  OUT="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --kernel-headers-dir) KERNEL_HEADERS_DIR="$2"; shift 2 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ -n "$LLVM" ] && [ -n "$OUT" ] && [ -n "$WORK" ] || die "--llvm, --out and --work are required"
[ -x "$LLVM/bin/clang" ] || die "no clang in $LLVM/bin"
if [ -d "$OUT" ] && [ -n "$(ls -A "$OUT")" ]; then die "out dir $OUT is not empty"; fi
mkdir -p "$OUT" "$WORK"
LLVM="$(cd "$LLVM" && pwd)"
OUT="$(cd "$OUT" && pwd)"
WORK="$(cd "$WORK" && pwd)"

T="$TARGET_TRIPLE"
# Passed to every compilation below. See TARGET_MARCH in versions.env: without
# it clang would target the Pentium 4 (SSE2) on a Linux i586 triple.
ARCH_FLAGS="-march=$TARGET_MARCH"
SYSROOT="$OUT/sysroot/$T"
log "building the $T sysroot with $("$LLVM/bin/clang" --version | head -n 1)"

# ---------------------------------------------------------------------------
# 1. musl libc (static).
# ---------------------------------------------------------------------------
# These two functions are here and not in lib.sh on purpose: lib.sh is part of
# the key of the LLVM cache, so changing it recompiles LLVM on the five hosts.
# For the same reason lib.sh still has the previous verify_musl_signature, which
# downloads the signature and is no longer called: remove it with the next change
# that rebuilds LLVM anyway (a new LLVM_VERSION, for example).

# fetch_musl DEST: download the musl tarball from the first source that answers.
#
# musl.libc.org is a single small server and has already failed a build by not
# answering. The mirrors come first because each dead source costs minutes of
# connection timeouts. A mirror needs no trust: the sha256 pin and the signature
# are checked whatever the source. A source with a wrong digest is skipped too.
fetch_musl() {
  local dest="$1" name url
  name="musl-$MUSL_VERSION.tar.gz"
  for url in \
    "https://distfiles.alpinelinux.org/distfiles/edge/$name" \
    "https://sources.buildroot.net/musl/$name" \
    "$MUSL_SRC_URL"; do
    # Subshell: fetch_verified ends the script on a wrong digest, and here it
    # must only end this attempt.
    if (fetch_verified "$url" "$MUSL_SRC_SHA256" "$dest"); then return 0; fi
    log "WARNING: $url is not usable, trying the next source"
  done
  die "no source provides $name with the pinned digest"
}

# check_musl_signature TARBALL: check the PGP signature of the musl tarball.
#
# The signature and the public key are in toolchain/musl/, so that the check does
# not depend on musl.libc.org. The key is accepted only if its fingerprint is the
# pinned MUSL_SIGNING_KEY_FPR. Skipped with a warning when gpg is missing (the
# sha256 pin still applies); CI runners have gpg.
check_musl_signature() {
  local tarball="$1" gnupg status
  if ! command -v gpg >/dev/null 2>&1; then
    log "WARNING: gpg not found, musl signature not verified (sha256 pin only)"
    return 0
  fi
  # A throw-away keyring: nothing is added to the user's own one.
  gnupg="$(mktemp -d)"
  chmod 700 "$gnupg"
  GNUPGHOME="$gnupg" gpg --batch --quiet --import "$REPO_ROOT/toolchain/musl/musl.pub"
  # gpg fails on a bad signature: the decision is taken on its status lines, so
  # that the error message below is always shown.
  status="$(GNUPGHOME="$gnupg" gpg --batch --status-fd 1 --verify \
    "$REPO_ROOT/toolchain/musl/musl-$MUSL_VERSION.tar.gz.asc" "$tarball" 2>/dev/null || true)"
  rm -rf "$gnupg"
  # VALIDSIG ends with the fingerprint of the primary key, which is the pin.
  printf '%s\n' "$status" | grep "VALIDSIG .* $MUSL_SIGNING_KEY_FPR\$" >/dev/null \
    || die "musl signature is not valid for key $MUSL_SIGNING_KEY_FPR"
  log "musl signature verified (key $MUSL_SIGNING_KEY_FPR)"
}

musl_tar="$WORK/musl-$MUSL_VERSION.tar.gz"
fetch_musl "$musl_tar"
check_musl_signature "$musl_tar"
rm -rf "$WORK/musl-src" "$WORK/musl-build"
mkdir -p "$WORK/musl-src" "$WORK/musl-build"
tar -xzf "$musl_tar" -C "$WORK/musl-src" --strip-components=1

# musl builds in-tree with its own configure script (not autoconf); an
# out-of-tree build directory is supported through running configure there.
log "configuring musl $MUSL_VERSION"
(
  cd "$WORK/musl-build"
  # The target flag is part of CC so that configure's own probes (and the
  # -dumpmachine it uses to pick the architecture) see it too.
  CC="$LLVM/bin/clang --target=$T $ARCH_FLAGS" \
  AR="$LLVM/bin/llvm-ar" RANLIB="$LLVM/bin/llvm-ranlib" \
  CFLAGS="-O2" \
  "$WORK/musl-src/configure" \
    --prefix=/usr --target="$T" --disable-shared --enable-static
)
log "compiling musl"
make -C "$WORK/musl-build" -j "$JOBS"
make -C "$WORK/musl-build" install DESTDIR="$SYSROOT"
[ -f "$SYSROOT/usr/lib/libc.a" ] || die "musl did not install libc.a"
[ -f "$SYSROOT/usr/include/stdio.h" ] || die "musl did not install its headers"

# ---------------------------------------------------------------------------
# 2. Linux UAPI headers.
# ---------------------------------------------------------------------------
if [ -n "$KERNEL_HEADERS_DIR" ]; then
  # Headers prepared elsewhere (see --kernel-headers-dir): copy them verbatim.
  [ -f "$KERNEL_HEADERS_DIR/usr/include/linux/futex.h" ] \
    || die "no Linux headers in $KERNEL_HEADERS_DIR/usr/include"
  mkdir -p "$SYSROOT/usr"
  cp -R "$KERNEL_HEADERS_DIR/usr/include/." "$SYSROOT/usr/include/"
else
  linux_tar="$WORK/linux-$LINUX_VERSION.tar.xz"
  fetch_verified "$LINUX_SRC_URL" "$LINUX_SRC_SHA256" "$linux_tar"
  rm -rf "$WORK/linux-src"
  mkdir -p "$WORK/linux-src"
  # Kbuild breaks on a partial extraction, so the whole tree is unpacked
  # (about 1.5 GB, under a minute).
  tar -xJf "$linux_tar" -C "$WORK/linux-src" --strip-components=1
  # Kbuild's headers_install copies with rsync on this kernel series, and its
  # host tools (fixdep) need a C compiler with libc headers (build-essential).
  command -v rsync >/dev/null || die "rsync is required for the kernel headers_install target"
  log "installing Linux $LINUX_VERSION UAPI headers"
  make -C "$WORK/linux-src" ARCH="$LINUX_ARCH" HOSTCC=cc \
    INSTALL_HDR_PATH="$SYSROOT/usr" headers_install >/dev/null
  # The UAPI headers are GPL-2.0 WITH Linux-syscall-note: ship both texts.
  mkdir -p "$OUT/licenses/linux"
  cp "$WORK/linux-src/COPYING" "$OUT/licenses/linux/COPYING"
  cp "$WORK/linux-src/LICENSES/exceptions/Linux-syscall-note" "$OUT/licenses/linux/Linux-syscall-note"
fi
# linux/futex.h is what libc++ (atomic.cpp) includes: check it is really there.
[ -f "$SYSROOT/usr/include/linux/futex.h" ] || die "kernel headers were not installed"

# drop_case_collisions DIR: remove the files whose names differ only in case.
#
# The Linux UAPI headers contain pairs such as xt_CONNMARK.h / xt_connmark.h
# (netfilter targets and matches). macOS and Windows file systems are case
# insensitive: there one file of each pair silently overwrites the other, so the
# bundles of those hosts would differ from the Linux ones and be incomplete.
# The variant with capitals is removed on EVERY host; these headers only serve
# iptables front ends, which the analyser does not use. Anything that is not
# such a pair (no all-lowercase member) stops the build for review.
drop_case_collisions() {
  local dir="$1" path name
  find "$dir" -type f | awk '{ key = tolower($0); n[key]++; list[key] = list[key] "\n" $0 }
    END { for (k in n) if (n[k] > 1) print list[k] }' | while IFS= read -r path; do
    [ -n "$path" ] || continue
    name="${path##*/}"
    if [ "$name" != "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" ]; then
      rm -f "$path"
      log "removed ${path#"$dir"/} (differs only in case from another header)"
    fi
  done
  [ -z "$(find "$dir" -type f | tr '[:upper:]' '[:lower:]' | sort | uniq -d)" ] \
    || die "file names differing only in case remain under $dir"
}
drop_case_collisions "$SYSROOT/usr/include"

# ---------------------------------------------------------------------------
# 3. LLVM runtimes: compiler-rt builtins, libunwind, libc++abi, libc++.
# ---------------------------------------------------------------------------
# The LLVM source tree is the one build-llvm.sh extracted, or is downloaded
# here when this script runs on its own (CI sysroot job).
llvm_tar="$WORK/llvm-project-$LLVM_VERSION.src.tar.xz"
src="$WORK/llvm-src"
if [ ! -f "$src/runtimes/CMakeLists.txt" ]; then
  fetch_verified "$LLVM_SRC_URL" "$LLVM_SRC_SHA256" "$llvm_tar"
  rm -rf "$src"
  mkdir -p "$src"
  log "extracting the LLVM sources"
  tar -xJf "$llvm_tar" -C "$src" --strip-components=1
fi

# patch_compiler_rt: drop the six SSE2-only assembly helpers of compiler-rt.
#
# For i386, compiler-rt assembles i386/floatdidf.S, floatdisf.S, floatdixf.S,
# floatundidf.S, floatundisf.S and floatundixf.S unconditionally (they convert
# 64-bit integers to float, double and long double). They are written with SSE2 instructions (cvtsi2sd, movsd,
# xmm registers) and replace the portable C versions of the same functions, so
# a Pentium or Geode LX program converting an int64 to a double would die
# with "illegal instruction" in the field, whatever -march says: assembly is
# not recompiled for the baseline. Removing them from the i386 source list
# makes CMake use the generic C implementations, which are built with
# -march=pentium and use the x87 FPU.
#
# It is a source patch, so it is guarded: it only applies to the exact four
# lines it expects (a different count means the upstream layout changed and
# the patch must be reviewed) and it is idempotent through a marker.
patch_compiler_rt() {
  local cmake="$src/compiler-rt/lib/builtins/CMakeLists.txt"
  local marker="# pentium-toolchain: SSE2 assembly helpers removed (see build-sysroot.sh)"
  local pattern='^[[:space:]]*i386/float(un)?di[sdx]f\.S$'
  if grep -q -F "$marker" "$cmake"; then return 0; fi
  local count
  count="$(grep -c -E "$pattern" "$cmake" || true)"
  [ "$count" -eq 6 ] || die "compiler-rt layout changed: expected 6 SSE2 helpers in $cmake, found $count"
  sed -E "\#$pattern#d" "$cmake" > "$cmake.new"
  printf '\n%s\n' "$marker" >> "$cmake.new"
  mv "$cmake.new" "$cmake"
  log "patched compiler-rt: SSE2 assembly helpers removed"
}
patch_compiler_rt

rt_build="$WORK/runtimes-build"
rm -rf "$rt_build"
log "configuring the runtimes"
# CMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY: CMake's compiler checks would
# otherwise try to link an executable before the runtimes (libc++, builtins)
# they need exist.
cmake -S "$src/runtimes" -B "$rt_build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$OUT" \
  -DCMAKE_SYSTEM_NAME=Linux \
  -DCMAKE_C_COMPILER="$LLVM/bin/clang" \
  -DCMAKE_CXX_COMPILER="$LLVM/bin/clang++" \
  -DCMAKE_ASM_COMPILER="$LLVM/bin/clang" \
  -DCMAKE_C_COMPILER_TARGET="$T" \
  -DCMAKE_CXX_COMPILER_TARGET="$T" \
  -DCMAKE_ASM_COMPILER_TARGET="$T" \
  -DCMAKE_SYSROOT="$SYSROOT" \
  -DCMAKE_C_FLAGS="$ARCH_FLAGS" \
  -DCMAKE_CXX_FLAGS="$ARCH_FLAGS" \
  -DCMAKE_ASM_FLAGS="$ARCH_FLAGS" \
  -DCMAKE_AR="$LLVM/bin/llvm-ar" \
  -DCMAKE_RANLIB="$LLVM/bin/llvm-ranlib" \
  -DCMAKE_NM="$LLVM/bin/llvm-nm" \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DLLVM_DEFAULT_TARGET_TRIPLE="$T" \
  -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON \
  -DLLVM_ENABLE_RUNTIMES="compiler-rt;libunwind;libcxxabi;libcxx" \
  -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON \
  -DCOMPILER_RT_BUILD_BUILTINS=ON -DCOMPILER_RT_BUILD_CRT=ON \
  -DCOMPILER_RT_BUILD_SANITIZERS=OFF -DCOMPILER_RT_BUILD_XRAY=OFF \
  -DCOMPILER_RT_BUILD_LIBFUZZER=OFF -DCOMPILER_RT_BUILD_PROFILE=OFF \
  -DCOMPILER_RT_BUILD_MEMPROF=OFF -DCOMPILER_RT_BUILD_ORC=OFF \
  -DCOMPILER_RT_BUILD_GWP_ASAN=OFF -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF \
  -DLIBUNWIND_ENABLE_SHARED=OFF -DLIBCXXABI_ENABLE_SHARED=OFF -DLIBCXX_ENABLE_SHARED=OFF \
  -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
  -DLIBCXX_CXX_ABI=libcxxabi -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON \
  -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXXABI_USE_COMPILER_RT=ON -DLIBUNWIND_USE_COMPILER_RT=ON \
  -DLIBCXX_HAS_MUSL_LIBC=ON \
  -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
  -DLIBCXXABI_INCLUDE_TESTS=OFF -DLIBUNWIND_INCLUDE_TESTS=OFF \
  -DLIBCXX_INCLUDE_DOCS=OFF -DLIBUNWIND_INCLUDE_DOCS=OFF

log "compiling the runtimes"
cmake --build "$rt_build" -j "$JOBS"
cmake --install "$rt_build" --strip

# ---------------------------------------------------------------------------
# 4. Put compiler-rt where clang looks for it, then sanity checks.
# ---------------------------------------------------------------------------
# The runtimes build installs everything under lib/<triple>, but the driver
# searches the compiler runtime (builtins, crtbegin/crtend) in the clang
# RESOURCE directory, lib/clang/<major>/lib/<triple>. libc++, libc++abi and
# libunwind stay in lib/<triple>, which the driver also searches. Moving the
# files (instead of relying on a CMake install-path option) keeps the layout
# explicit and testable here.
res="$OUT/lib/clang/$LLVM_MAJOR/lib/$T"
mkdir -p "$res"
moved=0
for f in "$OUT/lib/$T"/libclang_rt.* "$OUT/lib/$T"/clang_rt.*; do
  [ -e "$f" ] || continue
  mv "$f" "$res/"
  moved=$((moved + 1))
done
[ "$moved" -gt 0 ] || die "no compiler-rt file found to move into $res"

for f in "$res/libclang_rt.builtins.a" "$OUT/lib/$T/libc++.a" "$OUT/lib/$T/libunwind.a" \
         "$OUT/include/c++/v1/vector"; do
  [ -f "$f" ] || die "expected runtime file missing: $f"
done

# Audit BEFORE anything is published: every object code file this script
# produced must be free of SSE/SSE2/CMOV. Catching it here fails one job instead
# of surfacing in the five host bundles (or, worse, on the device).
log "auditing the instruction set of the target libraries"
audit_files=("$SYSROOT/usr/lib/libc.a" "$OUT/lib/$T/libc++.a" "$OUT/lib/$T/libc++abi.a" \
             "$OUT/lib/$T/libunwind.a" "$res/libclang_rt.builtins.a" \
             "$res/clang_rt.crtbegin.o" "$res/clang_rt.crtend.o")
for crt in "$SYSROOT"/usr/lib/crt1.o "$SYSROOT"/usr/lib/crti.o "$SYSROOT"/usr/lib/crtn.o; do
  audit_files+=("$crt")
done
bad="$(count_forbidden "$LLVM/bin/llvm-objdump" "${audit_files[@]}")"
[ "$bad" -eq 0 ] || die "$bad SSE/SSE2/CMOV instructions in the target libraries (check -march=$TARGET_MARCH)"

mkdir -p "$OUT/licenses/musl"
cp "$WORK/musl-src/COPYRIGHT" "$OUT/licenses/musl/COPYRIGHT"
log "sysroot ready in $OUT"
