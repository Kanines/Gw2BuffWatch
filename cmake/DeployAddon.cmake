# Installs one addon DLL into <GW2_DIR>\addons\. Safe while the game is running (plan steps 0.4 and 0.6).
# Run by the deploy_<target> targets (cmake/Deploy.cmake):
#   cmake -DBW_DLL=<built dll> -DBW_GW2_DIR=<game folder, or empty> -P DeployAddon.cmake
#
# Windows refuses to overwrite or delete a DLL that a process has loaded, but it allows renaming it. So:
#   1. copy the new DLL next to the installed one as <name>.dll.tmp   (Nexus ignores that extension)
#   2. rename the installed <name>.dll into addons\Nexus\Temp\         (allowed even while it is loaded)
#   3. rename <name>.dll.tmp to <name>.dll                             (Nexus sees a changed file and reloads it)
# Before that, old copies from earlier deploys are deleted; ones that are still loaded are left for next time.

cmake_minimum_required(VERSION 3.25)

function(bw_deploy_fail text)
    message(FATAL_ERROR "deploy: ${text}")
endfunction()

if(NOT EXISTS "${BW_DLL}")
    bw_deploy_fail("built DLL not found: ${BW_DLL}")
endif()

# ---- Find the game folder -----------------------------------------------------------------------
set(gw2_dir "${BW_GW2_DIR}")
set(gw2_dir_origin "GW2_DIR in CMakeUserPresets.json or -DGW2_DIR")
if(gw2_dir STREQUAL "")
    set(gw2_dir "$ENV{GW2_DIR}")
    set(gw2_dir_origin "GW2_DIR environment variable")
endif()
if(gw2_dir STREQUAL "")
    bw_deploy_fail("GW2_DIR is not set. Put it in CMakeUserPresets.json (copy cmake/CMakeUserPresets.example.json) "
                   "or set the GW2_DIR environment variable.")
endif()
if(gw2_dir MATCHES "[<>]")
    bw_deploy_fail("GW2_DIR is still the placeholder '${gw2_dir}' (${gw2_dir_origin}). Replace it with your game folder.")
endif()
file(TO_CMAKE_PATH "${gw2_dir}" gw2_dir)

# Sanity checks, so a wrong path never gets files written into it.
if(NOT EXISTS "${gw2_dir}/Gw2-64.exe")
    bw_deploy_fail("'${gw2_dir}' (${gw2_dir_origin}) has no Gw2-64.exe. GW2_DIR must be the game folder.")
endif()
set(addons_dir "${gw2_dir}/addons")
if(NOT IS_DIRECTORY "${addons_dir}")
    bw_deploy_fail("'${addons_dir}' does not exist. Is Nexus installed? It creates that folder when the game first starts.")
endif()

cmake_path(GET BW_DLL FILENAME dll_name)  # gw2buffwatch.dll
cmake_path(GET BW_DLL STEM dll_stem)      # gw2buffwatch
set(installed "${addons_dir}/${dll_name}")
set(staging   "${installed}.tmp")
set(old_dir   "${addons_dir}/Nexus/Temp")

# ---- Delete old copies from earlier deploys --------------------------------------------------------
# file(REMOVE) leaves a file that is still loaded in place without an error, which is what we want here.
file(GLOB old_copies "${old_dir}/${dll_stem}_*.dll.old")
foreach(old_copy IN LISTS old_copies)
    file(REMOVE "${old_copy}")
endforeach()

# ---- Nothing to do if this exact build is already installed --------------------------------------
if(EXISTS "${installed}")
    file(SHA256 "${BW_DLL}" new_hash)
    file(SHA256 "${installed}" installed_hash)
    if(new_hash STREQUAL installed_hash)
        message(STATUS "deploy: ${dll_name} is already up to date in ${addons_dir}")
        return()
    endif()
endif()

# ---- 1. Copy next to the installed DLL, under a name Nexus ignores --------------------------------
file(COPY_FILE "${BW_DLL}" "${staging}" RESULT result)
if(NOT result STREQUAL "0")
    bw_deploy_fail("could not copy to '${staging}': ${result}")
endif()

# ---- 2. Move the installed DLL out of the way (works even while Nexus has it loaded) --------------
if(EXISTS "${installed}")
    file(MAKE_DIRECTORY "${old_dir}")
    string(TIMESTAMP stamp "%Y%m%d-%H%M%S")
    string(RANDOM LENGTH 4 ALPHABET "0123456789abcdef" salt)
    set(old_copy "${old_dir}/${dll_stem}_${stamp}-${salt}.dll.old")
    file(RENAME "${installed}" "${old_copy}" RESULT result NO_REPLACE)
    if(NOT result STREQUAL "0")
        file(REMOVE "${staging}")
        bw_deploy_fail("could not move '${installed}' out of the way: ${result}")
    endif()
endif()

# ---- 3. Put the new DLL in place ------------------------------------------------------------------
file(RENAME "${staging}" "${installed}" RESULT result NO_REPLACE)
if(NOT result STREQUAL "0")
    if(DEFINED old_copy)
        file(RENAME "${old_copy}" "${installed}" RESULT ignored NO_REPLACE)  # put the previous build back
    endif()
    bw_deploy_fail("could not rename '${staging}' to '${installed}': ${result}")
endif()

if(DEFINED old_copy)
    message(STATUS "deploy: ${dll_name} updated in ${addons_dir}. If the game is running, Nexus reloads it now.")
else()
    message(STATUS "deploy: ${dll_name} installed in ${addons_dir}. "
                   "First time only: enable it in Nexus's addon list (Nexus remembers it after that).")
endif()
