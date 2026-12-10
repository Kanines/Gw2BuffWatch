# Common compiler / linker settings for GW2BuffWatch's own targets (not third-party code).

include_guard(GLOBAL)

function(bw_target_defaults target)
    target_compile_features(${target} PRIVATE cxx_std_20)
    target_compile_options(${target} PRIVATE
        /W4             # high warning level
        /permissive-    # standards conformance
        /utf-8          # source and execution charset
        /Zc:__cplusplus # report the real __cplusplus value
        /EHsc)          # standard C++ exception model
    target_compile_definitions(${target} PRIVATE
        WIN32_LEAN_AND_MEAN
        NOMINMAX
        UNICODE
        _UNICODE)
    # Release-style builds: drop unreferenced code and fold identical functions.
    target_link_options(${target} PRIVATE
        $<$<NOT:$<CONFIG:Debug>>:/OPT:REF>
        $<$<NOT:$<CONFIG:Debug>>:/OPT:ICF>)
endfunction()
