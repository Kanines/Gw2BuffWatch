cmake_minimum_required(VERSION 3.25)

project(Gw2BuffWatch
    VERSION 0.1.0
    DESCRIPTION "Configurable boon/effect overlay addon for Guild Wars 2 (Nexus)"
    LANGUAGES C CXX)

# ---- Platform guard: Guild Wars 2 is a 64-bit Windows game; addons are MSVC x64 DLLs ---------
if(NOT WIN32 OR NOT MSVC)
    message(FATAL_ERROR "GW2BuffWatch builds only with MSVC on Windows.")
endif()
if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
    message(FATAL_ERROR "A 64-bit (x64) build is required.")
endif()

# ---- Global settings -------------------------------------------------------------------------
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
# Static CRT (/MT, /MTd): the DLLs don't depend on a matching VC++ redistributable.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
# compile_commands.json for editors/tools (git-ignored).
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
# Collect all binaries of a build in one place: build/<preset>/bin.
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/lib")

list(APPEND CMAKE_MODULE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/cmake")
include(BwTargetDefaults)
include(Dependencies)
include(Deploy)   # "deploy" target, run explicitly, never part of a normal build

# ---- Modules (see docs/03-implementation-plan.md, section 4) -------------------------------
# The addon may only depend on src/shared, never on the reader (enforced by not linking it).
option(BW_BUILD_ADDON   "Build the overlay addon (gw2buffwatch.dll)"            ON)
option(BW_BUILD_READER  "Build the memory reader (gw2bw_reader.dll), Phase 4"   OFF)
option(BW_BUILD_LAB     "Build the research addon (gw2bw_lab.dll), Phase 2"     OFF)
option(BW_BUILD_SIGTEST "Build the offline signature tester, Phase 2"           OFF)

function(bw_add_module enabled dir)
    if(NOT ${enabled})
        return()
    endif()
    if(NOT EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/${dir}/CMakeLists.txt")
        message(FATAL_ERROR "${enabled} is ON, but ${dir} has no CMakeLists.txt yet (not implemented).")
    endif()
    add_subdirectory("${dir}")
endfunction()

add_subdirectory(third_party)

bw_add_module(BW_BUILD_ADDON   src/addon)
bw_add_module(BW_BUILD_READER  src/reader)
bw_add_module(BW_BUILD_LAB     src/lab)
bw_add_module(BW_BUILD_SIGTEST src/sigtest)
