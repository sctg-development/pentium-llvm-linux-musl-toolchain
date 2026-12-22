@echo off
rem Run a command inside the Visual Studio x64 build environment (Windows only).
rem
rem Usage: scripts\with-msvc.cmd <command> [arguments...]
rem
rem Why this exists: LLVM must be built with MSVC's cl, which needs the
rem variables set by vcvars64.bat. Calling vcvars and the command in ONE cmd
rem process keeps the MSVC directories in front of PATH only for that command,
rem instead of exporting a rewritten PATH to every later step of the job (the
rem Windows PATH is huge and case-insensitive, which makes GITHUB_ENV
rem round-trips fragile).
rem vswhere ships with the Visual Studio installer and finds the newest
rem installation that has the C++ x64 tools, so a runner image moving from one
rem Visual Studio release to the next needs no change here.

setlocal
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSROOT=%%i"
if not defined VSROOT (
  echo ERROR: no Visual Studio with the C++ x64 tools found 1>&2
  exit /b 1
)
call "%VSROOT%\VC\Auxiliary\Build\vcvars64.bat" >nul
if errorlevel 1 exit /b 1
%*
exit /b %errorlevel%
