add_library(ffmpegpp_theme STATIC theme.cpp)
target_include_directories(ffmpegpp_theme PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ffmpegpp_theme PUBLIC Qt6::Widgets Qt6::Gui)
target_compile_features(ffmpegpp_theme PUBLIC cxx_std_20)
