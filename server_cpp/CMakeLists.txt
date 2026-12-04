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

# ═══════════════════════════════════════════════
# FPPX 单元测试（可选：-DFFMPEGPP_BUILD_TESTS=ON 后 ctest）
# ═══════════════════════════════════════════════
option(FFMPEGPP_BUILD_TESTS "Build fppx unit tests" OFF)
if(FFMPEGPP_BUILD_TESTS)
    enable_testing()
    add_executable(plugin_ffmpeg_test tests/plugin_ffmpeg_test.cpp src/plugin_ffmpeg.cpp)
    target_include_directories(plugin_ffmpeg_test PRIVATE src include)
    target_link_libraries(plugin_ffmpeg_test PRIVATE ffmpegpp)
    add_test(NAME plugin_ffmpeg_test COMMAND plugin_ffmpeg_test)
    set_tests_properties(plugin_ffmpeg_test PROPERTIES TIMEOUT 20)
    add_executable(fppx_test
        tests/fppx_test.cpp
        src/fppx2.cpp
        src/fppx3.cpp
        src/fppx3_cbor.cpp
        src/fppx_crypto.cpp
        src/fppx_validate.cpp
        src/fppx_legacy.cpp
        src/fppx_gzip.cpp
        src/node_registry.cpp
        ${MINIZ_SOURCES}
    )
    target_include_directories(fppx_test PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/include
        ${CMAKE_CURRENT_SOURCE_DIR}/src
    )
    if(WIN32)
        target_link_libraries(fppx_test PRIVATE bcrypt)
    endif()
    if(MSVC)
        target_compile_options(fppx_test PRIVATE /W3 /utf-8)
    else()
        target_compile_options(fppx_test PRIVATE -Wall)
    endif()
    add_test(NAME fppx_test COMMAND fppx_test)
    add_executable(fppx_import_memory_test
        tests/fppx_import_memory_test.cpp
        src/fppx2.cpp
        src/fppx3.cpp
        src/fppx3_cbor.cpp
        src/fppx_crypto.cpp
        src/fppx_validate.cpp
        src/fppx_legacy.cpp
        src/fppx_gzip.cpp
        src/node_registry.cpp
        ${MINIZ_SOURCES}
    )
    target_include_directories(fppx_import_memory_test PRIVATE src include)
    if(WIN32)
        target_link_libraries(fppx_import_memory_test PRIVATE bcrypt)
    elseif(NOT ANDROID)
        target_link_libraries(fppx_import_memory_test PRIVATE pthread)
    endif()
    if(MSVC)
        target_compile_options(fppx_import_memory_test PRIVATE /W3 /utf-8)
    else()
        target_compile_options(fppx_import_memory_test PRIVATE -Wall)
    endif()
    add_test(NAME fppx_import_memory_test COMMAND fppx_import_memory_test)
    set_tests_properties(fppx_import_memory_test PROPERTIES TIMEOUT 60)
    set(FPPX3_TEST_SOURCES src/fppx2.cpp src/fppx3.cpp src/fppx3_cbor.cpp
        src/fppx_crypto.cpp src/fppx_validate.cpp src/fppx_legacy.cpp
        src/fppx_gzip.cpp src/node_registry.cpp ${MINIZ_SOURCES})
    foreach(FPPX3_TEST IN ITEMS fppx3_test fppx3_adversarial_test)
        if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/${FPPX3_TEST}.cpp")
            add_executable(${FPPX3_TEST} tests/${FPPX3_TEST}.cpp ${FPPX3_TEST_SOURCES})
            target_include_directories(${FPPX3_TEST} PRIVATE src include)
            if(WIN32)
                target_link_libraries(${FPPX3_TEST} PRIVATE bcrypt)
            elseif(NOT ANDROID)
                target_link_libraries(${FPPX3_TEST} PRIVATE pthread)
            endif()
            if(MSVC)
                target_compile_options(${FPPX3_TEST} PRIVATE /W3 /utf-8)
            else()
                target_compile_options(${FPPX3_TEST} PRIVATE -Wall)
            endif()
            add_test(NAME ${FPPX3_TEST} COMMAND ${FPPX3_TEST})
            set_tests_properties(${FPPX3_TEST} PROPERTIES TIMEOUT 120)
        endif()
    endforeach()
    if(TARGET fppx3_adversarial_test)
        # The adversarial suite loads checked-in documentation fixtures at runtime.
        set_tests_properties(fppx3_adversarial_test PROPERTIES
            WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/..")
    endif()
    add_executable(plugin_graph_validation_test tests/plugin_graph_validation_test.cpp
        src/fppx_validate.cpp src/node_registry.cpp)
    target_include_directories(plugin_graph_validation_test PRIVATE src include)
    if(UNIX AND NOT ANDROID)
        target_link_libraries(plugin_graph_validation_test PRIVATE pthread)
    endif()
    add_test(NAME plugin_graph_validation_test COMMAND plugin_graph_validation_test)
    set_tests_properties(plugin_graph_validation_test PROPERTIES TIMEOUT 20)
    if(FFMPEGPP_ENABLE_PLUGINS)
        add_executable(wamr_static_link_test tests/wamr_static_link_test.cpp)
        target_include_directories(wamr_static_link_test PRIVATE src)
        target_link_libraries(wamr_static_link_test PRIVATE ffmpegpp_wamr_runtime)
        add_test(NAME wamr_static_link_test COMMAND wamr_static_link_test)
        set_tests_properties(wamr_static_link_test PROPERTIES TIMEOUT 10)
        add_executable(plugin_runtime_test tests/plugin_runtime_test.cpp)
        target_include_directories(plugin_runtime_test PRIVATE src include)
        target_link_libraries(plugin_runtime_test PRIVATE ffmpegpp)
        add_test(NAME plugin_runtime_test COMMAND plugin_runtime_test
            "${CMAKE_CURRENT_SOURCE_DIR}/../docs/public/examples/plugin-demo.wasm"
            "${CMAKE_CURRENT_SOURCE_DIR}/../docs/public/examples/plugin-fixtures/selftest.json")
        set_tests_properties(plugin_runtime_test PROPERTIES TIMEOUT 30)
        if(FFMPEGPP_ENABLE_SANITIZERS)
            # WAMR compares a local address with the real pthread stack boundary.
            # ASan's fake stack cannot satisfy that guard; retain normal ASan and
            # UBSan alignment checks while keeping this test on the real stack.
            set_tests_properties(plugin_runtime_test PROPERTIES
                ENVIRONMENT "ASAN_OPTIONS=detect_leaks=1:detect_stack_use_after_return=0")
        endif()
    endif()
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
    if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
        add_test(NAME preview_child_test COMMAND ${Python3_EXECUTABLE}
            "${CMAKE_CURRENT_SOURCE_DIR}/tests/preview_child_test.py" -v)
        set_tests_properties(preview_child_test PROPERTIES TIMEOUT 45)
        if(NOT FFMPEGPP_ENABLE_SANITIZERS)
            add_test(NAME import_memory_abi_test COMMAND ${Python3_EXECUTABLE}
                "${CMAKE_CURRENT_SOURCE_DIR}/tests/import_memory_abi_test.py"
                $<TARGET_FILE:ffmpegpp> --output "${CMAKE_CURRENT_BINARY_DIR}/import-memory-abi")
            set_tests_properties(import_memory_abi_test PROPERTIES TIMEOUT 180)
        endif()
    endif()
    find_program(FFMPEGPP_TEST_FFMPEG ffmpeg)
    find_program(FFMPEGPP_TEST_FFPROBE ffprobe)
    # Like import_memory_abi_test, this ctypes host cannot load an ASan library.
    # Keep real-media coverage in normal builds and native checks under ASan.
    if(FFMPEGPP_TEST_FFMPEG AND FFMPEGPP_TEST_FFPROBE AND NOT FFMPEGPP_ENABLE_SANITIZERS)
        add_test(NAME media_compress_test
            COMMAND ${Python3_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/tests/media_compress_test.py
                $<TARGET_FILE:ffmpegpp> ${FFMPEGPP_TEST_FFMPEG} ${FFMPEGPP_TEST_FFPROBE})
        set_tests_properties(media_compress_test PROPERTIES TIMEOUT 180)
    endif()
    add_test(
        NAME generate_fppx_fixtures
        COMMAND ${Python3_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/tests/gen_fixtures.py
    )
    set_tests_properties(generate_fppx_fixtures PROPERTIES
        FIXTURES_SETUP fppx_legacy_fixture
    )
    set_tests_properties(fppx_test PROPERTIES
        FIXTURES_REQUIRED fppx_legacy_fixture
    )
endif()
