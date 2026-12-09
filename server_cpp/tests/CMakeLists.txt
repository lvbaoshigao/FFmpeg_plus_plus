find_package(Threads REQUIRED)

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
