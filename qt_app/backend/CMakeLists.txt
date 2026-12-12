add_library(ffmpegpp_backend STATIC backend_client.cpp)
target_include_directories(ffmpegpp_backend PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../../server_cpp/include")
target_compile_features(ffmpegpp_backend PUBLIC cxx_std_20)
if(UNIX)
    target_link_libraries(ffmpegpp_backend PRIVATE ${CMAKE_DL_LIBS})
endif()

if(BUILD_TESTING)
    add_library(ffmpegpp_test_c_abi SHARED test_c_abi.cpp)
    target_compile_definitions(ffmpegpp_test_c_abi PRIVATE FFMPEGPP_TEST_ABI_BUILD)
    target_compile_features(ffmpegpp_test_c_abi PRIVATE cxx_std_20)
    add_executable(ffmpegpp_backend_tests backend_client_tests.cpp)
    target_compile_definitions(ffmpegpp_backend_tests PRIVATE
        FFMPEGPP_TEST_ABI_PATH="$<TARGET_FILE:ffmpegpp_test_c_abi>")
    target_link_libraries(ffmpegpp_backend_tests PRIVATE ffmpegpp_backend ffmpegpp_test_c_abi)
    target_compile_features(ffmpegpp_backend_tests PRIVATE cxx_std_20)
    ffmpegpp_add_test(backend client ffmpegpp_backend_tests)
    set_tests_properties(backend_client PROPERTIES TIMEOUT 60)
    if(TARGET ffmpegpp)
        set_tests_properties(backend_client PROPERTIES
            ENVIRONMENT "QT_QPA_PLATFORM=offscreen;FFMPEGPP_LIB=$<TARGET_FILE:ffmpegpp>")
    endif()
endif()
