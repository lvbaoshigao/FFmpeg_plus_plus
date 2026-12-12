add_library(ffmpegpp_model STATIC model.cpp)
target_include_directories(ffmpegpp_model PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../server_cpp/include")
target_compile_features(ffmpegpp_model PUBLIC cxx_std_20)

if(BUILD_TESTING)
    add_executable(ffmpegpp_model_tests model_tests.cpp)
    target_link_libraries(ffmpegpp_model_tests PRIVATE ffmpegpp_model)
    target_compile_features(ffmpegpp_model_tests PRIVATE cxx_std_20)
    ffmpegpp_add_test(model graph ffmpegpp_model_tests)
endif()
