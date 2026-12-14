find_package(Threads REQUIRED)
find_program(FFMPEGPP_TEST_FFMPEG ffmpeg)
find_program(FFMPEGPP_TEST_FFPROBE ffprobe)
if(FFMPEGPP_TEST_FFMPEG AND FFMPEGPP_TEST_FFPROBE)
    add_executable(ffmpegpp_plugin_analysis_test
        plugin_analysis_test.cpp ../src/plugin_analysis.cpp ../src/plugin_ffmpeg.cpp ../src/subprocess.cpp)
    target_include_directories(ffmpegpp_plugin_analysis_test PRIVATE ../src ../include)
    target_compile_definitions(ffmpegpp_plugin_analysis_test PRIVATE
        FFMPEGPP_TEST_FFMPEG="${FFMPEGPP_TEST_FFMPEG}" FFMPEGPP_TEST_FFPROBE="${FFMPEGPP_TEST_FFPROBE}")
    target_link_libraries(ffmpegpp_plugin_analysis_test PRIVATE Threads::Threads)
    add_test(NAME backend_plugin_analysis COMMAND ffmpegpp_plugin_analysis_test)
    set_tests_properties(backend_plugin_analysis PROPERTIES TIMEOUT 120)
    find_package(Python3 COMPONENTS Interpreter QUIET)
    if(Python3_Interpreter_FOUND)
        add_test(NAME backend_plugin_ffmpeg_output
            COMMAND ${Python3_EXECUTABLE} -B ${CMAKE_CURRENT_SOURCE_DIR}/plugin_ffmpeg_output_test.py
                --library $<TARGET_FILE:ffmpegpp> --ffmpeg ${FFMPEGPP_TEST_FFMPEG} --ffprobe ${FFMPEGPP_TEST_FFPROBE})
        set_tests_properties(backend_plugin_ffmpeg_output PROPERTIES TIMEOUT 60)
    endif()
    if(Python3_Interpreter_FOUND AND FFMPEGPP_ENABLE_PLUGINS)
        add_test(NAME backend_plugin_analysis_ffi
            COMMAND ${Python3_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/plugin_media_analysis_e2e.py
                --library $<TARGET_FILE:ffmpegpp> --ffmpeg ${FFMPEGPP_TEST_FFMPEG} --ffprobe ${FFMPEGPP_TEST_FFPROBE})
        set_tests_properties(backend_plugin_analysis_ffi PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
    endif()
else()
    message(WARNING "FFmpeg/ffprobe unavailable: real plugin analysis tests are not registered")
endif()

add_executable(ffmpegpp_queue_json_test
    queue_json_test.cpp
    ../src/message_queues.cpp
    ../src/json_io.cpp
)
target_include_directories(ffmpegpp_queue_json_test PRIVATE ../src ../include)
target_link_libraries(ffmpegpp_queue_json_test PRIVATE Threads::Threads)
add_test(NAME backend_queue_json COMMAND ffmpegpp_queue_json_test)

add_executable(ffmpegpp_ffi_lifecycle_test ffi_lifecycle_test.cpp)
target_include_directories(ffmpegpp_ffi_lifecycle_test PRIVATE ../src ../include)
target_link_libraries(ffmpegpp_ffi_lifecycle_test PRIVATE ffmpegpp Threads::Threads)
add_test(NAME backend_ffi_lifecycle COMMAND ffmpegpp_ffi_lifecycle_test)

set_tests_properties(backend_queue_json backend_ffi_lifecycle PROPERTIES TIMEOUT 60)

if(UNIX)
    add_executable(ffmpegpp_process_resource_test process_resource_test.cpp ../src/subprocess.cpp)
    target_include_directories(ffmpegpp_process_resource_test PRIVATE ../src)
    target_link_libraries(ffmpegpp_process_resource_test PRIVATE Threads::Threads)
    add_test(NAME backend_process_resources COMMAND ffmpegpp_process_resource_test)
    set_tests_properties(backend_process_resources PROPERTIES TIMEOUT 60)
endif()

add_executable(ffmpegpp_jpeg_metadata_test jpeg_metadata_test.cpp ../src/jpeg_metadata.cpp)
target_include_directories(ffmpegpp_jpeg_metadata_test PRIVATE ../src)
add_test(NAME backend_jpeg_metadata COMMAND ffmpegpp_jpeg_metadata_test)
set_tests_properties(backend_jpeg_metadata PROPERTIES TIMEOUT 30)

add_executable(ffmpegpp_fppx_export_test
    fppx_export_test.cpp
    ../src/fppx2.cpp ../src/fppx3.cpp ../src/fppx3_cbor.cpp ../src/fppx_crypto.cpp
    ../src/fppx_gzip.cpp ../src/fppx_legacy.cpp ../src/fppx_validate.cpp ../src/node_registry.cpp
    ../include/miniz/miniz.c ../include/miniz/miniz_tinfl.c ../include/miniz/miniz_tdef.c)
target_include_directories(ffmpegpp_fppx_export_test PRIVATE ../src ../include)
target_link_libraries(ffmpegpp_fppx_export_test PRIVATE Threads::Threads)
if(WIN32)
    target_link_libraries(ffmpegpp_fppx_export_test PRIVATE bcrypt)
endif()
add_test(NAME backend_fppx_export COMMAND ffmpegpp_fppx_export_test)
set_tests_properties(backend_fppx_export PROPERTIES TIMEOUT 60)

if(FFMPEGPP_ENABLE_PLUGINS)
    add_executable(ffmpegpp_plugin_runtime_test
        plugin_runtime_lifecycle_test.cpp
        ../src/plugin_runtime.cpp
    )
    target_include_directories(ffmpegpp_plugin_runtime_test PRIVATE ../src ../include)
    target_compile_definitions(ffmpegpp_plugin_runtime_test PRIVATE FFMPEGPP_ENABLE_PLUGINS=1)
    target_link_libraries(ffmpegpp_plugin_runtime_test PRIVATE ffmpegpp_wamr_runtime Threads::Threads)
    add_test(NAME backend_plugin_runtime COMMAND ffmpegpp_plugin_runtime_test)
    set_tests_properties(backend_plugin_runtime PROPERTIES TIMEOUT 90)
    if(FFMPEGPP_ENABLE_SANITIZERS)
        # WAMR compares native stack addresses; ASan fake stacks invalidate that
        # comparison. Keep address/UB/leak checks, disable fake stacks here only.
        set_tests_properties(backend_plugin_runtime PROPERTIES ENVIRONMENT
            "ASAN_OPTIONS=detect_stack_use_after_return=0:detect_leaks=1:halt_on_error=1;UBSAN_OPTIONS=halt_on_error=1")
    endif()
endif()
