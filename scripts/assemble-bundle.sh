#!/usr/bin/env bash
# Assemble the final bundle of ONE host from its LLVM install tree and the
# shared target-side output of build-sysroot.sh.
#
# Usage:
#   scripts/assemble-bundle.sh --llvm DIR --sysroot DIR --prefix DIR [--version X.Y.Z]
#
#   --llvm     Install tree of build-llvm.sh for the current host.
#   --sysroot  Output of build-sysroot.sh (identical for every host).
#   --prefix   Directory that receives the bundle. Must be absent or empty.
#   --version  Bundle version written to VERSION and MANIFEST.json
#              (default: repository VERSION with a "-dev" suffix).
#
# Design notes (the "why"):
# * Clang selects its configuration from the NAME it is invoked with:
#   `i586-unknown-linux-musl-clang` loads `i586-unknown-linux-musl-clang.cfg`
#   from the same directory (target, sysroot, runtime libraries). The wrappers
#   are therefore plain aliases of clang, and every build system (cc-rs,
#   CMake, autotools, Make) works with no extra flag.
# * Aliases are symlinks on Linux and macOS. Windows archives (zip) cannot
#   hold symlinks and Windows has no reliable ones without privileges, so
#   they are real copies there; the extra size is paid by the zip compression.
# * The target-side files are copied unmodified: MANIFEST.json records one
#   digest over them, and CI checks that all five hosts report the same one.

set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
load_versions

LLVM=""
SYSROOT=""
PREFIX=""
VERSION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --llvm)    LLVM="$2"; shift 2 ;;
    --sysroot) SYSROOT="$2"; shift 2 ;;
    --prefix)  PREFIX="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ -d "$LLVM/bin" ] && [ -d "$SYSROOT/sysroot" ] && [ -n "$PREFIX" ] \
  || die "--llvm, --sysroot and --prefix are required and must exist"
if [ -z "$VERSION" ]; then
  VERSION="$(tr -d ' \r\n' < "$REPO_ROOT/VERSION")-dev"
fi
VERSION="$(normalize_version "$VERSION")"
if [ -d "$PREFIX" ] && [ -n "$(ls -A "$PREFIX")" ]; then die "prefix $PREFIX is not empty"; fi
mkdir -p "$PREFIX"
PREFIX="$(cd "$PREFIX" && pwd)"
HOST="$(detect_host)"
EXE="$(exe_suffix "$HOST")"
T="$TARGET_TRIPLE"
log "assembling $BUNDLE_NAME $VERSION for $HOST"

# ---------------------------------------------------------------------------
# 1. Host tools, then the shared target side merged on top.
# ---------------------------------------------------------------------------
# `cp -R` keeps symlinks as symlinks on Unix; the LLVM install already
# contains real files on Windows.
cp -R "$LLVM/." "$PREFIX/"
cp -R "$SYSROOT/." "$PREFIX/"
# Housekeeping files of the sysroot build are not part of the bundle.
rm -f "$PREFIX/SYSROOT.sha256"

# ---------------------------------------------------------------------------
# 2. Target-named aliases.
# ---------------------------------------------------------------------------
# alias_tool LINK TARGET: create bin/LINK as an alias of bin/TARGET.
alias_tool() {
  local link="$1" real="$2"
  [ -f "$PREFIX/bin/$real$EXE" ] || [ -L "$PREFIX/bin/$real$EXE" ] \
    || die "cannot alias $link: bin/$real$EXE does not exist"
  if is_windows "$HOST"; then
    cp "$PREFIX/bin/$real$EXE" "$PREFIX/bin/$link$EXE"
  else
    ln -s "$real" "$PREFIX/bin/$link"
  fi
}

# The driver name ending in "clang++" switches clang to C++ mode.
alias_tool "$T-clang" clang
alias_tool "$T-clang++" clang
# binutils replacements, under the names autotools/CMake derive from the triple.
alias_tool "$T-ar" llvm-ar
alias_tool "$T-ranlib" llvm-ranlib
alias_tool "$T-nm" llvm-nm
alias_tool "$T-objcopy" llvm-objcopy
alias_tool "$T-objdump" llvm-objdump
alias_tool "$T-strip" llvm-strip
alias_tool "$T-readelf" llvm-readelf
alias_tool "$T-size" llvm-size
alias_tool "$T-ld" ld.lld

cp "$REPO_ROOT/bundle-files/$T-clang.cfg" "$REPO_ROOT/bundle-files/$T-clang++.cfg" "$PREFIX/bin/"
mkdir -p "$PREFIX/share"
cp "$REPO_ROOT/bundle-files/toolchain.cmake" "$PREFIX/share/toolchain.cmake"

# ---------------------------------------------------------------------------
# 3. Activation scripts, documentation, licences, version.
# ---------------------------------------------------------------------------
cp "$REPO_ROOT/env/env.sh" "$REPO_ROOT/env/env.ps1" "$REPO_ROOT/env/env.cmd" "$PREFIX/"
cp "$REPO_ROOT/docs/bundle-readme.md" "$PREFIX/README.md"
mkdir -p "$PREFIX/licenses/$BUNDLE_NAME"
cp "$REPO_ROOT/LICENSE" "$PREFIX/licenses/$BUNDLE_NAME/LICENSE"
printf '%s\n' "$VERSION" > "$PREFIX/VERSION"

# ---------------------------------------------------------------------------
# 4. Manifest and checksums.
# ---------------------------------------------------------------------------
GIT_COMMIT="${GIT_COMMIT:-$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)}"
export GIT_COMMIT
PYTHON="$(find_python)"
"$PYTHON" "$REPO_ROOT/scripts/write_manifest.py" \
  --bundle "$(native_path "$PREFIX")" \
  --host "$HOST" \
  --version "$VERSION" \
  --git-commit "$GIT_COMMIT"

log "bundle ready in $PREFIX"
