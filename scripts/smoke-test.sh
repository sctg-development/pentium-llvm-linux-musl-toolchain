#!/usr/bin/env bash
# Smoke-test an *extracted* toolchain bundle.
#
# Usage: scripts/smoke-test.sh BUNDLE_DIR
#
# CI runs this on the archive after extracting it to a different directory
# than the one it was built in: that is the cheapest proof that the bundle is
# relocatable and complete (nothing is silently picked up from the runner's
# own compilers, because the checks assert *which* binaries run).
#
# The decisive checks are 4 and 5: the binaries produced from C and C++ must be
# static 32-bit x86 ELFs AND must not contain a single SSE/SSE2/CMOV
# instruction, since the AMD Geode LX800 and the oldest Celerons would die with
# an "illegal instruction" in the field. The audit covers the code that the
# bundle links INTO every program (libc.a, libc++, compiler-rt) as well, and
# is validated by a positive control.
#
# Everything is offline: the test programs have no dependency.

set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
load_versions

[ $# -eq 1 ] || die "usage: $0 BUNDLE_DIR"
BUNDLE="$(cd "$1" && pwd)"
HOST="$(detect_host)"
EXE="$(exe_suffix "$HOST")"
T="$TARGET_TRIPLE"
TMP="$(mktemp -d)"
# Clean the scratch directory whatever the outcome; the bundle is never
# modified by this script.
trap 'rm -rf "$TMP"' EXIT

# --- 1. Integrity ------------------------------------------------------------
# Every file of the bundle must match SHA256SUMS (written at assembly time).
log "verifying SHA256SUMS"
if command -v sha256sum >/dev/null 2>&1; then
  (cd "$BUNDLE" && sha256sum -c --quiet SHA256SUMS)
else
  (cd "$BUNDLE" && shasum -a 256 -c --quiet SHA256SUMS)
fi

# --- 2. Activation and compiler identity ----------------------------------------
# shellcheck source=../env/env.sh
. "$BUNDLE/env.sh"
[ "$PENTIUM_LLVM_ROOT" = "$BUNDLE" ] || die "env.sh resolved the wrong root"
[ "$PENTIUM_TARGET" = "$TARGET_TRIPLE" ] || die "env.sh targets $PENTIUM_TARGET, pins say $TARGET_TRIPLE"

# `command -v` must point into the bundle, otherwise a system clang would make
# every following check meaningless.
for tool in clang "$T-clang" "$T-clang++" ld.lld llvm-ar "$T-ar" llvm-objdump llvm-readobj; do
  found="$(command -v "$tool" || true)"
  case "$found" in
    "$BUNDLE"/*) ;;
    *) die "$tool resolves to '${found:-nothing}', not inside the bundle" ;;
  esac
done

log "checking compiler identity"
version_line="$("$T-clang" --version | tr -d '\r' | head -n 1)"
log "$version_line"
case "$version_line" in
  *"clang version $LLVM_VERSION"*) ;;
  *) die "unexpected compiler version (pinned: $LLVM_VERSION)" ;;
esac
# The wrapper must carry its configuration: target and sysroot come from the
# .cfg file, not from this script. `--version` reports both the effective
# target and the configuration file that was loaded.
wrapper_info="$("$T-clang" --version | tr -d '\r')"
echo "$wrapper_info" | grep -q "^Target: $T" || die "the wrapper does not select $T"
echo "$wrapper_info" | grep -q "^Configuration file: .*$T-clang.cfg" \
  || die "the wrapper did not load its .cfg file"

OBJDUMP="$(native_path "$BUNDLE/bin/llvm-objdump$EXE")"
READOBJ="$(native_path "$BUNDLE/bin/llvm-readobj$EXE")"

# check_static_i386 FILE: the result must be a static 32-bit x86 ELF.
check_static_i386() {
  local headers
  headers="$("$READOBJ" --file-headers --program-headers "$(native_path "$1")" | tr -d '\r')"
  echo "$headers" | grep -q 'Class: 32-bit' || die "$1 is not a 32-bit ELF"
  echo "$headers" | grep -q 'Machine: EM_386' || die "$1 is not an x86 (EM_386) ELF"
  # A PT_INTERP header would mean a dynamic loader is needed on the device.
  if echo "$headers" | grep -q 'PT_INTERP'; then die "$1 is dynamically linked"; fi
}

# --- 3. Compile and link C and C++ with the bare wrappers -----------------------
# No --target, --sysroot or -static flag anywhere: the .cfg files provide them.
log "compiling and linking the C and C++ programs"
cp "$REPO_ROOT/smoke-test/hello.c" "$REPO_ROOT/smoke-test/hello.cpp" "$TMP/"
(
  cd "$TMP"
  "$T-clang" -O2 -Wall -Werror -o hello-c hello.c -lm
  "$T-clang++" -O2 -std=c++20 -Wall -Werror -o hello-cpp hello.cpp
)
# The target is Linux: clang writes exactly the -o name, even on Windows hosts
# (no ".exe" is added to an ELF).
C_BIN="$TMP/hello-c"
CPP_BIN="$TMP/hello-cpp"
[ -f "$C_BIN" ] || die "the C program was not produced"
[ -f "$CPP_BIN" ] || die "the C++ program was not produced"

# --- 4. The binaries must be static 32-bit x86 ELFs -----------------------------
log "checking the ELF headers"
check_static_i386 "$C_BIN"
check_static_i386 "$CPP_BIN"

# --- 5. No instruction the Geode LX800 / old Celeron cannot execute -------------
log "auditing the instruction set of the programs (no SSE/SSE2/CMOV allowed)"
hits="$(count_forbidden "$OBJDUMP" "$C_BIN" "$CPP_BIN")"
[ "$hits" -eq 0 ] || die "$hits forbidden (SSE/CMOV) instructions in the test programs"

# The programs only contain the library code they pull in; audit the libraries
# themselves as well, so that code a user program links later is covered.
log "auditing the shipped libraries"
SYSROOT_LIB="$BUNDLE/sysroot/$T/usr/lib"
RT_LIB="$BUNDLE/lib/$T"
BUILTINS="$BUNDLE/lib/clang/$LLVM_MAJOR/lib/$T/libclang_rt.builtins.a"
for lib in "$SYSROOT_LIB/libc.a" "$RT_LIB/libc++.a" "$RT_LIB/libunwind.a" "$BUILTINS"; do
  [ -f "$lib" ] || die "library missing from the bundle: $lib"
done
lib_hits="$(count_forbidden "$OBJDUMP" \
  "$(native_path "$SYSROOT_LIB/libc.a")" "$(native_path "$RT_LIB/libc++.a")" \
  "$(native_path "$RT_LIB/libunwind.a")" "$(native_path "$BUILTINS")")"
[ "$lib_hits" -eq 0 ] || die "$lib_hits forbidden (SSE/CMOV) instructions in the shipped libraries"

# Positive control: the same audit MUST flag code compiled for a Pentium 4.
# Without this, a broken pattern or a disassembler failing silently would
# report "0 hits" forever and the audit would give a false sense of safety.
(cd "$TMP" && "$T-clang" -O2 -march=pentium4 -o control hello.c -lm)
control_hits="$(count_forbidden "$OBJDUMP" "$TMP/control")"
[ "$control_hits" -gt 0 ] || die "audit control failed: a pentium4 build shows no SSE, the audit is blind"
log "instruction audit passed (0 hits; control build: $control_hits hits)"

# --- 6. Build-system integration ----------------------------------------------
# CMake must work with the toolchain file shipped in share/.
if command -v cmake >/dev/null 2>&1; then
  log "configuring a CMake project with share/toolchain.cmake"
  mkdir -p "$TMP/cm"
  printf 'cmake_minimum_required(VERSION 3.20)\nproject(cm C)\nadd_executable(cm hello.c)\ntarget_link_libraries(cm m)\n' \
    > "$TMP/cm/CMakeLists.txt"
  cp "$REPO_ROOT/smoke-test/hello.c" "$TMP/cm/"
  # Without an explicit generator CMake picks Visual Studio on Windows, which
  # cannot drive a Linux cross compiler. Ninja is used whenever it exists (it
  # is on every CI runner); otherwise the platform default (Unix Makefiles on
  # macOS/Linux) works. The output is kept so that a failure is diagnosable:
  # a swallowed CMake log made the first Windows failure impossible to read.
  generator=()
  if command -v ninja >/dev/null 2>&1; then generator=(-G Ninja); fi
  cmake "${generator[@]}" -S "$(native_path "$TMP/cm")" -B "$(native_path "$TMP/cm/build")" \
    -DCMAKE_TOOLCHAIN_FILE="$(native_path "$PENTIUM_CMAKE_TOOLCHAIN_FILE")" >"$TMP/cmake-configure.log" 2>&1 \
    || { cat "$TMP/cmake-configure.log"; die "CMake configuration failed"; }
  cmake --build "$(native_path "$TMP/cm/build")" >"$TMP/cmake-build.log" 2>&1 \
    || { cat "$TMP/cmake-build.log"; die "CMake build failed"; }
  check_static_i386 "$TMP/cm/build/cm"
else
  log "cmake not found, CMake integration check skipped"
fi

# --- 7. Run the binaries where the host can execute i586 code -------------------
# A static i386 binary runs on x86_64 Linux through the kernel's 32-bit compat
# layer; every other host (macOS, Windows, arm64 Linux) cannot, which is not a
# failure of the bundle. Exit status 126/127 means "the kernel refused to start
# it" (no IA32 emulation): reported, not fatal. Any other failure comes from the
# programs' own checks.
if [ "$(uname -s)/$(uname -m)" = "Linux/x86_64" ]; then
  for pair in "$C_BIN:smoke-c ok" "$CPP_BIN:smoke-cpp ok"; do
    bin="${pair%%:*}"
    expected="${pair#*:}"
    log "running $(basename "$bin") natively"
    set +e
    output="$("$bin" 2>&1)"
    status=$?
    set -e
    if [ "$status" -eq 126 ] || [ "$status" -eq 127 ]; then
      log "WARNING: this kernel cannot execute 32-bit binaries; run skipped"
      break
    fi
    [ "$status" -eq 0 ] || die "$(basename "$bin") failed (exit $status): $output"
    [ "$output" = "$expected" ] || die "unexpected output: $output"
  done
else
  log "host cannot execute i586 binaries; run skipped"
fi

log "smoke test passed for $PENTIUM_LLVM_VERSION on $HOST"
