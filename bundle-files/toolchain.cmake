# CMake toolchain file for cross-compiling to the legacy gen2/gen3 hardware.
#
# Usage:  cmake -DCMAKE_TOOLCHAIN_FILE=<bundle>/share/toolchain.cmake ...
#
# The compilers are the target-named wrappers, which load their own .cfg file
# (target, sysroot, runtimes), so nothing else has to be configured here.

# Declaring Linux (not the host OS) is what makes CMake treat this as a
# cross compilation: host-only features are disabled and try_run() no longer
# executes the freshly built i586 programs on the build machine.
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR i586)

# The bundle root is one level above this file; ABSOLUTE resolves the "..".
get_filename_component(_pentium_root "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
set(_pentium_bin "${_pentium_root}/bin")
set(_pentium_triple "i586-unknown-linux-musl")

# CMake needs the real file name on Windows, where executables end in .exe.
if(CMAKE_HOST_WIN32)
  set(_pentium_exe ".exe")
else()
  set(_pentium_exe "")
endif()

set(CMAKE_C_COMPILER   "${_pentium_bin}/${_pentium_triple}-clang${_pentium_exe}")
set(CMAKE_CXX_COMPILER "${_pentium_bin}/${_pentium_triple}-clang++${_pentium_exe}")
set(CMAKE_AR           "${_pentium_bin}/${_pentium_triple}-ar${_pentium_exe}" CACHE FILEPATH "")
set(CMAKE_RANLIB       "${_pentium_bin}/${_pentium_triple}-ranlib${_pentium_exe}" CACHE FILEPATH "")
set(CMAKE_STRIP        "${_pentium_bin}/${_pentium_triple}-strip${_pentium_exe}" CACHE FILEPATH "")

# Libraries and headers come from the sysroot only, never from the build host;
# programs (code generators, protoc...) must still be found on the host.
set(CMAKE_FIND_ROOT_PATH "${_pentium_root}/sysroot/${_pentium_triple}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
