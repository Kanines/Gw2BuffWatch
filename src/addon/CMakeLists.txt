# gw2buffwatch.dll -- the Nexus addon (overlay, rules, UI).
# Boundary rule: may depend on src/shared only, never on the reader module.

bw_use_imgui()
bw_use_json()   # not used yet; the config (plan step 5.3) needs it

add_library(gw2buffwatch SHARED
    main.cpp
    Version.h
    nexus/Host.cpp
    nexus/Host.h
    ui/DebugWindow.cpp
    ui/DebugWindow.h)

bw_target_defaults(gw2buffwatch)

# Includes are written relative to this folder, e.g. #include "nexus/Host.h".
target_include_directories(gw2buffwatch PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")

# The version shown in Nexus comes from project() in the top-level CMakeLists.txt.
target_compile_definitions(gw2buffwatch PRIVATE
    BW_VERSION_MAJOR=${Gw2BuffWatch_VERSION_MAJOR}
    BW_VERSION_MINOR=${Gw2BuffWatch_VERSION_MINOR}
    BW_VERSION_PATCH=${Gw2BuffWatch_VERSION_PATCH})

target_link_libraries(gw2buffwatch PRIVATE
    bw::nexus_api
    bw::mumble_api
    bw::imgui
    nlohmann_json::nlohmann_json)

# deploy_gw2buffwatch (also run by "deploy"): installs the DLL into <GW2_DIR>\addons\ (cmake/Deploy.cmake).
bw_add_deploy_target(gw2buffwatch)
