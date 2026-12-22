#!/usr/bin/env bash
# Build the host-side LLVM tools (clang, lld, llvm-* binutils) from source.
#
# Usage:
#   scripts/build-llvm.sh --prefix DIR --work DIR [--jobs N]
#
#   --prefix  Directory that receives the install tree (bin/, lib/clang/...).
#             Must be absent or empty.
#   --work    Scratch directory (downloaded tarball, extracted sources, build
#             tree: about 15 GB). Can be deleted afterwards.
#   --jobs    Parallel jobs (default: number of CPUs).
#
# Design notes (the "why"):
# * LLVM does not publish binaries for macOS or Windows x64 and its Linux
#   tarballs are 1-2 GB, so the tools are built from the pinned source
#   tarball on each host. The result runs on that host only; the *target*
#   side (musl, runtimes) is built once by build-sysroot.sh and shared.
# * Only the X86 back end is built: the target is i586, and dropping the
#   other ~20 back ends removes most of the build time and half of the size.
# * LLVM_INSTALL_TOOLCHAIN_ONLY installs what a user of the compiler needs
#   (clang, lld, ar/nm/objcopy/objdump/readobj/strip..., resource headers)
#   and none of the libraries and headers meant for LLVM developers.
# * Every optional dependency (zlib, zstd, libxml2, terminfo, libedit) is
#   disabled so that the binaries are self-contained and the build does not
#   depend on whatever the runner happens to have installed.
# * Linux: libstdc++/libgcc are linked statically so that the tools run on
#   distributions older than the build machine (only glibc is needed).
#   Windows: the MSVC runtime is linked statically (no redistributable).
#   macOS: deployment target 11.0.
# * The static analyzer is off: it is unused for cross-compiling firmware-like
#   C/C++ and costs build time.
# * The install tree is pruned afterwards (see "Prune" below): LLVM 23 still
#   installs GPU-offload wrappers, libclang, API headers, a REPL... that add
#   hundreds of MB to every archive and are useless for this toolchain.

set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
load_versions

PREFIX=""
WORK=""
JOBS="$(cpu_count)"
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2 ;;
    --work)   WORK="$2"; shift 2 ;;
    --jobs)   JOBS="$2"; shift 2 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ -n "$PREFIX" ] || die "--prefix is required"
[ -n "$WORK" ] || die "--work is required"
if [ -d "$PREFIX" ] && [ -n "$(ls -A "$PREFIX")" ]; then
  die "prefix $PREFIX is not empty"
fi
mkdir -p "$PREFIX" "$WORK"
PREFIX="$(cd "$PREFIX" && pwd)"
WORK="$(cd "$WORK" && pwd)"

HOST="$(detect_host)"
log "building LLVM $LLVM_VERSION for $HOST with $JOBS jobs"

# ---------------------------------------------------------------------------
# 1. Sources, verified against the pinned digest.
# ---------------------------------------------------------------------------
tarball="$WORK/llvm-project-$LLVM_VERSION.src.tar.xz"
fetch_verified "$LLVM_SRC_URL" "$LLVM_SRC_SHA256" "$tarball"
src="$WORK/src"
if [ ! -f "$src/llvm/CMakeLists.txt" ]; then
  rm -rf "$src"
  mkdir -p "$src"
  log "extracting sources"
  # Some entries of the LLVM tarball are symlinks whose targets come LATER in
  # the archive: the clang driver test fixtures and three helper scripts of
  # llvm/utils/mlgo-utils. GNU tar on Windows cannot create them and exits with
  # status 2, which would fail the build for a cosmetic reason: none is used
  # with tests disabled. Only the dangling files are excluded (the mlgo-utils
  # directory itself is required by llvm/CMakeLists.txt). The same exclusions
  # apply on every host so that all hosts build from the same source tree.
  tar -xJf "$tarball" -C "$src" --strip-components=1 \
    --exclude='clang/test/Driver/Inputs' \
    --exclude='llvm/utils/mlgo-utils/combine_training_corpus.py' \
    --exclude='llvm/utils/mlgo-utils/extract_ir.py' \
    --exclude='llvm/utils/mlgo-utils/make_corpus.py'
fi

# ---------------------------------------------------------------------------
# 2. Configure. Host-specific options are collected first.
# ---------------------------------------------------------------------------
build="$WORK/build"
host_opts=()
case "$HOST" in
  *-apple-darwin)
    # Run on every macOS still supported by the hardware we care about, not
    # only on the runner's macOS version.
    host_opts+=(-DCMAKE_OSX_DEPLOYMENT_TARGET=11.0)
    # LLD cannot be linked into itself with the system linker's defaults on
    # some Xcode versions; let LLVM pick, but cap link parallelism below.
    ;;
  *-unknown-linux-gnu)
    host_opts+=(-DLLVM_STATIC_LINK_CXX_STDLIB=ON)
    ;;
  *-windows-*)
    # Force MSVC's cl: Strawberry Perl, preinstalled on the runner and found
    # first in PATH, ships a MinGW gcc that CMake would otherwise pick.
    # MultiThreaded = static release CRT.
    host_opts+=(-DCMAKE_C_COMPILER=cl -DCMAKE_CXX_COMPILER=cl
                -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded
                -DLLVM_USE_CRT_RELEASE=MT)
    ;;
esac

# Linking clang/lld needs several GB each: running as many links as compiles
# exhausts the memory of a 16 GB runner.
link_jobs=2
[ "$JOBS" -ge "$link_jobs" ] || link_jobs="$JOBS"

log "configuring"
cmake -S "$(native_path "$src/llvm")" -B "$(native_path "$build")" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$(native_path "$PREFIX")" \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DLLVM_TARGETS_TO_BUILD=X86 \
  -DLLVM_INSTALL_TOOLCHAIN_ONLY=ON \
  -DLLVM_ENABLE_ASSERTIONS=OFF \
  -DLLVM_PARALLEL_LINK_JOBS="$link_jobs" \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
  -DCLANG_INCLUDE_TESTS=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF \
  -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF \
  -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBEDIT=OFF \
  -DLLVM_ENABLE_BINDINGS=OFF \
  ${host_opts[@]+"${host_opts[@]}"}

# ---------------------------------------------------------------------------
# 3. Build and install (stripped: debug info alone is several GB).
# ---------------------------------------------------------------------------
log "compiling (this is the long step)"
cmake --build "$(native_path "$build")" -j "$JOBS"
log "installing"
cmake --install "$(native_path "$build")" --strip

# ---------------------------------------------------------------------------
# 4. Prune what a C/C++ cross compiler does not need, and add what it does.
# ---------------------------------------------------------------------------
EXE="$(exe_suffix "$HOST")"
# Tools: GPU offload, REPL, formatter, Windows/Mach-O/Wasm linkers and
# resource tools. Both spellings are tried because tools may be symlinks
# (Unix) or copies (Windows).
for tool in clang-repl clang-refactor clang-installapi clang-nvlink-wrapper \
            clang-linker-wrapper clang-sycl-linker clang-offload-bundler \
            clang-ssaf-analyzer clang-ssaf-format clang-ssaf-linker clang-format \
            git-clang-format hmaptool offload-arch amdgpu-arch nvptx-arch diagtool \
            clang-cl wasm-ld ld64.lld lld-link llvm-dlltool llvm-lib llvm-ml \
            llvm-ml64 llvm-rc llvm-pdbutil llvm-profgen llvm-mca llvm-dwp; do
  rm -f "$PREFIX/bin/$tool" "$PREFIX/bin/$tool$EXE"
done
# Libraries and headers meant for programs that embed LLVM/clang, build
# system integration files and editor helpers.
rm -rf "$PREFIX"/lib/libclang* "$PREFIX"/lib/libLTO* "$PREFIX"/lib/libRemarks* \
       "$PREFIX/lib/cmake" "$PREFIX/include/clang-c" "$PREFIX/include/llvm-c" \
       "$PREFIX/share"

# llvm-readelf is the readelf-style personality of llvm-readobj, selected by
# the program NAME. The toolchain-only install does not create it, but
# autotools and our smoke test expect a readelf, so it is created here.
if is_windows "$HOST"; then
  cp "$PREFIX/bin/llvm-readobj$EXE" "$PREFIX/bin/llvm-readelf$EXE"
else
  ln -s llvm-readobj "$PREFIX/bin/llvm-readelf"
fi

# Fail now, with a clear message, if the install tree misses what the rest
# of the pipeline relies on (and that pruning must not have removed).
for tool in clang lld ld.lld llvm-ar llvm-nm llvm-objdump llvm-readobj llvm-readelf \
            llvm-objcopy llvm-strip llvm-ranlib llvm-size; do
  [ -f "$PREFIX/bin/$tool$EXE" ] || die "$tool$EXE missing from the install tree"
done
[ -d "$PREFIX/lib/clang/$LLVM_MAJOR/include" ] || die "clang resource headers missing (lib/clang/$LLVM_MAJOR)"
# Licence texts travel with the binaries (Apache-2.0 with LLVM exceptions).
mkdir -p "$PREFIX/licenses/llvm"
cp "$src/llvm/LICENSE.TXT" "$PREFIX/licenses/llvm/LICENSE.llvm.TXT"
cp "$src/clang/LICENSE.TXT" "$PREFIX/licenses/llvm/LICENSE.clang.TXT"
cp "$src/lld/LICENSE.TXT" "$PREFIX/licenses/llvm/LICENSE.lld.TXT"
log "LLVM $LLVM_VERSION installed in $PREFIX"
