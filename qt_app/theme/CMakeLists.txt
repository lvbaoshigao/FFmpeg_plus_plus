add_library(ffmpegpp_theme STATIC theme.cpp icons.cpp)
set_source_files_properties(chevron.png PROPERTIES QT_RESOURCE_ALIAS chevron.png)
qt_add_resources(ffmpegpp_theme ffmpegpp_theme_app_icon
    PREFIX "/ffmpegpp"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/../../docs/public/images"
    FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../docs/public/images/app-icon.png" chevron.png
)
target_include_directories(ffmpegpp_theme PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(ffmpegpp_theme PUBLIC Qt6::Widgets Qt6::Gui)
target_compile_features(ffmpegpp_theme PUBLIC cxx_std_20)
