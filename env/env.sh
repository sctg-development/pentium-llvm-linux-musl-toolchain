# shellcheck shell=bash
# Activate the Pentium LLVM/musl toolchain in the current shell (bash or zsh;
# also Git Bash on Windows). Source it, do not execute it:
#
#     . /path/to/pentium-llvm-linux-musl-toolchain-X.Y.Z-<host>/env.sh
#
# What it does and why:
# * Prepends bin/ (clang, lld, llvm-*, and the i586-unknown-linux-musl-*
#   wrappers) to PATH. Prepending guarantees that a system clang or gcc
#   cannot shadow the pinned compiler.
# * Exports the variables that cc-rs (Rust build scripts), Cargo and CMake
#   read, so that `cargo build --target i586-unknown-linux-musl` compiles the
#   C/C++ parts of dependencies with this toolchain and links with it. This is
#   what lifts the "no C dependencies" limit of the pure-Rust toolchain.
# * Exports PENTIUM_LLVM_ROOT/VERSION/TARGET/CMAKE_TOOLCHAIN_FILE so that
#   build scripts and CI can assert which bundle they run with.
# * Idempotent: sourcing it twice does not duplicate PATH entries.

# Locate this file. BASH_SOURCE works in bash; zsh exposes the sourced file
# through the %x prompt escape. The zsh-only expansion is evaluated only when
# running under zsh, so bash never sees it at run time.
if [ -n "${BASH_VERSION:-}" ]; then
  _pentium_self="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
  # shellcheck disable=SC2296
  _pentium_self="${(%):-%x}"
else
  _pentium_self="${PENTIUM_LLVM_ROOT:-.}/env.sh"
fi

PENTIUM_LLVM_ROOT="$(cd "$(dirname "$_pentium_self")" && pwd)"
PENTIUM_LLVM_VERSION="$(cat "$PENTIUM_LLVM_ROOT/VERSION")"
PENTIUM_TARGET="i586-unknown-linux-musl"
PENTIUM_CMAKE_TOOLCHAIN_FILE="$PENTIUM_LLVM_ROOT/share/toolchain.cmake"
export PENTIUM_LLVM_ROOT PENTIUM_LLVM_VERSION PENTIUM_TARGET PENTIUM_CMAKE_TOOLCHAIN_FILE

case ":$PATH:" in
  *":$PENTIUM_LLVM_ROOT/bin:"*) ;;
  *) PATH="$PENTIUM_LLVM_ROOT/bin:$PATH" ;;
esac
export PATH

# cc-rs looks for CC_<target with dashes as underscores>; Cargo for
# CARGO_TARGET_<TARGET>_LINKER (upper case). Setting the linker to the clang
# wrapper makes Rust link through clang + lld + this musl, so C and Rust
# objects share one libc (the Rust self-contained musl is not used).
export CC_i586_unknown_linux_musl=i586-unknown-linux-musl-clang
export CXX_i586_unknown_linux_musl=i586-unknown-linux-musl-clang++
export AR_i586_unknown_linux_musl=i586-unknown-linux-musl-ar
export CARGO_TARGET_I586_UNKNOWN_LINUX_MUSL_LINKER=i586-unknown-linux-musl-clang

unset _pentium_self
