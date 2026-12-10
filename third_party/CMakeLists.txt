# Header-only vendored APIs, exposed as INTERFACE targets.
# SYSTEM include directories keep third-party warnings out of our builds.

add_library(bw_nexus_api INTERFACE)
target_include_directories(bw_nexus_api SYSTEM INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/nexus")
add_library(bw::nexus_api ALIAS bw_nexus_api)

add_library(bw_mumble_api INTERFACE)
target_include_directories(bw_mumble_api SYSTEM INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/mumble")
add_library(bw::mumble_api ALIAS bw_mumble_api)
