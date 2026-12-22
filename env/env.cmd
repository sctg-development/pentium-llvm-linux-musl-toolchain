@echo off
rem Activate the Pentium LLVM/musl toolchain in the current cmd.exe window:
rem     call C:\path\to\the\bundle\env.cmd
rem
rem Same contract as env.sh / env.ps1: bin\ is prepended to PATH, the cc-rs /
rem Cargo / CMake variables point at the i586-unknown-linux-musl wrappers and
rem the root, version, target and CMake toolchain file are exported.
rem No setlocal on purpose: the variables must survive the end of the script.

rem %~dp0 is the directory of this script with a trailing backslash; strip it
rem so that the variable looks like the one exported by env.sh and env.ps1.
set "PENTIUM_LLVM_ROOT=%~dp0"
if "%PENTIUM_LLVM_ROOT:~-1%"=="\" set "PENTIUM_LLVM_ROOT=%PENTIUM_LLVM_ROOT:~0,-1%"
set /p PENTIUM_LLVM_VERSION=<"%PENTIUM_LLVM_ROOT%\VERSION"
set "PENTIUM_TARGET=i586-unknown-linux-musl"
set "PENTIUM_CMAKE_TOOLCHAIN_FILE=%PENTIUM_LLVM_ROOT%\share\toolchain.cmake"
set "PATH=%PENTIUM_LLVM_ROOT%\bin;%PATH%"
rem cc-rs reads CC_<target, dashes to underscores>; Cargo reads CARGO_TARGET_<TARGET>_LINKER.
set "CC_i586_unknown_linux_musl=i586-unknown-linux-musl-clang"
set "CXX_i586_unknown_linux_musl=i586-unknown-linux-musl-clang++"
set "AR_i586_unknown_linux_musl=i586-unknown-linux-musl-ar"
set "CARGO_TARGET_I586_UNKNOWN_LINUX_MUSL_LINKER=i586-unknown-linux-musl-clang"
