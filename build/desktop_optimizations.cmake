# Keep optimized release code and public runtime APIs while letting the linker
# discard unused sections. Debug and RelWithDebInfo retain their existing flags.
option(FFMPEGPP_OPTIMIZE_DESKTOP_RELEASE "Remove unused desktop release code and inline exports" ON)
if(FFMPEGPP_OPTIMIZE_DESKTOP_RELEASE)
    set(_ffmpegpp_release "$<OR:$<CONFIG:Release>,$<CONFIG:MinSizeRel>>")
    foreach(_target IN ITEMS
            ffmpegpp_qt ffmpegpp ffmpegpp_wamr_runtime
            ffmpegpp_app ffmpegpp_theme ffmpegpp_model ffmpegpp_commands
            ffmpegpp_backend ffmpegpp_persistence ffmpegpp_canvas ffmpegpp_logic
            ffmpegpp_ui_plugins ffmpegpp_library ffmpegpp_properties ffmpegpp_forms)
        if(NOT TARGET "${_target}")
            continue()
        endif()
        if(MSVC)
            target_compile_options(${_target} PRIVATE
                "$<${_ffmpegpp_release}:/Gy>" "$<${_ffmpegpp_release}:/Gw>")
        elseif(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang|AppleClang")
            target_compile_options(${_target} PRIVATE
                "$<${_ffmpegpp_release}:-ffunction-sections>"
                "$<${_ffmpegpp_release}:-fdata-sections>"
                "$<$<AND:${_ffmpegpp_release},$<COMPILE_LANGUAGE:CXX>>:-fvisibility-inlines-hidden>")
        endif()
        get_target_property(_type ${_target} TYPE)
        if(_type STREQUAL "EXECUTABLE" OR _type STREQUAL "SHARED_LIBRARY")
            if(MSVC)
                target_link_options(${_target} PRIVATE
                    "$<${_ffmpegpp_release}:/OPT:REF>" "$<${_ffmpegpp_release}:/OPT:ICF>")
            elseif(APPLE)
                target_link_options(${_target} PRIVATE "$<${_ffmpegpp_release}:-Wl,-dead_strip>")
            elseif(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
                target_link_options(${_target} PRIVATE "$<${_ffmpegpp_release}:-Wl,--gc-sections>")
            endif()
        endif()
    endforeach()
    unset(_ffmpegpp_release)
    unset(_target)
    unset(_type)
endif()
