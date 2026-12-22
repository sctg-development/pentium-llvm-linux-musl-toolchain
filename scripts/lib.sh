# shellcheck shell=bash
# Shared helpers for every script of this repository.
#
# This file is sourced, never executed. It must work in four environments:
# macOS (Bash 3.2 from the system, BSD userland), Linux (GNU userland),
# Windows Git Bash on the GitHub runner (MSYS path conversion!) and the
# Ubuntu stage of the Docker image. Hence: no Bash 4 features
# (associative arrays, ${var,,}), no GNU-only flags without a fallback.

# Absolute path of the repository root, whatever the caller's cwd is.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

# Product name used for archive and directory names. Kept here so that a
# rename touches a single line.
BUNDLE_NAME="pentium-llvm-linux-musl-toolchain"
export BUNDLE_NAME

# log/die: prefixed messages on stderr so that they stand out in CI logs and
# never pollute the stdout of functions used in command substitutions.
log() { printf '[toolchain] %s\n' "$*" >&2; }
die() { printf '[toolchain] ERROR: %s\n' "$*" >&2; exit 1; }

# load_versions: import toolchain/versions.env into the environment.
# `set -a` exports every assignment so that child processes (Python manifest
# writer, cmake) see the pins without us listing them one by one.
load_versions() {
  set -a
  # shellcheck source=../toolchain/versions.env
  . "$REPO_ROOT/toolchain/versions.env"
  set +a
}

# detect_host: print the Rust-style host triple of the machine running the
# script (the same five names as the sibling Rust toolchain bundle, so that
# both bundles of a release line up). Anything else is a hard error rather
# than a best guess, because a wrong triple would produce a bundle that
# silently does not run on the target machine.
detect_host() {
  local os arch
  os="$(uname -s)"
  arch="$(uname -m)"
  case "$os/$arch" in
    Darwin/x86_64)              echo "x86_64-apple-darwin" ;;
    Darwin/arm64)               echo "aarch64-apple-darwin" ;;
    Linux/x86_64)               echo "x86_64-unknown-linux-gnu" ;;
    Linux/aarch64 | Linux/arm64) echo "aarch64-unknown-linux-gnu" ;;
    MINGW64*/x86_64 | MSYS*/x86_64 | CYGWIN*/x86_64)
                                echo "x86_64-pc-windows-msvc" ;;
    *) die "unsupported host $os/$arch" ;;
  esac
}

# is_windows HOST: true when the triple targets Windows (exe suffix, zip
# archives, MSYS path conversion, no symlinks).
is_windows() { case "$1" in *-windows-*) return 0 ;; *) return 1 ;; esac; }

# exe_suffix HOST: ".exe" on Windows, empty elsewhere.
exe_suffix() { if is_windows "$1"; then echo ".exe"; fi; }

# native_path PATH: convert a POSIX path to the form native programs expect.
# On Git Bash, cmake.exe and clang.exe are native Windows programs: MSYS
# converts command-line arguments that look like paths, but not arbitrary
# environment variables or values embedded in -DFOO=/path options, so those
# must be given in Windows form explicitly. `cygpath -m` yields C:/foo/bar,
# which both native tools and MSYS tools accept.
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi
}

# sha256_of FILE: print only the hex digest. sha256sum exists on Linux and
# Git Bash; macOS ships shasum (Perl) instead.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

# cpu_count: number of logical CPUs, for parallel builds.
cpu_count() {
  getconf _NPROCESSORS_ONLN 2>/dev/null \
    || sysctl -n hw.ncpu 2>/dev/null \
    || echo "${NUMBER_OF_PROCESSORS:-2}"
}

# find_python: print a Python >= 3.11 interpreter (tomllib is not needed
# here, but f-strings and typing features used by write_manifest.py are).
# On Windows `python3` may be the Microsoft Store stub, so each candidate is
# actually executed before being accepted.
find_python() {
  local candidate
  for candidate in python3 python; do
    if command -v "$candidate" >/dev/null 2>&1 \
       && "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 11))' >/dev/null 2>&1; then
      echo "$candidate"
      return 0
    fi
  done
  die "Python >= 3.11 is required"
}

# normalize_version VERSION: accept "v1.2.3" (git tag) or "1.2.3".
normalize_version() { echo "${1#v}"; }

# fetch_verified URL SHA256 DEST: download URL to DEST and refuse anything
# whose digest differs from the pin. The pin, not TLS, is the trust anchor:
# a compromised mirror or a re-uploaded release asset must fail the build.
# An already present file with the right digest is reused (local rebuilds).
fetch_verified() {
  local url="$1" expected="$2" dest="$3" actual
  if [ -f "$dest" ] && [ "$(sha256_of "$dest")" = "$expected" ]; then
    log "reusing $(basename "$dest")"
    return 0
  fi
  log "downloading $url"
  curl --proto '=https' --tlsv1.2 -fsSL --retry 5 --retry-delay 5 -o "$dest" "$url"
  actual="$(sha256_of "$dest")"
  [ "$actual" = "$expected" ] \
    || die "checksum mismatch for $(basename "$dest"): expected $expected, got $actual"
}

# verify_musl_signature TARBALL SIGNATURE_URL: check the detached PGP
# signature of the musl tarball against the pinned key fingerprint.
# Skipped with a warning when gpg is missing (the sha256 pin still applies);
# CI runners have gpg, so releases are always signature-checked.
verify_musl_signature() {
  local tarball="$1" sig_url="$2" gnupg sig_file key_file
  if ! command -v gpg >/dev/null 2>&1; then
    log "WARNING: gpg not found, musl signature not verified (sha256 pin only)"
    return 0
  fi
  # A throw-away keyring: nothing is added to the user's own one.
  gnupg="$(mktemp -d)"
  chmod 700 "$gnupg"
  sig_file="$gnupg/musl.asc"
  key_file="$gnupg/musl.pub"
  curl --proto '=https' --tlsv1.2 -fsSL --retry 5 -o "$sig_file" "$sig_url"
  curl --proto '=https' --tlsv1.2 -fsSL --retry 5 -o "$key_file" "https://musl.libc.org/musl.pub"
  GNUPGHOME="$gnupg" gpg --batch --quiet --import "$key_file"
  # --status-fd gives a machine-readable VALIDSIG line that carries the
  # fingerprint of the *primary* key, which is what we pin.
  if ! GNUPGHOME="$gnupg" gpg --batch --status-fd 1 --verify "$sig_file" "$tarball" 2>/dev/null \
       | grep -q "VALIDSIG .* $MUSL_SIGNING_KEY_FPR\$"; then
    rm -rf "$gnupg"
    die "musl signature is not valid for key $MUSL_SIGNING_KEY_FPR"
  fi
  rm -rf "$gnupg"
  log "musl signature verified (key $MUSL_SIGNING_KEY_FPR)"
}

# FORBIDDEN_INSN: extended regex of the instructions the Geode LX800 and the
# oldest Celerons cannot execute: SSE/SSE2/AVX registers and moves, CMOV
# (absent from the original Pentium), x87 conditional moves (P6+), fences and
# fxsave. MMX/3DNow are not listed because the compiler never emits them for
# an i586 target. One definition, used by every audit of the repository.
FORBIDDEN_INSN='\b(xmm[0-9]+|ymm[0-9]+|zmm[0-9]+|cmov[a-z]+|fcmov[a-z]*|movaps|movups|movdqa|movdqu|movss|movsd|addsd|mulsd|cvtsi2sd|pxor|fxsave|fxrstor|sfence|lfence|mfence)\b'
export FORBIDDEN_INSN

# count_forbidden OBJDUMP FILE...: print how many forbidden instructions the
# disassembly of the given binaries/archives contains. Archives (.a) are
# disassembled member by member by llvm-objdump. A disassembler failure must
# not read as "0 hits" (a silent audit is worse than none), hence the explicit
# error propagation through the temporary file.
count_forbidden() {
  local objdump="$1" tmp total=0 hits
  shift
  tmp="$(mktemp)"
  for f in "$@"; do
    "$objdump" -d --no-show-raw-insn "$f" > "$tmp" 2>/dev/null \
      || { rm -f "$tmp"; die "llvm-objdump failed on $f"; }
    # An empty disassembly of a non-empty object means a broken audit.
    [ -s "$tmp" ] || { rm -f "$tmp"; die "empty disassembly for $f"; }
    hits="$(grep -c -E "$FORBIDDEN_INSN" "$tmp" || true)"
    total=$((total + hits))
  done
  rm -f "$tmp"
  echo "$total"
}
