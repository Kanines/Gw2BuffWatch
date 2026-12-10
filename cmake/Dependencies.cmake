# Third-party libraries fetched at configure time.
#
# Every dependency is pinned by archive URL + SHA-256: CMake refuses a download whose hash
# does not match, so a moved tag or tampered archive breaks the build instead of slipping in.
# To bump a version, change URL and URL_HASH together (and update third_party/README.md).
#
# Nothing is downloaded until a module asks for it via the bw_use_*() macros below.

include_guard(GLOBAL)
include(FetchContent)

# Dear ImGui -- MUST match the ImGui Nexus is built with (stock 1.80, default imconfig.h).
FetchContent_Declare(imgui
    URL      https://github.com/ocornut/imgui/archive/refs/tags/v1.80.tar.gz
    URL_HASH SHA256=d7e4e1c7233409018437a646680316040e6977b9a635c02da93d172baad94ce9
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)

FetchContent_Declare(nlohmann_json
    URL      https://github.com/nlohmann/json/releases/download/v3.12.0/json.tar.xz
    URL_HASH SHA256=42f6e95cad6ec532fd372391373363b62a14af6d771056dbfc86160e6dfff7aa
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)

# Zycore is a git submodule of Zydis that GitHub source archives leave out, so it is pinned
# separately at the exact commit Zydis v4.1.1 references. SOURCE_SUBDIR points at a folder that
# does not exist, so FetchContent only downloads it; Zydis adds it via ZYAN_ZYCORE_PATH.
FetchContent_Declare(zycore
    URL      https://github.com/zyantific/zycore-c/archive/0b2432ced0884fd152b471d97ecf0258ff4d859f.tar.gz
    URL_HASH SHA256=698e4623e661db312eb9da327519f53f0a9dd7fbbfacf02159687bca62369467
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
    SOURCE_SUBDIR _download_only_)

FetchContent_Declare(zydis
    URL      https://github.com/zyantific/zydis/archive/refs/tags/v4.1.1.tar.gz
    URL_HASH SHA256=45c6d4d499a1cc80780f7834747c637509777c01dca1e98c5e7c0bfaccdb1514
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)

FetchContent_Declare(doctest
    URL      https://github.com/doctest/doctest/archive/refs/tags/v2.5.3.tar.gz
    URL_HASH SHA256=174ebc4e769928959614789c5b4e9c3d0a0f81a62bb608756b127bfebfb21331
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)

# ---- bw_use_imgui(): static library bw::imgui (core only, no backends -- Nexus renders) -------
macro(bw_use_imgui)
    if(NOT TARGET bw_imgui)
        FetchContent_MakeAvailable(imgui)
        add_library(bw_imgui STATIC
            "${imgui_SOURCE_DIR}/imgui.cpp"
            "${imgui_SOURCE_DIR}/imgui_draw.cpp"
            "${imgui_SOURCE_DIR}/imgui_tables.cpp"
            "${imgui_SOURCE_DIR}/imgui_widgets.cpp")
        # No IMGUI_* defines on purpose: struct layouts must match Nexus's stock build.
        target_include_directories(bw_imgui SYSTEM PUBLIC "${imgui_SOURCE_DIR}")
        add_library(bw::imgui ALIAS bw_imgui)
    endif()
endmacro()

# ---- bw_use_json(): nlohmann_json::nlohmann_json (header-only) ---------------------------------
macro(bw_use_json)
    if(NOT TARGET nlohmann_json::nlohmann_json)
        set(JSON_BuildTests OFF CACHE INTERNAL "")
        set(JSON_Install    OFF CACHE INTERNAL "")
        FetchContent_MakeAvailable(nlohmann_json)
    endif()
endmacro()

# ---- bw_use_zydis(): Zydis (static), for the reader / lab / sigtest (from Phase 2) -------------
macro(bw_use_zydis)
    if(NOT TARGET Zydis)
        FetchContent_MakeAvailable(zycore)
        set(ZYAN_ZYCORE_PATH       "${zycore_SOURCE_DIR}" CACHE PATH "" FORCE)
        set(ZYAN_SYSTEM_ZYCORE     OFF CACHE INTERNAL "")
        set(ZYDIS_BUILD_SHARED_LIB OFF CACHE INTERNAL "")
        set(ZYDIS_BUILD_TOOLS      OFF CACHE INTERNAL "")
        set(ZYDIS_BUILD_EXAMPLES   OFF CACHE INTERNAL "")
        set(ZYDIS_BUILD_TESTS      OFF CACHE INTERNAL "")
        set(ZYDIS_BUILD_DOXYGEN    OFF CACHE INTERNAL "")
        # Zydis/Zycore declare cmake_minimum_required(3.9); CMake 4 warns about (and will
        # eventually drop) compatibility below 3.10. Raise their minimum for this call only.
        set(_bw_saved_policy_min "${CMAKE_POLICY_VERSION_MINIMUM}")
        set(CMAKE_POLICY_VERSION_MINIMUM 3.10)
        FetchContent_MakeAvailable(zydis)
        set(CMAKE_POLICY_VERSION_MINIMUM "${_bw_saved_policy_min}")
        unset(_bw_saved_policy_min)
    endif()
endmacro()

# ---- bw_use_doctest(): doctest::doctest, for unit tests (from Phase 4) -------------------------
macro(bw_use_doctest)
    if(NOT TARGET doctest::doctest)
        set(DOCTEST_WITH_TESTS OFF CACHE INTERNAL "")
        set(DOCTEST_NO_INSTALL ON  CACHE INTERNAL "")
        FetchContent_MakeAvailable(doctest)
    endif()
endmacro()
