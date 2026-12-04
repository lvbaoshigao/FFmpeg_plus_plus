cmake_minimum_required(VERSION 3.20)
project(ffmpegpp_backend_regressions LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 17)
set(FFMPEGPP_BUILD_TESTS ON CACHE BOOL "" FORCE)
enable_testing()
add_subdirectory(.. backend)
if(FFMPEGPP_ENABLE_SANITIZERS)
    add_compile_options(-fsanitize=address,undefined -fno-omit-frame-pointer)
    add_link_options(-fsanitize=address,undefined)
endif()
add_executable(backend_stress_test backend_stress_test.cpp)
target_include_directories(backend_stress_test PRIVATE ../src ../include)
target_link_libraries(backend_stress_test PRIVATE ffmpegpp)
if(UNIX)
    target_link_libraries(backend_stress_test PRIVATE pthread)
endif()
add_test(NAME backend_stress_test COMMAND backend_stress_test)
set_tests_properties(backend_stress_test PROPERTIES TIMEOUT 60)
add_executable(subprocess_robustness_test subprocess_robustness_test.cpp
    ../src/subprocess.cpp ../src/probe.cpp ../src/installer.cpp)
target_include_directories(subprocess_robustness_test PRIVATE ../src ../include)
if(WIN32)
    target_compile_definitions(subprocess_robustness_test PRIVATE NOMINMAX)
elseif(UNIX)
    target_link_libraries(subprocess_robustness_test PRIVATE pthread)
endif()
add_test(NAME subprocess_robustness_test COMMAND subprocess_robustness_test)
set_tests_properties(subprocess_robustness_test PROPERTIES TIMEOUT 60)

# Native media command/probe/subtitle regressions. The no-argument test uses a
# checked-in fake ffprobe fixture; when both tools are available, CTest also
# exercises a short real-media path without making ffmpeg a build dependency.
add_executable(native_media_audit_test native_media_audit_test.cpp
    ../src/transcoder.cpp ../src/subtitle.cpp ../src/probe.cpp
    ../src/installer.cpp ../src/subprocess.cpp)
target_include_directories(native_media_audit_test PRIVATE ../src ../include)
if(WIN32)
    target_compile_definitions(native_media_audit_test PRIVATE NOMINMAX)
elseif(UNIX)
    target_link_libraries(native_media_audit_test PRIVATE pthread)
endif()
add_test(NAME native_media_audit_test COMMAND native_media_audit_test)
set_tests_properties(native_media_audit_test PROPERTIES TIMEOUT 60)

# Exercise the public FPPX export ABI while an asynchronous export is active.
# Link the real backend; the test drives ffmpegpp_request/poll/shutdown directly.
add_executable(fppx_export_cancel_audit_test fppx_export_cancel_audit_test.cpp)
target_include_directories(fppx_export_cancel_audit_test PRIVATE ../src ../include)
target_link_libraries(fppx_export_cancel_audit_test PRIVATE ffmpegpp)
if(UNIX)
    target_link_libraries(fppx_export_cancel_audit_test PRIVATE pthread)
endif()
add_test(NAME fppx_export_cancel_audit_test COMMAND fppx_export_cancel_audit_test)
set_tests_properties(fppx_export_cancel_audit_test PROPERTIES TIMEOUT 120)
if(UNIX)
    add_executable(backend_resource_test backend_resource_test.cpp
        ../src/message_queues.cpp ../src/json_io.cpp ../src/audit.cpp
        ../src/transcoder.cpp ../src/subtitle.cpp ../src/probe.cpp
        ../src/installer.cpp ../src/subprocess.cpp)
    target_include_directories(backend_resource_test PRIVATE ../src ../include)
    target_link_libraries(backend_resource_test PRIVATE pthread)
    add_test(NAME backend_resource_test COMMAND backend_resource_test)
    set_tests_properties(backend_resource_test PROPERTIES TIMEOUT 30)
    if(FFMPEGPP_ENABLE_SANITIZERS)
        # Exact 16-MiB serialization boundaries are intentionally exercised.
        # ASan/UBSan instrument every byte; keep this bounded but allow their cost.
        set_tests_properties(backend_resource_test PROPERTIES TIMEOUT 120)
    endif()
    add_executable(backend_handler_test backend_handler_test.cpp)
    target_include_directories(backend_handler_test PRIVATE ../src ../include)
    target_link_libraries(backend_handler_test PRIVATE ffmpegpp pthread)
    add_test(NAME backend_handler_test COMMAND backend_handler_test)
    set_tests_properties(backend_handler_test PROPERTIES TIMEOUT 30)
    add_executable(backend_runtime_test backend_runtime_test.cpp ../src/subprocess.cpp)
    target_include_directories(backend_runtime_test PRIVATE ../src ../include)
    target_link_libraries(backend_runtime_test PRIVATE ffmpegpp pthread)
    add_test(NAME backend_runtime_test COMMAND backend_runtime_test)
    set_tests_properties(backend_runtime_test PROPERTIES TIMEOUT 30)
    add_executable(installer_test installer_test.cpp ../src/installer.cpp ../src/subprocess.cpp)
    target_include_directories(installer_test PRIVATE ../src ../include)
    target_link_libraries(installer_test PRIVATE pthread)
    add_test(NAME installer_test COMMAND installer_test)
    set_tests_properties(installer_test PROPERTIES TIMEOUT 10)
    # This test supplies deterministic probe/process/JSON stubs. Keep it
    # independent of the backend shared library and real FFmpeg subprocesses.
    add_executable(plugin_buffer_audit_test plugin_buffer_audit_test.cpp
        ../src/plugin_ffmpeg.cpp)
    target_include_directories(plugin_buffer_audit_test PRIVATE ../src ../include)
    target_link_libraries(plugin_buffer_audit_test PRIVATE pthread)
    add_test(NAME plugin_buffer_audit_test COMMAND plugin_buffer_audit_test)
    set_tests_properties(plugin_buffer_audit_test PROPERTIES TIMEOUT 20)
    # This test supplies a deterministic Subprocess::run stub. Do not link the
    # real subprocess implementation or the backend shared library here.
    add_executable(ffmpeg_features_test ffmpeg_features_test.cpp
        ../src/ffmpeg_features.cpp ../src/installer.cpp)
    target_include_directories(ffmpeg_features_test PRIVATE ../src ../include)
    target_link_libraries(ffmpeg_features_test PRIVATE pthread)
    add_test(NAME ffmpeg_features_test COMMAND ffmpeg_features_test)
    set_tests_properties(ffmpeg_features_test PROPERTIES TIMEOUT 10)
    find_program(FFMPEGPP_TEST_FFMPEG ffmpeg)
    find_program(FFMPEGPP_TEST_FFPROBE ffprobe)
    if(FFMPEGPP_TEST_FFMPEG AND FFMPEGPP_TEST_FFPROBE)
        add_test(NAME native_media_real_test COMMAND native_media_audit_test
            "${FFMPEGPP_TEST_FFMPEG}" "${FFMPEGPP_TEST_FFPROBE}")
        set_tests_properties(native_media_real_test PROPERTIES TIMEOUT 60)
    endif()
    if(FFMPEGPP_TEST_FFMPEG)
        add_test(NAME subtitle_real_media_test COMMAND backend_resource_test "${FFMPEGPP_TEST_FFMPEG}")
        set_tests_properties(subtitle_real_media_test PROPERTIES TIMEOUT 30)
    endif()
    # ctypes cannot load an ASan library into an unsanitized Python process.
    # Real ffprobe integration runs in the normal build; native tests use ASan.
    if(FFMPEGPP_TEST_FFMPEG AND FFMPEGPP_TEST_FFPROBE AND NOT FFMPEGPP_ENABLE_SANITIZERS)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
        add_test(NAME probe_metadata_test COMMAND ${Python3_EXECUTABLE}
            "${CMAKE_CURRENT_SOURCE_DIR}/probe_metadata_test.py" $<TARGET_FILE:ffmpegpp>
            "${FFMPEGPP_TEST_FFMPEG}" "${FFMPEGPP_TEST_FFPROBE}")
        set_tests_properties(probe_metadata_test PROPERTIES TIMEOUT 30)
    endif()
endif()
