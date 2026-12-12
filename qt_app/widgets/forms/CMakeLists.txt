add_library(ffmpegpp_forms STATIC node_form_schema.cpp node_form_schema.h)
target_include_directories(ffmpegpp_forms PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ffmpegpp_forms PUBLIC ffmpegpp_model Qt6::Widgets)
target_compile_features(ffmpegpp_forms PUBLIC cxx_std_20)
