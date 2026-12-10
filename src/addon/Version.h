// Addon version. The numbers come from project() in the top-level CMakeLists.txt, passed in as compile
// definitions by src/addon/CMakeLists.txt.
#pragma once

#if !defined(BW_VERSION_MAJOR) || !defined(BW_VERSION_MINOR) || !defined(BW_VERSION_PATCH)
#error "BW_VERSION_* must be defined by the build (see src/addon/CMakeLists.txt)"
#endif

#define BW_STRINGIFY_IMPL(x) #x
#define BW_STRINGIFY(x)      BW_STRINGIFY_IMPL(x)

// "MAJOR.MINOR.PATCH", e.g. "0.1.0".
#define BW_VERSION_STRING BW_STRINGIFY(BW_VERSION_MAJOR) "." BW_STRINGIFY(BW_VERSION_MINOR) "." BW_STRINGIFY(BW_VERSION_PATCH)
