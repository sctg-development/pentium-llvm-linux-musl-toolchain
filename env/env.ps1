# Activate the Pentium LLVM/musl toolchain in the current PowerShell session.
# Dot-source it so that the changes stay in your session:
#
#     . C:\tools\pentium-llvm-linux-musl-toolchain-X.Y.Z-x86_64-pc-windows-msvc\env.ps1
#
# Same contract as env.sh: bin\ is prepended to PATH (so a system clang or gcc
# cannot shadow the pinned compiler), the cc-rs / Cargo / CMake variables
# point at the i586-unknown-linux-musl wrappers, and the root, version, target
# and CMake toolchain file are exported.
# If script execution is blocked, run once:
#     Set-ExecutionPolicy -Scope CurrentUser RemoteSigned

$root = $PSScriptRoot
$env:PENTIUM_LLVM_ROOT = $root
$env:PENTIUM_LLVM_VERSION = (Get-Content -Raw (Join-Path $root 'VERSION')).Trim()
$env:PENTIUM_TARGET = 'i586-unknown-linux-musl'
$env:PENTIUM_CMAKE_TOOLCHAIN_FILE = (Join-Path $root 'share\toolchain.cmake')

$bin = Join-Path $root 'bin'
# Idempotence: only prepend when the directory is not already in PATH.
if (-not (($env:Path -split ';') -contains $bin)) {
    $env:Path = "$bin;$env:Path"
}

# cc-rs reads CC_<target, dashes to underscores>; Cargo reads
# CARGO_TARGET_<TARGET>_LINKER. See env.sh for why the linker is the clang wrapper.
$env:CC_i586_unknown_linux_musl = 'i586-unknown-linux-musl-clang'
$env:CXX_i586_unknown_linux_musl = 'i586-unknown-linux-musl-clang++'
$env:AR_i586_unknown_linux_musl = 'i586-unknown-linux-musl-ar'
$env:CARGO_TARGET_I586_UNKNOWN_LINUX_MUSL_LINKER = 'i586-unknown-linux-musl-clang'
