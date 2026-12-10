# The "deploy" target: installs addon DLLs into <GW2_DIR>\addons\ (plan step 0.6).
#
# Deploying is never part of a normal build. Run it explicitly:
#   cmake --build --preset <preset> --target deploy      or      .\scripts\build.ps1 -Preset <preset> -Deploy
#
# <GW2_DIR> (the game folder) comes from, in this order:
#   1. the GW2_DIR cache variable: set it in your git-ignored CMakeUserPresets.json
#      (copy cmake/CMakeUserPresets.example.json), or pass -DGW2_DIR=... when configuring;
#   2. the GW2_DIR environment variable, read when the deploy target runs.
# Never put the path in a tracked file.

include_guard(GLOBAL)

set(GW2_DIR "" CACHE PATH
    "Guild Wars 2 folder for the deploy target. Set it in CMakeUserPresets.json, never in a tracked file.")

set(BW_DEPLOY_SCRIPT "${CMAKE_CURRENT_LIST_DIR}/DeployAddon.cmake")

# One "deploy" target that runs every deploy_<target> registered below.
add_custom_target(deploy)

# bw_add_deploy_target(<target>): adds deploy_<target>, which builds <target> and installs its DLL safely
# (hot-reload friendly, works while the game runs; see DeployAddon.cmake), and hooks it into "deploy".
function(bw_add_deploy_target target)
    # Forward slashes: a Windows path ending in "\" would escape the closing quote on the command line.
    file(TO_CMAKE_PATH "${GW2_DIR}" gw2_dir)

    add_custom_target(deploy_${target}
        COMMAND "${CMAKE_COMMAND}"
            "-DBW_DLL=$<TARGET_FILE:${target}>"
            "-DBW_GW2_DIR=${gw2_dir}"
            -P "${BW_DEPLOY_SCRIPT}"
        COMMENT "Deploying ${target}"
        USES_TERMINAL
        VERBATIM)
    add_dependencies(deploy_${target} ${target})
    add_dependencies(deploy deploy_${target})
endfunction()
