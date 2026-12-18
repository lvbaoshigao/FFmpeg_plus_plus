cmake_minimum_required(VERSION 3.20)
# C 语言用于 vendored miniz 与可选的 WAMR 插件解释器
project(ffmpegpp_server LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

option(FFMPEGPP_ENABLE_SANITIZERS "Enable address, undefined behavior, and leak checks" OFF)
if(FFMPEGPP_ENABLE_SANITIZERS)
    if(MSVC OR NOT CMAKE_CXX_COMPILER_ID MATCHES "Clang|GNU")
        message(FATAL_ERROR "FFMPEGPP_ENABLE_SANITIZERS requires Clang or GCC")
    endif()
    add_compile_options(-fsanitize=address,undefined -fno-omit-frame-pointer)
    add_link_options(-fsanitize=address,undefined)
endif()

# 避免 Windows.h 的 min/max 宏冲突
if(WIN32)
    add_definitions(-DNOMINMAX)
endif()

# 共享源文件列表（两个目标共用）
set(SHARED_SOURCES
    src/handlers.cpp
    src/media_compress.cpp
    src/json_io.cpp
    src/message_queues.cpp
    src/subprocess.cpp
    src/probe.cpp
    src/transcoder.cpp
    src/transcoder_pixfmt.cpp
    src/subtitle.cpp
    src/installer.cpp
    src/audit.cpp
    src/ffmpeg_features.cpp
    src/fppx2.cpp
    src/fppx3.cpp
    src/fppx3_cbor.cpp
    src/fppx_crypto.cpp
    src/fppx_validate.cpp
    src/fppx_legacy.cpp
    src/fppx_gzip.cpp
    src/node_registry.cpp
    src/plugin_runtime.cpp
    src/plugin_ffmpeg.cpp
    src/plugin_analysis.cpp
)

# vendored miniz（纯 C，仅 gzip 用的 tinfl/tdefl；zip 归档 API 不参与编译）
set(MINIZ_SOURCES
    include/miniz/miniz.c
    include/miniz/miniz_tinfl.c
    include/miniz/miniz_tdef.c
)

# ═══════════════════════════════════════════════
# 共享库目标（主要部署方式）
# ═══════════════════════════════════════════════
add_library(ffmpegpp SHARED
    src/dll_main.cpp
    ${SHARED_SOURCES}
    ${MINIZ_SOURCES}
)

# The same UTF-8 bridge can also be exercised by JVM integration tests on Linux.
option(FFMPEGPP_HOST_JNI "Build JNI adapter for host integration tests" OFF)
if(ANDROID OR FFMPEGPP_HOST_JNI)
    target_sources(ffmpegpp PRIVATE src/android_jni.cpp)
    if(NOT ANDROID)
        find_package(JNI REQUIRED COMPONENTS JVM)
        target_include_directories(ffmpegpp PRIVATE ${JNI_INCLUDE_DIRS})
    endif()
endif()

target_include_directories(ffmpegpp PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/include
    ${CMAKE_CURRENT_SOURCE_DIR}/src
)

target_compile_definitions(ffmpegpp PRIVATE
    FFMPEGPP_BUILDING_DLL
)

option(FFMPEGPP_ENABLE_PLUGINS "Embed bounded WAMR plugin interpreter" ON)
if(FFMPEGPP_ENABLE_PLUGINS)
    add_subdirectory(runtime)
    target_link_libraries(ffmpegpp PRIVATE ffmpegpp_wamr_runtime)
    target_compile_definitions(ffmpegpp PRIVATE FFMPEGPP_ENABLE_PLUGINS=1)
else()
    target_compile_definitions(ffmpegpp PRIVATE FFMPEGPP_ENABLE_PLUGINS=0)
endif()

if(WIN32)
    target_link_libraries(ffmpegpp PRIVATE kernel32 user32 bcrypt)
elseif(APPLE)
    target_link_libraries(ffmpegpp PRIVATE pthread)
    target_compile_options(ffmpegpp PRIVATE -fvisibility=hidden)
    set_target_properties(ffmpegpp PROPERTIES
        POSITION_INDEPENDENT_CODE ON
        MACOSX_RPATH ON
        INSTALL_RPATH "@loader_path"
    )
else()
    # Android (bionic) 无 libpthread：pthread 并入 libc，无需（也无法）链接 -lpthread
    if(NOT ANDROID)
        target_link_libraries(ffmpegpp PRIVATE pthread)
    endif()
    target_compile_options(ffmpegpp PRIVATE -fvisibility=hidden)
    # Some vendored C sources do not emit .note.GNU-stack. Do not make the
    # shipped FFI library request an executable process stack: hardened Linux
    # loaders reject that dlopen even though the symbols and ABI are valid.
    if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
        target_link_options(ffmpegpp PRIVATE "-Wl,-z,noexecstack")
    endif()
    set_target_properties(ffmpegpp PROPERTIES POSITION_INDEPENDENT_CODE ON)
endif()

if(MSVC)
    target_compile_options(ffmpegpp PRIVATE /O2 /W3 /utf-8 /MP12)
else()
    target_compile_options(ffmpegpp PRIVATE -O2 -Wall)
endif()

if(WIN32)
    set_target_properties(ffmpegpp PROPERTIES
        OUTPUT_NAME "ffmpegpp"
        PREFIX ""
    )
else()
    set_target_properties(ffmpegpp PROPERTIES
        OUTPUT_NAME "ffmpegpp"
    )
endif()

# Keep tests opt-in for Android builds that embed this subdirectory.
option(FFMPEGPP_BUILD_TESTS "Build backend regression tests" OFF)
if(FFMPEGPP_BUILD_TESTS)
    enable_testing()
    add_subdirectory(tests)
endif()
